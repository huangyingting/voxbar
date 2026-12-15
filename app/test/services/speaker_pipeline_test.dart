import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/speaker_pipeline.dart';

List<double> _unit(List<double> v) {
  final n = math.sqrt(v.fold<double>(0, (s, x) => s + x * x));
  return [for (final x in v) x / n];
}

Uint8List _tone(int ms, {double amplitude = 0.4}) {
  final n = 16 * ms;
  final data = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    final v = (math.sin(2 * math.pi * 220 * i / 16000) * amplitude * 32767)
        .round();
    data.setInt16(i * 2, v, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// Counts voiceprints instead of computing them.
class _CountingEngine extends NativeFfiEngineService {
  final List<int> lengths = [];

  @override
  Future<Float32List?> speakerEmbedding({
    required String modelPath,
    required Float32List samples,
  }) async {
    lengths.add(samples.length);
    return Float32List.fromList(_unit([1, lengths.length.toDouble(), 0]));
  }
}

void main() {
  group('Voiceprints', () {
    test('come from at most the middle 3 s of a turn', () {
      final audio = Float32List.fromList([
        for (var i = 0; i < 5 * speechSampleRate; i++) i.toDouble(),
      ]);
      final part = voiceprintAudio(audio);
      expect(part.length, maxVoiceprintSamples);
      expect(part.first, speechSampleRate.toDouble());
      final short = Float32List(speechSampleRate);
      expect(identical(voiceprintAudio(short), short), isTrue);
    });

    test('stop after enough of one speaker', () async {
      final engine = _CountingEngine();
      final directory = SpeakerDirectory(sessionId: 's', youName: 'You');
      final tracker = ChannelSpeakerTracker(
        ffi: engine,
        directory: directory,
        onUpdate: (_) {},
        embeddingModelPath: 'wespeaker.onnx',
        fixedSpeaker: directory.you,
      );
      for (var i = 0; i < voiceprintsPerSpeaker + 5; i++) {
        tracker.track(
          turnId: 't$i',
          provisional: directory.you,
          start: 0,
          end: 1,
          audio: Float32List(5 * speechSampleRate),
        );
        await tracker.finishStream();
      }
      expect(engine.lengths, hasLength(voiceprintsPerSpeaker));
      expect(engine.lengths.toSet(), {maxVoiceprintSamples});
      engine.dispose();
    });
  });

  group('Diarizer choice', () {
    bool all(String _) => true;

    test(
      'automatic mode: Sortformer up to 4 speakers, Nemotron 3 for more',
      () {
        expect(
          pickDiarizerModel(
            choice: 'auto',
            speakerMode: 'normal',
            isInstalled: all,
          ),
          sortformer4ModelId,
        );
        expect(
          pickDiarizerModel(
            choice: 'auto',
            speakerMode: 'large',
            isInstalled: all,
          ),
          nemotronModelId,
        );
      },
    );

    test('Sortformer picks the 8-speaker model for large meetings', () {
      expect(
        pickDiarizerModel(
          choice: 'sortformer',
          speakerMode: 'large',
          isInstalled: all,
        ),
        sortformer8ModelId,
      );
      expect(
        pickDiarizerModel(
          choice: 'nemotron3',
          speakerMode: 'normal',
          isInstalled: all,
        ),
        nemotronModelId,
      );
    });

    test('falls back to any installed diarizer, none for solo sessions', () {
      expect(
        pickDiarizerModel(
          choice: 'nemotron3',
          speakerMode: 'normal',
          isInstalled: (id) => id == sortformer4ModelId,
        ),
        sortformer4ModelId,
      );
      expect(
        pickDiarizerModel(
          choice: 'auto',
          speakerMode: 'normal',
          isInstalled: (id) => id == sortformer8ModelId,
        ),
        sortformer8ModelId,
      );
      expect(
        pickDiarizerModel(
          choice: 'auto',
          speakerMode: 'solo',
          isInstalled: all,
        ),
        isNull,
      );
      expect(
        pickDiarizerModel(
          choice: 'auto',
          speakerMode: 'normal',
          isInstalled: (_) => false,
        ),
        isNull,
      );
    });
  });

  group('Voiceprints', () {
    test('merge keeps a normalized weighted mean and round-trips JSON', () {
      final a = Voiceprint(name: 'Alice', vector: _unit([1, 0, 0]));
      final merged = a.merge(_unit([0, 1, 0]), weight: 1);
      expect(merged.count, 2);
      expect(merged.vector[0], closeTo(math.sqrt(0.5), 1e-9));
      expect(merged.vector[1], closeTo(math.sqrt(0.5), 1e-9));
      final back = Voiceprint.fromJson(merged.toJson());
      expect(back.name, 'Alice');
      expect(back.count, 2);
      expect(back.vector[0], closeTo(merged.vector[0], 1e-5));
    });

    test('session speakers persist their voiceprint', () {
      const speaker = SessionSpeaker(
        id: 'sp_speaker_1',
        name: 'Speaker 1',
        colorHex: '#2563EB',
        voiceprint: [0.6, 0.8],
      );
      final back = SessionSpeaker.fromJson(speaker.toJson());
      expect(back.voiceprint, [0.6, 0.8]);
      expect(
        SessionSpeaker.fromJson(
          const SessionSpeaker(id: 'a', name: 'A', colorHex: '#000').toJson(),
        ).voiceprint,
        isEmpty,
      );
    });

    test('directory recognizes saved people and the user', () {
      final directory = SpeakerDirectory(
        sessionId: 's',
        youName: 'You',
        savedVoices: [
          Voiceprint(
            name: 'Alice',
            vector: _unit([1, 0.1, 0]),
            contactId: 'c1',
          ),
          Voiceprint(name: 'me', vector: _unit([0, 0, 1]), isYou: true),
        ],
      );
      final alice = directory.identify(_unit([0.9, 0.2, 0]));
      expect(alice?.name, 'Alice');
      expect(alice?.contactId, 'c1');
      expect(
        directory.identify(_unit([0, 0.1, 1]))?.id,
        SpeakerDirectory.youId,
      );
      expect(directory.identify(_unit([0, 1, 0])), isNull);
      // A voice already mapped to another speaker slot is not reused.
      expect(
        directory.identify(_unit([0.9, 0.2, 0]), exclude: {alice!.id}),
        isNull,
      );
    });

    test('new speakers continue the numbering of a resumed session', () {
      final directory = SpeakerDirectory(
        sessionId: 's',
        youName: 'You',
        existing: [SessionVoice(id: 'sp_speaker_2', name: 'Speaker 2')],
      );
      expect(directory.newSpeaker().name, 'Speaker 3');
    });
  });

  group('Live segmenting', () {
    /// Speaks for [speechMs], then pauses for [pauseMs]; returns whether
    /// the pause ended the segment.
    bool pauseEnds(int speechMs, int pauseMs) {
      final vad = ChannelVadBuffer(
        channel: AudioChannel.mic,
        speechThreshold: 0.02,
        silenceTailMs: 1100,
        maxSegmentMs: 14000,
      );
      var ts = 0;
      VadSegment? segment;
      for (final pcm in [
        ...List.generate(speechMs ~/ 100, (_) => _tone(100)),
        ...List.generate(pauseMs ~/ 100, (_) => _tone(100, amplitude: 0)),
      ]) {
        segment ??= vad.ingestFrame(
          AudioPcmFrame(
            channel: AudioChannel.mic,
            sampleRate: 16000,
            pcm16: pcm,
            rms: ChannelVadBuffer.computeRms(pcm),
            timestampMs: ts,
          ),
        );
        ts += 100;
      }
      return segment != null;
    }

    test('a short phrase waits for the full pause', () {
      expect(pauseEnds(2000, 700), isFalse);
      expect(pauseEnds(2000, 1200), isTrue);
    });

    test('the longer someone talks, the shorter the pause that cuts', () {
      expect(pauseEnds(5000, 700), isTrue);
      expect(pauseEnds(5000, 400), isFalse);
      expect(pauseEnds(9000, 300), isTrue);
    });
  });

  test('VAD segments carry their 16 kHz sample range', () {
    final vad = ChannelVadBuffer(
      channel: AudioChannel.system,
      speechThreshold: 0.02,
      silenceTailMs: 300,
      minSegmentMs: 200,
    );
    var ts = 0;
    VadSegment? segment;
    AudioPcmFrame frame(Uint8List pcm) => AudioPcmFrame(
      channel: AudioChannel.system,
      sampleRate: 16000,
      pcm16: pcm,
      rms: ChannelVadBuffer.computeRms(pcm),
      timestampMs: ts,
    );
    for (final pcm in [
      ...List.generate(5, (_) => _tone(100, amplitude: 0)),
      ...List.generate(6, (_) => _tone(100)),
      ...List.generate(5, (_) => _tone(100, amplitude: 0)),
    ]) {
      segment ??= vad.ingestFrame(frame(pcm));
      ts += 100;
    }
    expect(segment, isNotNull);
    // Two frames of pre-roll before the speech that starts at 500 ms.
    expect(segment!.startSample, 300 * 16);
    expect(segment.endSample, greaterThanOrEqualTo(1100 * 16));
    expect(segment.pcm16.length ~/ 2, segment.endSample - segment.startSample);
  });
}
