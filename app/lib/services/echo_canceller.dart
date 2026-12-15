import 'dart:math' as math;
import 'dart:typed_data';

import 'native_ffi_engine_service.dart';

/// Finds the microphone's echo of the system audio (a call played through
/// speakers), so that speech the mic only heard from the speakers isn't
/// transcribed a second time.
///
/// An adaptive filter ([AcousticEchoCanceller]) learns how the system audio
/// reaches the mic and subtracts it. Echo leaves little behind; the user's
/// own voice isn't in the system audio, so it stays at full strength, even
/// while the far end talks. The mic audio itself is left as it was (the
/// recognizer gets what the user said, unprocessed): only how much each
/// 100 ms was reduced is kept, and a segment is echo when nearly all of it
/// was reduced a lot ([isEcho]).
///
/// The channels' clocks may be apart and drift: the reference runs [leadMs]
/// ahead of the mic so echo delays from -200 to +300 ms fit the filter at
/// first; then the filter's strongest point keeps the echo in the middle,
/// and an echo the filter can't find is located by its loudness onsets.
class MicEchoCanceller {
  MicEchoCanceller(
    this._aec, {
    this.openShadow,
    this.filterMs = defaultFilterMs,
    this.targetPeakMs = defaultTargetPeakMs,
    int? initialLeadMs,
  }) : _ring = Int16List(ringMs * _perMs),
       _leadMs = initialLeadMs ?? defaultTargetPeakMs;

  final AcousticEchoCanceller _aec;

  /// Opens another canceller like [_aec], to judge again the audio heard
  /// while it learned (see [onLearned]); without it nothing is judged again.
  final AcousticEchoCanceller? Function()? openShadow;

  static const int sampleRate = 16000;
  static const int _perMs = sampleRate ~/ 1000;

  /// System audio kept, in ms.
  static const int ringMs = 32000;

  /// The echo tail the filter covers: [AcousticEchoCanceller.openAt] with
  /// [filterSamples].
  final int filterMs;
  static const int defaultFilterMs = 500;
  static const int filterSamples = defaultFilterMs * _perMs;

  /// Where the echo is kept in the filter: room for reverberation after it.
  final int targetPeakMs;
  static const int defaultTargetPeakMs = 100;

  /// Frames reduced less than this hold more than echo.
  static const double echoRemovedDb = 6;

  /// Echo alone is reduced this much over a segment (the median frame):
  /// the user speaking softly under a loud far end isn't.
  static const double echoMedianDb = 15;

  /// A frame reduced less than this with more than [voiceLeftRatio] times
  /// the mic's noise left holds a voice (echo leaves little behind).
  static const double voiceRemovedDb = 14;
  static const double voiceLeftRatio = 31.6; // 15 dB
  static const double aboveRestRatio = 6.3; // 8 dB over the median frame

  /// System audio that stops arriving for this long (in mic time) counts
  /// as silence: some platforms send nothing while nothing plays.
  static const int maxWaitMs = 400;

  /// Mic audio waiting for its reference, at most.
  static const int maxPendingMs = 3000;

  /// How far the reference runs ahead of the mic.
  int get leadMs => _leadMs;
  int _leadMs;

  final Int16List _ring;
  int _ringEnd = 0; // absolute sample index after the newest system audio
  int _lastActiveRef =
      -1 << 40; // sample index of the last audible system audio

  final List<(int, Int16List)> _pending = [];
  final Map<int, _FrameResult> _results = {};

  /// Mic audio already judged, kept to judge again once the echo path is
  /// learned ([onLearned]).
  final Map<int, Int16List> _micHistory = {};
  static const int historyMs = 28000; // within the system audio's ring
  bool _learnedSinceReset = false;

  /// Told when the filter has (re)learned the echo path and the last
  /// [historyMs] of mic audio was judged again with it: segments let
  /// through while it learned may turn out to be echo ([isEcho]).
  void Function()? onLearned;
  int _newestMicMs = 0;
  int _micAtLastSystem = 0; // the newest mic time when system audio last came

