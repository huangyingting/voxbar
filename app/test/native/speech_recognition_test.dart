@Tags(['native'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';

import '../support/native_env.dart';

/// Real in-process speech recognition against the multilingual fixtures.
///
/// Needs the speech libraries and models (test/support/native_env.dart);
/// each engine's group skips when they are missing, except in CI.
class _Fixture {
  const _Fixture(this.file, this.language, this.expected);

  final String file;
  final String language;
  final List<String> expected;
}

const _allFixtures = [
  'en_jfk.wav',
  'en.wav',
  'zh.wav',
  'yue.wav',
  'ja.wav',
  'ko.wav',
  'es.wav',
  'fr.wav',
  'de.wav',
  'zh_en_codeswitch.wav',
];

String _fixturePath(String file) => 'test/fixtures/audio/$file';

Int16List _pcm16(String path) {
  final decoded = WavCodec.decodeWavTo16kMono(File(path).readAsBytesSync());
  final bytes = ByteData.sublistView(decoded.pcm16);
  return Int16List.fromList([
    for (var i = 0; i < decoded.pcm16.length ~/ 2; i++)
      bytes.getInt16(i * 2, Endian.little),
  ]);
}

void _expectContains(String text, List<String> tokens, String reason) {
  final lower = text.toLowerCase();
  for (final token in tokens) {
    expect(
      lower.contains(token.toLowerCase()),
      isTrue,
      reason: '$reason: expected "$token" in "$text"',
    );
  }
}

void main() {
  group('Multilingual audio fixture integrity', () {
    test('all WAV fixtures exist and decode as 16 kHz mono PCM16', () async {
      for (final file in _allFixtures) {
        final path = _fixturePath(file);
        expect(File(path).existsSync(), isTrue, reason: 'Missing $path');
        final inspection = await DiagnosticsService.inspectWavFile(path);
        expect(inspection.error, isNull, reason: file);
        expect(inspection.sampleRate, 16000, reason: file);
        expect(inspection.channels, 1, reason: file);
        expect(inspection.bitsPerSample, 16, reason: file);
        expect(inspection.durationSeconds, greaterThan(1.5), reason: file);
        expect(inspection.peakRms, greaterThan(0.02), reason: file);
      }
    });
  });

  final nativeDir = NativeEnv.libDir;
  final diagnostics = DiagnosticsService(enableFileLogging: false);
  late final NativeFfiEngineService ffi;
  setUpAll(() async {
    ffi = NativeFfiEngineService(
      additionalSearchPaths: [nativeDir],
      diagnostics: diagnostics,
    );
    await ffi.probeAllEnginesAsync();
  });
  tearDownAll(() async {
    await ffi.releaseCachedModels();
    diagnostics.dispose();
  });

  // ---- Cohere Transcribe 2.0 Nano via CrispASR -------------------------
  const cohereId = 'cohere-transcribe-2-nano-q5_k';
  final cohere = NativeEnv.modelPath(cohereId);
  final cohereSkip = NativeEnv.skipUnless(
    libs: ['voxbar_crispasr'],
    models: [cohereId],
  );

  // ---- SenseVoice via sherpa-onnx ---------------------------------------
  const senseVoiceId = 'sensevoice-small-int8';
  final senseVoice = NativeEnv.modelPath(senseVoiceId);
  final senseSkip = NativeEnv.skipUnless(
    libs: ['voxbar_sherpa'],
    models: [senseVoiceId],
  );

  // CI (VOXBAR_REQUIRE_NATIVE=1): a missing library or model is a failure.
  if (NativeEnv.required) {
    test('the bundled speech libraries and models are present', () async {
      expect(
        NativeEnv.missing(
          libs: ['voxbar_sherpa', 'voxbar_crispasr'],
          models: [cohereId, senseVoiceId],
        ),
        isEmpty,
      );
      expect(ffi.isCrispAsrFfiReady, isTrue, reason: '${ffi.lastEngineErrors}');
      expect(ffi.isSherpaFfiReady, isTrue, reason: '${ffi.lastEngineErrors}');
    });
  }

  group('Cohere Transcribe 2.0 Nano (CrispASR)', skip: cohereSkip, () {
    const fixtures = [
      _Fixture('en_jfk.wav', 'en', ['fellow americans', 'country']),
      _Fixture('en.wav', 'en', ['gold']),
      _Fixture('zh.wav', 'zh', ['开放', '下午']),
      _Fixture('ja.wav', 'ja', ['中学', 'パン']),
      _Fixture('ko.wav', 'ko', ['생각']),
      _Fixture('de.wav', 'de', ['wurst']),
      _Fixture('es.wav', 'es', ['pájaro']),
      // Mandarin with English words, as in many meetings and classes.
      _Fixture('zh_en_codeswitch.wav', 'zh', [
        '客户',
        'pricing proposal',
        'deadline',
        'follow up',
      ]),
    ];
    for (final f in fixtures) {
      test('transcribes ${f.file} (${f.language})', () async {
        expect(ffi.isCrispAsrFfiReady, isTrue);
        final out = await ffi.transcribeCrispAsrPcm16(
          modelPath: cohere,
          pcm16: _pcm16(_fixturePath(f.file)),
          language: f.language,
        );
        expect(out, isNotNull, reason: '${ffi.lastEngineErrors}');
        expect(out!.engine, 'ffi-crispasr');
        _expectContains(out.text, f.expected, f.file);
      }, timeout: const Timeout(Duration(minutes: 3)));
    }

    test('detects the language when set to auto', () async {
      for (final f in [fixtures[0], fixtures[2], fixtures[3]]) {
        final out = await ffi.transcribeCrispAsrPcm16(
          modelPath: cohere,
          pcm16: _pcm16(_fixturePath(f.file)),
        );
        expect(out, isNotNull, reason: f.file);
        _expectContains(out!.text, f.expected, '${f.file} (auto)');
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    // The shim takes them (an optional symbol: missing, they are silently
    // not used), and speech unrelated to them comes out as before.
    test('takes hotwords and still transcribes', () async {
      addTearDown(() => ffi.setAsrHotwords(const []));
      expect(
        await ffi.setAsrHotwords(['Kubernetes', 'pricing proposal']),
        isTrue,
        reason: '${ffi.lastEngineErrors}',
      );
      final out = await ffi.transcribeCrispAsrPcm16(
        modelPath: cohere,
        pcm16: _pcm16(_fixturePath('en_jfk.wav')),
        language: 'en',
      );
      expect(out, isNotNull, reason: '${ffi.lastEngineErrors}');
      _expectContains(out!.text, ['fellow americans', 'country'], 'en_jfk');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
      'importWavBytes runs WAV -> VAD -> CrispASR in Private AI mode',
      () async {
        final capture = AudioCaptureService(diagnostics: diagnostics);
        final live = LiveTranscriptionService(
          audioCapture: capture,
          ffiEngine: ffi,
          modelPathResolver: (_) => cohere,
          diagnostics: diagnostics,
        );
        addTearDown(() {
          live.dispose();
          capture.dispose();
        });
        for (final (file, lang, token) in const [
          ('en_jfk.wav', 'en', 'country'),
          ('zh.wav', 'zh-CN', '开放'),
          // The default: the system's language plus English.
          ('en_jfk.wav', 'zh,en', 'country'),
          ('zh.wav', 'zh,en', '开放'),
          ('zh_en_codeswitch.wav', 'zh,en', 'deadline'),
        ]) {
          final turns = await live.importWavBytes(
            wavBytes: File(_fixturePath(file)).readAsBytesSync(),
            sessionId: 'cohere_$lang',
            settings: WorkspaceSettings(
              activeAsrModelId: 'cohere-transcribe-2-nano-q5_k',
              sttBackendMode: 'local',
              transcriptionLanguage: lang,
              privateAiMode: true,
            ),
            providers: const [],
            sessionPrivateOnly: true,
            channel: AudioChannel.mic,
          );
          final combined = turns.map((t) => t.text).join(' ');
          expect(combined.contains('[Captured'), isFalse, reason: combined);
          _expectContains(combined, [token], file);
        }
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  });

  group('SenseVoice Small (sherpa-onnx)', skip: senseSkip, () {
    const fixtures = [
      _Fixture('en_jfk.wav', 'en', ['fellow americans', 'country']),
      _Fixture('zh.wav', 'zh', ['开放']),
      _Fixture('yue.wav', 'yue', ['意思']),
      _Fixture('ja.wav', 'ja', ['中学']),
      _Fixture('ko.wav', 'ko', ['생각']),
      _Fixture('zh_en_codeswitch.wav', 'zh', ['客户', 'deadline', 'follow up']),
    ];
    for (final f in fixtures) {
      test('transcribes ${f.file} (${f.language})', () async {
        expect(ffi.isSherpaFfiReady, isTrue);
        final out = await ffi.transcribeSherpaOnnxPcm16(
          modelDirOrFile: senseVoice,
          pcm16: _pcm16(_fixturePath(f.file)),
          language: f.language,
        );
        expect(out, isNotNull, reason: '${ffi.lastEngineErrors}');
        _expectContains(out!.text, f.expected, f.file);
      }, timeout: const Timeout(Duration(minutes: 2)));
    }

    test('an unsupported language falls back instead of failing', () async {
      final out = await ffi.transcribeSherpaOnnxPcm16(
        modelDirOrFile: senseVoice,
        pcm16: _pcm16(_fixturePath('en_jfk.wav')),
        language: 'de',
      );
      expect(out, isNotNull, reason: '${ffi.lastEngineErrors}');
      expect(out!.text, isNotEmpty);
    });
  });
}
