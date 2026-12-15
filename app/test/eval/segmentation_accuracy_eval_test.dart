@Tags(['eval'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';

/// Accuracy of live segmentation (short segments at natural pauses) against
/// long segments, on continuous speech with reference transcripts:
/// character error rate after normalization. The speech fixtures always;
/// FLEURS clips too when VOXBAR_FLEURS_DIR holds `<lang>.json` lists of
/// `{file, text}` with 16 kHz PCM16 WAVs.
///
///   VOXBAR_BENCH=1 [VOXBAR_FLEURS_DIR=…] \
///   flutter test test/segmentation_accuracy_eval_test.dart
const _fixtures = <(String, String)>[
  (
    'en_jfk.wav',
    'And so my fellow Americans, ask not what your country can do for you, '
        'ask what you can do for your country.',
  ),
  ('zh.wav', '开放时间早上9点至下午5点。'),
  (
    'en.wav',
    'The tribal chieftain called for the boy and presented him with 50 '
        'pieces of gold.',
  ),
  (
    'zh_en_codeswitch.wav',
    '我们下周五之前要把 pricing proposal 发给客户，这个 deadline 很重要，'
        '记得 follow up 一下。',
  ),
  ('ja.wav', 'うちの中学は弁当性で持っていない場合は50円の学校販売のパンを買う。'),
];

/// (name, [(wav path, reference)]) to evaluate.
List<(String, List<(String, String)>)> _corpora() {
  final corpora = <(String, List<(String, String)>)>[
    (
      'fixtures',
      [for (final (f, t) in _fixtures) ('test/fixtures/audio/$f', t)],
    ),
  ];
  final dir = Platform.environment['VOXBAR_FLEURS_DIR'];
  if (dir != null) {
    for (final lang in ['zh', 'en']) {
      final list = File('$dir/$lang.json');
      if (!list.existsSync()) continue;
      final items = (jsonDecode(list.readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();
      corpora.add((
        'fleurs-$lang',
        [for (final m in items) ('$dir/${m['file']}', '${m['text']}')],
      ));
    }
  }
  return corpora;
}

String _normalize(String s) => s
    .toLowerCase()
    .replaceAll('九', '9')
    .replaceAll('五', '5')
    .replaceAll(RegExp(r'[\s\p{P}]+', unicode: true), '');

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
  final models = <String, String>{
    'sensevoice': '$home/.local/share/voxbar/models/sensevoice-small-int8',
    'cohere':
        '$home/.local/share/voxbar/models/cohere-transcribe-2-nano-q5_k.gguf',
  };
  final skip = env['VOXBAR_BENCH'] != '1'
      ? 'set VOXBAR_BENCH=1 to run'
      : !File('$nativeDir/libvoxbar_sherpa.so').existsSync()
      ? 'native shims not built'
      : null;

  test(
    'short live segments are as accurate as long ones',
    () async {
      final ffi = NativeFfiEngineService(
        additionalSearchPaths: [nativeDir],
        diagnostics: DiagnosticsService(enableFileLogging: false),
      );
      await ffi.probeAllEnginesAsync();

      for (final (name, clips) in _corpora()) {
        // The clips with 0.3-1.0 s pauses between them, as 100 ms frames.
        final pcm = BytesBuilder();
        final reference = StringBuffer();
        for (final (i, (path, text)) in clips.indexed) {
          pcm.add(
            WavCodec.decodeWavTo16kMono(File(path).readAsBytesSync()).pcm16,
          );
          pcm.add(Uint8List(16000 * 2 * (3 + (i % 3) * 35 ~/ 10) ~/ 10));
          reference.write(text);
        }
        await _evaluate(
          ffi,
          models,
          name,
          pcm.toBytes(),
          _normalize(reference.toString()),
        );
      }
      await ffi.releaseCachedModels();
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 30)),
  );
}

Future<void> _evaluate(
  NativeFfiEngineService ffi,
  Map<String, String> models,
  String name,
  Uint8List audio,
  String ref,
) async {
  Future<String> transcribe(String engine, bool realtime) async {
    final vad = ChannelVadBuffer(
      channel: AudioChannel.mic,
      silenceTailMs: 700,
      maxSegmentMs: realtime
          ? int.parse(Platform.environment['VOXBAR_EVAL_CAP'] ?? '8000')
          : 14000,
      silero: ffi.openSileroVad('assets/models/silero_vad.onnx'),
      realtime: realtime,
      shortTailMs: int.parse(
        Platform.environment['VOXBAR_EVAL_TAIL'] ??
            '${ChannelVadBuffer.defaultShortTailMs}',
      ),
    );
    final segments = <VadSegment>[];
    for (var i = 0; i + 3200 <= audio.length; i += 3200) {
      final frame = Uint8List.sublistView(audio, i, i + 3200);
      final seg = vad.ingestFrame(
        AudioPcmFrame(
          channel: AudioChannel.mic,
          sampleRate: 16000,
          pcm16: frame,
          rms: ChannelVadBuffer.computeRms(frame),
          timestampMs: i ~/ 32,
        ),
      );
      if (seg != null) segments.add(seg);
    }
    final last = vad.flush();
    if (last != null) segments.add(last);

    final out = StringBuffer();
    for (final seg in segments) {
      final bd = ByteData.sublistView(seg.pcm16);
      final samples = Int16List.fromList([
        for (var k = 0; k < seg.pcm16.length ~/ 2; k++)
          bd.getInt16(k * 2, Endian.little),
      ]);
      final r = engine == 'cohere'
          ? await ffi.transcribeCrispAsrPcm16(
              modelPath: models['cohere']!,
              pcm16: samples,
            )
          : await ffi.transcribeSherpaOnnxPcm16(
              modelDirOrFile: models['sensevoice']!,
              pcm16: samples,
            );
      out.write(r?.text ?? '');
    }
    // ignore: avoid_print
    print(
      '[eval] $engine ${realtime ? 'live ' : 'long '} '
      'segments=${segments.length}',
    );
    return out.toString();
  }

  for (final engine in models.keys) {
    if (FileSystemEntity.typeSync(models[engine]!) ==
        FileSystemEntityType.notFound) {
      continue;
    }
    final cers = <bool, double>{};
    for (final realtime in [false, true]) {
      final hyp = _normalize(await transcribe(engine, realtime));
      cers[realtime] = _editDistance(hyp, ref) / ref.length;
    }
    // ignore: avoid_print
    print(
      '[eval] $name $engine CER '
      'long=${(cers[false]! * 100).toStringAsFixed(1)}% '
      'live=${(cers[true]! * 100).toStringAsFixed(1)}%',
    );
    expect(cers[true]!, lessThanOrEqualTo(cers[false]! + 0.03));
  }
}
