import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'op_trace.dart';

enum DiagLevel {
  debug,
  info,
  warn,
  error;

  String get tag => switch (this) {
    DiagLevel.debug => 'DEBUG',
    DiagLevel.info => 'INFO',
    DiagLevel.warn => 'WARN',
    DiagLevel.error => 'ERROR',
  };
}

class DiagLogEntry {
  const DiagLogEntry({
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
    this.data = const {},
  });

  final DateTime timestamp;
  final DiagLevel level;
  final String category;
  final String message;
  final Map<String, Object?> data;

  String formatLine() {
    final ts = _formatTimestamp(timestamp);
    final payload = data.isEmpty ? '' : ' | ${jsonEncode(_sanitizeMap(data))}';
    return '[$ts] [${level.tag}] [$category] $message$payload';
  }

  static String _formatTimestamp(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    final ms = dt.millisecond.toString().padLeft(3, '0');
    return '$h:$m:$s.$ms';
  }

  static Map<String, Object?> _sanitizeMap(Map<String, Object?> input) {
    final out = <String, Object?>{};
    for (final entry in input.entries) {
      final k = entry.key.toLowerCase();
      if (k.contains('apikey') ||
          k.contains('api_key') ||
          k.contains('token') ||
          k.contains('secret') ||
          k.contains('password') ||
          k.contains('passphrase') ||
          k.contains('authorization')) {
        out[entry.key] = '***';
      } else {
        final v = entry.value;
        if (v is num && (v.isNaN || v.isInfinite)) {
          out[entry.key] = v.toString();
        } else if (v is DateTime) {
          out[entry.key] = v.toIso8601String();
        } else {
          out[entry.key] = v;
        }
      }
    }
    return out;
  }
}

class WavFileInspection {
  const WavFileInspection({
    required this.path,
    required this.exists,
    this.byteSize = 0,
    this.sampleRate = 0,
    this.channels = 0,
    this.bitsPerSample = 0,
    this.durationSeconds = 0.0,
    this.avgRms = 0.0,
    this.peakRms = 0.0,
    this.error,
  });

  final String path;
  final bool exists;
  final int byteSize;
  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final double durationSeconds;
  final double avgRms;
  final double peakRms;
  final String? error;

  bool get hasAudibleSignal => exists && byteSize > 44 && peakRms >= 0.005;

