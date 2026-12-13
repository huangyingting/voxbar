import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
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

  group('Cohere Cloud STT routing', () {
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
      // Custom cloud STT pointing at a Cohere v2 endpoint.
      final settings = WorkspaceSettings(
        privateAiMode: false,
        transcriptionLanguage: 'zh-CN',
        sttBackendMode: 'custom',
        cloudSttEndpoint: 'http://127.0.0.1:${server.port}/v2',
        cloudSttModel: 'cohere-transcribe-2.0-nano',
        cloudSttApiKey: 'co-secret-key',
      );

      final result = await service.transcribeSegment(
        segment: _dummySpeechSegment(),
        settings: settings,
        providers: const [],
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
