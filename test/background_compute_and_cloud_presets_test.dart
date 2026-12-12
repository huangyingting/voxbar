import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/background_compute.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

int _isolateHeavySum(int limit) {
  var total = 0;
  for (var i = 1; i <= limit; i++) {
    total += i;
  }
  return total;
}

int _isolateChecksum(Uint8List data) {
  var hash = 0;
  for (final b in data) {
    hash = ((hash * 31) + b) & 0x7FFFFFFF;
  }
  return hash;
}

Future<({Directory dir, LocalDatabase db, AppState state})> _createTestEnv({
  required bool seedIfEmpty,
}) async {
  final dir = await Directory.systemTemp.createTemp('voxbar_v8_test_');
  final db = await LocalDatabase.open(
    customPath: p.join(dir.path, 'voxbar_v8.db'),
    seedIfEmpty: seedIfEmpty,
  );
  final state = AppState(
    db: db,
    aiRouter: AiRouterService(),
    audioCapture: AudioCaptureService(),
    modelDownloader: ModelDownloadService(
      customModelsDir: p.join(dir.path, 'models'),
    ),
  );
  await state.initialize();
  return (dir: dir, db: db, state: state);
}

Future<void> _disposeTestEnv(
  ({Directory dir, LocalDatabase db, AppState state}) env,
) async {
  env.state.dispose();
  await env.db.close();
  if (await env.dir.exists()) {
    await env.dir.delete(recursive: true);
  }
}

