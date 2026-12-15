import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/audio_pipeline.dart';
import 'package:voxbar/services/live_transcription_service.dart';

/// In a noisy place the mic's speech detection hears the audio denoised
/// (DPDFNet): speech is found and the noise between it isn't, while the
/// recognizer still gets the audio as recorded.
void main() {
  final env = Platform.environment;
  final nativeDir =
      env['VOXBAR_NATIVE_LIB_DIR'] ?? '${Directory.current.path}/build/native';
  final shim = [
    '$nativeDir/libvoxbar_sherpa.so',
    '$nativeDir/voxbar_sherpa.dll',
    '$nativeDir/libvoxbar_sherpa.dylib',
  ].firstWhere((p) => File(p).existsSync(), orElse: () => '');
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
  final model =
      env['VOXBAR_DENOISER_MODEL_PATH'] ??
      '$home/.local/share/voxbar/models/dpdfnet_baseline.onnx';
  // CI (VOXBAR_REQUIRE_NATIVE=1) fails instead of skipping.
  final required = env['VOXBAR_REQUIRE_NATIVE'] == '1';
  final skip = (shim.isEmpty || !File(model).existsSync()) && !required
      ? 'needs the speech shim and the DPDFNet model'
      : null;

  group('NoisyPlaceDetector', () {
    test('a café is noisy; a quiet room with a talker is not', () {
      final random = math.Random(3);
      final quiet = NoisyPlaceDetector();
      // A quiet room (-66 dBFS); someone talks on, pausing a little.
      for (var i = 0; i < 300; i++) {
        final pause = i % 8 == 0;
        expect(
          quiet.add(pause ? 0.0005 : 0.02 + 0.04 * random.nextDouble()),
          isFalse,
        );
      }
      final cafe = NoisyPlaceDetector();
      var noisyAt = -1;
      // Café babble around -42 dBFS, under speech half the time.
      for (var i = 0; i < 200; i++) {
        final speech = i % 20 < 10;
        final level = speech ? 0.06 : 0.006 + 0.004 * random.nextDouble();
        if (cafe.add(level) && noisyAt < 0) noisyAt = i;
      }
      // Judged after 3 s.
      expect(noisyAt, NoisyPlaceDetector.minFrames - 1);
      // Out into a quiet street: quiet again once a tenth of 15 s is.
      var quietAt = -1;
      for (var i = 0; i < 100; i++) {
        if (!cafe.add(0.0008) && quietAt < 0) quietAt = i;
      }
      expect(quietAt, NoisyPlaceDetector.windowFrames ~/ 10);
    });
  });

  test('without its model the mic is heard as recorded', () {
    var opened = 0;
    final changes = <bool>[];
    final denoiser = MicDenoiser(
      MicDenoise.on,
      open: () {
        opened++;
        return null;
      },
      onChange: changes.add,
    );
    final pcm = Uint8List(3200);
    for (var i = 0; i < 5; i++) {
      final heard = denoiser.heard(
        AudioPcmFrame(
          channel: AudioChannel.mic,
          sampleRate: 16000,
          pcm16: pcm,
          rms: 0.01,
          timestampMs: i * 100,
        ),
        Float32List(1600),
      );
      expect(heard, isNull);
    }
    // Tried once, not on every frame.
    expect(opened, 1);
    expect(changes, isEmpty);
  });

  Float32List clip(String name) {
    final pcm = WavCodec.decodeWavTo16kMono(
      File('test/fixtures/audio/$name').readAsBytesSync(),
    ).pcm16;
    final data = ByteData.sublistView(pcm);
    return Float32List.fromList([
      for (var i = 0; i < pcm.length ~/ 2; i++)
        data.getInt16(i * 2, Endian.little) / 32768.0,
    ]);
  }

  double rms(Float32List x) =>
      math.sqrt(x.fold(0.0, (s, v) => s + v * v) / math.max(1, x.length));

  /// Two people's speech at -26 dBFS in a cafeteria [snrDb] under it (DEMAND
  /// PCAFETER): 4 s of noise, speech, 4 s of noise, speech, 4 s of noise.
  /// Returns the audio and the speech spans (ms).
  (Uint8List, List<(int, int)>) cafe(
    double snrDb, {
    List<String> talk = const ['en.wav', 'en_jfk.wav'],
  }) {
    final speech = [for (final t in talk) clip(t)];
    final noise = clip('noise_cafeteria.wav');
    final out = <double>[];
    final spans = <(int, int)>[];
    void pause() => out.addAll(List.filled(4 * 16000, 0));
    pause();
    for (final s in speech) {
      final gain = math.pow(10, -26 / 20) / rms(s);
      spans.add((out.length ~/ 16, (out.length + s.length) ~/ 16));
      out.addAll(s.map((v) => v * gain));
      pause();
    }
    final noiseGain = math.pow(10, (-26 - snrDb) / 20) / rms(noise);
    final pcm = ByteData(out.length * 2);
    for (var i = 0; i < out.length; i++) {
      final v = out[i] + noise[i % noise.length] * noiseGain;
      pcm.setInt16(i * 2, (v.clamp(-1.0, 1.0) * 32767).round(), Endian.little);
    }
    return (pcm.buffer.asUint8List(), spans);
  }

  Future<(List<VadSegment>, List<PipelineEvent>)> detect(
    Uint8List audio, {
    required MicDenoise denoise,
  }) async {
    final events = <PipelineEvent>[];
    final segments = <VadSegment>[];
    final pipeline = AudioPipeline.start(
      channels: {
        AudioChannel.mic: const PipelineChannelConfig(
          speechThreshold: 0.015,
          silenceTailMs: 1100,
          maxSegmentMs: 8000,
          speechProbability: 0.5,
        ),
      },
      shimPath: shim,
      sileroModelPath: 'assets/models/silero_vad.onnx',
      denoiserModelPath: model,
      denoise: denoise,
      onEvent: (e) {
        events.add(e);
        if (e is PipelineSegment) segments.add(e.segment);
      },
    );
    for (var i = 0; i + 3200 <= audio.length; i += 3200) {
      final pcm = Uint8List.sublistView(audio, i, i + 3200);
      pipeline.push(
        AudioPcmFrame(
          channel: AudioChannel.mic,
          sampleRate: 16000,
          pcm16: pcm,
          rms: ChannelVadBuffer.computeRms(pcm),
          timestampMs: i ~/ 32,
        ),
      );
    }
    segments.addAll(await pipeline.flush());
    await pipeline.close();
    return (segments, events);
  }

  /// Segments mostly outside [spans] and not right after them (noise taken
  /// for speech), and spans half covered by segments.
  (int, int) score(List<VadSegment> segments, List<(int, int)> spans) {
    var noise = 0;
    final covered = List.filled(spans.length, 0);
    for (final s in segments) {
      var overlap = 0;
      for (final (i, (a, b)) in spans.indexed) {
        final o = math
            .max(0, math.min(b, s.endMs) - math.max(a, s.startMs))
            .toInt();
        overlap += o;
        covered[i] += o;
      }
      final tail = spans.any(
        (p) => s.startMs >= p.$2 && s.startMs < p.$2 + 500,
      );
      if (overlap < (s.endMs - s.startMs) * 0.2 && !tail) noise++;
    }
    final found = [
      for (final (i, (a, b)) in spans.indexed)
        if (covered[i] >= (b - a) * 0.5) i,
    ];
    return (noise, found.length);
  }

  test(
    'in a cafeteria speech is found in the denoised mic, and recognized '
    'as recorded',
    () async {
      final (audio, spans) = cafe(5);
      final (raw, _) = await detect(audio, denoise: MicDenoise.off);
      final (segments, events) = await detect(audio, denoise: MicDenoise.auto);
      final (rawNoise, rawFound) = score(raw, spans);
      final (noise, found) = score(segments, spans);

      int sentMs(List<VadSegment> s) =>
          s.fold(0, (n, x) => n + x.endMs - x.startMs);
      // ignore: avoid_print
      print(
        '[noisy] as recorded: ${raw.length} segments, $rawNoise of noise, '
        '$rawFound/2 spoken found, ${sentMs(raw)} ms sent; denoised: '
        '${segments.length} segments, $noise of noise, $found/2 found, '
        '${sentMs(segments)} ms sent',
      );
      expect(events.whereType<PipelineNoisyPlace>().map((e) => e.noisy), [
        true,
      ]);
      expect(found, 2);
      expect(noise, lessThan(rawNoise));
      // 18 s spoken: less of the café goes to the recognizer.
      expect(sentMs(segments), lessThan(sentMs(raw) * 0.8));
      // The segments hold the audio as recorded, not denoised.
      for (final s in segments) {
        expect(
          s.pcm16,
          Uint8List.sublistView(audio, s.startSample * 2, s.endSample * 2),
        );
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'in a quiet room the mic is not denoised',
    () async {
      // Clean recordings (JFK's has hiss of its own, at -50 dBFS here).
      final (audio, spans) = cafe(45, talk: ['en.wav', 'zh.wav']);
      final (segments, events) = await detect(audio, denoise: MicDenoise.auto);
      expect(events.whereType<PipelineNoisyPlace>(), isEmpty);
      expect(score(segments, spans), (0, 2));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
