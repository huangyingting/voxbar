import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/local_runtime_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';

VadSegment _dummySpeechSegment() {
  final samples = Int16List(16000 ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = (i % 32 == 0) ? 12000 : -6000;
  }
  return VadSegment(
    channel: AudioChannel.mic,
    pcm16: samples.buffer.asUint8List(),
    sampleRate: 16000,
    startMs: 0,
    endMs: 500,
    peakRms: 0.35,
    reason: VadTriggerReason.settled,
  );
}

void main() {
  group('Cohere Transcribe 2.0 Nano catalog & legacy normalization', () {
    test(
      'catalog includes Nano Q5_K, full 2.0 Q5_K, and the Cohere BYOK provider',
      () {
        for (final id in [
          'cohere-transcribe-2-nano-q5_k',
          'cohere-transcribe-2-q5_k',
        ]) {
          final spec = AppCatalogs.modelById(id);
          expect(spec, isNotNull, reason: id);
          expect(spec!.kind, equals(LocalModelKind.asr));
          expect(spec.runtimeEngine, equals('crispasr'));
          expect(spec.artifacts.length, equals(1));
          expect(spec.artifacts.first.fileName, endsWith('.gguf'));
          expect(spec.sha256, hasLength(64));
        }

        final cohereProvider = AppCatalogs.defaultProviders.firstWhere(
          (p) => p.id == 'cohere-transcribe-byok',
        );
        expect(cohereProvider.baseUrl, equals('https://api.cohere.com/v2'));
        expect(cohereProvider.modelId, equals('cohere-transcribe-2.0-nano'));
        expect(cohereProvider.enabled, isFalse);
      },
    );
  });

  group('CrispASR desktop CLI helper', () {
    test('identifies crispasr executables and prepends --server flag', () {
      expect(LocalRuntimeService.isCrispAsrBinary('crispasr'), isTrue);
      expect(
        LocalRuntimeService.isCrispAsrBinary('/usr/local/bin/crispasr'),
        isTrue,
      );
      expect(
        LocalRuntimeService.isCrispAsrBinary(r'C:\tools\crispasr.exe'),
        isTrue,
      );
      expect(
        LocalRuntimeService.isCrispAsrBinary('/usr/bin/whisper-server'),
        isFalse,
      );

      final crispArgs = LocalRuntimeService.buildAsrServerArgs(
        binaryPath: '/usr/local/bin/crispasr',
        modelPath: '/models/cohere-transcribe-2.0-nano-q5_k.gguf',
        host: '127.0.0.1',
        port: 8178,
      );
      expect(crispArgs.first, equals('--server'));
      expect(
        crispArgs,
        containsAllInOrder([
          '-m',
          '/models/cohere-transcribe-2.0-nano-q5_k.gguf',
        ]),
      );
      expect(crispArgs, containsAllInOrder(['--host', '127.0.0.1']));
      expect(crispArgs, containsAllInOrder(['--port', '8178']));

      final whisperArgs = LocalRuntimeService.buildAsrServerArgs(
        binaryPath: '/usr/local/bin/whisper-server',
        modelPath: '/models/ggml-small-q5_1.bin',
        host: '127.0.0.1',
        port: 8178,
      );
      expect(whisperArgs.first, isNot(equals('--server')));
      expect(
        whisperArgs,
        containsAllInOrder(['-m', '/models/ggml-small-q5_1.bin']),
      );
    });
  });

  group('Cohere Cloud STT & Local CrispASR HTTP routing', () {
    HttpOverrides? previousHttpOverrides;

    setUp(() {
      previousHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });

    tearDown(() {
      HttpOverrides.global = previousHttpOverrides;
    });

    test(
      'resolveCloudAsrRequest formats Cohere v2 vs OpenAI/Groq accurately',
      () {
        const cohere = AiProviderProfile(
          id: 'cohere-transcribe-byok',
          name: 'Cohere Transcribe',
          type: AiProviderType.openAiCompatible,
          baseUrl: 'https://api.cohere.com/v2',
          modelId: 'cohere-transcribe-2.0-nano',
          apiKey: 'co-test',
          enabled: true,
        );
        final reqAuto = LiveTranscriptionService.resolveCloudAsrRequest(
          provider: cohere,
          language: 'auto',
        );
        expect(
          reqAuto.endpointUrl,
          equals('https://api.cohere.com/v2/audio/transcriptions'),
        );
        expect(reqAuto.modelId, equals('cohere-transcribe-2.0-nano'));
        expect(reqAuto.languageField, equals('auto'));
        expect(reqAuto.alwaysSendLanguage, isTrue);
        expect(reqAuto.includeResponseFormat, isFalse);
        expect(reqAuto.backendName, equals('cloud-cohere-transcribe-api'));

        final reqZh = LiveTranscriptionService.resolveCloudAsrRequest(
          provider: cohere,
          language: 'zh-CN',
        );
        expect(reqZh.languageField, equals('zh'));

        const openai = AiProviderProfile(
          id: 'openai-byok',
          name: 'OpenAI',
          type: AiProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-4o-mini',
          apiKey: 'sk-test',
          enabled: true,
        );
        final oaiReq = LiveTranscriptionService.resolveCloudAsrRequest(
          provider: openai,
          language: 'auto',
        );
        expect(
          oaiReq.endpointUrl,
          equals('https://api.openai.com/v1/audio/transcriptions'),
        );
        expect(oaiReq.modelId, equals('whisper-1'));
        expect(oaiReq.languageField, isNull);
        expect(oaiReq.alwaysSendLanguage, isFalse);
        expect(oaiReq.includeResponseFormat, isTrue);
      },
    );

    test('transcribeSegment sends Cohere v2 multipart contract without response_format', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? seenPath;
      String? seenAuth;
      String? seenBody;
      server.listen((req) async {
        seenPath = req.uri.path;
        seenAuth = req.headers.value('authorization');
        final bytes = await req.fold<BytesBuilder>(
          BytesBuilder(),
          (b, chunk) => b..add(chunk),
        );
        seenBody = utf8.decode(bytes.takeBytes(), allowMalformed: true);
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'text': 'Cohere Transcribe 2.0 Nano works.',
            'language': 'en',
          }),
        );
        await req.response.close();
      });

      final service = LiveTranscriptionService(
        audioCapture: AudioCaptureService(),
      );
      final cohereProvider = AiProviderProfile(
        id: 'cohere-transcribe-byok',
        name: 'Cohere Transcribe 2.0 Nano',
        type: AiProviderType.openAiCompatible,
        baseUrl: 'http://127.0.0.1:${server.port}/v2',
        modelId: 'cohere-transcribe-2.0-nano',
        apiKey: 'co-secret-key',
        enabled: true,
      );
      const settings = WorkspaceSettings(
        privateAiMode: false,
        transcriptionLanguage: 'zh-CN',
        asrServerUrl: 'http://127.0.0.1:1',
        onnxWorkerUrl: '',
      );

      final result = await service.transcribeSegment(
        segment: _dummySpeechSegment(),
        settings: settings,
        providers: [cohereProvider],
      );

      expect(seenPath, equals('/v2/audio/transcriptions'));
      expect(seenAuth, equals('Bearer co-secret-key'));
      expect(seenBody, contains('name="model"'));
      expect(seenBody, contains('cohere-transcribe-2.0-nano'));
      expect(seenBody, contains('name="language"'));
      expect(seenBody, contains('\r\n\r\nzh\r\n'));
      expect(seenBody, isNot(contains('name="response_format"')));
      expect(result.backend, equals('cloud-cohere-transcribe-api'));
      expect(result.text, equals('Cohere Transcribe 2.0 Nano works.'));
    });

    test(
      'transcribeSegment labels local CrispASR HTTP server backend accurately',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((req) async {
          await req.drain<void>();
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'text': 'Local CrispASR output'}));
          await req.response.close();
        });

        final service = LiveTranscriptionService(
          audioCapture: AudioCaptureService(),
        );
        final settings = WorkspaceSettings(
          privateAiMode: true,
          activeAsrModelId: 'cohere-transcribe-2-nano-q5_k',
          asrServerUrl: 'http://127.0.0.1:${server.port}',
          onnxWorkerUrl: '',
        );

        final result = await service.transcribeSegment(
          segment: _dummySpeechSegment(),
          settings: settings,
          providers: const [],
        );

        expect(result.backend, equals('local-crispasr-http'));
        expect(result.text, equals('Local CrispASR output'));
      },
    );
  });

  group('NativeFfiEngineService CrispASR helpers', () {
    test('normalizes BCP-47 language codes for CrispASR', () {
      expect(
        NativeFfiEngineService.normalizeAsrLanguageCode('zh-CN'),
        equals('zh'),
      );
      expect(
        NativeFfiEngineService.normalizeAsrLanguageCode('en_US'),
        equals('en'),
      );
      expect(
        NativeFfiEngineService.normalizeAsrLanguageCode('auto'),
        equals(''),
      );
      expect(NativeFfiEngineService.normalizeAsrLanguageCode('  '), equals(''));
    });
  });
}
