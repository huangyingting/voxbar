import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/domain_models.dart';
import 'diagnostics_service.dart';
import 'linux_audio_capture.dart';
import 'wav_append.dart';

class PlatformAudioCapabilities {
  const PlatformAudioCapabilities({
    required this.platformLabel,
    required this.supportsMicrophone,
    required this.supportsSystemAudio,
    required this.supportsDualChannel,
    required this.captureEngineLabel,
    required this.disclosure,
  });

  final String platformLabel;
  final bool supportsMicrophone;
  final bool supportsSystemAudio;
  final bool supportsDualChannel;
  final String captureEngineLabel;
  final String disclosure;
}

class AudioDeviceInfo {
  const AudioDeviceInfo({
    required this.id,
    required this.name,
    required this.kind,
    this.isDefault = false,
  });

  final String id;
  final String name;
  final String kind; // 'mic' | 'system'
  final bool isDefault;
}

class AudioPcmFrame {
  const AudioPcmFrame({
    required this.channel,
    required this.sampleRate,
    required this.pcm16,
    required this.rms,
    required this.timestampMs,
  });

  final AudioChannel channel;
  final int sampleRate;
  final Uint8List pcm16;
  final double rms;
  final int timestampMs;

  int get durationMs =>
      sampleRate > 0 ? ((pcm16.length ~/ 2) * 1000) ~/ sampleRate : 0;
}

typedef AudioChannelLevels = AudioLevelsSnapshot;

class AudioLevelsSnapshot {
  const AudioLevelsSnapshot({required this.mic, required this.system});

  final double mic;
  final double system;
  double get combined => max(mic, system);

  /// Levels to the nearest 10%, about a pixel of the meters' bars: a finer
  /// change would cost a whole frame and show nothing new.
  AudioLevelsSnapshot get quantized => AudioLevelsSnapshot(
    mic: (mic * 10).round() / 10,
    system: (system * 10).round() / 10,
  );

  @override
  bool operator ==(Object other) =>
      other is AudioLevelsSnapshot &&
      other.mic == mic &&
      other.system == system;

  @override
  int get hashCode => Object.hash(mic, system);
}

class AudioCaptureSessionResult {
  const AudioCaptureSessionResult({
    required this.filePath,
    required this.usedNativeChannel,
    required this.message,
    this.failed = false,
  });

  final String? filePath;
  final bool usedNativeChannel;
  final String message;

  /// Nothing is being recorded: the platform's capture would not start.
  final bool failed;
}

/// Cross-platform dual-channel audio capture bridge backed by native
/// MethodChannel + EventChannel on Windows (WASAPI mic + loopback),
/// Android (AudioRecord + AudioPlaybackCapture) and iOS (AVAudioEngine), and
/// by PulseAudio/PipeWire on Linux ([LinuxAudioCapture]). Without any of
/// them (tests, a headless machine) the session runs without audio.
class AudioCaptureService {
  AudioCaptureService({this.diagnostics});

  final DiagnosticsService? diagnostics;

  static const MethodChannel _channel = MethodChannel(
    'com.voxbar.app/audio_capture',
  );
  static const EventChannel _pcmChannel = EventChannel(
    'com.voxbar.app/audio_pcm',
  );

  final StreamController<double> _levelController =
      StreamController<double>.broadcast();
  final StreamController<AudioLevelsSnapshot> _levelsController =
      StreamController<AudioLevelsSnapshot>.broadcast();
  final StreamController<AudioPcmFrame> _pcmController =
      StreamController<AudioPcmFrame>.broadcast();

  StreamSubscription<dynamic>? _nativePcmSub;

  /// The Linux recorder while recording on Linux.
  LinuxAudioCapture? _linux;

  /// The note's existing recording this one is added to at stop.
  String? _appendToPath;
  Timer? _meterTimer;

  /// Meter updates: 4 a second, or 1 while the window is in the background
  /// (unfocused or hidden), where each update still redraws the window.
  bool get slowLevels => _slowLevels;
  bool _slowLevels = false;
  set slowLevels(bool slow) {
    if (slow == _slowLevels) return;
    _slowLevels = slow;
    if (_meterTimer != null) _startLevelPolling();
  }

  /// Low-power mode: the meters update once a second too, with the clock,
  /// as each update draws a whole frame.
  bool get savePower => _savePower;
  bool _savePower = false;
  set savePower(bool save) {
    if (save == _savePower) return;
    _savePower = save;
    if (_meterTimer != null) _startLevelPolling();
  }

