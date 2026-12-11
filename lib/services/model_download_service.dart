import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/domain_models.dart';
import 'background_compute.dart';

class ModelDownloadProgress {
  const ModelDownloadProgress({
    required this.modelId,
    required this.receivedBytes,
    required this.totalBytes,
    required this.isDownloading,
    this.stage = 'downloading',
    this.currentFileName = '',
    this.error,
  });

  final String modelId;
  final int receivedBytes;
  final int totalBytes;
  final bool isDownloading;
  final String stage; // downloading | verifying | extracting | complete | error
  final String currentFileName;
  final String? error;

  double get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;
}

class ModelIntegrityException implements Exception {
  const ModelIntegrityException(this.message);
  final String message;

  @override
  String toString() => 'ModelIntegrityException: $message';
}

class ModelVerificationResult {
  const ModelVerificationResult({
    required this.modelId,
    required this.installed,
    required this.verified,
    required this.totalBytes,
    required this.message,
    this.localPath,
  });

  final String modelId;
  final bool installed;
  final bool verified;
  final int totalBytes;
  final String message;
  final String? localPath;
}

/// Manages local GGUF LLM, BGE-M3 embedding, Whisper GGML, and ONNX
/// ASR/VAD/Diarizer model files with HTTP Range resume, streaming SHA-256
/// verification, multi-file bundle support, and safe `.tar.gz` extraction.
class ModelDownloadService {
  ModelDownloadService({
    this.customModelsDir,
    http.Client Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final String? customModelsDir;
  final http.Client Function() _clientFactory;
  final Map<String, http.Client> _activeClients = {};
  final Set<String> _cancelledIds = {};

  Future<Directory> modelsDirectory() async {
    if (customModelsDir != null) {
      final dir = Directory(customModelsDir!);
      await dir.create(recursive: true);
      return dir;
    }
    final root = await getApplicationSupportDirectory();
    final dir = Directory(p.join(root.path, 'models'));
    await dir.create(recursive: true);
    return dir;
  }

  /// Directory holding bundle files or extracted archive contents for [spec].
  Future<Directory> directoryForModel(LocalModelSpec spec) async {
    final root = await modelsDirectory();
    return Directory(p.join(root.path, spec.id));
  }

  /// Primary file path for single-file models (directly inside `models/`), or
  /// the primary artifact inside `models/<id>/` for multi-file bundles.
  Future<File> fileForModel(LocalModelSpec spec) async {
    final dir = await modelsDirectory();
    if (spec.isMultiFile) {
      return File(p.join(dir.path, spec.id, spec.artifacts.first.fileName));
    }
    return File(p.join(dir.path, spec.fileName));
  }

  /// Resolves the runtime-usable path for an installed model:
  /// - Extracted directory for `.tar.gz` archives (`models/<id>/`)
  /// - Bundle directory for multi-file bundles (`models/<id>/`)
  /// - Direct model file for single-file GGUF/GGML/ONNX models
  Future<String?> resolveRuntimePath(LocalModelSpec spec) async {
    if (spec.isMultiFile || spec.isArchive) {
      final modelDir = await directoryForModel(spec);
      if (await modelDir.exists()) {
        final hasEntries = await modelDir.list().isEmpty == false;
        if (hasEntries) return modelDir.path;
      }
      return null;
    }
    final file = await fileForModel(spec);
    if (await file.exists() && await file.length() > 0) {
      return file.path;
    }
    return null;
  }

  Future<File> _artifactFile(
    LocalModelSpec spec,
    ModelFileArtifact artifact,
  ) async {
    final root = await modelsDirectory();
    if (spec.isMultiFile) {
      final sub = Directory(p.join(root.path, spec.id));
      await sub.create(recursive: true);
      return File(p.join(sub.path, artifact.fileName));
    }
    return File(p.join(root.path, artifact.fileName));
  }

  Future<File> _markerFile(LocalModelSpec spec) async {
    final root = await modelsDirectory();
    return File(p.join(root.path, '.${spec.id}.verified.json'));
  }

  Future<bool> _hasValidMarker(LocalModelSpec spec) async {
    final marker = await _markerFile(spec);
    if (!await marker.exists()) return false;
    try {
      final decoded =
          jsonDecode(await marker.readAsString()) as Map<String, dynamic>;
      if (decoded['id'] != spec.id) return false;
      final recorded = (decoded['sha256s'] as Map?)?.cast<String, dynamic>();
      if (recorded == null) return false;
      for (final art in spec.artifacts) {
        if (art.sha256.isNotEmpty &&
            recorded[art.fileName]?.toString().toLowerCase() !=
                art.sha256.toLowerCase()) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _writeMarker(
    LocalModelSpec spec,
    Map<String, String> digests,
    int totalBytes,
  ) async {
    final marker = await _markerFile(spec);
    await marker.writeAsString(jsonEncode({
      'id': spec.id,
      'verifiedAt': DateTime.now().toIso8601String(),
      'totalBytes': totalBytes,
      'sha256s': digests,
    }));
  }

  Future<List<LocalModelSpec>> refreshCatalog(
    List<LocalModelSpec> specs,
  ) async {
    final updated = <LocalModelSpec>[];
    for (final spec in specs) {
      final inspection = await _inspectSingleModel(spec);
      updated.add(
        spec.copyWith(
          isInstalled: inspection.installed,
          isVerified: inspection.verified,
          verifiedBytes: inspection.totalBytes,
          localPath: inspection.localPath,
          clearLocalPath: inspection.localPath == null,
          clearProgress: true,
        ),
      );
    }
    return updated;
  }

  Future<Map<String, int>> inspectInstalledModels(
    List<LocalModelSpec> specs,
  ) async {
    final installed = <String, int>{};
    for (final spec in specs) {
      final info = await _inspectSingleModel(spec);
      if (info.installed && info.totalBytes > 0) {
        installed[spec.id] = info.totalBytes;
      }
    }
    return installed;
  }

  Future<int> totalInstalledBytes(List<LocalModelSpec> specs) async {
    final map = await inspectInstalledModels(specs);
    var total = 0;
    for (final bytes in map.values) {
      total += bytes;
    }
    return total;
  }

  Future<ModelVerificationResult> _inspectSingleModel(
    LocalModelSpec spec,
  ) async {
    if (spec.isArchive) {
      final extractDir = await directoryForModel(spec);
      if (await extractDir.exists()) {
        var bytes = 0;
        var count = 0;
        await for (final entity in extractDir.list(recursive: true)) {
          if (entity is File) {
            bytes += await entity.length();
            count += 1;
          }
        }
        if (count > 0 && bytes > 0) {
          final verified = await _hasValidMarker(spec);
          return ModelVerificationResult(
            modelId: spec.id,
            installed: true,
            verified: verified,
            totalBytes: bytes,
            localPath: extractDir.path,
            message: verified
                ? 'Installed & SHA-256 verified ($count extracted files)'
                : 'Installed ($count extracted files)',
          );
        }
      }
      return ModelVerificationResult(
        modelId: spec.id,
        installed: false,
        verified: false,
        totalBytes: 0,
        message: 'Not downloaded',
      );
    }

    var totalBytes = 0;
    for (final art in spec.artifacts) {
      final file = await _artifactFile(spec, art);
      if (!await file.exists()) {
        return ModelVerificationResult(
          modelId: spec.id,
          installed: false,
          verified: false,
          totalBytes: 0,
          message: 'Missing ${art.fileName}',
        );
      }
      final len = await file.length();
      if (len <= 0) {
        return ModelVerificationResult(
          modelId: spec.id,
          installed: false,
          verified: false,
          totalBytes: 0,
          message: 'Empty ${art.fileName}',
        );
      }
      totalBytes += len;
    }

    final verified = await _hasValidMarker(spec);
    final runtimePath = await resolveRuntimePath(spec);
    return ModelVerificationResult(
      modelId: spec.id,
      installed: true,
      verified: verified,
      totalBytes: totalBytes,
      localPath: runtimePath,
      message: verified ? 'Installed & SHA-256 verified' : 'Installed',
    );
  }

  /// Computes streaming SHA-256 of [file] on a background isolate without
  /// buffering the whole file in RAM or blocking the UI isolate.
  static Future<String> computeFileSha256(File file) {
    final filePath = file.path;
    return BackgroundCompute.run<String>(
      () async {
        final digest = await sha256.bind(File(filePath).openRead()).first;
        return digest.toString();
      },
      debugLabel: 'model_sha256',
    );
  }

  /// Explicitly re-verifies all artifacts of an installed model against pinned
  /// SHA-256 digests and updates the local verification marker.
  Future<ModelVerificationResult> verifyModel(LocalModelSpec spec) async {
    if (spec.isArchive) {
      final info = await _inspectSingleModel(spec);
      if (!info.installed) {
        return info;
      }
      final markerValid = await _hasValidMarker(spec);
      return ModelVerificationResult(
        modelId: spec.id,
        installed: true,
        verified: markerValid,
        totalBytes: info.totalBytes,
        localPath: info.localPath,
        message: markerValid
            ? 'Archive extraction verified from SHA-256 marker'
            : 'Extracted files present (archive verified at download time)',
      );
    }

    final digests = <String, String>{};
    var totalBytes = 0;
    for (final art in spec.artifacts) {
      final file = await _artifactFile(spec, art);
      if (!await file.exists()) {
        return ModelVerificationResult(
          modelId: spec.id,
          installed: false,
          verified: false,
          totalBytes: 0,
          message: 'Missing artifact: ${art.fileName}',
        );
      }
      final actual = await computeFileSha256(file);
      digests[art.fileName] = actual;
      totalBytes += await file.length();
      if (art.sha256.isNotEmpty &&
          actual.toLowerCase() != art.sha256.toLowerCase()) {
        return ModelVerificationResult(
          modelId: spec.id,
          installed: true,
          verified: false,
          totalBytes: totalBytes,
          localPath: await resolveRuntimePath(spec),
          message:
              'SHA-256 mismatch on ${art.fileName}: expected ${art.sha256.substring(0, 12)}..., got ${actual.substring(0, 12)}...',
        );
      }
    }

    await _writeMarker(spec, digests, totalBytes);
    return ModelVerificationResult(
      modelId: spec.id,
      installed: true,
      verified: true,
      totalBytes: totalBytes,
      localPath: await resolveRuntimePath(spec),
      message: 'SHA-256 verified (${spec.artifacts.length} file(s))',
    );
  }

  /// Re-verifies every currently installed model from [catalog] and returns
  /// per-model verification outcomes.
  Future<Map<String, ModelVerificationResult>> verifyAllInstalledModels(
    List<LocalModelSpec> catalog,
  ) async {
    final results = <String, ModelVerificationResult>{};
    for (final spec in catalog) {
      final quick = await _inspectSingleModel(spec);
      if (quick.installed) {
        results[spec.id] = await verifyModel(spec);
      }
    }
    return results;
  }

  static const Duration _requestTimeout = Duration(seconds: 45);
  static const Duration _chunkStallTimeout = Duration(seconds: 45);
  static const Duration _progressEmitInterval = Duration(milliseconds: 120);
  static const int _maxDownloadAttempts = 3;
  static const int _maxArchiveEntries = 2048;
  static const int _maxArchiveExtractedBytes = 4 * 1024 * 1024 * 1024; // 4 GiB

  static bool _isRetryableStatus(int code) =>
      code == 408 || code == 429 || (code >= 500 && code < 600);

  static bool _matchesContentRangeStart(String? contentRange, int expectedStart) {
    if (contentRange == null || contentRange.trim().isEmpty) return true;
    final match = RegExp(r'bytes\s+(\d+)-').firstMatch(contentRange);
    if (match == null) return false;
    return int.tryParse(match.group(1)!) == expectedStart;
  }

  static const String officialMirror = 'official';
  static const String hfMirrorPreset = 'hf_mirror';
  static const String hfMirrorOrigin = 'https://hf-mirror.com';

  /// Rewrites `huggingface.co` artifact URLs according to [mirror] (`official`,
  /// `hf_mirror`, or a custom `http(s)://...` mirror base URL). Non-HuggingFace
  /// URLs (e.g. GitHub releases) are returned unchanged. SHA-256 verification
  /// always validates the downloaded bytes regardless of mirror.
  static String resolveDownloadUrl(
    String originalUrl, {
    String mirror = officialMirror,
  }) {
    final trimmedMirror = mirror.trim();
    if (trimmedMirror.isEmpty ||
        trimmedMirror == officialMirror ||
        trimmedMirror == 'huggingface') {
      return originalUrl;
    }
    final parsed = Uri.tryParse(originalUrl);
    if (parsed == null) return originalUrl;
    final host = parsed.host.toLowerCase();
    if (host != 'huggingface.co' && host != 'www.huggingface.co') {
      return originalUrl;
    }

    final rawBase = (trimmedMirror == hfMirrorPreset ||
            trimmedMirror == 'hf-mirror')
        ? hfMirrorOrigin
        : (trimmedMirror.contains('://')
            ? trimmedMirror
            : 'https://$trimmedMirror');
    final baseUri = Uri.tryParse(rawBase);
    if (baseUri == null ||
        (baseUri.scheme != 'https' && baseUri.scheme != 'http') ||
        baseUri.host.isEmpty) {
      return originalUrl;
    }

    final basePath = baseUri.path.replaceAll(RegExp(r'/+$'), '');
    final suffixPath = parsed.path.startsWith('/') ? parsed.path : '/${parsed.path}';
    final mergedPath = basePath.isEmpty ? suffixPath : '$basePath$suffixPath';

    return Uri(
      scheme: baseUri.scheme,
      userInfo: baseUri.userInfo,
      host: baseUri.host,
      port: baseUri.hasPort ? baseUri.port : null,
      path: mergedPath,
      query: parsed.hasQuery ? parsed.query : null,
      fragment: parsed.hasFragment ? parsed.fragment : null,
    ).toString();
  }

  Future<void> downloadModel({
    required LocalModelSpec spec,
    required void Function(ModelDownloadProgress progress) onProgress,
    String huggingFaceMirror = officialMirror,
  }) async {
    _cancelledIds.remove(spec.id);
    final artifacts = spec.artifacts;
    final expectedTotal = artifacts.fold<int>(
      0,
      (sum, a) => sum + (a.sizeBytes > 0 ? a.sizeBytes : 0),
    );
    var completedBytes = 0;
    final verifiedDigests = <String, String>{};
    final downloadedFiles = <(ModelFileArtifact, File)>[];

    try {
      for (final art in artifacts) {
        if (_cancelledIds.contains(spec.id)) {
          throw StateError('Download cancelled by user');
        }
        final target = await _artifactFile(spec, art);
        final partFile = File('${target.path}.part');
        await target.parent.create(recursive: true);

        // Reuse already-verified artifact on disk for resumable multi-file bundles.
        if (await target.exists() && await target.length() > 0) {
          if (art.sha256.isEmpty) {
            completedBytes += await target.length();
            downloadedFiles.add((art, target));
            continue;
          }
          final existingHash = await computeFileSha256(target);
          if (existingHash.toLowerCase() == art.sha256.toLowerCase()) {
            verifiedDigests[art.fileName] = existingHash;
            completedBytes += await target.length();
            downloadedFiles.add((art, target));
            onProgress(ModelDownloadProgress(
              modelId: spec.id,
              receivedBytes: completedBytes,
              totalBytes: expectedTotal > 0 ? expectedTotal : completedBytes,
              isDownloading: true,
              stage: 'downloading',
              currentFileName: art.fileName,
            ));
            continue;
          }
        }

        final resolvedUrl = resolveDownloadUrl(
          art.downloadUrl,
          mirror: huggingFaceMirror,
        );
        final uri = Uri.parse(resolvedUrl);
        var fileReceived = 0;
        var attempt = 0;
        while (true) {
          attempt++;
          if (_cancelledIds.contains(spec.id)) {
            throw StateError('Download cancelled by user');
          }
          var existingPartBytes = 0;
          if (await partFile.exists()) {
            existingPartBytes = await partFile.length();
          }

          final client = _clientFactory();
          _activeClients[spec.id] = client;
          try {
            final request = http.Request('GET', uri);
            if (existingPartBytes > 0) {
              request.headers['Range'] = 'bytes=$existingPartBytes-';
            }
            final response = await client.send(request).timeout(_requestTimeout);

            if (response.statusCode == 416 && await partFile.exists()) {
              await partFile.delete();
              if (attempt < _maxDownloadAttempts) {
                continue;
              }
            }

            if (response.statusCode < 200 || response.statusCode >= 300) {
              final retryable = _isRetryableStatus(response.statusCode);
              if (retryable && attempt < _maxDownloadAttempts) {
                await Future<void>.delayed(
                  Duration(milliseconds: 500 * (1 << (attempt - 1))),
                );
                continue;
              }
              throw HttpException(
                'Download failed for ${art.fileName} with HTTP ${response.statusCode}',
                uri: uri,
              );
            }

            final contentRange = response.headers['content-range'];
            final isResumed = response.statusCode == 206 &&
                existingPartBytes > 0 &&
                _matchesContentRangeStart(contentRange, existingPartBytes);

            final fileStartBytes = isResumed ? existingPartBytes : 0;
            final remoteRemaining = response.contentLength ?? art.sizeBytes;
            final effectiveTotal = expectedTotal > 0
                ? expectedTotal
                : (completedBytes + fileStartBytes + remoteRemaining);
            fileReceived = fileStartBytes;

            final sink = partFile.openWrite(
              mode: isResumed ? FileMode.append : FileMode.write,
            );
            try {
              var lastEmit = DateTime.now();
              onProgress(ModelDownloadProgress(
                modelId: spec.id,
                receivedBytes: completedBytes + fileReceived,
                totalBytes: effectiveTotal,
                isDownloading: true,
                stage: 'downloading',
                currentFileName: art.fileName,
              ));

              final timedStream = response.stream.timeout(
                _chunkStallTimeout,
                onTimeout: (s) {
                  s.addError(
                    TimeoutException(
                      'Download stalled for ${art.fileName} after ${_chunkStallTimeout.inSeconds}s',
                    ),
                  );
                },
              );
              await for (final chunk in timedStream) {
                if (_cancelledIds.contains(spec.id)) {
                  throw StateError('Download cancelled by user');
                }
                sink.add(chunk);
                fileReceived += chunk.length;
                final now = DateTime.now();
                if (now.difference(lastEmit) >= _progressEmitInterval) {
                  lastEmit = now;
                  onProgress(ModelDownloadProgress(
                    modelId: spec.id,
                    receivedBytes: completedBytes + fileReceived,
                    totalBytes: effectiveTotal,
                    isDownloading: true,
                    stage: 'downloading',
                    currentFileName: art.fileName,
                  ));
                }
              }
              await sink.flush();
            } finally {
              await sink.close();
            }

            // Emit final byte count for this artifact before verification.
            onProgress(ModelDownloadProgress(
              modelId: spec.id,
              receivedBytes: completedBytes + fileReceived,
              totalBytes: effectiveTotal,
              isDownloading: true,
              stage: 'verifying',
              currentFileName: art.fileName,
            ));
            final actualHash = await computeFileSha256(partFile);
            if (art.sha256.isNotEmpty &&
                actualHash.toLowerCase() != art.sha256.toLowerCase()) {
              if (await partFile.exists()) await partFile.delete();
              throw ModelIntegrityException(
                'SHA-256 verification failed for ${art.fileName}: expected ${art.sha256}, got $actualHash',
              );
            }
            verifiedDigests[art.fileName] = actualHash;

            if (await target.exists()) await target.delete();
            await partFile.rename(target.path);
            completedBytes += fileReceived;
            downloadedFiles.add((art, target));
            break;
          } on ModelIntegrityException {
            rethrow;
          } on StateError {
            rethrow;
          } catch (_) {
            if (_cancelledIds.contains(spec.id) ||
                attempt >= _maxDownloadAttempts) {
              rethrow;
            }
            await Future<void>.delayed(
              Duration(milliseconds: 500 * (1 << (attempt - 1))),
            );
          } finally {
            _activeClients.remove(spec.id)?.close();
          }
        }
      }

      // Safely extract any `.tar.gz` archive artifacts into `models/<spec.id>/`.
      for (final entry in downloadedFiles) {
        final art = entry.$1;
        final file = entry.$2;
        if (art.isArchive || art.fileName.toLowerCase().endsWith('.tar.gz')) {
          onProgress(ModelDownloadProgress(
            modelId: spec.id,
            receivedBytes: completedBytes,
            totalBytes: completedBytes,
            isDownloading: true,
            stage: 'extracting',
            currentFileName: art.fileName,
          ));
          final extractDir = await directoryForModel(spec);
          await extractTarGzSafely(archiveFile: file, destinationDir: extractDir);
          if (await file.exists()) {
            await file.delete();
          }
        }
      }

      await _writeMarker(spec, verifiedDigests, completedBytes);
      onProgress(ModelDownloadProgress(
        modelId: spec.id,
        receivedBytes: completedBytes,
        totalBytes: completedBytes,
        isDownloading: false,
        stage: 'complete',
      ));
    } catch (e) {
      // Keep `.part` on network interruption so retry can resume; delete on cancel/integrity failure.
      if (e is ModelIntegrityException || _cancelledIds.contains(spec.id)) {
        for (final art in artifacts) {
          final target = await _artifactFile(spec, art);
          final partFile = File('${target.path}.part');
          if (await partFile.exists()) await partFile.delete();
        }
      }
      onProgress(ModelDownloadProgress(
        modelId: spec.id,
        receivedBytes: completedBytes,
        totalBytes: expectedTotal > 0 ? expectedTotal : spec.sizeBytes,
        isDownloading: false,
        stage: 'error',
        error: e.toString(),
      ));
      rethrow;
    } finally {
      _activeClients.remove(spec.id)?.close();
      _cancelledIds.remove(spec.id);
    }
  }

  /// Extracts a `.tar.gz` archive into [destinationDir] on a background isolate
  /// via an atomic staging directory while preventing path-traversal
  /// ("Zip-Slip"), symlink/hardlink escapes, Windows drive-letter paths, and
  /// archive-bomb expansion.
  static Future<int> extractTarGzSafely({
    required File archiveFile,
    required Directory destinationDir,
    int maxEntries = _maxArchiveEntries,
    int maxTotalBytes = _maxArchiveExtractedBytes,
  }) {
    final archivePath = archiveFile.path;
    final destPath = destinationDir.path;
    return BackgroundCompute.run<int>(
      () {
        final destDir = Directory(destPath);
        destDir.parent.createSync(recursive: true);
        final stagingDir = Directory(
          '$destPath.staging_${DateTime.now().microsecondsSinceEpoch}',
        );
        stagingDir.createSync(recursive: true);
        final canonicalStaging = p.canonicalize(stagingDir.path);
        final gzBytes = File(archivePath).readAsBytesSync();
        final tarBytes = GZipDecoder().decodeBytes(gzBytes);
        final archive = TarDecoder().decodeBytes(tarBytes);

        var extractedFiles = 0;
        var totalExtractedBytes = 0;
        try {
          if (archive.length > maxEntries) {
            throw ModelIntegrityException(
              'Archive exceeds maximum entry limit ($maxEntries entries)',
            );
          }
          for (final entry in archive) {
            if (entry.isSymbolicLink) {
              throw ModelIntegrityException(
                'Archive symbolic link entry rejected: ${entry.name}',
              );
            }
            final rawName = entry.name.replaceAll('\\', '/');
            if (rawName.isEmpty ||
                rawName.startsWith('/') ||
                rawName.contains(':') ||
                rawName.contains('\x00') ||
                rawName.split('/').contains('..')) {
              throw ModelIntegrityException(
                'Archive entry rejected due to unsafe path: ${entry.name}',
              );
            }
            final outPath = p.canonicalize(p.join(canonicalStaging, rawName));
            if (!p.isWithin(canonicalStaging, outPath) &&
                outPath != canonicalStaging) {
              throw ModelIntegrityException(
                'Archive entry escapes target directory: ${entry.name}',
              );
            }
            if (entry.isFile) {
              final bytes = entry.content as List<int>;
              totalExtractedBytes += bytes.length;
              if (totalExtractedBytes > maxTotalBytes) {
                throw ModelIntegrityException(
                  'Archive exceeds maximum extracted size ($maxTotalBytes bytes)',
                );
              }
              final outFile = File(outPath);
              outFile.parent.createSync(recursive: true);
              outFile.writeAsBytesSync(bytes, flush: true);
              extractedFiles += 1;
            } else {
              Directory(outPath).createSync(recursive: true);
            }
          }

          destDir.createSync(recursive: true);
          for (final entity in stagingDir.listSync(recursive: true)) {
            final rel = p.relative(entity.path, from: stagingDir.path);
            final targetPath = p.join(destDir.path, rel);
            if (entity is Directory) {
              Directory(targetPath).createSync(recursive: true);
            } else if (entity is File) {
              File(targetPath).parent.createSync(recursive: true);
              if (File(targetPath).existsSync()) {
                File(targetPath).deleteSync();
              }
              entity.renameSync(targetPath);
            }
          }
          return extractedFiles;
        } finally {
          if (stagingDir.existsSync()) {
            stagingDir.deleteSync(recursive: true);
          }
        }
      },
      debugLabel: 'model_extract_tar_gz',
    );
  }

  void cancelDownload(String modelId) {
    _cancelledIds.add(modelId);
    _activeClients.remove(modelId)?.close();
  }

  Future<void> deleteModel(LocalModelSpec spec) async {
    cancelDownload(spec.id);
    if (spec.isMultiFile || spec.isArchive) {
      final modelDir = await directoryForModel(spec);
      if (await modelDir.exists()) {
        await modelDir.delete(recursive: true);
      }
    }
    for (final art in spec.artifacts) {
      final file = await _artifactFile(spec, art);
      if (await file.exists()) await file.delete();
      final partFile = File('${file.path}.part');
      if (await partFile.exists()) await partFile.delete();
    }
    final marker = await _markerFile(spec);
    if (await marker.exists()) await marker.delete();
  }
}
