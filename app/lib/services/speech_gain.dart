import 'dart:math' as math;
import 'dart:typed_data';

/// Brings quiet speech up to a level speech detection and recognition
/// handle well, one 100 ms frame at a time, for one channel.
///
/// A meeting recorded across the room arrives 15-30 dB under close speech
/// (AliMeeting far field: speech at -37 dBFS; AMI's table microphone:
/// -49 dBFS), and then Silero misses much of it. The gain brings the loud
/// end of the last [windowFrames] frames (its [loudPercentile]) to
/// [targetDbfs], up to [maxGainDb]; it never turns audio down. It rises
/// slowly and falls at once, never clips a frame, and holds while the audio
/// has no dynamics (steady noise, silence), which it would only make
/// louder.
///
/// Speech detection and the recognizer hear it; speaker separation was
/// more confused by it (meeting evaluation,
/// `test/eval/meeting_eval_test.dart`) and hears the audio as recorded, as
/// do the echo and noise detectors and the recording.
class SpeechGain {
  SpeechGain({
    this.targetDbfs = -18,
    this.maxGainDb = 30,
    this.windowFrames = 100,
    this.loudPercentile = 0.9,
    this.riseDbPerFrame = 0.5,
  });

  final double targetDbfs;
  final double maxGainDb;
  final int windowFrames;
  final double loudPercentile;
  final double riseDbPerFrame;

  /// Below this the loud and the quiet frames are one level: no speech in
  /// it worth raising.
  static const double minDynamicsDb = 6;

  final List<double> _levels = [];
  double _gainDb = 0;

  /// The gain wanted for the frames, in dB.
  double get gainDb => _gainDb;

  /// The gain applied to the last frame (at most [gainDb], less where it
  /// would clip), in dB; 0 for none.
  double get frameGainDb => _frameGainDb;
  double _frameGainDb = 0;

  /// [samples] (-1..1) with the gain applied: the same list when there is
  /// none.
  Float32List apply(Float32List samples) {
    _frameGainDb = 0;
    if (samples.isEmpty) return samples;
    var sum = 0.0;
    var peak = 0.0;
    for (final s in samples) {
      sum += s * s;
      final a = s.abs();
      if (a > peak) peak = a;
    }
    final rms = math.sqrt(sum / samples.length);
    // Digital silence (a muted mic, nothing playing) says nothing of level.
    if (rms > 1e-5) {
      _levels.add(20 * math.log(rms) / math.ln10);
      if (_levels.length > windowFrames) _levels.removeAt(0);
    }
    _updateGain();
    // The frame's peak at most just under full scale.
    final peakDb = peak == 0 ? -120.0 : 20 * math.log(peak) / math.ln10;
    final frameGainDb = math.min(_gainDb, -0.1 - peakDb);
    if (frameGainDb <= 0.05) return samples;
    _frameGainDb = frameGainDb;
    final factor = math.pow(10, frameGainDb / 20).toDouble();
    final out = Float32List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      out[i] = samples[i] * factor;
    }
    return out;
  }

  /// [pcm16] (little-endian 16-bit samples) raised by [db]: the same bytes
  /// for none.
  static Uint8List scalePcm16(Uint8List pcm16, double db) {
    if (db <= 0) return pcm16;
    final aligned = pcm16.offsetInBytes.isEven
        ? pcm16
        : Uint8List.fromList(pcm16);
    final samples = aligned.buffer.asInt16List(
      aligned.offsetInBytes,
      aligned.length ~/ 2,
    );
    final factor = math.pow(10, db / 20).toDouble();
    final out = Int16List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      out[i] = (samples[i] * factor).round().clamp(-32768, 32767);
    }
    return out.buffer.asUint8List();
  }

  void _updateGain() {
    if (_levels.length < 10) return;
    final sorted = List<double>.of(_levels)..sort();
    final loud = sorted[((sorted.length - 1) * loudPercentile).round()];
    final quiet = sorted[((sorted.length - 1) * 0.1).round()];
    if (loud - quiet < minDynamicsDb && loud < targetDbfs - maxGainDb / 2) {
      return; // steady noise or near-silence: hold
    }
    final want = (targetDbfs - loud).clamp(0.0, maxGainDb);
    _gainDb = want > _gainDb ? math.min(want, _gainDb + riseDbPerFrame) : want;
  }
}