  /// How often the meters update.
  Duration get levelInterval =>
      Duration(milliseconds: _slowLevels || _savePower ? 1000 : 250);

  bool _isCapturing = false;
  bool _isPaused = false;
  bool _isMicMuted = false;
  bool _micStreamEnabled = true;
  bool _systemStreamEnabled = true;
  bool _usingNative = false;
  bool _disposed = false;
  bool _meterInFlight = false;
  bool _keepAudioLocally = true;
  bool _loggedFirstPcmFrame = false;
  DateTime? _lastNativePcmAt;
  String? _currentOutputPath;
  String? _fallbackPcmPath;
  IOSink? _fallbackPcmSink;
  int _fallbackPcmBytesWritten = 0;
  int _fallbackSampleRate = 16000;
  double _lastMicLevel = 0.0;
  double _lastSystemLevel = 0.0;
  int _capturedFrameCount = 0;
  int _capturedDurationMs = 0;

  Stream<AudioLevelsSnapshot> get channelLevels => _levelsController.stream;
  Stream<AudioPcmFrame> get pcmFrames => _pcmController.stream;

  /// The microphone taken by a call or another app (`true`), or back.
  Stream<bool> get micInterruptions => _interruptions.stream;
  final StreamController<bool> _interruptions =
      StreamController<bool>.broadcast();

  /// A source the system won't let VoxBar record ("microphone" or
  /// "systemAudio"; macOS privacy settings).
  Stream<String> get captureBlocked => _blocked.stream;
  final StreamController<String> _blocked =
      StreamController<String>.broadcast();