  String get humanSize {
    if (byteSize < 1024) return '$byteSize B';
    if (byteSize < 1024 * 1024) {
      return '${(byteSize / 1024).toStringAsFixed(1)} KB';
    }
    return '${(byteSize / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

class StopSessionTrace {
  const StopSessionTrace({
    required this.sessionId,
    required this.startedAt,
    required this.totalMs,
    required this.uiUnlockMs,
    required this.stepDurationsMs,
    this.savedAudioPath,
    this.audioRetained = false,
  });

  final String sessionId;
  final DateTime startedAt;
  final int totalMs;
  final int uiUnlockMs;
  final Map<String, int> stepDurationsMs;
  final String? savedAudioPath;
  final bool audioRetained;
}

class DiagnosticTelemetrySnapshot {
  const DiagnosticTelemetrySnapshot({
    this.isCapturing = false,
    this.usingNativeCapture = false,
    this.captureEngineLabel = 'Idle',
    this.eventChannelAttached = false,
    this.eventChannelError,
    this.pcmFrameCount = 0,
    this.micFrameCount = 0,
    this.systemFrameCount = 0,
    this.lastPcmReceivedAt,
    this.micRawRms = 0.0,
    this.micPeakRms = 0.0,
    this.systemRawRms = 0.0,
    this.systemPeakRms = 0.0,
    this.recordingWavPath,
    this.recordingWavBytes = 0,
    this.keepAudioLocally = true,
    this.vadSpeechThreshold = 0.015,
    this.vadMicSpeaking = false,
    this.vadSystemSpeaking = false,
    this.vadMicBufferedMs = 0,
    this.vadSystemBufferedMs = 0,
    this.vadSegmentsEmitted = 0,
    this.vadSegmentsDropped = 0,
    this.lastVadDecision = 'Idle',
    this.activeAsrModelId = '',
    this.activeAsrModelPath,
    this.activeAsrModelExists = false,
    this.sttBackendMode = 'local',
    this.sttActiveBackend = 'Idle',
    this.sttQueueDepth = 0,
    this.sttInFlight = 0,
    this.sttSegmentsAttempted = 0,
    this.sttSegmentsSucceeded = 0,
    this.sttSegmentsEmpty = 0,
    this.sttSegmentsFailed = 0,
    this.sttFallbackCount = 0,
    this.lastSttLatencyMs = 0,
    this.lastSttEngine,
    this.lastSttError,
    this.localHttpBackoffSummary,
    this.ffiSummary = 'Not probed',
    this.ffiErrors = const {},
    this.lastStopTrace,
  });

  final bool isCapturing;
  final bool usingNativeCapture;
  final String captureEngineLabel;
  final bool eventChannelAttached;
  final String? eventChannelError;
  final int pcmFrameCount;
  final int micFrameCount;
  final int systemFrameCount;
  final DateTime? lastPcmReceivedAt;
  final double micRawRms;
  final double micPeakRms;
  final double systemRawRms;
  final double systemPeakRms;
  final String? recordingWavPath;
  final int recordingWavBytes;
  final bool keepAudioLocally;

  final double vadSpeechThreshold;
  final bool vadMicSpeaking;
  final bool vadSystemSpeaking;
  final int vadMicBufferedMs;
  final int vadSystemBufferedMs;
  final int vadSegmentsEmitted;
  final int vadSegmentsDropped;
  final String lastVadDecision;

  final String activeAsrModelId;
  final String? activeAsrModelPath;
  final bool activeAsrModelExists;
  final String sttBackendMode;
  final String sttActiveBackend;
  final int sttQueueDepth;
  final int sttInFlight;
  final int sttSegmentsAttempted;
  final int sttSegmentsSucceeded;
  final int sttSegmentsEmpty;
  final int sttSegmentsFailed;
  final int sttFallbackCount;
  final int lastSttLatencyMs;
  final String? lastSttEngine;
  final String? lastSttError;
  final String? localHttpBackoffSummary;
  final String ffiSummary;
  final Map<String, String> ffiErrors;
  final StopSessionTrace? lastStopTrace;

  DiagnosticTelemetrySnapshot copyWith({
    bool? isCapturing,
    bool? usingNativeCapture,
    String? captureEngineLabel,
    bool? eventChannelAttached,
    String? eventChannelError,
    bool clearEventChannelError = false,
    int? pcmFrameCount,
    int? micFrameCount,
    int? systemFrameCount,
    DateTime? lastPcmReceivedAt,
    bool clearLastPcmReceivedAt = false,
    double? micRawRms,
    double? micPeakRms,
    double? systemRawRms,
    double? systemPeakRms,
    String? recordingWavPath,
    bool clearRecordingWavPath = false,
    int? recordingWavBytes,
    bool? keepAudioLocally,
    double? vadSpeechThreshold,
    bool? vadMicSpeaking,
    bool? vadSystemSpeaking,
    int? vadMicBufferedMs,
    int? vadSystemBufferedMs,
    int? vadSegmentsEmitted,
    int? vadSegmentsDropped,
    String? lastVadDecision,
    String? activeAsrModelId,
    String? activeAsrModelPath,
    bool clearActiveAsrModelPath = false,
    bool? activeAsrModelExists,
    String? sttBackendMode,
    String? sttActiveBackend,
    int? sttQueueDepth,
    int? sttInFlight,
    int? sttSegmentsAttempted,
    int? sttSegmentsSucceeded,
    int? sttSegmentsEmpty,
    int? sttSegmentsFailed,
    int? sttFallbackCount,
    int? lastSttLatencyMs,
    String? lastSttEngine,
    String? lastSttError,
    bool clearLastSttError = false,
    String? localHttpBackoffSummary,
    bool clearLocalHttpBackoffSummary = false,
    String? ffiSummary,
    Map<String, String>? ffiErrors,
    StopSessionTrace? lastStopTrace,
  }) {
    return DiagnosticTelemetrySnapshot(
      isCapturing: isCapturing ?? this.isCapturing,
      usingNativeCapture: usingNativeCapture ?? this.usingNativeCapture,
      captureEngineLabel: captureEngineLabel ?? this.captureEngineLabel,
      eventChannelAttached: eventChannelAttached ?? this.eventChannelAttached,
      eventChannelError: clearEventChannelError
          ? null
          : (eventChannelError ?? this.eventChannelError),
      pcmFrameCount: pcmFrameCount ?? this.pcmFrameCount,
      micFrameCount: micFrameCount ?? this.micFrameCount,
      systemFrameCount: systemFrameCount ?? this.systemFrameCount,
      lastPcmReceivedAt: clearLastPcmReceivedAt
          ? null
          : (lastPcmReceivedAt ?? this.lastPcmReceivedAt),
      micRawRms: micRawRms ?? this.micRawRms,
      micPeakRms: micPeakRms ?? this.micPeakRms,
      systemRawRms: systemRawRms ?? this.systemRawRms,
      systemPeakRms: systemPeakRms ?? this.systemPeakRms,
      recordingWavPath: clearRecordingWavPath
          ? null
          : (recordingWavPath ?? this.recordingWavPath),
      recordingWavBytes: recordingWavBytes ?? this.recordingWavBytes,
      keepAudioLocally: keepAudioLocally ?? this.keepAudioLocally,
      vadSpeechThreshold: vadSpeechThreshold ?? this.vadSpeechThreshold,
      vadMicSpeaking: vadMicSpeaking ?? this.vadMicSpeaking,
      vadSystemSpeaking: vadSystemSpeaking ?? this.vadSystemSpeaking,
      vadMicBufferedMs: vadMicBufferedMs ?? this.vadMicBufferedMs,
      vadSystemBufferedMs: vadSystemBufferedMs ?? this.vadSystemBufferedMs,
      vadSegmentsEmitted: vadSegmentsEmitted ?? this.vadSegmentsEmitted,
      vadSegmentsDropped: vadSegmentsDropped ?? this.vadSegmentsDropped,
      lastVadDecision: lastVadDecision ?? this.lastVadDecision,
      activeAsrModelId: activeAsrModelId ?? this.activeAsrModelId,
      activeAsrModelPath: clearActiveAsrModelPath
          ? null
          : (activeAsrModelPath ?? this.activeAsrModelPath),
      activeAsrModelExists: activeAsrModelExists ?? this.activeAsrModelExists,
      sttBackendMode: sttBackendMode ?? this.sttBackendMode,
      sttActiveBackend: sttActiveBackend ?? this.sttActiveBackend,
      sttQueueDepth: sttQueueDepth ?? this.sttQueueDepth,
      sttInFlight: sttInFlight ?? this.sttInFlight,
      sttSegmentsAttempted: sttSegmentsAttempted ?? this.sttSegmentsAttempted,
      sttSegmentsSucceeded: sttSegmentsSucceeded ?? this.sttSegmentsSucceeded,
      sttSegmentsEmpty: sttSegmentsEmpty ?? this.sttSegmentsEmpty,
      sttSegmentsFailed: sttSegmentsFailed ?? this.sttSegmentsFailed,
      sttFallbackCount: sttFallbackCount ?? this.sttFallbackCount,
      lastSttLatencyMs: lastSttLatencyMs ?? this.lastSttLatencyMs,
      lastSttEngine: lastSttEngine ?? this.lastSttEngine,
      lastSttError: clearLastSttError
          ? null
          : (lastSttError ?? this.lastSttError),
      localHttpBackoffSummary: clearLocalHttpBackoffSummary
          ? null
          : (localHttpBackoffSummary ?? this.localHttpBackoffSummary),
      ffiSummary: ffiSummary ?? this.ffiSummary,
      ffiErrors: ffiErrors ?? this.ffiErrors,
      lastStopTrace: lastStopTrace ?? this.lastStopTrace,
    );
  }
}

/// Central structured logger, rolling local log file writer, and real-time
/// audio/VAD/STT/FFI/Stop telemetry hub for troubleshooting VoxBar.
class DiagnosticsService extends ChangeNotifier {
  DiagnosticsService({
    this.maxInMemoryEntries = 1000,
    this.maxLogFileBytes = 5 * 1024 * 1024,
    this.maxRotatedFiles = 3,
    this.logDirectoryOverride,
    this.enableFileLogging = true,
  });

  final int maxInMemoryEntries;
  final int maxLogFileBytes;
  final int maxRotatedFiles;
  final String? logDirectoryOverride;
  final bool enableFileLogging;

  final Queue<DiagLogEntry> _entries = Queue<DiagLogEntry>();
  DiagnosticTelemetrySnapshot _telemetry = const DiagnosticTelemetrySnapshot();

  String? _resolvedLogDir;
  String? _currentLogFilePath;
  Future<void>? _initFuture;
  Future<void> _writeChain = Future<void>.value();
  Timer? _telemetryNotifyTimer;
  bool _telemetryDirty = false;
  bool _disposed = false;

  List<DiagLogEntry> get entries => List<DiagLogEntry>.unmodifiable(_entries);
  DiagnosticTelemetrySnapshot get telemetry => _telemetry;
  String? get logDirectoryPath => _resolvedLogDir;
  String? get currentLogFilePath => _currentLogFilePath;

  Future<void> initialize() {
    if (!enableFileLogging || _disposed) return Future<void>.value();
    return _initFuture ??= _performInitialize();
  }

  Future<void> _performInitialize() async {
    try {
      String dirPath;
      if (logDirectoryOverride != null && logDirectoryOverride!.isNotEmpty) {
        dirPath = logDirectoryOverride!;
      } else {
        final support = await getApplicationSupportDirectory();
        dirPath = p.join(support.path, 'logs');
      }
      if (_disposed) return;
      final dir = Directory(dirPath);
      await dir.create(recursive: true);
      if (_disposed) return;
      _resolvedLogDir = dir.path;
      _currentLogFilePath = p.join(dir.path, _dailyLogFileName(DateTime.now()));
      info(
        'app',
        'Diagnostics initialized',
        data: {
          'platform': Platform.operatingSystem,
          'osVersion': Platform.operatingSystemVersion,
          'logFile': _currentLogFilePath,
        },
      );
    } catch (e) {
      // Never block app startup if filesystem logging is unavailable (e.g. unit tests).
      _resolvedLogDir = null;
      _currentLogFilePath = null;
      if (!_disposed) {
        debug('app', 'File logging unavailable in current environment: $e');
      }
    }
  }

  static String _dailyLogFileName(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return 'voxbar-$y-$m-$d.log';
  }

  void debug(
    String category,
    String message, {
    Map<String, Object?> data = const {},
  }) => log(DiagLevel.debug, category, message, data: data);

  void info(
    String category,
    String message, {
    Map<String, Object?> data = const {},
  }) => log(DiagLevel.info, category, message, data: data);

  void warn(
    String category,
    String message, {
    Map<String, Object?> data = const {},
  }) => log(DiagLevel.warn, category, message, data: data);

  void error(
    String category,
    String message, {
    Map<String, Object?> data = const {},
  }) => log(DiagLevel.error, category, message, data: data);

  void log(
    DiagLevel level,
    String category,
    String message, {
    Map<String, Object?> data = const {},
  }) {
    if (_disposed) return;
    final entry = DiagLogEntry(
      timestamp: DateTime.now(),
      level: level,
      category: category,
      message: redact(message),
      data: {
        for (final e in data.entries)
          e.key: e.value is String ? redact(e.value as String) : e.value,
      },
    );
    _entries.addLast(entry);
    while (_entries.length > maxInMemoryEntries) {
      _entries.removeFirst();
    }
    if (enableFileLogging && _resolvedLogDir != null) {
      final line = '${entry.formatLine()}\n';
      _enqueueFileWrite(line);
    }
    _scheduleNotify();
  }

  static final _secretPatterns = [
    // ?key=…, api_key=…, token=…, secret=…, password=…, sig=…
    RegExp(
      r'((?:api[_-]?key|key|token|access_token|secret|password|sig|signature|code)=)[^&\s"]+',
      caseSensitive: false,
    ),
    RegExp(r'(Bearer\s+)[A-Za-z0-9._~+/=-]+', caseSensitive: false),
    // Provider keys (sk-…, gsk_…) wherever they appear.
    RegExp(r'()\b(?:sk|gsk|pk|rk)[-_][A-Za-z0-9_-]{12,}'),
  ];

  /// [text] with keys, tokens and passwords replaced, so the log (and a
  /// diagnostics export a user shares) never carries them.
  static String redact(String text) {
    var out = text;
    for (final re in _secretPatterns) {
      out = out.replaceAllMapped(re, (m) => '${m[1]}[redacted]');
    }
    return out;
  }

  void updateTelemetry(
    DiagnosticTelemetrySnapshot Function(DiagnosticTelemetrySnapshot current)
    updater, {
    bool immediate = false,
  }) {
    if (_disposed) return;
    _telemetry = updater(_telemetry);
    if (immediate) {
      _telemetryNotifyTimer?.cancel();
      _telemetryNotifyTimer = null;
      _telemetryDirty = false;
      notifyListeners();
    } else {
      _scheduleNotify();
    }
  }

  void resetSessionTelemetry({
    required bool keepAudioLocally,
    required double vadSpeechThreshold,
    required String activeAsrModelId,
    String? activeAsrModelPath,
    bool activeAsrModelExists = false,
    String sttBackendMode = 'local',
  }) {
    updateTelemetry(
      (cur) => cur.copyWith(
        pcmFrameCount: 0,
        micFrameCount: 0,
        systemFrameCount: 0,
        clearLastPcmReceivedAt: true,
        micRawRms: 0.0,
        micPeakRms: 0.0,
        systemRawRms: 0.0,
        systemPeakRms: 0.0,
        recordingWavBytes: 0,
        clearRecordingWavPath: true,
        clearEventChannelError: true,
        keepAudioLocally: keepAudioLocally,
        vadSpeechThreshold: vadSpeechThreshold,
        vadMicSpeaking: false,
        vadSystemSpeaking: false,
        vadMicBufferedMs: 0,
        vadSystemBufferedMs: 0,
        vadSegmentsEmitted: 0,
        vadSegmentsDropped: 0,
        lastVadDecision: 'Listening…',
        activeAsrModelId: activeAsrModelId,
        activeAsrModelPath: activeAsrModelPath,
        clearActiveAsrModelPath: activeAsrModelPath == null,
        activeAsrModelExists: activeAsrModelExists,
        sttBackendMode: sttBackendMode,
        sttQueueDepth: 0,
        sttInFlight: 0,
        sttSegmentsAttempted: 0,
        sttSegmentsSucceeded: 0,
        sttSegmentsEmpty: 0,
        sttSegmentsFailed: 0,
        sttFallbackCount: 0,
        lastSttLatencyMs: 0,
        clearLastSttError: true,
      ),
      immediate: true,
    );
  }

  void clearLogs() {
    _entries.clear();
    notifyListeners();
  }

  Future<void> flush() async {
    final init = _initFuture;
    if (init != null) {
      try {
        await init;
      } catch (_) {}
    }
    while (true) {
      final pending = _writeChain;
      try {
        await pending;
      } catch (_) {}
      if (identical(pending, _writeChain)) break;
    }
  }

  void _scheduleNotify() {
    if (_disposed) return;
    _telemetryDirty = true;
    _telemetryNotifyTimer ??= Timer(const Duration(milliseconds: 120), () {
      _telemetryNotifyTimer = null;
      if (_disposed || !_telemetryDirty) return;
      _telemetryDirty = false;
      notifyListeners();
    });
  }

  void _enqueueFileWrite(String line) {
    final logDir = _resolvedLogDir;
    if (_disposed || logDir == null) return;
    // Always run disk I/O in Zone.root so callers inside Flutter's FakeAsync
    // test zone never schedule real file writes on a fake microtask queue.
    Zone.root.run(() {
      _writeChain = _writeChain.then((_) async {
        if (_disposed) return;
        try {
          final targetPath = p.join(logDir, _dailyLogFileName(DateTime.now()));
          _currentLogFilePath = targetPath;
          final file = File(targetPath);
          if (await file.exists()) {
            final size = await file.length();
            if (size + line.length > maxLogFileBytes) {
              await _rotateLogFiles(targetPath);
            }
          }
          if (_disposed) return;
          await file.writeAsString(line, mode: FileMode.append, flush: true);
        } catch (_) {
          // Ignore transient filesystem write errors so capture/UI never fail.
        }
      });
    });
  }

  Future<void> _rotateLogFiles(String basePath) async {
    try {
      if (maxRotatedFiles <= 0) {
        final f = File(basePath);
        if (await f.exists()) await f.delete();
        return;
      }
      final oldest = File('$basePath.$maxRotatedFiles');
      if (await oldest.exists()) {
        await oldest.delete();
      }
      for (var i = maxRotatedFiles - 1; i >= 1; i--) {
        final src = File('$basePath.$i');
        if (await src.exists()) {
          await src.rename('$basePath.${i + 1}');
        }
      }
      final current = File(basePath);
      if (await current.exists()) {
        await current.rename('$basePath.1');
      }
    } catch (_) {}
  }

  /// Inspects a PCM16 WAV file on disk to report its exact duration, byte size,
  /// sample rate, and average/peak RMS — making it easy to compare recorded
  /// audio against live VAD/STT diagnostics.
  static Future<WavFileInspection> inspectWavFile(String filePath) async {
    if (filePath.trim().isEmpty) {
      return WavFileInspection(path: filePath, exists: false);
    }
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return WavFileInspection(path: filePath, exists: false);
      }
      final bytes = await file.readAsBytes();
      if (bytes.length < 44) {
        return WavFileInspection(
          path: filePath,
          exists: true,
          byteSize: bytes.length,
          error: 'WAV header incomplete (<44 bytes)',
        );
      }
      final bd = ByteData.sublistView(bytes);
      final channels = bd.getUint16(22, Endian.little);
      final sampleRate = bd.getUint32(24, Endian.little);
      final bitsPerSample = bd.getUint16(34, Endian.little);

      // Locate 'data' chunk safely (standard 44-byte header or extended chunks).
      var dataOffset = 44;
      var dataLength = bytes.length - 44;
      var cursor = 12;
      while (cursor + 8 <= bytes.length) {
        final chunkId = String.fromCharCodes(bytes.sublist(cursor, cursor + 4));
        final chunkSize = bd.getUint32(cursor + 4, Endian.little);
        if (chunkId == 'data') {
          dataOffset = cursor + 8;
          dataLength = math.min(chunkSize, bytes.length - dataOffset);
          break;
        }
        if (chunkSize == 0) break;
        cursor += 8 + chunkSize + (chunkSize.isOdd ? 1 : 0);
      }

      final bytesPerFrame = math.max(
        1,
        (bitsPerSample ~/ 8) * math.max(1, channels),
      );
      final frameCount = dataLength ~/ bytesPerFrame;
      final durationSec = sampleRate > 0 ? frameCount / sampleRate : 0.0;

      var avgRms = 0.0;
      var peakRms = 0.0;
      if (bitsPerSample == 16 && dataLength >= 2) {
        final totalSamples = dataLength ~/ 2;
        const windowSamples = 320; // ~20ms @ 16kHz
        var sumSqAll = 0.0;
        var winSq = 0.0;
        var winCount = 0;
        for (var i = 0; i < totalSamples; i++) {
          final norm = bd.getInt16(dataOffset + i * 2, Endian.little) / 32768.0;
          final sq = norm * norm;
          sumSqAll += sq;
          winSq += sq;
          winCount++;
          if (winCount == windowSamples) {
            final wRms = math.sqrt(winSq / winCount);
            if (wRms > peakRms) peakRms = wRms;
            winSq = 0.0;
            winCount = 0;
          }
        }
        if (winCount > 0) {
          final wRms = math.sqrt(winSq / winCount);
          if (wRms > peakRms) peakRms = wRms;
        }
        avgRms = math.sqrt(sumSqAll / totalSamples);
      }

      return WavFileInspection(
        path: filePath,
        exists: true,
        byteSize: bytes.length,
        sampleRate: sampleRate,
        channels: channels,
        bitsPerSample: bitsPerSample,
        durationSeconds: durationSec,
        avgRms: avgRms.clamp(0.0, 1.0),
        peakRms: peakRms.clamp(0.0, 1.0),
      );
    } catch (e) {
      return WavFileInspection(
        path: filePath,
        exists: false,
        error: e.toString(),
      );
    }
  }