void main() {
  group('v8 Multithreading (BackgroundCompute)', () {
    test(
      'offloads work to a worker isolate and increments dispatch counter',
      () async {
        final before = BackgroundCompute.totalDispatched;
        final mainIsolateName = Isolate.current.debugName;

        final result = await BackgroundCompute.run<(int, String?)>(
          () => (_isolateHeavySum(1000), Isolate.current.debugName),
          debugLabel: 'v8-test-worker',
        );

        expect(result.$1, equals(500500));
        expect(result.$2, equals('v8-test-worker'));
        expect(result.$2, isNot(equals(mainIsolateName)));
        expect(BackgroundCompute.totalDispatched, greaterThan(before));
      },
    );

    test(
      'handles typed binary buffers cleanly in a background isolate',
      () async {
        final payload = Uint8List.fromList(
          List<int>.generate(4096, (i) => i % 251),
        );
        final checksum = await BackgroundCompute.run<int>(
          () => _isolateChecksum(payload),
          debugLabel: 'v8-checksum',
        );
        expect(checksum, equals(_isolateChecksum(payload)));
      },
    );
  });

  group('v8 Major Cloud LLM & Cloud STT Presets + URI Resolution', () {
    test('curated presets include OpenAI, Azure OpenAI, Azure STT & major providers', () {
      final llmIds = AppCatalogs.cloudLlmPresets.map((p) => p.id).toSet();
      expect(llmIds, contains('openai-byok'));
      expect(llmIds, contains('azure-openai-byok'));
      expect(llmIds, contains('anthropic-byok'));
      expect(llmIds, contains('gemini-byok'));
      expect(llmIds, contains('deepseek-byok'));
      expect(llmIds, contains('groq-llm-byok'));
      expect(llmIds, contains('openrouter-byok'));

      final sttModes = AppCatalogs.cloudSttPresets.map((p) => p.mode).toSet();
      expect(sttModes, contains('openai'));
      expect(sttModes, contains('azure'));
      expect(sttModes, contains('groq'));
      expect(sttModes, contains('deepgram'));
    });

    test('AiRouterService.resolveAzureOpenAiChatUri builds deployment URI and preserves full URLs', () {
      final uri = AiRouterService.resolveAzureOpenAiChatUri(
        'https://contoso.openai.azure.com/',
        'gpt-4o-mini',
      );
      expect(
        uri.toString(),
        equals(
          'https://contoso.openai.azure.com/openai/deployments/gpt-4o-mini/chat/completions?api-version=2024-10-21',
        ),
      );

      const full =
          'https://contoso.openai.azure.com/openai/deployments/custom/chat/completions?api-version=2025-01-01-preview';
      expect(
        AiRouterService.resolveAzureOpenAiChatUri(full, 'ignored').toString(),
        equals(full),
      );
    });

    test('LiveTranscriptionService resolves Azure AI Speech & Deepgram URIs accurately', () {
      final azureZh = LiveTranscriptionService.resolveAzureSpeechUri(
        region: 'eastasia',
        language: 'zh',
      );
      expect(
        azureZh.toString(),
        equals(
          'https://eastasia.stt.speech.microsoft.com/speech/recognition/conversation/cognitiveservices/v1?language=zh-CN',
        ),
      );

      final azureCustom = LiveTranscriptionService.resolveAzureSpeechUri(
        region: 'westus',
        customEndpoint: 'https://my-speech.cognitiveservices.azure.com/',
        language: 'en',
      );
      expect(
        azureCustom.toString(),
        equals(
          'https://my-speech.cognitiveservices.azure.com/speech/recognition/conversation/cognitiveservices/v1?language=en-US',
        ),
      );

      final dgAuto = LiveTranscriptionService.resolveDeepgramUri(
        model: 'nova-3',
        language: 'auto',
      );
      expect(dgAuto.host, equals('api.deepgram.com'));
      expect(dgAuto.queryParameters['model'], equals('nova-3'));
      expect(dgAuto.queryParameters['detect_language'], equals('true'));
    });
  });

  group('v8 Model Readiness & One-Tap Preset Helpers', () {
    test('tracks on-device default readiness, Azure cloud configuration, Private AI enforcement, and reset', () async {
      final env = await _createTestEnv(seedIfEmpty: false);
      addTearDown(() => _disposeTestEnv(env));
      final state = env.state;

      // Fresh workspace defaults to on-device models; neither downloaded yet.
      final initial = state.models.modelReadiness;
      expect(initial.sttIsCloud, isFalse);
      expect(initial.llmIsCloud, isFalse);
      expect(initial.sttReady, isFalse);
      expect(initial.llmReady, isFalse);
      expect(initial.allReady, isFalse);
      expect(initial.needsSttSetup, isTrue);
      expect(initial.needsLlmSetup, isTrue);

      // 1-tap configure Azure OpenAI Cloud LLM
      final azurePreset = AppCatalogs.cloudLlmPresets.firstWhere(
        (p) => p.id == 'azure-openai-byok',
      );
      await state.models.configureCloudLlmPreset(
        preset: azurePreset,
        apiKey: 'azure-test-key-123',
        baseUrl: 'https://myorg.openai.azure.com',
        modelId: 'gpt-4o-mini',
      );

      expect(state.settings.privateAiMode, isFalse);
      expect(state.models.modelReadiness.llmIsCloud, isTrue);
      expect(state.models.modelReadiness.llmReady, isTrue);
      expect(state.models.modelReadiness.llmBlockedByPrivateAi, isFalse);

      // 1-tap configure Azure AI Speech STT
      await state.models.configureCloudSttPreset(
        mode: 'azure',
        apiKey: 'azure-stt-key-456',
        azureRegion: 'eastus',
      );

      expect(state.settings.sttBackendMode, equals('azure'));
      expect(state.settings.azureSpeechKey, equals('azure-stt-key-456'));
      expect(state.settings.azureSpeechRegion, equals('eastus'));
      expect(state.models.modelReadiness.sttIsCloud, isTrue);
      expect(state.models.modelReadiness.sttReady, isTrue);
      expect(state.models.modelReadiness.allReady, isTrue);

      // Re-enabling Private AI Mode blocks external Cloud STT & Cloud LLM
      await state.settingsController.setPrivateAiMode(true);
      expect(state.models.modelReadiness.sttBlockedByPrivateAi, isTrue);
      expect(state.models.modelReadiness.llmBlockedByPrivateAi, isTrue);
      expect(state.models.modelReadiness.sttReady, isFalse);
      expect(state.models.modelReadiness.llmReady, isFalse);

      // 1-tap reset back to on-device defaults
      await state.models.useOnDeviceDefaultModels();
      expect(state.settings.sttBackendMode, equals('local'));
      expect(state.settings.privateAiMode, isTrue);
      expect(state.models.activeLlmProviderId, equals('builtin-local'));
    });
  });

  group('v8 Minimalist Phone UI & ModelSetupSheet', () {
    late ({Directory dir, LocalDatabase db, AppState state}) env;

    setUp(() async {
      env = await _createTestEnv(seedIfEmpty: true);
    });

    tearDown(() async {
      await _disposeTestEnv(env);
    });

    testWidgets(
      'renders minimalist Home on 390x844 phone and opens ModelSetupSheet with On-Device & Cloud tabs cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(VoxBarApp(state: env.state));
        await tester.pumpAndSettle();

        // The notes list explains that speech-to-text is not set up yet and
        // links straight to model setup.
        expect(find.text('Speech-to-text not set up'), findsOneWidget);
        await tester.ensureVisible(find.text('Set up'));
        await tester.tap(find.text('Set up'));
        await tester.pumpAndSettle();

        // ModelSetupSheet opens on On-Device Default tab by default.
        expect(find.text('Choose Your AI & Speech Model'), findsOneWidget);
        expect(find.text('On-Device (Default)'), findsOneWidget);
        expect(find.text('Cloud Models'), findsOneWidget);

        // Switch to Cloud Models tab and verify OpenAI / Azure STT & Cloud AI presets render cleanly.
        await tester.tap(find.text('Cloud Models'));
        await tester.pumpAndSettle();

        expect(find.text('OpenAI Speech'), findsOneWidget);
        expect(find.text('Azure AI Speech STT'), findsOneWidget);
        expect(find.text('Azure OpenAI'), findsOneWidget);

        // Select Azure AI Speech STT chip and confirm region field renders without assertions/overflow.
        await tester.ensureVisible(find.text('Azure AI Speech STT'));
        await tester.tap(find.text('Azure AI Speech STT'));
        await tester.pumpAndSettle();
        expect(
          find.text('Azure Region (e.g. eastus, westus2)'),
          findsOneWidget,
        );
      },
    );
  });
}