  int _framesSinceCheck = 0;
  int _framesSinceCoarse = 0;

  /// Where the filter last held the echo, once it had learned it.
  int? _learnedPeakMs;
  final List<double> _recentRemoved = [];

  // Loudness envelopes for the coarse search (10 ms steps).
  final Map<int, double> _micEnvelope = {};

  /// System audio at [timestampMs] on the recording clock (16 kHz).
  void addSystem(int timestampMs, Int16List samples) {
    final start = timestampMs * _perMs;
    final n = _ring.length;
    if (start > _ringEnd) {
      // A gap in the system audio: silence, not what was there before.
      for (var i = math.max(_ringEnd, start - n); i < start; i++) {
        _ring[i % n] = 0;
      }
    }
    for (var i = 0; i < samples.length; i++) {
      _ring[(start + i) % n] = samples[i];
      if (samples[i] > 32 || samples[i] < -32) _lastActiveRef = start + i;
    }
    _ringEnd = math.max(_ringEnd, start + samples.length);
    _micAtLastSystem = _newestMicMs;
    _drain(force: false);
  }

  /// Mic audio at [timestampMs] (16 kHz, the length a multiple of 10 ms).
  void addMic(int timestampMs, Int16List samples) {
    _pending.add((timestampMs, samples));
    _newestMicMs = math.max(_newestMicMs, timestampMs);
    final env = _envelope(samples);
    for (var k = 0; k < env.length; k++) {
      _micEnvelope[timestampMs ~/ 10 + k] = env[k];
    }
    _micEnvelope.removeWhere((slot, _) => slot < (timestampMs - 10000) ~/ 10);
    _drain(force: false);
  }

  /// Processes every waiting mic frame now (missing system audio counts as
  /// silence), e.g. before the last segments are judged.
  void flush() => _drain(force: true);

  void _drain({required bool force}) {
    while (_pending.isNotEmpty) {
      final (ts, mic) = _pending.first;
      final refStart = (ts + _leadMs) * _perMs;
      final refEnd = refStart + mic.length;
      // Wait for the reference while system audio keeps coming.
      final systemStalled = _newestMicMs - _micAtLastSystem > maxWaitMs;
      final backlog = _newestMicMs - ts > maxPendingMs;
      if (refEnd > _ringEnd && !force && !systemStalled && !backlog) return;
      _pending.removeAt(0);
      _process(ts, mic, refStart);
    }
  }

  void _process(int ts, Int16List mic, int refStart) {
    _micHistory[ts] = mic;
    _micHistory.removeWhere((t, _) => t < ts - historyMs);
    _judge(ts, mic, refStart);
    if (_converged && !_learnedSinceReset) {
      _learnedSinceReset = true;
      // Now, and twice more as the filter settles further.
      _judgeAgainAt
        ..clear()
        ..addAll([ts, ts + 15000, ts + 30000]);
    }
    if (_judgeAgainAt.isNotEmpty && ts >= _judgeAgainAt.first) {
      _judgeAgainAt.removeAt(0);
      _judgeHistoryAgain(before: ts);
      onLearned?.call();
    }
  }

  final List<int> _judgeAgainAt = [];

  /// The earlier mic audio judged again by a shadow canceller that learns
  /// the echo path on it (a first pass) and then judges it (a second): the
  /// live filter isn't disturbed, and judges as it does now.
  void _judgeHistoryAgain({required int before}) {
    final times = _micHistory.keys.where((t) => t < before).toList()..sort();
    if (times.length < 20) return;
    final shadow = openShadow?.call();
    if (shadow == null) return;
    try {
      final judged = <int, _FrameResult>{};
      for (final pass in [0, 1]) {
        for (final t in times) {
          final mic = _micHistory[t]!;
          final refStart = (t + _leadMs) * _perMs;
          if (refStart < _ringEnd - _ring.length) continue; // not kept
          final ref = _reference(refStart, mic.length);
          final out = shadow.process(mic, ref);
          if (pass == 0) continue;
          if (_lastActiveRef < refStart - filterMs * _perMs) continue;
          final micEnergy = _energy(mic);
          final left = _energy(out);
          judged[t] = _FrameResult(
            micEnergy,
            left,
            micEnergy <= 0
                ? 0.0
                : 10 * math.log(micEnergy / math.max(1, left)) / math.ln10,
          );
        }
      }
      _results.addAll(judged);
    } finally {
      shadow.close();
    }
  }

