import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../models/domain_models.dart';

class PlaybackStateSnapshot {
  const PlaybackStateSnapshot({
    this.audioPath,
    this.isPlaying = false,
    this.positionMs = 0,
    this.durationMs = 0,
    this.speed = 1.0,
    this.engine = 'idle',
    this.errorMessage,
  });

  final String? audioPath;
  final bool isPlaying;
  final int positionMs;
  final int durationMs;
  final double speed;
  final String engine;
  final String? errorMessage;

  double get progress =>
      durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;

  PlaybackStateSnapshot copyWith({
    String? audioPath,
    bool? isPlaying,
    int? positionMs,
    int? durationMs,
    double? speed,
    String? engine,
    String? errorMessage,
  }) {
    return PlaybackStateSnapshot(
      audioPath: audioPath ?? this.audioPath,
      isPlaying: isPlaying ?? this.isPlaying,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      speed: speed ?? this.speed,
      engine: engine ?? this.engine,
      errorMessage: errorMessage,
    );
  }
}

/// Cross-platform audio playback controller with transcript-turn sync,
/// variable speed (0.75x–2.0x), and accurate WAV duration probing.
///
/// Uses:
/// 1. Native MethodChannel `com.voxbar.app/audio_playback` on Windows/Android/iOS
/// 2. Linux `ffplay`/`paplay`/`aplay` subprocess fallback when available
/// 3. Deterministic timeline scrubber clock when running headless / in tests
class AudioPlaybackService {
  static const MethodChannel _channel =
      MethodChannel('com.voxbar.app/audio_playback');

  final StreamController<PlaybackStateSnapshot> _stateController =
      StreamController<PlaybackStateSnapshot>.broadcast();

  PlaybackStateSnapshot _state = const PlaybackStateSnapshot();
  Timer? _tickTimer;
  Process? _linuxPlayerProcess;
  bool _usedNativeChannel = false;

  PlaybackStateSnapshot get state => _state;
  Stream<PlaybackStateSnapshot> get stateStream => _stateController.stream;

  void _emit(PlaybackStateSnapshot next) {
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  /// Parses duration in milliseconds directly from a RIFF/WAV header, or
  /// estimates duration from file size for non-WAV formats.
  Future<int> probeDurationMs(String filePath, {int fallbackDurationMs = 0}) async {
    final file = File(filePath);
    if (!await file.exists()) return fallbackDurationMs;
    try {
      final length = await file.length();
      if (length < 44) return fallbackDurationMs;
      final raf = await file.open();
      try {
        final header = await raf.read(44);
        if (header.length >= 44 &&
            header[0] == 0x52 &&
            header[1] == 0x49 &&
            header[2] == 0x46 &&
            header[3] == 0x46 &&
            header[8] == 0x57 &&
            header[9] == 0x41 &&
            header[10] == 0x56 &&
            header[11] == 0x45) {
          final bd = ByteData.sublistView(header);
          final byteRate = bd.getUint32(28, Endian.little);
          final dataBytes = (length - 44).clamp(0, length);
          if (byteRate > 0) {
            return ((dataBytes * 1000) / byteRate).round();
          }
        }
      } finally {
        await raf.close();
      }
      // Fallback estimate for compressed audio (~16 KB/s).
      return fallbackDurationMs > 0
          ? fallbackDurationMs
          : ((length / 16000) * 1000).round().clamp(1000, 36000000);
    } catch (_) {
      return fallbackDurationMs;
    }
  }

  Future<void> load(String audioPath, {int? durationMs}) async {
    await stop();
    final resolvedDuration =
        durationMs ?? await probeDurationMs(audioPath, fallbackDurationMs: 0);
    _emit(
      PlaybackStateSnapshot(
        audioPath: audioPath,
        isPlaying: false,
        positionMs: 0,
        durationMs: resolvedDuration,
        speed: _state.speed,
        engine: 'ready',
      ),
    );
  }

  Future<void> play({String? audioPath, int? durationMs}) async {
    final targetPath = audioPath ?? _state.audioPath;
    if (targetPath == null || targetPath.isEmpty) {
      _emit(_state.copyWith(errorMessage: 'No audio file attached to this session.'));
      return;
    }

    if (audioPath != null && audioPath != _state.audioPath) {
      await load(audioPath, durationMs: durationMs);
    } else if (_state.durationMs == 0) {
      final probed = await probeDurationMs(
        targetPath,
        fallbackDurationMs: durationMs ?? 60000,
      );
      _emit(_state.copyWith(durationMs: probed));
    }

    _usedNativeChannel = false;
    var engineLabel = 'timeline-clock';

    if (Platform.isWindows || Platform.isAndroid || Platform.isIOS) {
      try {
        final res = await _channel.invokeMethod<dynamic>('play', {
          'path': targetPath,
          'positionMs': _state.positionMs,
          'speed': _state.speed,
        });
        if (res != null) {
          _usedNativeChannel = true;
          engineLabel = 'native-os-player';
        }
      } on MissingPluginException {
        _usedNativeChannel = false;
      } catch (_) {
        _usedNativeChannel = false;
      }
    } else if (Platform.isLinux && await File(targetPath).exists()) {
      engineLabel = await _tryStartLinuxPlayback(
        targetPath,
        positionMs: _state.positionMs,
        speed: _state.speed,
      );
    }

    _emit(
      _state.copyWith(
        audioPath: targetPath,
        isPlaying: true,
        engine: engineLabel,
        errorMessage: null,
      ),
    );

    _startClock();
  }

  Future<String> _tryStartLinuxPlayback(
    String path, {
    required int positionMs,
    required double speed,
  }) async {
    await _stopLinuxProcess();
    try {
      final seconds = (positionMs / 1000.0).toStringAsFixed(2);
      final clampedSpeed = speed.clamp(0.5, 2.0).toStringAsFixed(2);
      _linuxPlayerProcess = await Process.start(
        'ffplay',
        [
          '-nodisp',
          '-autoexit',
          '-loglevel',
          'quiet',
          '-ss',
          seconds,
          '-af',
          'atempo=$clampedSpeed',
          path,
        ],
      );
      return 'linux-ffplay';
    } catch (_) {
      return 'timeline-clock';
    }
  }

  Future<void> pause() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    await _stopLinuxProcess();
    if (_usedNativeChannel) {
      try {
        await _channel.invokeMethod<void>('pause');
      } catch (_) {}
    }
    _emit(_state.copyWith(isPlaying: false));
  }

