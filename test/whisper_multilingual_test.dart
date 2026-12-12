import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';

class _MultilingualFixture {
  const _MultilingualFixture({
    required this.fileName,
    required this.languageLabel,
    required this.explicitLanguage,
    required this.expectedSubstrings,
    this.testAutoDetect = false,
  });

  final String fileName;
  final String languageLabel;
  final String explicitLanguage;
  final List<String> expectedSubstrings;
  final bool testAutoDetect;
}

const _fixtures = <_MultilingualFixture>[
  _MultilingualFixture(
    fileName: 'en_jfk.wav',
    languageLabel: 'English (JFK)',
    explicitLanguage: 'en',
    expectedSubstrings: ['fellow americans', 'country'],
    testAutoDetect: true,
  ),
  _MultilingualFixture(
    fileName: 'en.wav',
    languageLabel: 'English',
    explicitLanguage: 'en',
    expectedSubstrings: ['chieftain', 'gold'],
  ),
  _MultilingualFixture(
    fileName: 'zh.wav',
    languageLabel: 'Mandarin Chinese',
    explicitLanguage: 'zh-CN',
    expectedSubstrings: ['开放', '5点'],
    testAutoDetect: true,
  ),
  _MultilingualFixture(
    fileName: 'yue.wav',
    languageLabel: 'Cantonese',
    explicitLanguage: 'zh',
    expectedSubstrings: ['意思'],
  ),
  _MultilingualFixture(
    fileName: 'ja.wav',
    languageLabel: 'Japanese',
    explicitLanguage: 'ja',
    expectedSubstrings: ['中学', 'パン'],
    testAutoDetect: true,
  ),
  _MultilingualFixture(
    fileName: 'ko.wav',
    languageLabel: 'Korean',
    explicitLanguage: 'ko',
    expectedSubstrings: ['생각', '편할'],
    testAutoDetect: true,
  ),
  _MultilingualFixture(
    fileName: 'es.wav',
    languageLabel: 'Spanish',
    explicitLanguage: 'es',
    expectedSubstrings: ['pájaro', 'volando'],
  ),
  _MultilingualFixture(
    fileName: 'fr.wav',
    languageLabel: 'French',
    explicitLanguage: 'fr',
    expectedSubstrings: ['gagnent', 'matchs'],
  ),
  _MultilingualFixture(
    fileName: 'de.wav',
    languageLabel: 'German',
    explicitLanguage: 'de',
    expectedSubstrings: ['ende', 'wurst'],
    testAutoDetect: true,
  ),
];

String _fixturePath(String fileName) => 'test/fixtures/audio/$fileName';

String _resolveNativeLibDir() {
  final envDir = Platform.environment['VOXBAR_NATIVE_LIB_DIR']?.trim() ?? '';
  if (envDir.isNotEmpty) return envDir;
  return '${Directory.current.path}${Platform.pathSeparator}build${Platform.pathSeparator}native';
}

String _expectedNativeLibName() {
  if (Platform.isWindows) return 'voxbar_whisper.dll';
  if (Platform.isMacOS) return 'libvoxbar_whisper.dylib';
  return 'libvoxbar_whisper.so';
}

String? _resolveWhisperModelPath() {
  final envPath = Platform.environment['VOXBAR_WHISPER_MODEL_PATH']?.trim() ?? '';
  if (envPath.isNotEmpty) {
    return File(envPath).existsSync() ? envPath : null;
  }
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
  if (home.isEmpty) return null;
  final candidates = <String>[
    '$home/.local/share/voxbar/models/ggml-small.bin',
    '$home/Library/Application Support/voxbar/models/ggml-small.bin',
    '$home/AppData/Roaming/voxbar/models/ggml-small.bin',
    '$home/.local/share/voxbar/models/ggml-base.bin',
    '$home/.local/share/voxbar/models/ggml-tiny.bin',
  ];
  for (final candidate in candidates) {
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }
  return null;
}

Int16List _pcm16FromWavFile(String path) {
  final bytes = File(path).readAsBytesSync();
  final decoded = WavCodec.decodeWavTo16kMono(bytes);
  expect(decoded.sampleRate, 16000);
  expect(decoded.pcm16.length % 2, 0);
  final byteData = ByteData.sublistView(decoded.pcm16);
  final sampleCount = decoded.pcm16.length ~/ 2;
  final samples = Int16List(sampleCount);
  for (var i = 0; i < sampleCount; i++) {
    samples[i] = byteData.getInt16(i * 2, Endian.little);
  }
  return samples;
}

