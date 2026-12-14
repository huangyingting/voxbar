import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/audio_pipeline.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/speaker_pipeline.dart';

void main() {
  /// 100 ms at 16 kHz: a 200 Hz tone (speech to the energy gate) or
  /// digital silence.
  Uint8List frame({required bool tone}) {
    final out = ByteData(3200);
    for (var i = 0; i < 1600; i++) {
      final v = tone ? (math.sin(2 * math.pi * 200 * i / 16000) * 9000) : 0;
      out.setInt16(i * 2, v.round(), Endian.little);
    }
    return out.buffer.asUint8List();
  }

  test('a diarized channel skips long silences, keeping the lead-in', () async {
    final events = <PipelineEvent>[];
    final pipeline = AudioPipeline.start(
      channels: {
        AudioChannel.system: const PipelineChannelConfig(
          speechThreshold: 0.025,
          silenceTailMs: 700,
          maxSegmentMs: 8000,
          speechProbability: 0.5,
        ),
      },
      speakerAudio: {AudioChannel.system},
      onEvent: events.add,
    );
    // 1 s of speech, 5 s of silence, 1 s of speech.
    final plan = [
      for (var i = 0; i < 10; i++) true,
      for (var i = 0; i < 50; i++) false,
      for (var i = 0; i < 10; i++) true,
    ];
    for (final (i, tone) in plan.indexed) {
      final pcm = frame(tone: tone);
      pipeline.push(
        AudioPcmFrame(
          channel: AudioChannel.system,
          sampleRate: 16000,
          pcm16: pcm,
          rms: ChannelVadBuffer.computeRms(pcm),
          timestampMs: i * 100,
        ),
      );
    }
    await pipeline.flush();
    await pipeline.close();

    final fed = [
      for (final e in events)
        if (e is PipelineSpeakerAudio) e.samples.length,
    ];
    final skipped = [
      for (final e in events)
        if (e is PipelineSpeakerSkip) e.samples,
    ];
    // Every sample is accounted for, once.
    expect(
      fed.fold(0, (a, b) => a + b) + skipped.fold(0, (a, b) => a + b),
      plan.length * 1600,
    );
    // Speech ends at 1.7 s (after its 700 ms pause); from 2 s after that
    // the silence is skipped, except the two frames leading into the speech
    // again at 6 s: about 22 frames.
    final skippedFrames = skipped.fold(0, (a, b) => a + b) ~/ 1600;
    expect(skippedFrames, inInclusiveRange(18, 26));
    final order = [
      for (final e in events)
        if (e is PipelineSpeakerAudio)
          'a'
        else if (e is PipelineSpeakerSkip)
          's',
    ].join();
    // Fed, then skipped, then fed again from the lead-in on.
    expect(RegExp(r'^a+s+a{12,}$').hasMatch(order), isTrue, reason: order);
  });

  test('turns are placed on the diarizer timeline without skipped audio', () {
    final tracker = ChannelSpeakerTracker(
      ffi: NativeFfiEngineService(additionalSearchPaths: const []),
      directory: SpeakerDirectory(sessionId: 's', youName: 'You'),
      onUpdate: (_) {},
      diarizerModelPath: '/missing/diarizer.onnx',
    );
    tracker.addAudio(Float32List(16000)); // stream starts at sample 0
    tracker.skipAudio(16000);
    tracker.skipAudio(16000); // one 2 s gap from sample 16000
    tracker.addAudio(Float32List(16000));
    expect(tracker.streamPositionOf(8000), 8000);
    expect(tracker.streamPositionOf(16000), 16000);
    expect(tracker.streamPositionOf(30000), 16000); // inside the gap
    expect(tracker.streamPositionOf(48000), 16000);
    expect(tracker.streamPositionOf(56000), 24000);
    unawaited(tracker.finishStream());
  });
}
