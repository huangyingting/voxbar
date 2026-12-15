@Tags(['eval'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/audio_pipeline.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/speaker_pipeline.dart';

/// Speech in noise (DEMAND environments mixed with FLEURS at 0-20 dB SNR,
/// made by /tmp/noise_eval/scripts/make_mixtures.py): live segmentation and
/// recognition as they are, with the noisy preset, on denoised audio, and
/// with denoised audio only deciding where speech is. Prints one CSV line
/// per run: CER, audio sent to the recognizer, segments of noise alone and
/// the text made up from them, clips missed. The app-* conditions run what
/// the app does live ([MicDenoiser], streaming): app-auto denoises for
/// speech detection where [NoisyPlaceDetector] finds it noisy, app-on
/// always; the last column is the denoiser's CPU time per second of audio.
///
///   VOXBAR_BENCH=1 VOXBAR_NOISE_DIR=/tmp/noise_eval/data \
///   [VOXBAR_NOISE_ENGINES=sensevoice,cohere] [VOXBAR_NOISE_FILTER=STRAFFIC_5] \
///   [VOXBAR_NOISE_LANGS=zh,en] [VOXBAR_DENOISER_MODEL=dpdfnet2.onnx] \
///   flutter test test/noise_eval_test.dart
const _denoisers = ['rnnoise', 'gtcrn', 'dpdfnet'];

String _normalize(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s\p{P}]+', unicode: true), '');

int _editDistance(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      cur[j] = math.min(
        math.min(cur[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
    }
    prev = cur;
  }
  return prev[b.length];
}

void main() {
  final env = Platform.environment;
  final home = env['HOME'] ?? '';
  final nativeDir = '${Directory.current.path}/build/native';
  final dataDir = env['VOXBAR_NOISE_DIR'] ?? '/tmp/noise_eval/data';
  final models = <String, String>{
    'sensevoice': '$home/.local/share/voxbar/models/sensevoice-small-int8',
    'cohere':
        '$home/.local/share/voxbar/models/cohere-transcribe-2-nano-q5_k.gguf',
  };
  final engines = (env['VOXBAR_NOISE_ENGINES'] ?? 'sensevoice').split(',');
  final filter = env['VOXBAR_NOISE_FILTER'];
  final langs = (env['VOXBAR_NOISE_LANGS'] ?? 'zh,en').split(',');
  final denoiserModel =
      env['VOXBAR_DENOISER_MODEL'] ?? '/tmp/denoise_models/dpdfnet2.onnx';
  final conditionFilter = env['VOXBAR_NOISE_CONDITIONS']?.split(',');
  final skip = env['VOXBAR_BENCH'] != '1'
      ? 'set VOXBAR_BENCH=1 to run'
      : !Directory(dataDir).existsSync()
      ? 'no noise data in $dataDir'
      : null;

  test(
    'speech in noise',
    () async {
      final ffi = NativeFfiEngineService(
        additionalSearchPaths: [nativeDir],
        diagnostics: DiagnosticsService(enableFileLogging: false),
      );
      await ffi.probeAllEnginesAsync();
      // ignore: avoid_print
      print(
        '[noise] lang,mix,engine,condition,cer,decodedSec,segments,'
        'falseSeg,falseSec,madeUpChars,missedClips,denoiseRtf',
      );
      for (final lang in langs) {
        final meta = jsonDecode(
          File('$dataDir/$lang/meta.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        final ref = _normalize((meta['texts'] as List).join());
        final spans = [
          for (final s in meta['spans'] as List)
            ((s as List)[0] as int, s[1] as int),
        ];
        final mixes =
            Directory('$dataDir/$lang')
                .listSync()
                .whereType<Directory>()
                .map((d) => d.uri.pathSegments[d.uri.pathSegments.length - 2])
                .where((m) => filter == null || m.contains(filter))
                .toList()
              ..sort();
        for (final mix in mixes) {
          Uint8List load(String name) {
            final f = File('$dataDir/$lang/$mix/$name.wav');
            return f.existsSync()
                ? WavCodec.decodeWavTo16kMono(f.readAsBytesSync()).pcm16
                : Uint8List(0);
          }

          final noisy = load('noisy');
          final normal = VadPreset.of('normal');
          final conditions =
              <(String, Uint8List, Uint8List, VadPreset, MicDenoise?)>[
                ('raw', noisy, noisy, normal, null),
                if (File(denoiserModel).existsSync()) ...[
                  ('app-auto', noisy, noisy, normal, MicDenoise.auto),
                  ('app-on', noisy, noisy, normal, MicDenoise.on),
                  (
                    'app-on-noisyPreset',
                    noisy,
                    noisy,
                    VadPreset.of('noisy'),
                    MicDenoise.on,
                  ),
                ],
                if (mix != 'clean') ...[
                  (
                    'raw-noisyPreset',
                    noisy,
                    noisy,
                    VadPreset.of('noisy'),
                    null,
                  ),
                  for (final d in _denoisers) ...[
                    ('$d-full', load(d), load(d), normal, null),
                    ('$d-vad', load(d), noisy, normal, null),
                  ],
                ],
              ];
          for (final engine in engines) {
            if (FileSystemEntity.typeSync(models[engine]!) ==
                FileSystemEntityType.notFound) {
              continue;
            }
            for (final (name, vadAudio, asrAudio, preset, denoise)
                in conditions) {
              if (vadAudio.isEmpty || asrAudio.isEmpty) continue;
              if (conditionFilter != null && !conditionFilter.contains(name)) {
                continue;
              }
              final r = await _run(
                ffi,
                engine,
                models[engine]!,
                vadAudio,
                asrAudio,
                preset,
                spans,
                denoise == null
                    ? null
                    : MicDenoiser(
                        denoise,
                        open: () => SpeechDenoiser.openAt(
                          ffi.speechShimPath!,
                          denoiserModel,
                        ),
                      ),
              );
              final hyp = _normalize(r.texts.join());
              final cer = _editDistance(hyp, ref) / ref.length;
              // ignore: avoid_print
              print(
                '[noise] $lang,$mix,$engine,$name,'
                '${(cer * 100).toStringAsFixed(1)},'
                '${r.decodedSec.toStringAsFixed(1)},${r.segments},'
                '${r.falseSegments},${r.falseSec.toStringAsFixed(1)},'
                '${r.madeUpChars},${r.missedClips},'
                '${r.denoiseRtf.toStringAsFixed(3)}',
              );
            }
          }
        }
      }
      await ffi.releaseCachedModels();
    },
    skip: skip,
    timeout: const Timeout(Duration(hours: 4)),
  );
}

class _Result {
  _Result();
  final texts = <String>[];
  double decodedSec = 0;
  int segments = 0;
  int falseSegments = 0;
  double falseSec = 0;
  int madeUpChars = 0;
  int missedClips = 0;
  double denoiseRtf = 0;
}

Future<_Result> _run(
  NativeFfiEngineService ffi,
  String engine,
  String model,
  Uint8List vadAudio,
  Uint8List asrAudio,
  VadPreset preset,
  List<(int, int)> spans,
  MicDenoiser? denoiser,
) async {
  final vad = ChannelVadBuffer(
    channel: AudioChannel.mic,
    silenceTailMs: preset.silenceTailMs,
    maxSegmentMs: 8000,
    silero: ffi.openSileroVad('assets/models/silero_vad.onnx'),
    speechProbability: preset.sileroProbability,
    realtime: true,
  );
  final segments = <VadSegment>[];
  final denoiseTime = Stopwatch();
  for (var i = 0; i + 3200 <= vadAudio.length; i += 3200) {
    final pcm = Uint8List.sublistView(vadAudio, i, i + 3200);
    final frame = AudioPcmFrame(
      channel: AudioChannel.mic,
      sampleRate: 16000,
      pcm16: pcm,
      rms: ChannelVadBuffer.computeRms(pcm),
      timestampMs: i ~/ 32,
    );
    final samples = pcm16To16kFloat(pcm, 16000);
    denoiseTime.start();
    final heard = denoiser?.heard(frame, samples);
    denoiseTime.stop();
    final seg = vad.ingestFrame(frame, samples16k: samples, heard: heard);
    if (seg != null) segments.add(seg);
  }
  final last = vad.flush();
  if (last != null) segments.add(last);
  vad.silero?.close();
  denoiser?.close();

  final r = _Result()
    ..denoiseRtf =
        denoiseTime.elapsedMicroseconds / 1e6 / (vadAudio.length / 32000);
  final covered = List<int>.filled(spans.length, 0);
  for (final seg in segments) {
    // The recognizer hears [asrAudio] over the segment's samples.
    final from = seg.startSample * 2;
    final to = math.min(asrAudio.length, seg.endSample * 2);
    if (to - from < 3200) continue;
    final bd = ByteData.sublistView(asrAudio, from, to);
    final samples = Int16List.fromList([
      for (var k = 0; k < (to - from) ~/ 2; k++)
        bd.getInt16(k * 2, Endian.little),
    ]);
    final res = engine == 'cohere'
        ? await ffi.transcribeCrispAsrPcm16(modelPath: model, pcm16: samples)
        : await ffi.transcribeSherpaOnnxPcm16(
            modelDirOrFile: model,
            pcm16: samples,
          );
    final text = res?.text ?? '';
    r.texts.add(text);
    r.segments++;
    final durMs = seg.endMs - seg.startMs;
    r.decodedSec += durMs / 1000;
    var overlap = 0;
    for (final (i, (a, b)) in spans.indexed) {
      final o = math.max<int>(
        0,
        math.min(b, seg.endMs) - math.max(a, seg.startMs),
      );
      overlap += o;
      covered[i] += o;
    }
    if (overlap < durMs * 0.2) {
      r.falseSegments++;
      r.falseSec += durMs / 1000;
      r.madeUpChars += _normalize(text).length;
    }
  }
  for (final (i, (a, b)) in spans.indexed) {
    if (covered[i] < (b - a) * 0.5) r.missedClips++;
  }
  return r;
}