  /// Native capture reports the microphone taken and back (iOS audio
  /// interruptions, Android's silenced recordings) and sources it may not
  /// record (macOS).
  void _listenForInterruptions() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'captureBlocked') {
        final args = (call.arguments as Map?) ?? const {};
        final source = args['source']?.toString() ?? 'microphone';
        diagnostics?.warn(
          'audio',
          'Not allowed to record $source',
          data: {'reason': args['reason']?.toString() ?? ''},
        );
        if (!_blocked.isClosed) _blocked.add(source);
        return null;
      }
      if (call.method != 'captureInterrupted') return null;
      final args = (call.arguments as Map?) ?? const {};
      final active = args['active'] == true;
      diagnostics?.info(
        'audio',
        active ? 'Microphone taken by a call' : 'Microphone back',
      );
      if (!_interruptions.isClosed) _interruptions.add(active);
      return null;
    });
  }

  @visibleForTesting
  void debugInterrupt(bool active) {
    if (!_interruptions.isClosed) _interruptions.add(active);
  }

  /// Feeds [frame] to [pcmFrames] as if it had been captured, for tests and
  /// benchmarks that replay recordings in real time.
  @visibleForTesting
  void debugEmitFrame(AudioPcmFrame frame) {
    if (!_pcmController.isClosed) _pcmController.add(frame);
  }

  PlatformAudioCapabilities get capability => capabilitiesForCurrentPlatform();

  AudioLevelsSnapshot? _lastLevels;

  /// Sends levels when they change (to 2%): in silence the meters don't
  /// redraw.
  void _safeEmitLevels(AudioLevelsSnapshot raw) {
    if (_disposed) return;
    final snap = raw.quantized;
    if (snap == _lastLevels) return;
    _lastLevels = snap;
    if (!_levelsController.isClosed) _levelsController.add(snap);
    if (!_levelController.isClosed) _levelController.add(snap.combined);
  }

  void _safeEmitPcm(AudioPcmFrame frame) {
    if (_disposed || _pcmController.isClosed) return;
    _capturedFrameCount += 1;
    _capturedDurationMs += frame.durationMs;
    if (_fallbackPcmSink != null &&
        _keepAudioLocally &&
        (frame.channel == AudioChannel.mic || !_micStreamEnabled)) {
      try {
        _fallbackSampleRate = frame.sampleRate > 0 ? frame.sampleRate : 16000;
        _fallbackPcmSink!.add(frame.pcm16);
        _fallbackPcmBytesWritten += frame.pcm16.length;
      } catch (_) {}
    }
    final diag = diagnostics;
    if (diag != null) {
      if (!_loggedFirstPcmFrame) {
        _loggedFirstPcmFrame = true;
        diag.info(
          'audio',
          'First PCM frame received',
          data: {
            'channel': frame.channel.name,
            'sampleRate': frame.sampleRate,
            'bytes': frame.pcm16.length,
            'rms': double.parse(frame.rms.toStringAsFixed(4)),
            'usingNative': _usingNative,
          },
        );
      }
      diag.updateTelemetry(
        (cur) => cur.copyWith(
          pcmFrameCount: cur.pcmFrameCount + 1,
          micFrameCount: frame.channel == AudioChannel.mic
              ? cur.micFrameCount + 1
              : cur.micFrameCount,
          systemFrameCount: frame.channel == AudioChannel.system
              ? cur.systemFrameCount + 1
              : cur.systemFrameCount,
          lastPcmReceivedAt: DateTime.now(),
          micRawRms: frame.channel == AudioChannel.mic
              ? frame.rms
              : cur.micRawRms,
          micPeakRms: frame.channel == AudioChannel.mic
              ? max(cur.micPeakRms, frame.rms)
              : cur.micPeakRms,
          systemRawRms: frame.channel == AudioChannel.system
              ? frame.rms
              : cur.systemRawRms,
          systemPeakRms: frame.channel == AudioChannel.system
              ? max(cur.systemPeakRms, frame.rms)
              : cur.systemPeakRms,
        ),
      );
    }
    _pcmController.add(frame);
  }

  static String _sanitizeSessionFileStem(String rawSessionId) {
    final cleaned = rawSessionId
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '_');
    return cleaned.isEmpty
        ? 'session_${DateTime.now().millisecondsSinceEpoch}'
        : cleaned;
  }

  static double _computePcm16Rms(Uint8List pcm16) {
    final samples = pcm16.length ~/ 2;
    if (samples == 0) return 0.0;
    final bd = ByteData.sublistView(pcm16);
    var sumSq = 0.0;
    for (var i = 0; i < samples; i++) {
      final norm = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sumSq += norm * norm;
    }
    return sqrt(sumSq / samples).clamp(0.0, 1.0);
  }

  Future<List<AudioDeviceInfo>> listDevices() async {
    if (Platform.isLinux) {
      final devices = await LinuxAudioCapture.listDevices();
      if (devices.isNotEmpty) return devices;
    }
    try {
      final raw = await _channel.invokeListMethod<dynamic>('listDevices');
      if (raw != null && raw.isNotEmpty) {
        return raw.whereType<Map>().map((e) {
          return AudioDeviceInfo(
            id: e['id']?.toString() ?? 'default',
            name: e['name']?.toString() ?? 'Audio Device',
            kind: e['kind']?.toString() ?? 'mic',
            isDefault: e['isDefault'] == true,
          );
        }).toList();
      }
    } catch (_) {}
    return [
      const AudioDeviceInfo(
        id: 'default-mic',
        name: 'System Default Microphone',
        kind: 'mic',
        isDefault: true,
      ),
      if (capability.supportsSystemAudio)
        const AudioDeviceInfo(
          id: 'default-system',
          name: 'System Loopback Output',
          kind: 'system',
          isDefault: true,
        ),
    ];
  }

  /// Asks for the microphone (Android and macOS show their dialog the
  /// first time). `canAsk` is false once only the system's settings can
  /// grant it. Other platforms ask when capture starts.
  Future<({bool granted, bool canAsk})> requestMicPermission() async {
    if (!(Platform.isAndroid || Platform.isMacOS) ||
        Platform.environment['FLUTTER_TEST'] == 'true') {
      return (granted: true, canAsk: true);
    }
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>(
        'requestMicPermission',
      );
      return (granted: r?['granted'] == true, canAsk: r?['canAsk'] != false);
    } catch (_) {
      // An older native side: capture asks by itself.
      return (granted: true, canAsk: true);
    }
  }

  /// Opens VoxBar's page in the system settings (permissions).
  Future<void> openAppSettings() async {
    try {
      await _channel.invokeMethod<bool>('openAppSettings');
    } catch (_) {}
  }

  Future<void> setMicMuted(bool muted) async {
    _isMicMuted = muted;
    if (muted) _lastMicLevel = 0.0;
    _linux?.micMuted = muted;
    if (_usingNative && _linux == null) {
      try {
        await _channel.invokeMethod<void>('setMicMuted', {'muted': muted});
      } catch (_) {}
    }
  }

  /// Whether the system asks apps to save power: battery saver / Low Power
  /// Mode, or the device running hot. Null where it can't be read (Linux).
  Future<({bool saver, bool hot})?> readPowerState() async {
    try {
      if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
        final map = await _channel.invokeMapMethod<String, dynamic>(
          'powerState',
        );
        if (map == null) return null;
        return (saver: map['saver'] == true, hot: map['hot'] == true);
      }
      if (Platform.isWindows) {
        final status = calloc<Uint8>(12); // SYSTEM_POWER_STATUS
        try {
          final get = DynamicLibrary.open('kernel32.dll')
              .lookupFunction<
                Int32 Function(Pointer<Uint8>),
                int Function(Pointer<Uint8>)
              >('GetSystemPowerStatus');
          if (get(status) == 0) return null;
          // SystemStatusFlag: 1 while battery saver is on.
          return (saver: status[3] == 1, hot: false);
        } finally {
          calloc.free(status);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<double> readAudioLevel() async {
    if (!_isCapturing || _isPaused) return 0.04;
    if (_linux != null) return max(_lastMicLevel, _lastSystemLevel);
    // Live frames carry their level: no call to the platform needed.
    final lastPcm = _lastNativePcmAt;
    if (lastPcm != null &&
        DateTime.now().difference(lastPcm).inMilliseconds < 600) {
      return max(_lastMicLevel, _lastSystemLevel).clamp(0.04, 1.0);
    }
    if (_usingNative) {
      try {
        final level = await _channel.invokeMethod<double>('getAudioLevel');
        if (level != null) return level.clamp(0.04, 1.0);
      } catch (_) {}
    }
    // No capture: show silence rather than a made-up level.
    return 0.04;
  }

  PlatformAudioCapabilities capabilitiesForCurrentPlatform() {
    if (Platform.isWindows) {
      return const PlatformAudioCapabilities(
        platformLabel: 'Windows',
        supportsMicrophone: true,
        supportsSystemAudio: true,
        supportsDualChannel: true,
        captureEngineLabel:
            'Native WASAPI (Dual Mic + System Loopback, 16kHz PCM)',
        disclosure: 'Captures microphone and desktop playback simultaneously in 16 kHz mono PCM16 with zero meeting bots.',
      );
    }
    if (Platform.isAndroid) {
      return const PlatformAudioCapabilities(
        platformLabel: 'Android',
        supportsMicrophone: true,
        supportsSystemAudio: true,
        supportsDualChannel: true,
        captureEngineLabel: 'AudioRecord + Android 10+ AudioPlaybackCapture',
        disclosure: 'Streams 16 kHz PCM16 locally. System playback capture requires MediaProjection consent where apps allow it.',
      );
    }
    if (Platform.isIOS) {
      return const PlatformAudioCapabilities(
        platformLabel: 'iOS',
        supportsMicrophone: true,
        supportsSystemAudio: false,
        supportsDualChannel: false,
        captureEngineLabel: 'AVAudioEngine / AVAudioSession (16kHz PCM)',
        disclosure: 'iOS restricts third-party VoIP/system audio capture; VoxBar captures microphone PCM16 locally and supports WAV import.',
      );
    }
    if (Platform.isMacOS) {
      return const PlatformAudioCapabilities(
        platformLabel: 'macOS',
        supportsMicrophone: true,
        supportsSystemAudio: true,
        supportsDualChannel: true,
        captureEngineLabel:
            'AVAudioEngine mic + ScreenCaptureKit system audio (16kHz PCM)',
        disclosure: 'Records the microphone and what your Mac plays (calls, meetings) locally in 16 kHz PCM16; system audio needs the Screen & System Audio Recording permission.',
      );
    }
    if (Platform.isLinux) {
      return const PlatformAudioCapabilities(
        platformLabel: 'Linux',
        supportsMicrophone: true,
        supportsSystemAudio: true,
        supportsDualChannel: true,
        captureEngineLabel:
            'PulseAudio / PipeWire (mic + output monitor, 16kHz PCM)',
        disclosure: 'Records the default microphone and what plays on the default output, through PulseAudio or PipeWire (parec or pw-record).',
      );
    }
    return const PlatformAudioCapabilities(
      platformLabel: 'Desktop',
      supportsMicrophone: false,
      supportsSystemAudio: false,
      supportsDualChannel: false,
      captureEngineLabel: 'No audio capture',
      disclosure:
          'This platform has no audio capture; import recordings instead.',
    );
  }

  Future<AudioCaptureSessionResult> startCapture({
    required String sessionId,
    required AudioSourceMode mode,
    bool micEnabled = true,
    bool systemEnabled = true,
    String? micDeviceId,
    String? systemDeviceId,
    bool keepAudioLocally = true,
    String? outputPathOverride,
    bool voiceProcessing = false,
  }) async {
    if (_isCapturing) {
      await stopCapture();
    }
    String? outPath = outputPathOverride;
    if (outPath == null || outPath.isEmpty) {
      try {
        final dir = await getApplicationSupportDirectory();
        final recDir = Directory(p.join(dir.path, 'recordings'));
        await recDir.create(recursive: true);
        final safeStem = _sanitizeSessionFileStem(sessionId);
        outPath = p.join(recDir.path, '$safeStem.wav');
      } catch (_) {
        outPath = null;
      }
    } else {
      try {
        await Directory(p.dirname(outPath)).create(recursive: true);
      } catch (_) {}
    }
    // Continuing a note that has audio: record this part beside it, and
    // add it on at the end when the recording stops.
    _appendToPath = null;
    if (keepAudioLocally && outPath != null) {
      try {
        final existing = File(outPath);
        if (await existing.exists() && await existing.length() > 44) {
          _appendToPath = outPath;
          outPath = p.join(
            p.dirname(outPath),
            '${p.basenameWithoutExtension(outPath)}.part.wav',
          );
          final stale = File(outPath);
          if (await stale.exists()) await stale.delete();
        }
      } catch (_) {}
    }

    _currentOutputPath = outPath;
    _keepAudioLocally = keepAudioLocally;
    _loggedFirstPcmFrame = false;
    _isCapturing = true;
    _isPaused = false;
    _isMicMuted = false;
    _micStreamEnabled = micEnabled;
    _systemStreamEnabled = systemEnabled;
    _usingNative = false;
    _capturedFrameCount = 0;
    _capturedDurationMs = 0;
    _openFallbackPcmSink(outPath);

    diagnostics?.info(
      'audio',
      'Starting audio capture',
      data: {
        'sessionId': sessionId,
        'mode': mode.name,
        'micEnabled': micEnabled,
        'systemEnabled': systemEnabled,
        'keepAudioLocally': keepAudioLocally,
        'outputPath': outPath ?? '(none)',
      },
    );

    // (Not under `flutter test`: tests must not record the machine's audio.)
    if (Platform.isLinux && Platform.environment['FLUTTER_TEST'] != 'true') {
      final linux = LinuxAudioCapture(onFrame: _onLinuxFrame);
      final engine = await linux.start(
        mic: micEnabled,
        system: systemEnabled,
        micDevice: micDeviceId,
        systemDevice: systemDeviceId,
        wavPath: keepAudioLocally ? outPath : null,
      );
      if (engine != null) {
        _linux = linux;
        _usingNative = true;
        _discardFallbackPcmSink();
        _startLevelPolling();
        diagnostics?.updateTelemetry(
          (cur) => cur.copyWith(
            isCapturing: true,
            usingNativeCapture: true,
            captureEngineLabel: engine,
            recordingWavPath: outPath,
            keepAudioLocally: keepAudioLocally,
          ),
          immediate: true,
        );
        diagnostics?.info('audio', 'Linux audio capture started: $engine');
        return AudioCaptureSessionResult(
          filePath: _appendToPath ?? outPath,
          usedNativeChannel: true,
          message: engine,
        );
      }
      diagnostics?.warn(
        'audio',
        'No PulseAudio/PipeWire recorder (parec, pw-record) found',
      );
    }

    try {
      // Before starting: a source may be refused as it starts.
      _listenForInterruptions();
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'startCapture',
        {
          'sessionId': sessionId,
          'mode': mode.name,
          'outputPath': outPath ?? '',
          'micEnabled': micEnabled,
          'systemEnabled': systemEnabled,
          'micDeviceId': micDeviceId ?? '',
          'systemDeviceId': systemDeviceId ?? '',
          // The phone's own echo cancelling, noise suppression and gain.
          'voiceProcessing': voiceProcessing,
        },
      );
      if (result != null && result['ok'] == true) {
        _usingNative = true;
        _discardFallbackPcmSink();
        final nativePath = (result['filePath'] as String?) ?? outPath;
        _currentOutputPath = nativePath;
        final engineLabel =
            (result['engine'] as String?) ?? 'Native audio capture active';
        _attachPcmEventChannel();
        _startLevelPolling();
        diagnostics?.updateTelemetry(
          (cur) => cur.copyWith(
            isCapturing: true,
            usingNativeCapture: true,
            captureEngineLabel: engineLabel,
            recordingWavPath: nativePath,
            keepAudioLocally: keepAudioLocally,
          ),
          immediate: true,
        );
        diagnostics?.info(
          'audio',
          'Native audio capture started: $engineLabel',
          data: {'filePath': nativePath},
        );
        return AudioCaptureSessionResult(
          filePath: _appendToPath ?? nativePath,
          usedNativeChannel: true,
          message: engineLabel,
        );
      }
      diagnostics?.warn(
        'audio',
        'Native startCapture returned ok!=true; falling back to local meter',
        data: {'result': result?.toString()},
      );
    } catch (e) {
      _usingNative = false;
      diagnostics?.warn(
        'audio',
        'Native startCapture failed ($e); falling back to local meter',
      );
    }

    _startLevelPolling();
    diagnostics?.updateTelemetry(
      (cur) => cur.copyWith(
        isCapturing: true,
        usingNativeCapture: false,
        captureEngineLabel: 'Local fallback meter',
        recordingWavPath: outPath,
        keepAudioLocally: keepAudioLocally,
      ),
      immediate: true,
    );
    return AudioCaptureSessionResult(
      filePath: _appendToPath ?? outPath,
      usedNativeChannel: false,
      message: 'Session capture active (local fallback meter)',
      // Tests run without the platform's capture.
      failed: Platform.environment['FLUTTER_TEST'] != 'true',
    );
  }

  void _onLinuxFrame(AudioChannel channel, Uint8List pcm) {
    if (!_isCapturing || _isPaused) return;
    final rms = _computePcm16Rms(pcm);
    if (channel == AudioChannel.system) {
      _lastSystemLevel = (rms * 3.2).clamp(0.02, 1.0);
    } else {
      _lastMicLevel = (rms * 3.2).clamp(0.02, 1.0);
    }
    _lastNativePcmAt = DateTime.now();
    _safeEmitPcm(
      AudioPcmFrame(
        channel: channel,
        sampleRate: LinuxAudioCapture.sampleRate,
        pcm16: pcm,
        rms: rms,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void _openFallbackPcmSink(String? wavOutputPath) {
    _fallbackPcmBytesWritten = 0;
    _fallbackSampleRate = 16000;
    _fallbackPcmPath = null;
    if (!_keepAudioLocally || wavOutputPath == null || wavOutputPath.isEmpty) {
      return;
    }
    try {
      final tmpPath = '$wavOutputPath.pcm.tmp';
      _fallbackPcmPath = tmpPath;
      _fallbackPcmSink = File(tmpPath).openWrite();
    } catch (e) {
      _fallbackPcmPath = null;
      _fallbackPcmSink = null;
      diagnostics?.warn('audio', 'Could not open fallback PCM temp file: $e');
    }
  }

  /// The platform's capture writes the WAV itself: no second copy of the
  /// audio from Dart (it was written to disk twice).
  void _discardFallbackPcmSink() {
    final sink = _fallbackPcmSink;
    final path = _fallbackPcmPath;
    _fallbackPcmSink = null;
    _fallbackPcmPath = null;
    _fallbackPcmBytesWritten = 0;
    if (sink == null) return;
    unawaited(
      sink
          .close()
          .then((_) async {
            if (path != null) await File(path).delete();
          })
          .catchError((Object _) {}),
    );
  }

  Future<void> _finalizeFallbackWavIfNeeded(String? finalPath) async {
    final sink = _fallbackPcmSink;
    final tmpPath = _fallbackPcmPath;
    final bytesWritten = _fallbackPcmBytesWritten;
    _fallbackPcmSink = null;
    _fallbackPcmPath = null;
    _fallbackPcmBytesWritten = 0;

    if (sink != null) {
      try {
        await sink.flush();
        await sink.close();
      } catch (_) {}
    }
    if (tmpPath == null) return;
    final tmpFile = File(tmpPath);
    try {
      if (_keepAudioLocally &&
          finalPath != null &&
          finalPath.isNotEmpty &&
          bytesWritten > 0) {
        final target = File(finalPath);
        final nativeReady = await target.exists() && await target.length() > 44;
        if (!nativeReady && await tmpFile.exists()) {
          final rawPcm = await tmpFile.readAsBytes();
          if (rawPcm.isNotEmpty) {
            final wavBytes = DiagnosticsService.encodePcm16Wav(
              rawPcm,
              sampleRate: _fallbackSampleRate,
              channels: 1,
            );
            await target.parent.create(recursive: true);
            await target.writeAsBytes(wavBytes, flush: true);
            diagnostics?.info(
              'audio',
              'Assembled Dart fallback WAV from captured PCM frames',
              data: {
                'path': finalPath,
                'wavBytes': wavBytes.length,
                'sampleRate': _fallbackSampleRate,
              },
            );
          }
        }
      }
    } catch (e) {
      diagnostics?.warn('audio', 'Fallback WAV assembly failed: $e');
    } finally {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
    }
  }

  void _attachPcmEventChannel() {
    _nativePcmSub?.cancel();
    _nativePcmSub = null;
    try {
      _nativePcmSub = _pcmChannel.receiveBroadcastStream().listen(
        (dynamic event) {
          if (event is! Map) return;
          final rawBytes = event['pcm16'];
          Uint8List? pcm;
          if (rawBytes is Uint8List) {
            pcm = rawBytes;
          } else if (rawBytes is List<int>) {
            pcm = Uint8List.fromList(rawBytes);
          }
          if (pcm == null || pcm.isEmpty) return;
          final chStr = event['channel']?.toString() ?? 'mic';
          final ch = chStr == 'system' ? AudioChannel.system : AudioChannel.mic;
          final sr = (event['sampleRate'] as num?)?.toInt() ?? 16000;
          final rawRms = (event['rms'] as num?)?.toDouble() ?? 0.0;
          final rms = rawRms > 0 ? rawRms : _computePcm16Rms(pcm);
          final ts =
              (event['timestampMs'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch;
          if (ch == AudioChannel.system) {
            _lastSystemLevel = (rms * 3.2).clamp(0.02, 1.0);
          } else {
            _lastMicLevel = (rms * 3.2).clamp(0.02, 1.0);
          }
          _lastNativePcmAt = DateTime.now();
          _safeEmitPcm(
            AudioPcmFrame(
              channel: ch,
              sampleRate: sr,
              pcm16: pcm,
              rms: rms,
              timestampMs: ts,
            ),
          );
        },
        onError: (Object error) {
          diagnostics?.error('audio', 'Native PCM EventChannel error: $error');
          diagnostics?.updateTelemetry(
            (cur) => cur.copyWith(
              eventChannelAttached: false,
              eventChannelError: error.toString(),
            ),
            immediate: true,
          );
        },
        onDone: () {
          diagnostics?.info('audio', 'Native PCM EventChannel closed');
          diagnostics?.updateTelemetry(
            (cur) => cur.copyWith(eventChannelAttached: false),
          );
        },
        cancelOnError: false,
      );
      diagnostics?.updateTelemetry(
        (cur) => cur.copyWith(
          eventChannelAttached: true,
          clearEventChannelError: true,
        ),
      );
    } catch (e) {
      diagnostics?.error('audio', 'Failed to attach PCM EventChannel: $e');
      diagnostics?.updateTelemetry(
        (cur) => cur.copyWith(
          eventChannelAttached: false,
          eventChannelError: e.toString(),
        ),
      );
    }
  }

  Future<void> pauseCapture() async {
    _isPaused = true;
    _lastMicLevel = 0.0;
    _lastSystemLevel = 0.0;
    _linux?.paused = true;
    if (_usingNative && _linux == null) {
      try {
        await _channel.invokeMethod<void>('pauseCapture');
      } catch (_) {}
    }
  }

  Future<void> resumeCapture() async {
    _isPaused = false;
    _linux?.paused = false;
    if (_usingNative && _linux == null) {
      try {
        await _channel.invokeMethod<void>('resumeCapture');
      } catch (_) {}
    }
  }

  Future<String?> stopCapture() async {
    final sw = Stopwatch()..start();
    _meterTimer?.cancel();
    _meterTimer = null;
    await _nativePcmSub?.cancel();
    _nativePcmSub = null;
    _isCapturing = false;
    _isPaused = false;
    _meterInFlight = false;
    _lastNativePcmAt = null;
    _lastMicLevel = 0.0;
    _lastSystemLevel = 0.0;

    String? finalPath = _currentOutputPath;
    final linux = _linux;
    _linux = null;
    if (linux != null) {
      await linux.stop();
    } else if (_usingNative) {
      try {
        final res = await _channel
            .invokeMapMethod<String, dynamic>('stopCapture')
            .timeout(const Duration(seconds: 3));
        finalPath = (res?['filePath'] as String?) ?? finalPath;
      } catch (e) {
        diagnostics?.warn('audio', 'Native stopCapture error: $e');
      }
    }
    _usingNative = false;
    await _finalizeFallbackWavIfNeeded(finalPath);
    final appendTo = _appendToPath;
    _appendToPath = null;
    if (appendTo != null && finalPath != null && finalPath != appendTo) {
      try {
        await appendWavFile(appendTo, finalPath);
      } catch (e) {
        diagnostics?.warn(
          'audio',
          'Could not add the recording to $appendTo: $e',
        );
      }
      finalPath = appendTo;
    }

    var wavBytes = 0;
    if (finalPath != null && finalPath.isNotEmpty) {
      try {
        final f = File(finalPath);
        if (await f.exists()) {
          wavBytes = await f.length();
        }
      } catch (_) {}
    }
    sw.stop();
    diagnostics?.updateTelemetry(
      (cur) => cur.copyWith(
        isCapturing: false,
        usingNativeCapture: false,
        eventChannelAttached: false,
        recordingWavPath: finalPath,
        recordingWavBytes: wavBytes,
      ),
      immediate: true,
    );
    diagnostics?.info(
      'audio',
      'Audio capture stopped',
      data: {
        'elapsedMs': sw.elapsedMilliseconds,
        'frames': _capturedFrameCount,
        'durationMs': _capturedDurationMs,
        'filePath': finalPath ?? '(none)',
        'wavBytes': wavBytes,
      },
    );
    return finalPath;
  }

  void _startLevelPolling() {
    _meterTimer?.cancel();
    _lastLevels = null;
    _meterTimer = Timer.periodic(levelInterval, (_) async {
      if (_disposed) return;
      if (!_isCapturing || _isPaused) {
        _safeEmitLevels(const AudioLevelsSnapshot(mic: 0.04, system: 0.04));
        return;
      }
      if (_usingNative) {
        // Fast path: when native PCM EventChannel frames are arriving (WASAPI,
        // Android AudioRecord, iOS AVAudioEngine), reuse the RMS already
        // computed per frame without issuing redundant MethodChannel IPC.
        final lastPcm = _lastNativePcmAt;
        if (lastPcm != null &&
            DateTime.now().difference(lastPcm).inMilliseconds < 600) {
          _safeEmitLevels(
            AudioLevelsSnapshot(
              mic: (_micStreamEnabled && !_isMicMuted)
                  ? _lastMicLevel.clamp(0.02, 1.0)
                  : 0.02,
              system: _systemStreamEnabled
                  ? _lastSystemLevel.clamp(0.02, 1.0)
                  : 0.02,
            ),
          );
          return;
        }
        if (_meterInFlight) return;
        _meterInFlight = true;
        try {
          final levels = await _channel.invokeMapMethod<String, dynamic>(
            'getAudioLevels',
          );
          if (levels != null) {
            final mic = ((levels['mic'] as num?)?.toDouble() ?? 0.0).clamp(
              0.02,
              1.0,
            );
            final sys = ((levels['system'] as num?)?.toDouble() ?? 0.0).clamp(
              0.02,
              1.0,
            );
            _safeEmitLevels(
              AudioLevelsSnapshot(
                mic: (_micStreamEnabled && !_isMicMuted) ? mic : 0.02,
                system: _systemStreamEnabled ? sys : 0.02,
              ),
            );
            return;
          }
        } catch (_) {
        } finally {
          _meterInFlight = false;
        }
      }
      // No capture: show silence rather than made-up levels.
      _safeEmitLevels(const AudioLevelsSnapshot(mic: 0.02, system: 0.02));
    });
  }

  void dispose() {
    _disposed = true;
    _meterTimer?.cancel();
    _nativePcmSub?.cancel();
    final linux = _linux;
    _linux = null;
    if (linux != null) unawaited(linux.stop());
    final sink = _fallbackPcmSink;
    _fallbackPcmSink = null;
    if (sink != null) {
      unawaited(sink.close().catchError((_) {}));
    }
    if (!_levelController.isClosed) _levelController.close();
    if (!_interruptions.isClosed) _interruptions.close();
    if (!_blocked.isClosed) _blocked.close();
    if (!_levelsController.isClosed) _levelsController.close();
    if (!_pcmController.isClosed) _pcmController.close();
  }
}