  /// [length] samples of system audio from [start] (silence where none).
  Int16List _reference(int start, int length) {
    final ref = Int16List(length);
    final n = _ring.length;
    for (var i = 0; i < length; i++) {
      final at = start + i;
      ref[i] = at < _ringEnd && at >= _ringEnd - n ? _ring[at % n] : 0;
    }
    return ref;
  }

  void _judge(int ts, Int16List mic, int refStart) {
    final micEnergy = _energy(mic);
    _results.removeWhere((t, _) => t < ts - 60000);
    _micEnergies.add(micEnergy);
    if (_micEnergies.length > 300) _micEnergies.removeAt(0);
    // No audible system audio within the filter's reach: no echo to find
    // (and no work).
    if (_lastActiveRef < refStart - filterMs * _perMs) {
      _results[ts] = _FrameResult(micEnergy, micEnergy, null);
      return;
    }
    final out = _aec.process(mic, _reference(refStart, mic.length));
    final left = _energy(out);
    final removed = micEnergy <= 0
        ? 0.0
        : 10 * math.log(micEnergy / math.max(1, left)) / math.ln10;
    _results[ts] = _FrameResult(micEnergy, left, removed);
    if (micEnergy > _soundingEnergy) {
      _recentRemoved.add(removed);
      if (_recentRemoved.length > 100) _recentRemoved.removeAt(0);
    }
    _track(ts);
  }

  /// Keeps the echo where the filter covers it.
  void _track(int ts) {
    _framesSinceCheck++;
    _framesSinceCoarse++;
    if (_framesSinceCheck >= 50) {
      _framesSinceCheck = 0;
      final peak = _aec.peak();
      if (peak != null && peak.$2 >= 0.05 && _converged) {
        final atMs = peak.$1 ~/ _perMs;
        if (!_fits(atMs)) {
          _realign(_leadMs + targetPeakMs - atMs);
          return;
        }
        _learnedPeakMs = atMs;
      }
    }
    // The filter finds nothing although the mic hears sound while the far
    // end plays: look for the echo by its loudness onsets. Soon when it had
    // the echo and lost it (a channel's clock jumped after a gap).
    final lost = _learnedPeakMs != null;
    if (_framesSinceCoarse >= (lost ? 30 : 100) &&
        _recentRemoved.length >= 30 &&
        !_converged) {
      _framesSinceCoarse = 0;
      final delay = _coarseDelayMs(ts, steps: lost ? 400 : 800);
      if (delay == null) return;
      final learned = _learnedPeakMs;
      if (learned != null && _fits(learned)) {
        // The same echo path, moved: put it back where the filter has it.
        final lead = learned - delay;
        if (lead != _leadMs) _shift(lead);
      } else if (!_fits(delay + _leadMs)) {
        // Out of the filter's reach: learning starts over.
        _realign(targetPeakMs - delay);
      }
    }
  }

  /// Moves the reference by a change in the channels' clocks, keeping what
  /// the filter learned.
  void _shift(int leadMs) {
    _leadMs = leadMs.clamp(-1500, 1800);
    onRealign?.call(_leadMs, false);
    _recentRemoved.clear();
  }

  /// Told each time the reference moves ([leadMs], and whether learning
  /// starts over): diagnostics.
  void Function(int leadMs, bool relearn)? onRealign;

