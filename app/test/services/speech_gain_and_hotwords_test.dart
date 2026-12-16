import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/speech_gain.dart';

/// 100 ms at 16 kHz of a 200 Hz tone at [dbfs] (RMS), or silence for null.
Float32List _frame(double? dbfs, {int seed = 0}) {
  final out = Float32List(1600);
  if (dbfs != null) {
    final amp = math.pow(10, dbfs / 20) * math.sqrt2;
    for (var i = 0; i < out.length; i++) {
      out[i] = amp * math.sin(2 * math.pi * 200 * (i + seed * 1600) / 16000);
    }
  }
  return out;
}

double _rmsDb(Float32List samples) {
  var sum = 0.0;
  for (final v in samples) {
    sum += v * v;
  }
  return 20 * math.log(math.sqrt(sum / samples.length)) / math.ln10;
}

void main() {
  group('Speech gain', () {
    test('raises quiet speech towards the target, slowly', () {
      final gain = SpeechGain();
      // Speech-like: loud and quiet frames alternate at -45 / -60 dBFS.
      var last = Float32List(0);
      for (var i = 0; i < 150; i++) {
        last = gain.apply(_frame(i.isEven ? -45 : -60, seed: i));
      }
      expect(gain.gainDb, closeTo(27, 1)); // -45 dBFS loud end -> -18
      expect(_rmsDb(last), greaterThan(-35));
    });

    test('the recognizer gets the frame raised as Silero hears it', () {
      final gain = SpeechGain();
      for (var i = 0; i < 60; i++) {
        final frame = _frame(i.isEven ? -45 : -60, seed: i);
        final raised = gain.apply(frame);
        final pcm = Int16List.fromList([
          for (final v in frame) (v * 32767).round(),
        ]);
        final scaled = SpeechGain.scalePcm16(
          pcm.buffer.asUint8List(),
          gain.frameGainDb,
        ).buffer.asInt16List();
        // Rounding to 16 bits first is raised too.
        final slack = 1 + math.pow(10, gain.frameGainDb / 20) / 2;
        for (var j = 0; j < frame.length; j += 97) {
          expect(scaled[j], closeTo(raised[j] * 32767, slack));
        }
      }
      expect(gain.frameGainDb, greaterThan(20));
    });

    test('never turns audio down, and never clips it', () {
      final gain = SpeechGain();
      for (var i = 0; i < 100; i++) {
        final out = gain.apply(_frame(i.isEven ? -6 : -30, seed: i));
        final peak = out.fold<double>(0, (m, v) => math.max(m, v.abs()));
        expect(peak, lessThan(1));
      }
      expect(gain.gainDb, 0);
    });

    test('holds on steady low noise and leaves silence alone', () {
      final gain = SpeechGain();
      for (var i = 0; i < 100; i++) {
        gain.apply(_frame(-70, seed: i));
      }
      expect(gain.gainDb, 0);
      final silence = _frame(null);
      expect(identical(gain.apply(silence), silence), isTrue);
    });
  });

  group('Hotwords', () {
    test(
      'glossary spellings, vocabulary and names: unique, short, no commas',
      () {
        final words = LiveTranscriptionService.hotwordsFor(
          const WorkspaceSettings(
            glossaryReplacements: {'k8s': 'Kubernetes', '非书': '飞书'},
            customVocabulary: ['gRPC', 'grpc', 'kube => Kubernetes'],
          ),
          names: ['Li Wei', 'Smith, Anna', 'x', 'A' * 50],
        );
        expect(words, ['Kubernetes', '飞书', 'gRPC', 'Li Wei', 'Smith Anna']);
      },
    );

    test('at most maxHotwords', () {
      final words = LiveTranscriptionService.hotwordsFor(
        const WorkspaceSettings(),
        names: [for (var i = 0; i < 100; i++) 'Name $i'],
      );
      expect(words, hasLength(LiveTranscriptionService.maxHotwords));
    });
  });
}
