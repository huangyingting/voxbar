import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/scheduler.dart';

/// CPU time this process has used, in seconds; null where it can't be read.
class ProcessCpuTime {
  const ProcessCpuTime._();

  static double? seconds() {
    try {
      if (Platform.isLinux || Platform.isAndroid) return _proc();
      if (Platform.isWindows) return _windows();
      if (Platform.isMacOS || Platform.isIOS) return _rusage();
    } catch (_) {}
    return null;
  }

  /// utime + stime from /proc/self/stat, in clock ticks of 1/100 s
  /// (USER_HZ is 100 on every Linux and Android kernel in use).
  static double? _proc() {
    final stat = File('/proc/self/stat').readAsStringSync();
    // The command name may hold spaces: fields start after its ')'.
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    final utime = int.parse(fields[11]);
    final stime = int.parse(fields[12]);
    return (utime + stime) / 100;
  }

  static double? _windows() {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final current = kernel32.lookupFunction<IntPtr Function(), int Function()>(
      'GetCurrentProcess',
    );
    final times = kernel32
        .lookupFunction<
          Int32 Function(
            IntPtr,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          ),
          int Function(
            int,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          )
        >('GetProcessTimes');
    final buf = calloc<Uint64>(4);
    try {
      if (times(current(), buf, buf + 1, buf + 2, buf + 3) == 0) return null;
      // Kernel and user time, in 100 ns units.
      return (buf[2] + buf[3]) / 1e7;
    } finally {
      calloc.free(buf);
    }
  }

  static double? _rusage() {
    final getrusage = DynamicLibrary.process()
        .lookupFunction<
          Int32 Function(Int32, Pointer<Uint8>),
          int Function(int, Pointer<Uint8>)
        >('getrusage');
    final buf = calloc<Uint8>(256);
    try {
      if (getrusage(0, buf) != 0) return null; // RUSAGE_SELF
      // ru_utime and ru_stime: {int64 tv_sec; int32 tv_usec; padding}.
      final data = buf.cast<Int64>();
      double timeval(int i) =>
          data[i * 2] + (data[i * 2 + 1] & 0xffffffff) / 1e6;
      return timeval(0) + timeval(1);
    } finally {
      calloc.free(buf);
    }
  }
}

/// Where the time of a recording goes: work on the UI isolate, how late the
/// event loop runs, what the speech engine decodes, how long after speech
/// the text appears, and the CPU it all costs.
class PerformanceReport {
  const PerformanceReport({
    required this.wallSeconds,
    required this.cpuSeconds,
    required this.frameCount,
    required this.frameWorkMs,
    required this.frameWorkMaxMs,
    this.slowFrameCount = 0,
    this.echoCount = 0,
    this.echoAudioSeconds = 0,
    required this.loopLagP95Ms,
    required this.loopLagMaxMs,
    required this.finalCount,
    required this.finalAudioSeconds,
    required this.finalDecodeSeconds,
    required this.interimCount,
    required this.interimAudioSeconds,
    required this.interimDecodeSeconds,
    required this.textLatencyP50Ms,
    required this.textLatencyP95Ms,
    this.uiFrames = 0,
    this.uiBuildMs = 0,
    this.uiRasterMs = 0,
    this.uiWorstFrameMs = 0,
  });

  final double wallSeconds;

  /// Process CPU time over the recording; null where it can't be read.
  final double? cpuSeconds;
  final int frameCount;

  /// Time the UI isolate spent handling audio frames.
  final double frameWorkMs;
  final double frameWorkMaxMs;

  /// Frames whose handling took over [PerformanceMonitor.slowFrameMs]: a
  /// whole display frame of the UI isolate.
  final int slowFrameCount;

  /// Mic segments that were the system audio's echo, not transcribed.
  final int echoCount;
  final double echoAudioSeconds;

  /// How late a 100 ms timer fired: the UI isolate being busy.
  final int loopLagP95Ms;
  final int loopLagMaxMs;

  final int finalCount;
  final double finalAudioSeconds;
  final double finalDecodeSeconds;
  final int interimCount;
  final double interimAudioSeconds;
  final double interimDecodeSeconds;

  /// From the end of speech to its text.
  final int textLatencyP50Ms;
  final int textLatencyP95Ms;

  /// Frames the UI drew, and their build and raster time.
  final int uiFrames;
  final double uiBuildMs;
  final double uiRasterMs;
  final double uiWorstFrameMs;

  double get uiFramesPerSecond => wallSeconds <= 0 ? 0 : uiFrames / wallSeconds;

