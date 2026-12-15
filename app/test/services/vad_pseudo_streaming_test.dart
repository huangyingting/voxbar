import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';

/// 100 ms of a tone at [level] (0: silence), as one live frame.
AudioPcmFrame _frame(int i, double level) {
  final data = ByteData(1600 * 2);
  for (var s = 0; s < 1600; s++) {
    final v = math.sin(2 * math.pi * 300 * s / 16000) * 32767 * level;
    data.setInt16(s * 2, v.round(), Endian.little);
  }
  return AudioPcmFrame(
    channel: AudioChannel.mic,
    sampleRate: 16000,
    pcm16: data.buffer.asUint8List(),
    rms: level * 0.707,
    timestampMs: i * 100,
  );
}

ChannelVadBuffer _vad({bool realtime = true, int maxSegmentMs = 8000}) =>
    ChannelVadBuffer(
      channel: AudioChannel.mic,
      speechThreshold: 0.05,
      silenceTailMs: 700,
      maxSegmentMs: maxSegmentMs,
      realtime: realtime,
    );

void main() {
  group('Live segments (VAD pseudo-streaming)', () {
    test('after 2.5 s of speech a short pause ends the segment', () {
      final vad = _vad();
      VadSegment? seg;
      var i = 0;
      for (; i < 30; i++) {
        expect(vad.ingestFrame(_frame(i, 0.5)), isNull);
      }
      // 600 ms of silence: past the short tail (500 ms).
      for (; i < 36 && seg == null; i++) {
        seg = vad.ingestFrame(_frame(i, 0));
      }
      expect(seg, isNotNull);
      expect(seg!.reason, VadTriggerReason.settled);
      expect(seg.speechEndMs, 3000);
    });

    test('a short pause early on does not end the segment', () {
      final vad = _vad();
      for (var i = 0; i < 10; i++) {
        vad.ingestFrame(_frame(i, 0.5));
      }
      for (var i = 10; i < 13; i++) {
        expect(vad.ingestFrame(_frame(i, 0)), isNull);
      }
      expect(vad.isSpeaking, isTrue);
    });

    test('audio from before a gap in capture is not part of the speech', () {
      final vad = _vad();
      vad.ingestFrame(_frame(0, 0)); // then nothing for 3 s
      for (var i = 30; i < 40; i++) {
        vad.ingestFrame(_frame(i, 0.5));
      }
      final seg = vad.flush()!;
      expect(seg.startMs, 3000);
      expect(seg.startSample, 1600); // after the one earlier frame
    });

    test('a pause start is reported once, with the speech so far', () {
      final vad = _vad();
      for (var i = 0; i < 10; i++) {
        vad.ingestFrame(_frame(i, 0.5));
      }
      vad.ingestFrame(_frame(10, 0));
      expect(vad.takePauseOnset(), isNull); // 100 ms: not yet
      vad.ingestFrame(_frame(11, 0));
      final onset = vad.takePauseOnset()!;
      expect(onset.startMs, 0);
      expect(onset.speechEndMs, 1000);
      expect(vad.takePauseOnset(), isNull);
      // Speech again, then another pause: reported again.
      vad.ingestFrame(_frame(12, 0.5));
      vad.ingestFrame(_frame(13, 0));
      vad.ingestFrame(_frame(14, 0));
      expect(vad.takePauseOnset()!.speechEndMs, 1300);
    });

    test('at the cap it cuts where speech is weakest, and goes on', () {
      final vad = _vad(maxSegmentMs: 5000);
      VadSegment? head;
      for (var i = 0; i < 50 && head == null; i++) {
        // A dip at 4.0-4.1 s, inside the last 1.5 s.
        head = vad.ingestFrame(_frame(i, i == 40 ? 0.06 : 0.5));
      }
      expect(head, isNotNull);
      expect(head!.reason, VadTriggerReason.overflow);
      expect(head.endMs, 4100);
      expect(head.endSample, 41 * 1600);
      // The rest is the start of the next segment.
      expect(vad.isSpeaking, isTrue);
      expect(vad.activeDurationMs, 900);
      final rest = vad.flush()!;
      expect(rest.startMs, 4100);
      expect(rest.startSample, head.endSample);
    });

    test('behind on decoding, segments get longer', () {
      final vad = _vad(maxSegmentMs: 5000)..catchingUp = true;
      VadSegment? seg;
      var i = 0;
      for (; i < 90 && seg == null; i++) {
        seg = vad.ingestFrame(_frame(i, 0.5));
      }
      // At 1.5 x 5 s; with no weaker frame the cut is just before the end.
      expect(seg!.durationMs, 7400);
    });

    test('imports keep long segments', () {
      final vad = _vad(realtime: false);
      for (var i = 0; i < 30; i++) {
        vad.ingestFrame(_frame(i, 0.5));
      }
      for (var i = 30; i < 34; i++) {
        expect(vad.ingestFrame(_frame(i, 0)), isNull);
      }
      expect(vad.takePauseOnset(), isNull);
    });
  });

  group('Joining live turns', () {
    TranscriptTurn turn(String text, {bool mid = false}) => TranscriptTurn(
      id: 't',
      sessionId: 's',
      speakerId: 'sp_you',
      speakerName: 'You',
      startSeconds: 4,
      endSeconds: 9,
      text: text,
      continuesPrevious: true,
      joinsMidSentence: mid,
    );

    test('Latin text with a space; a cut sentence loses its full stop', () {
      final prev = turn('We ship on Friday.').copyWith(endSeconds: 4);
      expect(
        prev.joinedWith(turn('and test on Monday.')).text,
        'We ship on Friday. and test on Monday.',
      );
      final joined = prev.joinedWith(turn('and test on Monday.', mid: true));
      expect(joined.text, 'We ship on Friday and test on Monday.');
      expect(joined.endSeconds, 9);
      expect(joined.id, prev.id);
    });

    test('Chinese text without a space', () {
      final prev = turn('我们下周五之前。');
      expect(
        prev.joinedWith(turn('要把报价发给客户。', mid: true)).text,
        '我们下周五之前要把报价发给客户。',
      );
      expect(prev.joinedWith(turn('要把报价发给客户。')).text, '我们下周五之前。要把报价发给客户。');
    });
  });
}