  Future<void> stop() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    await _stopLinuxProcess();
    if (_usedNativeChannel) {
      try {
        await _channel.invokeMethod<void>('stop');
      } catch (_) {}
    }
    _emit(_state.copyWith(isPlaying: false, positionMs: 0));
  }

  Future<void> seekTo(int targetMs) async {
    final maxMs = _state.durationMs > 0 ? _state.durationMs : targetMs;
    final clamped = targetMs.clamp(0, maxMs);
    final wasPlaying = _state.isPlaying;
    _emit(_state.copyWith(positionMs: clamped));

    if (_usedNativeChannel) {
      try {
        await _channel.invokeMethod<void>('seek', {'positionMs': clamped});
      } catch (_) {}
    } else if (wasPlaying && Platform.isLinux && _state.audioPath != null) {
      await _tryStartLinuxPlayback(
        _state.audioPath!,
        positionMs: clamped,
        speed: _state.speed,
      );
    }
  }

  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.5);
    final wasPlaying = _state.isPlaying;
    _emit(_state.copyWith(speed: clamped));
    if (_usedNativeChannel) {
      try {
        await _channel.invokeMethod<void>('setSpeed', {'speed': clamped});
      } catch (_) {}
    } else if (wasPlaying && Platform.isLinux && _state.audioPath != null) {
      await _tryStartLinuxPlayback(
        _state.audioPath!,
        positionMs: _state.positionMs,
        speed: clamped,
      );
    }
  }

  /// Finds the index of the transcript turn active at [positionMs] for synced
  /// highlighting and auto-scroll.
  static int activeTurnIndexForPosition(
    List<TranscriptTurn> turns,
    int positionMs,
  ) {
    if (turns.isEmpty) return -1;
    var active = -1;
    for (var i = 0; i < turns.length; i++) {
      final t = turns[i];
      final startMs = t.startSeconds * 1000;
      final endMs = t.endSeconds * 1000;
      if (positionMs >= startMs && positionMs <= endMs) {
        return i;
      }
      if (positionMs >= startMs) {
        active = i;
      }
    }
    return active;
  }

  void _startClock() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!_state.isPlaying) return;
      final delta = (100 * _state.speed).round();
      final nextPos = _state.positionMs + delta;
      if (_state.durationMs > 0 && nextPos >= _state.durationMs) {
        _emit(_state.copyWith(positionMs: _state.durationMs, isPlaying: false));
        _tickTimer?.cancel();
        _tickTimer = null;
        _stopLinuxProcess();
      } else {
        _emit(_state.copyWith(positionMs: nextPos));
      }
    });
  }

  Future<void> _stopLinuxProcess() async {
    final proc = _linuxPlayerProcess;
    _linuxPlayerProcess = null;
    if (proc != null) {
      try {
        proc.kill();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    await stop();
    await _stateController.close();
  }
}