  /// CPU seconds per minute of recording.
  double? get cpuPerMinute => cpuSeconds == null || wallSeconds <= 0
      ? null
      : cpuSeconds! / wallSeconds * 60;

  /// Audio decoded per second of final speech (1.0: each second once).
  double get decodeMultiplier => finalAudioSeconds <= 0
      ? 0
      : (finalAudioSeconds + interimAudioSeconds) / finalAudioSeconds;

  /// Share of the recording the UI isolate spent on audio frames.
  double get frameWorkShare =>
      wallSeconds <= 0 ? 0 : frameWorkMs / 1000 / wallSeconds;

  Map<String, Object?> toJson() => {
    'wallSeconds': wallSeconds.round(),
    'cpuSeconds': cpuSeconds?.toStringAsFixed(1),
    'cpuPerMinute': cpuPerMinute?.toStringAsFixed(2),
    'frames': frameCount,
    'frameWorkSharePct': (frameWorkShare * 100).toStringAsFixed(2),
    'frameWorkMaxMs': frameWorkMaxMs.toStringAsFixed(1),
    'slowFrames': slowFrameCount,
    'echoSegments': echoCount,
    'echoAudioSeconds': echoAudioSeconds.toStringAsFixed(1),
    'loopLagP95Ms': loopLagP95Ms,
    'loopLagMaxMs': loopLagMaxMs,
    'finals': finalCount,
    'finalAudioSeconds': finalAudioSeconds.toStringAsFixed(1),
    'finalDecodeSeconds': finalDecodeSeconds.toStringAsFixed(1),
    'interims': interimCount,
    'interimAudioSeconds': interimAudioSeconds.toStringAsFixed(1),
    'interimDecodeSeconds': interimDecodeSeconds.toStringAsFixed(1),
    'decodeMultiplier': decodeMultiplier.toStringAsFixed(2),
    'textLatencyP50Ms': textLatencyP50Ms,
    'textLatencyP95Ms': textLatencyP95Ms,
    'uiFps': uiFramesPerSecond.toStringAsFixed(1),
    'uiBuildMsPerFrame': uiFrames == 0
        ? '0'
        : (uiBuildMs / uiFrames).toStringAsFixed(2),
    'uiRasterMsPerFrame': uiFrames == 0
        ? '0'
        : (uiRasterMs / uiFrames).toStringAsFixed(2),
    'uiWorstFrameMs': uiWorstFrameMs.toStringAsFixed(1),
  };

  @override
  String toString() =>
      toJson().entries.map((e) => '${e.key}=${e.value}').join(' ');
}

/// Collects a [PerformanceReport] over one recording.
class PerformanceMonitor {
  PerformanceMonitor({this.loopProbe = const Duration(milliseconds: 100)});

  /// How often the event-loop probe fires while running.
  final Duration loopProbe;

  final Stopwatch _wall = Stopwatch();
  double? _cpuAtStart;
  Timer? _probe;
  int _probeExpectedUs = 0;

  int _frames = 0;
  int _frameWorkUs = 0;
  int _frameWorkMaxUs = 0;
  int _slowFrames = 0;
  int _echoes = 0;
  int _echoAudioMs = 0;

  /// A frame's handling over this blocks a whole 60 Hz display frame.
  static const int slowFrameMs = 16;
  final List<int> _lags = [];
  int _finals = 0;
  int _finalAudioMs = 0;
  int _finalDecodeMs = 0;
  int _interims = 0;
  int _interimAudioMs = 0;
  int _interimDecodeMs = 0;
  final List<int> _textLatencies = [];
  int _uiFrames = 0;
  int _uiBuildUs = 0;
  int _uiRasterUs = 0;
  int _uiWorstUs = 0;
  TimingsCallback? _timings;

  bool get isRunning => _wall.isRunning;

  void begin() {
    _frames = 0;
    _frameWorkUs = 0;
    _frameWorkMaxUs = 0;
    _slowFrames = 0;
    _echoes = 0;
    _echoAudioMs = 0;
    _lags.clear();
    _finals = 0;
    _finalAudioMs = 0;
    _finalDecodeMs = 0;
    _interims = 0;
    _interimAudioMs = 0;
    _interimDecodeMs = 0;
    _textLatencies.clear();
    _uiFrames = 0;
    _uiBuildUs = 0;
    _uiRasterUs = 0;
    _uiWorstUs = 0;
    _watchFrames();
    _cpuAtStart = ProcessCpuTime.seconds();
    _wall
      ..reset()
      ..start();
    _probe?.cancel();
    final clock = Stopwatch()..start();
    _probeExpectedUs = loopProbe.inMicroseconds;
    _probe = Timer.periodic(loopProbe, (_) {
      final now = clock.elapsedMicroseconds;
      _lags.add(math.max(0, (now - _probeExpectedUs) ~/ 1000));
      _probeExpectedUs = now + loopProbe.inMicroseconds;
      // Keep the last ~10 minutes of probes.
      if (_lags.length > 6000) _lags.removeRange(0, 1000);
    });
  }

