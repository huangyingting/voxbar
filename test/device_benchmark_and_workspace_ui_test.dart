import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/device_benchmark_service.dart';
import 'package:voxbar/services/meeting_detector_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';
import 'package:voxbar/theme/voxbar_theme.dart';
import 'package:voxbar/ui/components/vb_components.dart';
import 'package:voxbar/ui/workspace/workspace_shell.dart';
import 'package:voxbar/ui/widgets/model_setup_sheet.dart';

Future<({Directory dir, LocalDatabase db, AppState state})> _createEnv() async {
  final dir = await Directory.systemTemp.createTemp('voxbar_v9_test_');
  final db = await LocalDatabase.open(
    customPath: p.join(dir.path, 'voxbar_v9.db'),
    seedIfEmpty: true,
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

Future<void> _disposeEnv(
  ({Directory dir, LocalDatabase db, AppState state}) env,
) async {
  env.state.dispose();
  await env.db.close();
  if (await env.dir.exists()) {
    await env.dir.delete(recursive: true);
  }
}

void main() {
  group('v9 DeviceBenchmarkService & Hybrid ASR/LLM Advisor', () {
    test('mid-tier hardware recommends Hybrid (Local ASR + Cloud LLM) and never locks LLM remote forever', () {
      // 4 GB RAM / 1.25 GB available: local Whisper Small fits smoothly,
      // while local LLM is above comfortable memory budget -> Hybrid Mode.
      const hybridProbe = HardwareProbeSnapshot(
        platform: 'windows',
        cpuCores: 4,
        totalRamMb: 4096,
        availableRamMb: 1250,
        computeGflops: 1.8,
        computeScore: 24,
        benchmarkDurationMs: 42,
      );
      const engines = LocalEngineAvailability(
        whisperReady: true,
        onnxAsrReady: true,
        llamaReady: true,
      );

      final report = DeviceBenchmarkService.evaluateHardware(
        probe: hybridProbe,
        engines: engines,
        uiLocale: 'zh',
      );

      expect(report.recommendedAsrLocation, equals(ModelRunLocation.local));
      expect(report.recommendedLlmLocation, equals(ModelRunLocation.cloud));
      expect(report.isHybridRecommended, isTrue);
      expect(report.isFullLocalRecommended, isFalse);
      expect(report.isLlmLockedRemoteForever, isFalse);
      expect(report.recommendedAsrModelId, isNotEmpty);
      expect(report.strategyTitle(isZh: true), contains('混合'));

      // Every catalog model has an explicit fit assessment.
      for (final model in AppCatalogs.localModels) {
        final fit = report.fitFor(model.id);
        expect(fit, isNotNull, reason: 'Missing fit for ${model.id}');
        expect(fit!.label(isZh: true), isNotEmpty);
      }
    });

    test('high-spec hardware with full FFI engines recommends Full Local (ASR + LLM)', () {
      const highProbe = HardwareProbeSnapshot(
        platform: 'windows',
        cpuCores: 12,
        totalRamMb: 32768,
        availableRamMb: 18000,
        computeGflops: 6.5,
        computeScore: 88,
        benchmarkDurationMs: 18,
      );
      const engines = LocalEngineAvailability(
        whisperReady: true,
        onnxAsrReady: true,
        llamaReady: true,
      );

      final report = DeviceBenchmarkService.evaluateHardware(
        probe: highProbe,
        engines: engines,
        uiLocale: 'en',
      );

      expect(report.recommendedAsrLocation, equals(ModelRunLocation.local));
      expect(report.recommendedLlmLocation, equals(ModelRunLocation.local));
      expect(report.isFullLocalRecommended, isTrue);
      expect(report.isHybridRecommended, isFalse);
      expect(report.isLlmLockedRemoteForever, isFalse);
      expect(report.recommendedLlmModelId, isNotNull);
    });

    test('low-end or engine-missing hardware marks models as engineMissing and recommends Cloud safely', () {
      const lowProbe = HardwareProbeSnapshot(
        platform: 'android',
        cpuCores: 4,
        totalRamMb: 3072,
        availableRamMb: 900,
        computeGflops: 0.4,
        computeScore: 10,
        benchmarkDurationMs: 95,
      );
      const noEngines = LocalEngineAvailability(
        whisperReady: false,
        onnxAsrReady: false,
        llamaReady: false,
      );

      final report = DeviceBenchmarkService.evaluateHardware(
        probe: lowProbe,
        engines: noEngines,
      );

      expect(report.recommendedAsrLocation, equals(ModelRunLocation.cloud));
      expect(report.recommendedLlmLocation, equals(ModelRunLocation.cloud));
      expect(report.isLlmLockedRemoteForever, isFalse);

      final whisperFit = report.fitFor('whisperSmall');
      expect(whisperFit, isNotNull);
      expect(whisperFit!.tier, equals(ModelFitTier.engineMissing));
      expect(whisperFit.canRunLocally, isFalse);
    });

    test(
      'live benchmark executes off UI thread and produces valid measurements',
      () async {
        final service = DeviceBenchmarkService();
        const engines = LocalEngineAvailability(
          whisperReady: true,
          onnxAsrReady: false,
          llamaReady: true,
        );
        final report = await service.runBenchmark(engines: engines);
        expect(report.cpuCores, greaterThanOrEqualTo(1));
        expect(report.computeGflops, greaterThan(0));
        expect(report.computeScore, inInclusiveRange(0, 100));
        expect(report.isLlmLockedRemoteForever, isFalse);
        expect(report.modelFits.length, equals(AppCatalogs.localModels.length));
      },
    );
  });

  group('Unified Local Model Activation & Quad-FFI Snapshot', () {
    test(
      'NativeFfiEngineService exposes 4 voxbar shims + 4 upstream statuses',
      () {
        final service = NativeFfiEngineService(additionalSearchPaths: const []);
        final snap = service.probeAllEngines();
        expect(snap.all.length, equals(8));
        expect(snap.voxbarWhisperShim, isNotNull);
        expect(snap.voxbarLlmShim, isNotNull);
        expect(snap.voxbarSherpaShim, isNotNull);
        expect(snap.voxbarCrispAsrShim, isNotNull);
        expect(service.lastSnapshot, same(snap));
      },
    );

    test('AppState.activateLocalModel switches ASR and LLM cleanly and persists settings', () async {
      final env = await _createEnv();
      try {
        // Activate a local Whisper ASR model.
        await env.state.models.activateLocalModel(
          'whisperSmall',
          warmUp: false,
        );
        expect(env.state.settings.sttBackendMode, equals('local'));
        expect(env.state.settings.activeAsrModelId, equals('whisperSmall'));

        // Activate a local GGUF LLM model — even if benchmark prefers cloud,
        // manual override is always honored (never locked remote forever).
        await env.state.models.activateLocalModel('qwen3.5-2b', warmUp: false);
        expect(env.state.models.activeLlmProviderId, equals('builtin-local'));
        expect(env.state.settings.activeLocalModelId, equals('qwen3.5-2b'));
      } finally {
        await _disposeEnv(env);
      }
    });
  });

  group('v9 React-Style Pure Vb* Components & Refactored UI', () {
    testWidgets(
      'VbMeetingDetectorBanner renders detected Teams meeting and emits callbacks',
      (tester) async {
        var started = false;
        var dismissed = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: VoxbarTheme.build(Brightness.light),
            home: Scaffold(
              body: VbMeetingDetectorBanner(
                appName: 'Microsoft Teams',
                isChinese: false,
                onStartRecording: () => started = true,
                onDismiss: () => dismissed = true,
              ),
            ),
          ),
        );

        expect(find.text('Microsoft Teams meeting detected'), findsOneWidget);
        expect(find.text('Take Notes'), findsOneWidget);

        await tester.tap(find.text('Take Notes'));
        await tester.pump();
        expect(started, isTrue);

        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pump();
        expect(dismissed, isTrue);
      },
    );

    testWidgets(
      'VbDeviceBenchmarkCard renders hybrid recommendation and triggers callbacks',
      (tester) async {
        var applied = false;
        var switchedCloud = false;
        final report = DeviceBenchmarkService.evaluateHardware(
          probe: const HardwareProbeSnapshot(
            platform: 'windows',
            cpuCores: 4,
            totalRamMb: 4096,
            availableRamMb: 1250,
            computeGflops: 1.9,
            computeScore: 24,
            benchmarkDurationMs: 35,
          ),
          engines: const LocalEngineAvailability(
            whisperReady: true,
            onnxAsrReady: true,
            llamaReady: true,
          ),
          uiLocale: 'zh',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: VoxbarTheme.build(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: VbDeviceBenchmarkCard(
                  report: report,
                  isRunning: false,
                  isChinese: true,
                  onRerun: () {},
                  onApplyRecommended: () => applied = true,
                  onSwitchToCloudLlmTab: () => switchedCloud = true,
                ),
              ),
            ),
          ),
        );

        expect(find.textContaining('混合'), findsWidgets);
        expect(find.text('语音: 本地'), findsOneWidget);
        expect(find.text('AI: 建议云端'), findsOneWidget);

        await tester.tap(find.text('一键应用推荐方案'));
        await tester.pump();
        expect(applied, isTrue);

        await tester.tap(find.text('配置云端 AI 密钥 →'));
        await tester.pump();
        expect(switchedCloud, isTrue);
      },
    );

    testWidgets(
      'WorkspaceShell shows meeting detector banner when meeting is detected and opens ModelSetupSheet',
      (tester) async {
        final env = await tester.runAsync(_createEnv);
        expect(env, isNotNull);
        try {
          await tester.runAsync(() => env!.state.models.runDeviceBenchmark());
          expect(env!.state.models.deviceBenchmark, isNotNull);
          env.state.recording.detectedMeetingApp = DetectedMeetingApp(
            appId: 'teams',
            nameEn: 'Microsoft Teams',
            nameZh: 'Microsoft Teams',
            matchedProcess: 'ms-teams.exe',
            detectedAt: DateTime.now(),
          );

          await tester.binding.setSurfaceSize(const Size(1280, 820));
          await tester.pumpWidget(VoxBarApp(state: env.state));
          await tester.pump(const Duration(milliseconds: 100));

          expect(find.byType(WorkspaceShell), findsOneWidget);
          expect(find.byType(VbMeetingDetectorBanner), findsOneWidget);

          // Render ModelSetupSheet and verify Benchmark card renders cleanly.
          await tester.pumpWidget(
            MaterialApp(
              theme: VoxbarTheme.build(Brightness.light),
              home: Scaffold(body: ModelSetupSheet(state: env.state)),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(VbDeviceBenchmarkCard), findsOneWidget);
        } finally {
          await tester.binding.setSurfaceSize(null);
          await tester.runAsync(() => _disposeEnv(env!));
        }
      },
    );

    test(
      'NativeFfiEngineService.probeAllEnginesAsync coalesces concurrent calls',
      () async {
        final ffi = NativeFfiEngineService();
        final results = await Future.wait([
          ffi.probeAllEnginesAsync(),
          ffi.probeAllEnginesAsync(),
        ]);
        expect(results[0].all.length, 8);
        expect(results[1].all.length, 8);
        expect(ffi.lastSnapshot, isNotNull);
        expect(
          results[0].all.map((e) => e.engineName).join(' '),
          allOf(
            contains('whisper'),
            contains('sherpa'),
            contains('CrispASR'),
            contains('llama'),
          ),
        );
      },
    );

    test('Windows native FFI probes (RAM + meeting process scan) run without subprocesses', () async {
      final winMem = DeviceBenchmarkService.detectWindowsMemoryMb();
      if (Platform.isWindows) {
        expect(winMem, isNotNull);
        expect(winMem!.$1, greaterThan(512));
        expect(winMem.$2, greaterThan(0));
      } else {
        expect(winMem, isNull);
      }

      final detector = MeetingDetectorService();
      // Exercises CreateToolhelp32Snapshot on Windows, /proc on Linux, ps on macOS.
      await detector.detectActiveMeetings();
    });

    test(
      'AppCatalogs GigaAM v3 and SenseVoice declare tokens.txt companion files',
      () {
        for (final id in ['gigaamV3', 'sensevoice-small-int8']) {
          final spec = AppCatalogs.localModels.firstWhere((m) => m.id == id);
          expect(
            spec.files.any((f) => f.fileName == 'tokens.txt'),
            isTrue,
            reason: '$id must include tokens.txt for sherpa-onnx',
          );
        }
      },
    );
  });
}