  /// Writes a valid 16kHz/mono PCM16 WAV file from raw PCM chunks.
  static Uint8List encodePcm16Wav(
    Uint8List pcm16Bytes, {
    int sampleRate = 16000,
    int channels = 1,
  }) {
    final dataLen = pcm16Bytes.length;
    final byteRate = sampleRate * channels * 2;
    final blockAlign = channels * 2;
    final header = ByteData(44);
    header.setUint32(0, 0x52494646, Endian.big); // RIFF
    header.setUint32(4, 36 + dataLen, Endian.little);
    header.setUint32(8, 0x57415645, Endian.big); // WAVE
    header.setUint32(12, 0x666D7420, Endian.big); // fmt
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little); // PCM
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, 16, Endian.little);
    header.setUint32(36, 0x64617461, Endian.big); // data
    header.setUint32(40, dataLen, Endian.little);

    final out = Uint8List(44 + dataLen);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataLen, pcm16Bytes);
    return out;
  }

  /// Builds a sanitized, paste-ready diagnostic report containing system info,
  /// audio/VAD/STT/FFI telemetry, stop latency trace, and recent log lines.
  String buildDiagnosticReport({int maxRecentLogs = 150}) {
    final t = _telemetry;
    final buf = StringBuffer()
      ..writeln('=== VoxBar Diagnostic Report ===')
      ..writeln('Generated: ${DateTime.now().toIso8601String()}')
      ..writeln(
        'Platform: ${Platform.operatingSystem} (${Platform.operatingSystemVersion})',
      )
      ..writeln('Log file: ${_currentLogFilePath ?? '(not initialized)'}')
      ..writeln()
      ..writeln('--- Audio Capture & Recording ---')
      ..writeln('Capturing: ${t.isCapturing} | Native: ${t.usingNativeCapture}')
      ..writeln('Engine: ${t.captureEngineLabel}')
      ..writeln(
        'EventChannel attached: ${t.eventChannelAttached}'
        '${t.eventChannelError != null ? ' | Error: ${t.eventChannelError}' : ''}',
      )
      ..writeln(
        'PCM frames: total=${t.pcmFrameCount} (mic=${t.micFrameCount}, sys=${t.systemFrameCount})',
      )
      ..writeln(
        'Raw RMS: mic=${t.micRawRms.toStringAsFixed(4)} (peak ${t.micPeakRms.toStringAsFixed(4)}), '
        'sys=${t.systemRawRms.toStringAsFixed(4)} (peak ${t.systemPeakRms.toStringAsFixed(4)})',
      )
      ..writeln(
        'Keep audio locally: ${t.keepAudioLocally} | WAV: ${t.recordingWavPath ?? '(none)'} (${t.recordingWavBytes} bytes)',
      )
      ..writeln()
      ..writeln('--- VAD ---')
      ..writeln(
        'Threshold: ${t.vadSpeechThreshold.toStringAsFixed(4)} | '
        'Speaking: mic=${t.vadMicSpeaking}, sys=${t.vadSystemSpeaking}',
      )
      ..writeln(
        'Buffered ms: mic=${t.vadMicBufferedMs}, sys=${t.vadSystemBufferedMs} | '
        'Emitted=${t.vadSegmentsEmitted}, Dropped=${t.vadSegmentsDropped}',
      )
      ..writeln('Last VAD decision: ${t.lastVadDecision}')
      ..writeln()
      ..writeln('--- STT & Native FFI ---')
      ..writeln(
        'Mode: ${t.sttBackendMode} | Active backend: ${t.sttActiveBackend}',
      )
      ..writeln(
        'ASR model: ${t.activeAsrModelId} | Path: ${t.activeAsrModelPath ?? '(unresolved)'} '
        '(exists=${t.activeAsrModelExists})',
      )
      ..writeln('FFI status: ${t.ffiSummary}');
    if (t.ffiErrors.isNotEmpty) {
      buf.writeln('FFI load errors:');
      for (final e in t.ffiErrors.entries) {
        buf.writeln('  - ${e.key}: ${e.value}');
      }
    }
    buf
      ..writeln(
        'Queue: pending=${t.sttQueueDepth}, inFlight=${t.sttInFlight} | '
        'Attempted=${t.sttSegmentsAttempted}, OK=${t.sttSegmentsSucceeded}, '
        'Empty=${t.sttSegmentsEmpty}, Failed=${t.sttSegmentsFailed}, '
        'Fallback=${t.sttFallbackCount}',
      )
      ..writeln(
        'Last STT: engine=${t.lastSttEngine ?? '(none)'}, '
        'latency=${t.lastSttLatencyMs}ms, error=${t.lastSttError ?? 'none'}',
      );
    if (t.localHttpBackoffSummary != null) {
      buf.writeln('Local HTTP backoff: ${t.localHttpBackoffSummary}');
    }
    final stop = t.lastStopTrace;
    if (stop != null) {
      buf
        ..writeln()
        ..writeln('--- Last Stop Trace ---')
        ..writeln(
          'Session: ${stop.sessionId} | Total: ${stop.totalMs}ms | UI unlock: ${stop.uiUnlockMs}ms',
        )
        ..writeln(
          'Audio retained: ${stop.audioRetained} | Path: ${stop.savedAudioPath ?? '(none)'}',
        )
        ..writeln('Steps: ${jsonEncode(stop.stepDurationsMs)}');
    }
    final ops = OpTrace.recent;
    if (ops.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('--- Recent Operations (up to 30) ---');
      for (final span in ops.skip(math.max(0, ops.length - 30))) {
        final ref = span.requestId;
        buf.writeln(
          '${span.start.toIso8601String()} $span'
          '${ref == null ? '' : ' ref=$ref'}',
        );
      }
    }
    buf
      ..writeln()
      ..writeln('--- Recent Logs (up to $maxRecentLogs) ---');
    final all = _entries.toList();
    final start = math.max(0, all.length - maxRecentLogs);
    for (var i = start; i < all.length; i++) {
      buf.writeln(all[i].formatLine());
    }
    return buf.toString();
  }

  /// Opens a local directory (or highlights a file) in the OS file explorer.
  static Future<bool> openInFileExplorer(String targetPath) async {
    if (targetPath.trim().isEmpty) return false;
    try {
      final isFile = await File(targetPath).exists();
      final dirPath = isFile ? p.dirname(targetPath) : targetPath;
      if (!await Directory(dirPath).exists()) {
        await Directory(dirPath).create(recursive: true);
      }
      if (Platform.isWindows) {
        if (isFile) {
          await Process.start('explorer.exe', ['/select,$targetPath']);
        } else {
          await Process.start('explorer.exe', [dirPath]);
        }
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', isFile ? ['-R', targetPath] : [dirPath]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [dirPath]);
        return true;
      }
    } catch (_) {}
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    _telemetryNotifyTimer?.cancel();
    _telemetryNotifyTimer = null;
    super.dispose();
  }
}