  /// Frames the app drew, from the engine's frame timings (not in plain
  /// Dart tests).
  void _watchFrames() {
    _unwatchFrames();
    try {
      final binding = SchedulerBinding.instance;
      void onTimings(List<FrameTiming> timings) {
        for (final t in timings) {
          final build = t.buildDuration.inMicroseconds;
          final raster = t.rasterDuration.inMicroseconds;
          _uiFrames++;
          _uiBuildUs += build;
          _uiRasterUs += raster;
          if (build + raster > _uiWorstUs) _uiWorstUs = build + raster;
        }
      }

      binding.addTimingsCallback(onTimings);
      _timings = onTimings;
    } catch (_) {
      // No Flutter binding (a plain Dart test).
    }
  }

  void _unwatchFrames() {
    final t = _timings;
    if (t == null) return;
    try {
      SchedulerBinding.instance.removeTimingsCallback(t);
    } catch (_) {}
    _timings = null;
  }

  /// Stops collecting and returns the report.
  PerformanceReport end() {
    final report = snapshot();
    _unwatchFrames();
    _probe?.cancel();
    _probe = null;
    _wall.stop();
    return report;
  }

  /// A mic segment that was echo, of [audioMs], skipped.
  void recordEcho(int audioMs) {
    _echoes++;
    _echoAudioMs += audioMs;
  }

  void recordFrameWork(int microseconds) {
    _frames++;
    _frameWorkUs += microseconds;
    if (microseconds > _frameWorkMaxUs) _frameWorkMaxUs = microseconds;
    if (microseconds > slowFrameMs * 1000) _slowFrames++;
  }

  void recordDecode({
    required bool interim,
    required int audioMs,
    required int decodeMs,
  }) {
    if (interim) {
      _interims++;
      _interimAudioMs += audioMs;
      _interimDecodeMs += decodeMs;
    } else {
      _finals++;
      _finalAudioMs += audioMs;
      _finalDecodeMs += decodeMs;
    }
  }

  void recordTextLatency(int milliseconds) {
    _textLatencies.add(math.max(0, milliseconds));
    if (_textLatencies.length > 5000) _textLatencies.removeRange(0, 1000);
  }

  static int _percentile(List<int> values, double p) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    return sorted[math.min(sorted.length - 1, (sorted.length * p).floor())];
  }

  PerformanceReport snapshot() {
    final cpuNow = ProcessCpuTime.seconds();
    return PerformanceReport(
      wallSeconds: _wall.elapsedMilliseconds / 1000,
      cpuSeconds: cpuNow == null || _cpuAtStart == null
          ? null
          : cpuNow - _cpuAtStart!,
      frameCount: _frames,
      frameWorkMs: _frameWorkUs / 1000,
      frameWorkMaxMs: _frameWorkMaxUs / 1000,
      slowFrameCount: _slowFrames,
      echoCount: _echoes,
      echoAudioSeconds: _echoAudioMs / 1000,
      loopLagP95Ms: _percentile(_lags, 0.95),
      loopLagMaxMs: _lags.isEmpty ? 0 : _lags.reduce(math.max),
      finalCount: _finals,
      finalAudioSeconds: _finalAudioMs / 1000,
      finalDecodeSeconds: _finalDecodeMs / 1000,
      interimCount: _interims,
      interimAudioSeconds: _interimAudioMs / 1000,
      interimDecodeSeconds: _interimDecodeMs / 1000,
      textLatencyP50Ms: _percentile(_textLatencies, 0.5),
      textLatencyP95Ms: _percentile(_textLatencies, 0.95),
      uiFrames: _uiFrames,
      uiBuildMs: _uiBuildUs / 1000,
      uiRasterMs: _uiRasterUs / 1000,
      uiWorstFrameMs: _uiWorstUs / 1000,
    );
  }

  void dispose() {
    _unwatchFrames();
    _probe?.cancel();
    _probe = null;
  }
}