  /// Whether an echo [lagMs] behind the reference is within the filter,
  /// with room for its reverberation.
  bool _fits(int lagMs) => lagMs >= 10 && lagMs <= filterMs - 80;

  bool get _converged {
    if (_recentRemoved.length < 20) return false;
    final sorted = [..._recentRemoved]..sort();
    return sorted[sorted.length ~/ 2] >= 12;
  }

  void _realign(int leadMs) {
    _leadMs = leadMs.clamp(-1500, 1800);
    _learnedPeakMs = null;
    _learnedSinceReset = false;
    _judgeAgainAt.clear();
    onRealign?.call(_leadMs, true);
    _aec.reset();
    _recentRemoved.clear();
    _framesSinceCheck = 0;
    _framesSinceCoarse = 0;
  }

  /// The echo's delay behind the system audio from loudness onsets over the
  /// last [steps] × 10 ms: the best of ±1.5 s, if it stands out.
  int? _coarseDelayMs(int nowMs, {int steps = 800}) {
    final endSlot = nowMs ~/ 10;
    final mic = Float32List(steps);
    for (var i = 0; i < steps; i++) {
      final v = _micEnvelope[endSlot - steps + i];
      if (v == null) return null;
      mic[i] = v;
    }
    final micOnsets = _onsets(mic);
    final rs = <double>[];
    double? best;
    var bestDelay = 0;
    final sys = Float32List(steps);
    for (var d = -150; d <= 150; d++) {
      // System audio d steps before the mic's window.
      final from = (endSlot - steps - d) * 10 * _perMs;
      if (from < _ringEnd - _ring.length ||
          from + steps * 10 * _perMs > _ringEnd) {
        continue;
      }
      for (var k = 0; k < steps; k++) {
        sys[k] = _stepDb(from + k * 10 * _perMs);
      }
      final r = _correlation(micOnsets, _onsets(sys));
      if (r == null) continue;
      rs.add(r);
      if (best == null || r > best) {
        best = r;
        bestDelay = d * 10;
      }
    }
    if (best == null || rs.length < 50) return null;
    final mean = rs.reduce((a, b) => a + b) / rs.length;
    var variance = 0.0;
    for (final r in rs) {
      variance += (r - mean) * (r - mean);
    }
    final sd = math.sqrt(variance / rs.length);
    if (sd <= 1e-9 || (best - mean) / sd < 6 || best < 0.4) return null;
    return bestDelay;
  }

  double _stepDb(int from) {
    var sum = 0.0;
    final n = _ring.length;
    for (var i = from; i < from + 10 * _perMs; i++) {
      final v = _ring[i % n] / 32768.0;
      sum += v * v;
    }
    final ms = sum / (10 * _perMs);
    return ms <= 1e-7 ? -70 : math.max(-70, 10 * math.log(ms) / math.ln10);
  }

  /// Whether mic speech from [startMs] to [endMs] was echo: most of it was
  /// compared with system audio, reduced by [echoMedianDb] or more (the
  /// median 100 ms with sound), nearly every 100 ms by [echoRemovedDb], and
  /// none of the rest together (300 ms of the user's voice).
  bool isEcho(int startMs, int endMs) {
    // Sound: 10 dB over the mic's own noise.
    final audible = _noiseFloor * 10;
    final frames = [
      for (final e in _results.entries)
        if (e.key >= startMs - 50 &&
            e.key < endMs &&
            e.value.micEnergy > audible)
          e,
    ]..sort((a, b) => a.key.compareTo(b.key));
    if (frames.length < 3) return false;
    final compared = [
      for (final f in frames)
        if (f.value.removedDb != null) f.value.removedDb!,
    ];
    if (compared.length < frames.length * 0.8) return false;
    var weak = 0;
    var run = 0;
    // What a voice leaves after cancelling: well above the mic's noise and
    // above what the rest of this speech left (a filter still learning
    // leaves a lot everywhere; the user's words stand out).
    final lefts = [for (final f in frames) f.value.leftEnergy]..sort();
    final loudLeft = math.max(
      _noiseFloor * voiceLeftRatio,
      lefts[lefts.length ~/ 2] * aboveRestRatio,
    );
    for (final f in frames) {
      // Sound left after cancelling that echo can't explain: little
      // removed, or not much removed and a voice's worth left (the user
      // speaking softly under a loud far end).
      final removed = f.value.removedDb;
      final left = f.value.leftEnergy;
      if (removed != null &&
          ((removed < echoRemovedDb && left > audible) ||
              (removed < voiceRemovedDb && left > loudLeft))) {
        weak++;
        run++;
        if (run >= 3) return false;
      } else {
        run = 0;
      }
    }
    compared.sort();
    return weak <= compared.length * 0.1 &&
        compared[compared.length ~/ 2] >= echoMedianDb;
  }

