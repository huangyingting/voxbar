import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../data/local_database.dart';
import 'background_compute.dart';
import 'vault_security_service.dart';

class ZipBackupSummary {
  const ZipBackupSummary({
    required this.archivePath,
    required this.manifestSha256,
    required this.totalBytes,
    required this.mediaFilesCount,
    required this.createdAt,
  });

  final String archivePath;
  final String manifestSha256;
  final int totalBytes;
  final int mediaFilesCount;
  final DateTime createdAt;
}

class ZipRestoreSummary {
  const ZipRestoreSummary({
    required this.verifiedChecksum,
    required this.restoredMediaCount,
    required this.schemaVersion,
  });

  final bool verifiedChecksum;
  final int restoredMediaCount;
  final int schemaVersion;
}

/// Full local ZIP archive backup & restore (workspace JSON + recorded audio +
/// voice memos + SHA-256 integrity manifest), matching TalkBar 0.3.7's
/// `export_workspace_zip` / `import_workspace_zip` commands.
class ZipBackupService {
  const ZipBackupService();

  static const int currentSchemaVersion = 6;
  static const int maxUncompressedBytes = 256 * 1024 * 1024; // 256 MiB guard

  Future<File> _writeAtomically(String destinationPath, List<int> bytes) async {
    final outFile = File(destinationPath);
    await outFile.parent.create(recursive: true);
    final tmp = File(
      '$destinationPath.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      if (await outFile.exists()) {
        await outFile.delete();
      }
      return await tmp.rename(outFile.path);
    } catch (_) {
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<ZipBackupSummary> exportZipBackup({
    required LocalDatabase db,
    required String destinationZipPath,
  }) async {
    final workspaceMap = await db.exportWorkspaceJson();
    final sessions = await db.listSessions();
    final notes = await db.listNotes();

    final pathsToPack = <String>{
      for (final s in sessions)
        if (s.audioFilePath != null && s.audioFilePath!.isNotEmpty)
          s.audioFilePath!,
      for (final n in notes) ...[
        if (n.voiceMemoPath != null && n.voiceMemoPath!.isNotEmpty)
          n.voiceMemoPath!,
        for (final att in n.attachments)
          if (att.filePath.isNotEmpty) att.filePath,
      ],
    }.toList();

    final createdAt = DateTime.now();
    final createdAtIso = createdAt.toIso8601String();
    final built =
        await BackgroundCompute.run<
          ({Uint8List zipBytes, String workspaceSha, int mediaCount})
        >(() {
          final workspaceJson = const JsonEncoder.withIndent('  ')
              .convert(workspaceMap);
          final workspaceBytes = utf8.encode(workspaceJson);
          final workspaceSha = sha256.convert(workspaceBytes).toString();

          final archive = Archive();
          archive.addFile(
            ArchiveFile(
              'workspace.json',
              workspaceBytes.length,
              workspaceBytes,
            ),
          );

          final mediaChecksums = <String, String>{};
          var mediaCount = 0;
          for (final filePath in pathsToPack) {
            final f = File(filePath);
            if (!f.existsSync()) continue;
            final bytes = f.readAsBytesSync();
            final safeBase = p
                .basename(filePath)
                .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
            final entryName = 'media/${mediaCount}_$safeBase';
            archive.addFile(ArchiveFile(entryName, bytes.length, bytes));
            mediaChecksums[entryName] = sha256.convert(bytes).toString();
            mediaCount++;
          }

          final manifest = {
            'format': 'voxbar-zip-backup',
            'schemaVersion': currentSchemaVersion,
            'createdAt': createdAtIso,
            'workspaceSha256': workspaceSha,
            'mediaChecksums': mediaChecksums,
          };
          final manifestBytes = utf8.encode(
            const JsonEncoder.withIndent('  ').convert(manifest),
          );
          archive.addFile(
            ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
          );

          final encoded = ZipEncoder().encode(archive);
          return (
            zipBytes: Uint8List.fromList(encoded),
            workspaceSha: workspaceSha,
            mediaCount: mediaCount,
          );
        }, debugLabel: 'zip_backup_export');

    final outFile = await _writeAtomically(destinationZipPath, built.zipBytes);

    return ZipBackupSummary(
      archivePath: outFile.path,
      manifestSha256: built.workspaceSha,
      totalBytes: built.zipBytes.length,
      mediaFilesCount: built.mediaCount,
      createdAt: createdAt,
    );
  }

  Future<ZipRestoreSummary> importZipBackup({
    required LocalDatabase db,
    required String archivePath,
    required String mediaRestoreDirPath,
  }) async {
    final file = File(archivePath);
    if (!await file.exists()) {
      throw StateError('Backup archive not found: $archivePath');
    }

    final unpacked =
        await BackgroundCompute.run<
          ({
            Map<String, dynamic> workspaceMap,
            bool verifiedChecksum,
            int restoredMedia,
            int schemaVersion,
          })
        >(() {
          final bytes = File(archivePath).readAsBytesSync();
          final archive = ZipDecoder().decodeBytes(bytes);

          ArchiveFile? workspaceEntry;
          ArchiveFile? manifestEntry;
          final mediaEntries = <ArchiveFile>[];
          var totalUncompressed = 0;

          for (final entry in archive.files) {
            if (!entry.isFile) continue;
            if (entry.name.contains('\\') || entry.name.contains('\x00')) {
              throw StateError('Unsafe path inside ZIP backup: ${entry.name}');
            }
            final segments = entry.name.split('/');
            if (segments.any((s) => s == '..')) {
              throw StateError('Unsafe path inside ZIP backup: ${entry.name}');
            }
            final norm = p.posix.normalize(entry.name);
            if (norm.startsWith('..') || norm.startsWith('/')) {
              throw StateError('Unsafe path inside ZIP backup: ${entry.name}');
            }
            totalUncompressed += entry.size;
            if (totalUncompressed > maxUncompressedBytes) {
              throw StateError(
                'ZIP backup exceeds maximum safe uncompressed size (256 MiB).',
              );
            }
            if (norm == 'workspace.json') {
              workspaceEntry = entry;
            } else if (norm == 'manifest.json') {
              manifestEntry = entry;
            } else if (norm.startsWith('media/')) {
              mediaEntries.add(entry);
            }
          }

          if (workspaceEntry == null) {
            throw StateError('ZIP backup is missing workspace.json');
          }

          final workspaceBytes = workspaceEntry.content as List<int>;
          var verifiedChecksum = false;
          var schemaVersion = 3;
          Map<String, dynamic>? mediaChecksums;

          if (manifestEntry != null) {
            final manifest = jsonDecode(
              utf8.decode(manifestEntry.content as List<int>),
            ) as Map<String, dynamic>;
            schemaVersion = (manifest['schemaVersion'] as int?) ?? 3;
            final expectedSha = manifest['workspaceSha256'] as String?;
            final actualSha = sha256.convert(workspaceBytes).toString();
            if (expectedSha != null && expectedSha.isNotEmpty) {
              if (expectedSha != actualSha) {
                throw StateError(
                  'ZIP backup integrity check failed: workspace.json SHA-256 mismatch',
                );
              }
              verifiedChecksum = true;
            }
            mediaChecksums =
                manifest['mediaChecksums'] as Map<String, dynamic>?;
          }

          var restoredMedia = 0;
          if (mediaEntries.isNotEmpty) {
            final mediaDir = Directory(mediaRestoreDirPath);
            mediaDir.createSync(recursive: true);
            final usedNames = <String>{};
            for (final m in mediaEntries) {
              final data = m.content as List<int>;
              final expected = mediaChecksums?[m.name] as String?;
              if (expected != null &&
                  sha256.convert(data).toString() != expected) {
                throw StateError(
                  'ZIP backup integrity check failed for ${m.name}',
                );
              }
              var safeName = p.basename(m.name);
              if (usedNames.contains(safeName)) {
                safeName = '${restoredMedia}_$safeName';
              }
              usedNames.add(safeName);
              final out = File(p.join(mediaDir.path, safeName));
              out.writeAsBytesSync(data, flush: true);
              restoredMedia++;
            }
          }

          final workspaceJson = utf8.decode(workspaceBytes);
          final workspaceMap =
              jsonDecode(workspaceJson) as Map<String, dynamic>;
          return (
            workspaceMap: workspaceMap,
            verifiedChecksum: verifiedChecksum,
            restoredMedia: restoredMedia,
            schemaVersion: schemaVersion,
          );
        }, debugLabel: 'zip_backup_import');

    await db.importWorkspaceJson(unpacked.workspaceMap);

    return ZipRestoreSummary(
      verifiedChecksum: unpacked.verifiedChecksum,
      restoredMediaCount: unpacked.restoredMedia,
      schemaVersion: unpacked.schemaVersion,
    );
  }

  /// Exports a full workspace ZIP backup and encrypts it into an authenticated
  /// `.voxvault` container using PBKDF2-HMAC-SHA256 + Encrypt-then-MAC.
  Future<ZipBackupSummary> exportEncryptedVaultBackup({
    required LocalDatabase db,
    required String destinationVaultPath,
    required String passphrase,
    VaultSecurityService vault = const VaultSecurityService(),
  }) async {
    final tempZipPath = '$destinationVaultPath.tmp.zip';
    final tempZip = File(tempZipPath);
    try {
      final zipSummary = await exportZipBackup(
        db: db,
        destinationZipPath: tempZipPath,
      );
      final plainBytes = await tempZip.readAsBytes();
      final encrypted = await vault.encryptBytesAsync(
        plaintext: Uint8List.fromList(plainBytes),
        passphrase: passphrase,
      );
      final outFile = await _writeAtomically(destinationVaultPath, encrypted);
      return ZipBackupSummary(
        archivePath: outFile.path,
        manifestSha256: zipSummary.manifestSha256,
        totalBytes: encrypted.length,
        mediaFilesCount: zipSummary.mediaFilesCount,
        createdAt: zipSummary.createdAt,
      );
    } finally {
      if (await tempZip.exists()) {
        await tempZip.delete();
      }
    }
  }

  /// Decrypts and verifies a `.voxvault` container, then restores its workspace
  /// JSON and media files into [db].
  Future<ZipRestoreSummary> importEncryptedVaultBackup({
    required LocalDatabase db,
    required String vaultPath,
    required String passphrase,
    required String mediaRestoreDirPath,
    VaultSecurityService vault = const VaultSecurityService(),
  }) async {
    final file = File(vaultPath);
    if (!await file.exists()) {
      throw StateError('Encrypted vault not found: $vaultPath');
    }
    final ciphertext = await file.readAsBytes();
    final plainZip = await vault.decryptBytesAsync(
      encrypted: Uint8List.fromList(ciphertext),
      passphrase: passphrase,
    );

    final tempZipPath = '$vaultPath.restore.tmp.zip';
    final tempZip = File(tempZipPath);
    try {
      await tempZip.writeAsBytes(plainZip, flush: true);
      return await importZipBackup(
        db: db,
        archivePath: tempZipPath,
        mediaRestoreDirPath: mediaRestoreDirPath,
      );
    } finally {
      if (await tempZip.exists()) {
        await tempZip.delete();
      }
    }
  }
}
