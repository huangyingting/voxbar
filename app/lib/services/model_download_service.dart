import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/domain_models.dart';
import 'background_compute.dart';
import 'disk_space.dart';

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

/// Manages local GGUF LLM, BGE-M3 embedding, GGUF speech, and ONNX
/// ASR/VAD/Diarizer model files with HTTP Range resume, streaming SHA-256
/// verification, multi-file bundle support, and safe `.tar.gz` extraction.
class ModelDownloadService {
  ModelDownloadService({
    this.customModelsDir,
    http.Client Function()? clientFactory,
    bool? useBackgroundIsolate,
    Future<int?> Function(String path)? freeBytes,
  }) : _freeBytes = freeBytes ?? DiskSpace.freeBytes,
       _clientFactory = clientFactory ?? http.Client.new,
       // An injected client (tests) lives in this isolate, so it can only be
       // used inline; real downloads always run on a worker isolate.
       _useBackgroundIsolate = useBackgroundIsolate ?? clientFactory == null;

  final String? customModelsDir;
  final Future<int?> Function(String path) _freeBytes;
  final http.Client Function() _clientFactory;
  final bool _useBackgroundIsolate;
  final Set<String> _cancelledIds = {};
  final Map<String, SendPort> _workerControls = {};
  final Map<String, _DownloadJob> _inlineJobs = {};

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
      // Created by the download; checking for the files must not.
      return File(p.join(root.path, spec.id, artifact.fileName));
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
    await marker.writeAsString(
      jsonEncode({
        'id': spec.id,
        'verifiedAt': DateTime.now().toIso8601String(),
        'totalBytes': totalBytes,
        'sha256s': digests,
      }),
    );
  }

  /// The install state of [specs]. Files in [superseded] (path under the
  /// models folder → the file that replaced it) are deleted once their
  /// replacement is there: they would only take space, and an old file left
  /// in a model's folder could be loaded instead of the new one.
  Future<List<LocalModelSpec>> refreshCatalog(
    List<LocalModelSpec> specs, {
    Map<String, String> superseded = const {},
  }) async {
    if (superseded.isNotEmpty) {
      final root = (await modelsDirectory()).path;
      for (final MapEntry(key: old, value: replacement) in superseded.entries) {
        final file = File(p.join(root, old));
        try {
          if (await file.exists() &&
              await File(p.join(root, replacement)).exists()) {
            await file.delete();
          }
        } on FileSystemException {
          // Tried again next time.
        }
      }
    }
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
    return BackgroundCompute.run<String>(() async {
      final digest = await sha256.bind(File(filePath).openRead()).first;
      return digest.toString();
    }, debugLabel: 'model_sha256');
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

  static const Duration _requestTimeout = Duration(seconds: 45);
  static const Duration _chunkStallTimeout = Duration(seconds: 45);
  static const Duration _progressEmitInterval = Duration(milliseconds: 200);
  static const int _maxDownloadAttempts = 3;
  static const int _maxArchiveEntries = 2048;
  static const int _maxArchiveExtractedBytes = 4 * 1024 * 1024 * 1024; // 4 GiB

  static bool _isRetryableStatus(int code) =>
      code == 408 || code == 429 || (code >= 500 && code < 600);

  static bool _matchesContentRangeStart(
    String? contentRange,
    int expectedStart,
  ) {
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

    final rawBase =
        (trimmedMirror == hfMirrorPreset || trimmedMirror == 'hf-mirror')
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
    final suffixPath = parsed.path.startsWith('/')
        ? parsed.path
        : '/${parsed.path}';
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

  /// Downloads (with HTTP Range resume), SHA-256-verifies, and extracts all
  /// artifacts of [spec].
  ///
  /// By default the whole transfer runs on a dedicated background isolate:
  /// network chunks, disk writes, hashing, and archive extraction never touch
  /// the UI isolate, which only receives throttled [onProgress] snapshots.
  /// [cancelDownload] aborts it from any point.
  /// Room the download (still) needs: what is left to fetch, twice for an
  /// archive that is unpacked, and a margin for the rest of the system.
  Future<void> _checkSpace(Map<String, Object?> plan, String root) async {
    var needed = 0;
    for (final art in plan['artifacts'] as List) {
      final a = art as Map<String, Object?>;
      final size = a['sizeBytes'] as int;
      final target = File(a['targetPath'] as String);
      if (await target.exists() && await target.length() == size) continue;
      final part = File('${target.path}.part');
      final done = await part.exists() ? await part.length() : 0;
      needed += (size - done).clamp(0, size) * (a['isArchive'] == true ? 2 : 1);
    }
    if (needed == 0) return;
    const margin = 200 * 1024 * 1024;
    final free = await _freeBytes(root);
    if (free != null && free < needed + margin) {
      throw InsufficientDiskSpaceException(needed: needed, free: free);
    }
  }

  Future<void> downloadModel({
    required LocalModelSpec spec,
    required void Function(ModelDownloadProgress progress) onProgress,
    String huggingFaceMirror = officialMirror,
  }) async {
    _cancelledIds.remove(spec.id);
    final root = await modelsDirectory();
    final plan = <String, Object?>{
      'modelId': spec.id,
      'expectedTotal': spec.artifacts.fold<int>(
        0,
        (sum, a) => sum + (a.sizeBytes > 0 ? a.sizeBytes : 0),
      ),
      'fallbackTotal': spec.sizeBytes,
      'extractDir': p.join(root.path, spec.id),
      'markerPath': p.join(root.path, '.${spec.id}.verified.json'),
      'artifacts': [
        for (final art in spec.artifacts)
          {
            'fileName': art.fileName,
            'url': resolveDownloadUrl(
              art.downloadUrl,
              mirror: huggingFaceMirror,
            ),
            'sha256': art.sha256,
            'sizeBytes': art.sizeBytes,
            'isArchive':
                art.isArchive || art.fileName.toLowerCase().endsWith('.tar.gz'),
            'targetPath': spec.isMultiFile
                ? p.join(root.path, spec.id, art.fileName)
                : p.join(root.path, art.fileName),
          },
      ],
    };
    await _checkSpace(plan, root.path);

    try {
      if (_useBackgroundIsolate) {
        await _downloadInWorker(spec.id, plan, onProgress);
      } else {
        final job = _DownloadJob(
          plan: plan,
          emit: onProgress,
          clientFactory: _clientFactory,
          inlineHash: computeFileSha256,
          inlineExtract: (archive, dest) => extractTarGzSafely(
            archiveFile: File(archive),
            destinationDir: Directory(dest),
          ),
        );
        _inlineJobs[spec.id] = job;
        if (_cancelledIds.contains(spec.id)) job.cancel();
        await job.run();
      }
    } finally {
      _inlineJobs.remove(spec.id);
      _cancelledIds.remove(spec.id);
    }
  }

  Future<void> _downloadInWorker(
    String modelId,
    Map<String, Object?> plan,
    void Function(ModelDownloadProgress progress) onProgress,
  ) async {
    final events = ReceivePort('voxbar-download-$modelId');
    final done = Completer<void>();
    void fail(Object error) {
      if (!done.isCompleted) done.completeError(error);
    }

    events.listen((message) {
      // The isolate's exit notification (null) arrives on this same port, so
      // it is always ordered after the final 'done'/'error' message.
      if (message == null) {
        fail(StateError('Download worker exited unexpectedly'));
        return;
      }
      if (message is SendPort) {
        _workerControls[modelId] = message;
        if (_cancelledIds.contains(modelId)) message.send('cancel');
        return;
      }
      final map = (message as Map).cast<String, Object?>();
      switch (map['type']) {
        case 'progress':
          onProgress(_progressFromMessage(modelId, map));
        case 'done':
          if (!done.isCompleted) done.complete();
        case 'error':
          fail(_errorFromMessage(map));
      }
    });
    try {
      await Isolate.spawn<List<Object?>>(
        _downloadWorkerMain,
        [events.sendPort, plan],
        debugName: 'voxbar-download-$modelId',
        onExit: events.sendPort,
      );
      await done.future;
    } finally {
      _workerControls.remove(modelId);
      events.close();
    }
  }

  static ModelDownloadProgress _progressFromMessage(
    String modelId,
    Map<String, Object?> map,
  ) => ModelDownloadProgress(
    modelId: modelId,
    receivedBytes: map['received'] as int,
    totalBytes: map['total'] as int,
    isDownloading: map['downloading'] as bool,
    stage: map['stage'] as String,
    currentFileName: (map['file'] as String?) ?? '',
    error: map['error'] as String?,
  );

  static Object _errorFromMessage(Map<String, Object?> map) {
    final message = (map['message'] as String?) ?? 'Download failed';
    return switch (map['kind']) {
      'integrity' => ModelIntegrityException(message),
      'cancelled' => StateError('Download cancelled by user'),
      'http' => HttpException(message),
      'timeout' => TimeoutException(message),
      _ => Exception(message),
    };
  }

  /// Extracts a `.tar.gz` archive into [destinationDir] on a background isolate
  /// via an atomic staging directory while preventing path-traversal
  /// ("Zip-Slip"), symlink/hardlink escapes, Windows drive-letter paths, and
  /// archive-bomb expansion. Streams entries from disk, so memory stays bounded
  /// by the largest single entry rather than the whole archive.
  static Future<int> extractTarGzSafely({
    required File archiveFile,
    required Directory destinationDir,
    int maxEntries = _maxArchiveEntries,
    int maxTotalBytes = _maxArchiveExtractedBytes,
  }) {
    final archivePath = archiveFile.path;
    final destPath = destinationDir.path;
    return BackgroundCompute.run<int>(
      () => _extractTarGzSync(
        archivePath: archivePath,
        destPath: destPath,
        maxEntries: maxEntries,
        maxTotalBytes: maxTotalBytes,
      ),
      debugLabel: 'model_extract_tar_gz',
    );
  }

  /// Aborts an in-flight download of [modelId] (network, hashing, or
  /// extraction). The `downloadModel` future completes with an error.
  void cancelDownload(String modelId) {
    _cancelledIds.add(modelId);
    _workerControls[modelId]?.send('cancel');
    _inlineJobs[modelId]?.cancel();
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

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// One model download: per-artifact resumable transfer with streaming SHA-256,
/// retry/backoff, safe extraction, and the verification marker. Runs either
/// inside the download worker isolate or inline (tests with a mock client).
class _DownloadJob {
  _DownloadJob({
    required this.plan,
    required this.emit,
    required this.clientFactory,
    this.inlineHash,
    this.inlineExtract,
  });

  final Map<String, Object?> plan;
  final void Function(ModelDownloadProgress progress) emit;
  final http.Client Function() clientFactory;
  final Future<String> Function(File file)? inlineHash;
  final Future<int> Function(String archivePath, String destPath)?
  inlineExtract;

  bool _cancelled = false;
  http.Client? _client;

  String get _modelId => plan['modelId'] as String;

  void cancel() {
    _cancelled = true;
    _client?.close();
  }

  void _checkCancelled() {
    if (_cancelled) throw StateError('Download cancelled by user');
  }

  void _emit(
    int received,
    int total,
    String stage, {
    String file = '',
    bool downloading = true,
    String? error,
  }) {
    emit(
      ModelDownloadProgress(
        modelId: _modelId,
        receivedBytes: received,
        totalBytes: total,
        isDownloading: downloading,
        stage: stage,
        currentFileName: file,
        error: error,
      ),
    );
  }

  Future<String> _hashFile(File file) async {
    final inline = inlineHash;
    if (inline != null) return inline(file);
    return (await sha256.bind(file.openRead()).first).toString();
  }

  Future<void> run() async {
    final artifacts = [
      for (final a in plan['artifacts'] as List)
        (a as Map).cast<String, Object?>(),
    ];
    final expectedTotal = plan['expectedTotal'] as int;
    var completedBytes = 0;
    final digests = <String, String>{};
    final downloaded = <Map<String, Object?>>[];

    try {
      for (final art in artifacts) {
        _checkCancelled();
        final fileName = art['fileName'] as String;
        final target = File(art['targetPath'] as String);
        final part = File('${target.path}.part');
        await target.parent.create(recursive: true);
        final expectedSha = (art['sha256'] as String).toLowerCase();

        // Reuse an already-verified artifact (resumable multi-file bundles).
        if (await target.exists()) {
          final length = await target.length();
          if (length > 0) {
            if (expectedSha.isEmpty) {
              completedBytes += length;
              downloaded.add(art);
              continue;
            }
            _emit(
              completedBytes,
              math.max(expectedTotal, completedBytes),
              'verifying',
              file: fileName,
            );
            final existing = await _hashFile(target);
            if (existing.toLowerCase() == expectedSha) {
              digests[fileName] = existing;
              completedBytes += length;
              downloaded.add(art);
              _emit(
                completedBytes,
                math.max(expectedTotal, completedBytes),
                'downloading',
                file: fileName,
              );
              continue;
            }
          }
        }

        final (digest, fileBytes) = await _downloadArtifact(
          art,
          part,
          completedBytes,
          expectedTotal,
        );
        if (expectedSha.isNotEmpty && digest != expectedSha) {
          if (await part.exists()) await part.delete();
          throw ModelIntegrityException(
            'SHA-256 verification failed for $fileName: expected $expectedSha, got $digest',
          );
        }
        digests[fileName] = digest;
        if (await target.exists()) await target.delete();
        await part.rename(target.path);
        completedBytes += fileBytes;
        downloaded.add(art);
      }

      for (final art in downloaded) {
        if (art['isArchive'] != true) continue;
        _checkCancelled();
        _emit(
          completedBytes,
          completedBytes,
          'extracting',
          file: art['fileName'] as String,
        );
        final archivePath = art['targetPath'] as String;
        final extractDir = plan['extractDir'] as String;
        final inline = inlineExtract;
        if (inline != null) {
          await inline(archivePath, extractDir);
        } else {
          _extractTarGzSync(
            archivePath: archivePath,
            destPath: extractDir,
            maxEntries: ModelDownloadService._maxArchiveEntries,
            maxTotalBytes: ModelDownloadService._maxArchiveExtractedBytes,
          );
        }
        final archiveFile = File(archivePath);
        if (await archiveFile.exists()) await archiveFile.delete();
      }

      await File(plan['markerPath'] as String).writeAsString(
        jsonEncode({
          'id': _modelId,
          'verifiedAt': DateTime.now().toIso8601String(),
          'totalBytes': completedBytes,
          'sha256s': digests,
        }),
      );
      _emit(completedBytes, completedBytes, 'complete', downloading: false);
    } catch (e) {
      // Keep `.part` on network interruption so a retry resumes; delete it on
      // cancel or integrity failure.
      if (e is ModelIntegrityException || _cancelled) {
        for (final art in artifacts) {
          final part = File('${art['targetPath']}.part');
          if (await part.exists()) await part.delete();
        }
      }
      final fallbackTotal = plan['fallbackTotal'] as int;
      _emit(
        completedBytes,
        expectedTotal > 0 ? expectedTotal : fallbackTotal,
        'error',
        downloading: false,
        error: _cancelled ? 'Download cancelled by user' : e.toString(),
      );
      if (_cancelled && e is! StateError) {
        throw StateError('Download cancelled by user');
      }
      rethrow;
    } finally {
      _client?.close();
      _client = null;
    }
  }

  /// Streams one artifact into [part] (resuming via HTTP Range when possible)
  /// while hashing it, so verification needs no second full read of the file.
  Future<(String, int)> _downloadArtifact(
    Map<String, Object?> art,
    File part,
    int completedBefore,
    int expectedTotal,
  ) async {
    final fileName = art['fileName'] as String;
    final uri = Uri.parse(art['url'] as String);
    var attempt = 0;
    while (true) {
      attempt++;
      _checkCancelled();
      final existingPartBytes = await part.exists() ? await part.length() : 0;
      final client = clientFactory();
      _client = client;
      try {
        final request = http.Request('GET', uri);
        if (existingPartBytes > 0) {
          request.headers['Range'] = 'bytes=$existingPartBytes-';
        }
        final response = await client
            .send(request)
            .timeout(ModelDownloadService._requestTimeout);

        if (response.statusCode == 416 && await part.exists()) {
          await part.delete();
          if (attempt < ModelDownloadService._maxDownloadAttempts) continue;
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (ModelDownloadService._isRetryableStatus(response.statusCode) &&
              attempt < ModelDownloadService._maxDownloadAttempts) {
            await Future<void>.delayed(
              Duration(milliseconds: 500 * (1 << (attempt - 1))),
            );
            continue;
          }
          throw HttpException(
            'Download failed for $fileName with HTTP ${response.statusCode}',
            uri: uri,
          );
        }

        final isResumed =
            response.statusCode == 206 &&
            existingPartBytes > 0 &&
            ModelDownloadService._matchesContentRangeStart(
              response.headers['content-range'],
              existingPartBytes,
            );
        final startBytes = isResumed ? existingPartBytes : 0;
        final remoteRemaining =
            response.contentLength ?? (art['sizeBytes'] as int);
        final total = expectedTotal > 0
            ? expectedTotal
            : completedBefore + startBytes + remoteRemaining;

        final digestSink = _DigestSink();
        final hasher = sha256.startChunkedConversion(digestSink);
        if (isResumed) {
          await for (final chunk in part.openRead()) {
            hasher.add(chunk);
          }
        }

        var received = startBytes;
        final raf = await part.open(
          mode: isResumed ? FileMode.append : FileMode.write,
        );
        try {
          _emit(
            completedBefore + received,
            total,
            'downloading',
            file: fileName,
          );
          var lastEmit = DateTime.now();
          final timed = response.stream.timeout(
            ModelDownloadService._chunkStallTimeout,
            onTimeout: (sink) => sink.addError(
              TimeoutException(
                'Download stalled for $fileName after '
                '${ModelDownloadService._chunkStallTimeout.inSeconds}s',
              ),
            ),
          );
          await for (final chunk in timed) {
            _checkCancelled();
            // Awaiting the write applies disk backpressure to the socket.
            await raf.writeFrom(chunk);
            hasher.add(chunk);
            received += chunk.length;
            final now = DateTime.now();
            if (now.difference(lastEmit) >=
                ModelDownloadService._progressEmitInterval) {
              lastEmit = now;
              _emit(
                completedBefore + received,
                total,
                'downloading',
                file: fileName,
              );
            }
          }
          await raf.flush();
        } finally {
          await raf.close();
        }
        hasher.close();
        _emit(completedBefore + received, total, 'verifying', file: fileName);
        return (digestSink.value.toString().toLowerCase(), received);
      } on ModelIntegrityException {
        rethrow;
      } on StateError {
        rethrow;
      } catch (_) {
        if (_cancelled ||
            attempt >= ModelDownloadService._maxDownloadAttempts) {
          rethrow;
        }
        await Future<void>.delayed(
          Duration(milliseconds: 500 * (1 << (attempt - 1))),
        );
      } finally {
        if (identical(_client, client)) _client = null;
        client.close();
      }
    }
  }
}

/// Download worker isolate entrypoint: runs one [_DownloadJob] with a real
/// HTTP client and reports progress/completion over [args]`[0]`.
Future<void> _downloadWorkerMain(List<Object?> args) async {
  final events = args[0] as SendPort;
  final plan = (args[1] as Map).cast<String, Object?>();
  final job = _DownloadJob(
    plan: plan,
    clientFactory: http.Client.new,
    emit: (progress) => events.send(<String, Object?>{
      'type': 'progress',
      'received': progress.receivedBytes,
      'total': progress.totalBytes,
      'downloading': progress.isDownloading,
      'stage': progress.stage,
      'file': progress.currentFileName,
      'error': progress.error,
    }),
  );
  final control = ReceivePort('voxbar-download-control');
  control.listen((message) {
    if (message == 'cancel') job.cancel();
  });
  events.send(control.sendPort);
  try {
    await job.run();
    events.send(const <String, Object?>{'type': 'done'});
  } catch (e) {
    events.send(<String, Object?>{
      'type': 'error',
      'kind': switch (e) {
        ModelIntegrityException() => 'integrity',
        StateError() => 'cancelled',
        HttpException() => 'http',
        TimeoutException() => 'timeout',
        _ => 'other',
      },
      'message': switch (e) {
        ModelIntegrityException(:final message) => message,
        HttpException(:final message) => message,
        TimeoutException(:final message) => message ?? '$e',
        _ => '$e',
      },
    });
  } finally {
    control.close();
  }
}

/// Streams a `.tar.gz` from disk into a staging directory, validating every
/// entry, then moves the result into [destPath]. Memory use is bounded by the
/// largest single entry instead of the whole (possibly multi-GB) archive.
int _extractTarGzSync({
  required String archivePath,
  required String destPath,
  required int maxEntries,
  required int maxTotalBytes,
}) {
  final destDir = Directory(destPath);
  destDir.parent.createSync(recursive: true);
  final stagingDir = Directory(
    '$destPath.staging_${DateTime.now().microsecondsSinceEpoch}',
  );
  stagingDir.createSync(recursive: true);
  final canonicalStaging = p.canonicalize(stagingDir.path);
  final input = InputFileStream(archivePath);

  var entries = 0;
  var extractedFiles = 0;
  var totalExtractedBytes = 0;
  try {
    TarDecoder().decodeStream(
      GZipDecoder().decodeLazy(input),
      keepEntries: false,
      throwOnError: true,
      callback: (entry) {
        entries += 1;
        if (entries > maxEntries) {
          throw ModelIntegrityException(
            'Archive exceeds maximum entry limit ($maxEntries entries)',
          );
        }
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
        if (!entry.isFile) {
          Directory(outPath).createSync(recursive: true);
          return;
        }
        totalExtractedBytes += entry.size;
        if (totalExtractedBytes > maxTotalBytes) {
          throw ModelIntegrityException(
            'Archive exceeds maximum extracted size ($maxTotalBytes bytes)',
          );
        }
        File(outPath).parent.createSync(recursive: true);
        final out = OutputFileStream(outPath);
        try {
          entry.writeContent(out);
        } finally {
          out.closeSync();
        }
        extractedFiles += 1;
      },
    );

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
    input.closeSync();
    if (stagingDir.existsSync()) {
      stagingDir.deleteSync(recursive: true);
    }
  }
}

/// A model download that would not fit on the disk.
class InsufficientDiskSpaceException implements Exception {
  const InsufficientDiskSpaceException({
    required this.needed,
    required this.free,
  });

  final int needed;
  final int free;

  @override
  String toString() =>
      'Not enough disk space: the download needs ${DiskSpace.format(needed)}, '
      'and ${DiskSpace.format(free)} is free.';
}