  /// Per-frame results from [startMs] to [endMs] (diagnostics, tests).
  List<(int, double, double?, double)> framesBetween(int startMs, int endMs) =>
      [
        for (final e in _results.entries)
          if (e.key >= startMs && e.key < endMs)
            (e.key, e.value.micEnergy, e.value.removedDb, e.value.leftEnergy),
      ]..sort((a, b) => a.$1.compareTo(b.$1));

  /// The mic's own noise (energy), for diagnostics and tests.
  double get noiseFloor => _noiseFloor;

  void close() => _aec.close();

  /// A 100 ms frame loud enough to track the echo path with: RMS over
  /// about -40 dBFS.
  static const double _soundingEnergy = 1e5;

  final List<double> _micEnergies = []; // the last 30 s of mic frames

  /// The mic's own noise: its quietest frames lately.
  double get _noiseFloor {
    if (_micEnergies.isEmpty) return 1;
    final sorted = [..._micEnergies]..sort();
    return math.max(1, sorted[(sorted.length * 0.05).floor()]);
  }

  static double _energy(Int16List x) {
    var sum = 0.0;
    for (final v in x) {
      sum += v * v.toDouble();
    }
    return x.isEmpty ? 0 : sum / x.length;
  }

  static Float32List _envelope(Int16List x) {
    final per = 10 * _perMs;
    final out = Float32List(x.length ~/ per);
    for (var k = 0; k < out.length; k++) {
      var sum = 0.0;
      for (var i = k * per; i < (k + 1) * per; i++) {
        final v = x[i] / 32768.0;
        sum += v * v;
      }
      final ms = sum / per;
      out[k] = ms <= 1e-7 ? -70 : math.max(-70, 10 * math.log(ms) / math.ln10);
    }
    return out;
  }

  static Float32List _onsets(Float32List env) {
    final out = Float32List(env.length);
    for (var i = 2; i < env.length; i++) {
      out[i] = math.max(0, env[i] - env[i - 2]);
    }
    return out;
  }

  static double? _correlation(Float32List a, Float32List b) {
    final n = a.length;
    var ma = 0.0, mb = 0.0;
    for (var i = 0; i < n; i++) {
      ma += a[i];
      mb += b[i];
    }
    ma /= n;
    mb /= n;
    var cov = 0.0, va = 0.0, vb = 0.0;
    for (var i = 0; i < n; i++) {
      final x = a[i] - ma, y = b[i] - mb;
      cov += x * y;
      va += x * x;
      vb += y * y;
    }
    if (va <= 1e-6 || vb <= 1e-6) return null;
    return cov / math.sqrt(va * vb);
  }
}

class _FrameResult {
  const _FrameResult(this.micEnergy, this.leftEnergy, this.removedDb);
  final double micEnergy;

  /// What cancelling left (the mic's energy when it didn't run).
  final double leftEnergy;

  /// The mic's energy over what cancelling left, in dB; null when there was
  /// no system audio to compare with.
  final double? removedDb;
}