void main() {
  group('Multilingual audio fixture integrity', () {
    test('all 9 multilingual WAV fixtures exist and decode as 16kHz mono PCM16',
        () async {
      for (final fixture in _fixtures) {
        final path = _fixturePath(fixture.fileName);
        final file = File(path);
        expect(
          file.existsSync(),
          isTrue,
          reason: 'Missing audio fixture $path',
        );

        final inspection = await DiagnosticsService.inspectWavFile(path);
        expect(inspection.exists, isTrue, reason: fixture.fileName);
        expect(inspection.error, isNull, reason: fixture.fileName);
        expect(inspection.sampleRate, 16000, reason: fixture.fileName);
        expect(inspection.channels, 1, reason: fixture.fileName);
        expect(inspection.bitsPerSample, 16, reason: fixture.fileName);
        expect(
          inspection.durationSeconds,
          greaterThan(1.5),
          reason: fixture.fileName,
        );
        expect(inspection.peakRms, greaterThan(0.02), reason: fixture.fileName);

        final decoded = WavCodec.decodeWavTo16kMono(await file.readAsBytes());
        expect(decoded.sampleRate, 16000);
        expect(decoded.pcm16.length, greaterThan(32000));
      }
    });
  });

  final nativeDir = _resolveNativeLibDir();
  final nativeLibFile = File(
    '$nativeDir${Platform.pathSeparator}${_expectedNativeLibName()}',
  );
  final modelPath = _resolveWhisperModelPath();
  final skipReason = !nativeLibFile.existsSync()
      ? 'Native Whisper FFI library not built at ${nativeLibFile.path}'
      : modelPath == null
          ? 'No local Whisper GGML model found (set VOXBAR_WHISPER_MODEL_PATH)'
          : null;

  group(
    'Real Whisper FFI multilingual transcription',
    () {
      late DiagnosticsService diagnostics;
      late NativeFfiEngineService ffiEngine;

      setUpAll(() async {
        diagnostics = DiagnosticsService(enableFileLogging: false);
        ffiEngine = NativeFfiEngineService(
          additionalSearchPaths: [nativeDir],
          diagnostics: diagnostics,
        );
        final status = await ffiEngine.probeAllEnginesAsync(
          modelsDirectory: File(modelPath!).parent.path,
        );
        expect(
          status.isWhisperFfiReady && ffiEngine.isWhisperFfiReady,
          isTrue,
          reason: 'Whisper FFI probe failed: ${status.voxbarWhisperShim?.message} '
              '(${status.voxbarWhisperShim?.lastError})',
        );
        final warmed = await ffiEngine.warmupWhisperModel(modelPath);
        expect(warmed, isTrue, reason: 'Failed to warm up $modelPath');
      });

      tearDownAll(() async {
        await ffiEngine.releaseCachedModels();
        diagnostics.dispose();
      });

      for (final fixture in _fixtures) {
        test(
          'transcribes ${fixture.languageLabel} (${fixture.fileName}) with explicit language=${fixture.explicitLanguage}',
          () async {
            final samples = _pcm16FromWavFile(_fixturePath(fixture.fileName));
            final output = await ffiEngine.transcribeWhisperPcm16(
              modelPath: modelPath!,
              pcm16: samples,
              language: fixture.explicitLanguage,
              threads: 4,
            );
            expect(
              output,
              isNotNull,
              reason: 'Whisper returned null for ${fixture.fileName}',
            );
            final text = output!.text.trim();
            expect(text, isNotEmpty, reason: fixture.fileName);
            expect(output.engine, 'ffi-whisper-cpp');
            final lower = text.toLowerCase();
            for (final token in fixture.expectedSubstrings) {
              expect(
                lower.contains(token.toLowerCase()),
                isTrue,
                reason:
                    'Expected "${fixture.fileName}" (${fixture.languageLabel}) '
                    'to contain "$token", got: "$text"',
              );
            }
          },
          timeout: const Timeout(Duration(minutes: 3)),
        );
      }

      test(
        'auto-detects and transcribes across language families (en, zh, ja, ko, de)',
        () async {
          for (final fixture in _fixtures.where((f) => f.testAutoDetect)) {
            final samples = _pcm16FromWavFile(_fixturePath(fixture.fileName));
            final output = await ffiEngine.transcribeWhisperPcm16(
              modelPath: modelPath!,
              pcm16: samples,
              language: 'auto',
              threads: 4,
            );
            expect(output, isNotNull, reason: 'auto failed on ${fixture.fileName}');
            final text = output!.text.trim();
            final lower = text.toLowerCase();
            for (final token in fixture.expectedSubstrings) {
              expect(
                lower.contains(token.toLowerCase()),
                isTrue,
                reason:
                    'Auto-detect on "${fixture.fileName}" expected "$token", '
                    'got: "$text"',
              );
            }
          }
        },
        timeout: const Timeout(Duration(minutes: 8)),
      );

      test(
        'LiveTranscriptionService.importWavBytes runs full WAV -> VAD -> Whisper FFI pipeline in Private AI mode',
        () async {
          final audioCapture = AudioCaptureService(diagnostics: diagnostics);
          final liveService = LiveTranscriptionService(
            audioCapture: audioCapture,
            ffiEngine: ffiEngine,
            activeAsrModelPathResolver: (modelId) => modelPath,
            diagnostics: diagnostics,
          );
          addTearDown(() {
            liveService.dispose();
            audioCapture.dispose();
          });

          const cases = <(String, String, String)>[
            ('en_jfk.wav', 'en', 'country'),
            ('zh.wav', 'zh-CN', '开放'),
            ('ja.wav', 'ja', 'パン'),
          ];

          for (final (fileName, lang, expectedToken) in cases) {
            final wavBytes = File(_fixturePath(fileName)).readAsBytesSync();
            final settings = WorkspaceSettings(
              activeAsrModelId: 'whisperSmall',
              sttBackendMode: 'local',
              transcriptionLanguage: lang,
              privateAiMode: true,
              whisperServerUrl: '',
            );

            final turns = await liveService.importWavBytes(
              wavBytes: wavBytes,
              sessionId: 'test_session_$lang',
              settings: settings,
              providers: const [],
              sessionPrivateOnly: true,
              channel: AudioChannel.mic,
            );

            expect(
              turns,
              isNotEmpty,
              reason: 'Expected >= 1 transcript turn for $fileName',
            );
            final combined = turns.map((t) => t.text).join(' ');
            expect(
              combined.contains('[Captured'),
              isFalse,
              reason:
                  'Unexpected offline VAD fallback for $fileName: $combined',
            );
            expect(
              combined.toLowerCase().contains(expectedToken.toLowerCase()),
              isTrue,
              reason:
                  'Expected LiveTranscriptionService output for $fileName to '
                  'contain "$expectedToken", got: "$combined"',
            );
          }
        },
        timeout: const Timeout(Duration(minutes: 5)),
      );
    },
    skip: skipReason,
  );
}
