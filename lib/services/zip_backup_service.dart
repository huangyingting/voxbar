import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../data/local_database.dart';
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

  Future<ZipBackupSummary> exportZipBackup({
    required LocalDatabase db,
    required String destinationZipPath,
  }) async {
    final workspaceMap = await db.exportWorkspaceJson();
    final workspaceJson = const JsonEncoder.withIndent('  ').convert(workspaceMap);
    final workspaceBytes = utf8.encode(workspaceJson);
    final workspaceSha = sha256.convert(workspaceBytes).toString();

    final archive = Archive();
    archive.addFile(
      ArchiveFile('workspace.json', workspaceBytes.length, workspaceBytes),
    );

    final mediaChecksums = <String, String>{};
    final sessions = await db.listSessions();
    final notes = await db.listNotes();

    final pathsToPack = <String>{
      for (final s in sessions)
        if (s.audioFilePath != null && s.audioFilePath!.isNotEmpty)
          s.audioFilePath!,
      for (final n in notes)
        if (n.voiceMemoPath != null && n.voiceMemoPath!.isNotEmpty)
          n.voiceMemoPath!,
    };

    var mediaCount = 0;
    for (final filePath in pathsToPack) {
      final f = File(filePath);
      if (!await f.exists()) continue;
      final bytes = await f.readAsBytes();
      final name = p.basename(filePath);
      final entryName = 'media/${mediaCount}_$name';
      archive.addFile(ArchiveFile(entryName, bytes.length, bytes));
      mediaChecksums[entryName] = sha256.convert(bytes).toString();
      mediaCount++;
    }

    final createdAt = DateTime.now();
    final manifest = {
      'format': 'voxbar-zip-backup',
      'schemaVersion': 5,
      'createdAt': createdAt.toIso8601String(),
      'workspaceSha256': workspaceSha,
      'mediaChecksums': mediaChecksums,
    };
    final manifestBytes =
        utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest));
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );

    final zipBytes = ZipEncoder().encode(archive);
    final outFile = File(destinationZipPath);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsBytes(zipBytes, flush: true);

    return ZipBackupSummary(
      archivePath: outFile.path,
      manifestSha256: workspaceSha,
      totalBytes: zipBytes.length,
      mediaFilesCount: mediaCount,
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
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    ArchiveFile? workspaceEntry;
    ArchiveFile? manifestEntry;
    final mediaEntries = <ArchiveFile>[];

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      // Reject zip-slip traversal
      final norm = p.normalize(entry.name);
      if (norm.startsWith('..') || p.isAbsolute(norm)) {
        throw StateError('Unsafe path inside ZIP backup: ${entry.name}');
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
      mediaChecksums = manifest['mediaChecksums'] as Map<String, dynamic>?;
    }

    var restoredMedia = 0;
    if (mediaEntries.isNotEmpty) {
      final mediaDir = Directory(mediaRestoreDirPath);
      await mediaDir.create(recursive: true);
      for (final m in mediaEntries) {
        final data = m.content as List<int>;
        final expected = mediaChecksums?[m.name] as String?;
        if (expected != null &&
            sha256.convert(data).toString() != expected) {
          throw StateError(
            'ZIP backup integrity check failed for ${m.name}',
          );
        }
        final safeName = p.basename(m.name);
        final out = File(p.join(mediaDir.path, safeName));
        await out.writeAsBytes(data, flush: true);
        restoredMedia++;
      }
    }

    final workspaceJson = utf8.decode(workspaceBytes);
    final workspaceMap = jsonDecode(workspaceJson) as Map<String, dynamic>;
    await db.importWorkspaceJson(workspaceMap);

    return ZipRestoreSummary(
      verifiedChecksum: verifiedChecksum,
      restoredMediaCount: restoredMedia,
      schemaVersion: schemaVersion,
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
      final encrypted = vault.encryptBytes(
        plaintext: Uint8List.fromList(plainBytes),
        passphrase: passphrase,
      );
      final outFile = File(destinationVaultPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(encrypted, flush: true);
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
    final plainZip = vault.decryptBytes(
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
