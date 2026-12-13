import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../data/local_database.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/device_benchmark_service.dart';
import '../../services/local_runtime_service.dart';
import '../../services/model_download_service.dart';
import '../../services/native_ffi_engine_service.dart';
import '../../services/speaker_pipeline.dart';
import 'settings_controller.dart';

/// Snapshot of whether the app's default on-device or configured cloud models
/// are ready to transcribe speech (STT) and generate AI summaries/answers (LLM).
class ModelReadinessReport {
  const ModelReadinessReport({
    required this.sttReady,
    required this.llmReady,
    required this.sttIsCloud,
    required this.llmIsCloud,
    required this.sttBlockedByPrivateAi,
    required this.llmBlockedByPrivateAi,
    required this.sttModeLabel,
    required this.llmModeLabel,
    required this.recommendedAsrModelId,
    required this.recommendedLlmModelId,
    this.sttEngineReady = false,
    this.llmEngineReady = false,
    this.sttEngineHint = '',
    this.llmEngineHint = '',
  });

  final bool sttReady;
  final bool llmReady;
  final bool sttIsCloud;
  final bool llmIsCloud;
  final bool sttBlockedByPrivateAi;
  final bool llmBlockedByPrivateAi;
  final String sttModeLabel;
  final String llmModeLabel;
  final String recommendedAsrModelId;
  final String recommendedLlmModelId;
  final bool sttEngineReady;
  final bool llmEngineReady;
  final String sttEngineHint;
  final String llmEngineHint;

  bool get allReady => sttReady && llmReady;
  bool get needsSttSetup => !sttReady;
  bool get needsLlmSetup => !llmReady;
}

/// Owns everything about on-device AI models: the local model catalog and
/// install state, background downloads (with per-model progress notifiers),
/// activation, STT/LLM readiness, the hardware benchmark advisor, in-process
/// FFI engine status, and optional local HTTP runtimes.
class ModelController extends ChangeNotifier {
  ModelController({
    required this.db,
    required this.settingsController,
    required this.aiRouter,
    required this.modelDownloader,
    required this.nativeFfi,
    required this.localRuntime,
    required this.deviceBenchmarkService,
    required this.onMessage,
  });

  final LocalDatabase db;
  final SettingsController settingsController;
  final AiRouterService aiRouter;
  final ModelDownloadService modelDownloader;
  final NativeFfiEngineService nativeFfi;
  final LocalRuntimeService localRuntime;
  final DeviceBenchmarkService deviceBenchmarkService;
  final void Function(String message) onMessage;

  static const List<String> _llmOperationKeys = [
    'summary',
    'liveTimeline',
    'groundedChat',
    'knowledgeScan',
    'dictationPolish',
    'notesAi',
    'briefing',
    'skillRun',
    'briefGeneration',
  ];

  WorkspaceSettings get settings => settingsController.settings;
  List<AiProviderProfile> get providers => settingsController.providers;
  bool get _isChineseLocale => settingsController.isChinese;

  List<LocalModelSpec> localModels = [];
  int totalInstalledModelBytes = 0;
  Map<String, LocalRuntimeStatus> runtimeStatuses = {};
  NativeFfiStatusSnapshot? ffiStatusSnapshot;
  List<FfiEngineAvailability> ffiEngineStatuses = [];
  DeviceBenchmarkReport? deviceBenchmark;
  bool benchmarkRunning = false;
  bool warmingUpLocalModel = false;
  String? warmingUpModelId;
  String? lastLocalModelActivationNote;
  HardwareProfile hardwareProfile = const HardwareProfile(
    platform: 'unknown',
    cpuCores: 4,
    estimatedRamGb: 8,
    tierLabel: 'Detecting...',
  );
  ModelRecommendation modelRecommendation = const ModelRecommendation(
    llmModelId: 'qwen3.5-4b',
    asrModelId: 'cohere-transcribe-2-nano-q5_k',
    vadModelId: 'silero-vad',
    diarizerModelId: 'sortformer-4spk',
    rationale: '',
  );

  bool _disposed = false;
  final Map<String, ValueNotifier<ModelDownloadProgress?>> _downloadProgress =
      {};

  void _message(String message) {
    if (!_disposed) onMessage(message);
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  Timer? _idleUnloadTimer;

  /// Checks once a minute for local models left unused longer than
  /// [WorkspaceSettings.modelIdleUnloadMinutes] and frees their memory.
  /// [isRecording] keeps the speech model loaded during a recording.
  void startIdleModelUnloading({required bool Function() isRecording}) {
    _idleUnloadTimer?.cancel();
    _idleUnloadTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(unloadIdleModels(keepAsr: isRecording())),
    );
  }

  /// Frees models idle for longer than the configured limit (no-op when the
  /// limit is 0). Returns the released engine families (`asr`, `llm`).
  Future<Set<String>> unloadIdleModels({
    bool keepAsr = false,
    DateTime? now,
  }) async {
    final minutes = settings.modelIdleUnloadMinutes;
    if (_disposed || minutes <= 0) return const {};
    return nativeFfi.releaseIdleModels(
      idleFor: Duration(minutes: minutes),
      keepAsr: keepAsr,
      now: now,
    );
  }

  @override
  void dispose() {
    _idleUnloadTimer?.cancel();
    _disposed = true;
    for (final notifier in _downloadProgress.values) {
      notifier.dispose();
    }
    super.dispose();
  }

  /// Detects hardware and scans the models directory for installed models.
  Future<void> load() async {
    hardwareProfile = aiRouter.detectHardwareProfile();
    modelRecommendation = aiRouter.recommendModels(
      hardwareProfile,
      preferredLocale: settings.uiLocale,
    );
    localModels = await modelDownloader.refreshCatalog(AppCatalogs.localModels);
    totalInstalledModelBytes = await modelDownloader.totalInstalledBytes(
      localModels,
    );
    if (nativeFfi.lastSnapshot != null) {
      ffiStatusSnapshot = nativeFfi.lastSnapshot;
      ffiEngineStatuses = ffiStatusSnapshot!.all;
    }
  }

  /// Absolute path of an installed model (by id, file name, or display name).
  String? resolveInstalledLocalModelPath(String modelId) {
    final target = modelId.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final m in localModels) {
      if (!m.isInstalled || (m.localPath ?? '').isEmpty) continue;
      if (m.id.toLowerCase() == target ||
          m.fileName.toLowerCase() == target ||
          m.name.toLowerCase() == target) {
        return m.localPath;
      }
    }
    return null;
  }

  /// Live byte-level progress for a model download. Rows listen to this
  /// directly; download progress never rebuilds the rest of the app.
  ValueListenable<ModelDownloadProgress?> downloadProgressListenable(
    String modelId,
  ) => _downloadProgress.putIfAbsent(
    modelId,
    () => ValueNotifier<ModelDownloadProgress?>(null),
  );

  bool isModelDownloading(String modelId) =>
      _downloadProgress[modelId]?.value?.isDownloading ?? false;

  Future<List<FfiEngineAvailability>> refreshNativeFfiEnginesAsync() async {
    ffiStatusSnapshot = await _probeEngines(force: true);
    ffiEngineStatuses = ffiStatusSnapshot!.all;
    notifyListeners();
    return ffiEngineStatuses;
  }

  Future<NativeFfiStatusSnapshot>? _engineProbe;
  DateTime? _engineProbeAt;

  /// Probes the native engine libraries, sharing one probe between callers
  /// that run together (startup triggers several) unless [force]d.
  Future<NativeFfiStatusSnapshot> _probeEngines({bool force = false}) {
    final existing = _engineProbe;
    final at = _engineProbeAt;
    if (!force &&
        existing != null &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 1)) {
      return existing;
    }
    _engineProbeAt = DateTime.now();
    return _engineProbe = nativeFfi.probeAllEnginesAsync();
  }

  static const _hardwareProbeKey = 'hardware_probe_v1';

  /// The hardware probe saved by an earlier launch, if it still describes
  /// this machine (same platform and core count, under 30 days old).
  Future<HardwareProbeSnapshot?> _cachedHardwareProbe() async {
    try {
      final raw = await db.readKv(_hardwareProbeKey);
      if (raw == null) return null;
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final savedAt = DateTime.tryParse(json['savedAt'] as String? ?? '');
      final probe = HardwareProbeSnapshot.fromJson(json['probe']);
      if (probe == null ||
          savedAt == null ||
          DateTime.now().difference(savedAt) > const Duration(days: 30) ||
          probe.platform != Platform.operatingSystem ||
          probe.cpuCores != Platform.numberOfProcessors) {
        return null;
      }
      return probe;
    } catch (_) {
      return null;
    }
  }

  /// Resolves the live `LocalModelSpec` (including current `isInstalled` /
  /// `downloadProgress` state) from [localModels], falling back to the catalog.
  LocalModelSpec? liveLocalModelById(String id) {
    for (final m in localModels) {
      if (m.id == id) return m;
    }
    return AppCatalogs.modelById(id);
  }

  String get activeLlmProviderId =>
      settings.operationProviderMap['groundedChat'] ??
      settings.operationProviderMap['summary'] ??
      'builtin-local';

  /// Picks the benchmark-recommended (or compact default) on-device ASR model
  /// from [AppCatalogs.localModels] across all platforms.
  String get recommendedDefaultAsrModelId {
    final active = liveLocalModelById(settings.activeAsrModelId);
    if (active != null &&
        active.kind == LocalModelKind.asr &&
        active.isInstalled) {
      return active.id;
    }
    final benchId = deviceBenchmark?.recommendedAsrModelId;
    if (benchId != null && liveLocalModelById(benchId) != null) {
      return benchId;
    }
    // Before the benchmark finishes, prefer the hardware advisor's pick.
    final hwId = modelRecommendation.asrModelId;
    if (liveLocalModelById(hwId)?.kind == LocalModelKind.asr) {
      return hwId;
    }
    if (active != null && active.kind == LocalModelKind.asr) {
      return active.id;
    }
    return _isChineseLocale
        ? 'sensevoice-small-int8'
        : 'cohere-transcribe-2-nano-q5_k';
  }

  /// Picks the benchmark-recommended (or compact default) on-device LLM model
  /// from [AppCatalogs.localModels] across all platforms.
  String get recommendedDefaultLlmModelId {
    final active = liveLocalModelById(settings.activeLocalModelId);
    if (active != null &&
        active.kind == LocalModelKind.llm &&
        active.isInstalled) {
      return active.id;
    }
    final benchId = deviceBenchmark?.recommendedLlmModelId;
    if (benchId != null && liveLocalModelById(benchId) != null) {
      return benchId;
    }
    final hwId = modelRecommendation.llmModelId;
    if (liveLocalModelById(hwId)?.kind == LocalModelKind.llm) {
      return hwId;
    }
    if (active != null && active.kind == LocalModelKind.llm) {
      return active.id;
    }
    return 'qwen3.5-2b';
  }

  /// Computes live readiness for Speech-to-Text (STT) and AI (LLM) models so
  /// the minimalist UI can show a single calm status pill and prompt the user
  /// to download an on-device model or configure a cloud model only when needed.
  ModelReadinessReport get modelReadiness {
    final zh = _isChineseLocale;
    // 1. Speech-to-Text readiness
    final sttMode = settings.sttBackendMode.trim().toLowerCase();
    var sttReady = false;
    var sttIsCloud = false;
    var sttBlockedByPrivateAi = false;
    var sttLabel = zh ? '端侧语音 (未下载)' : 'On-Device STT (Not Downloaded)';

    if (sttMode.isNotEmpty && sttMode != 'local') {
      sttIsCloud = true;
      final hasKey = sttMode == 'azure'
          ? settings.azureSpeechKey.trim().isNotEmpty
          : settings.cloudSttApiKey.trim().isNotEmpty;
      final endpointStr = switch (sttMode) {
        'azure' =>
          settings.azureSpeechEndpoint.trim().isNotEmpty
              ? settings.azureSpeechEndpoint.trim()
              : 'https://${settings.azureSpeechRegion}.stt.speech.microsoft.com',
        'groq' =>
          settings.cloudSttEndpoint.trim().isNotEmpty
              ? settings.cloudSttEndpoint.trim()
              : 'https://api.groq.com/openai/v1/audio/transcriptions',
        'deepgram' =>
          settings.cloudSttEndpoint.trim().isNotEmpty
              ? settings.cloudSttEndpoint.trim()
              : 'https://api.deepgram.com/v1/listen',
        _ =>
          settings.cloudSttEndpoint.trim().isNotEmpty
              ? settings.cloudSttEndpoint.trim()
              : 'https://api.openai.com/v1/audio/transcriptions',
      };
      final probe = AiProviderProfile(
        id: 'stt-readiness-probe',
        name: sttMode,
        type: AiProviderType.openAiCompatible,
        baseUrl: endpointStr,
        modelId: settings.cloudSttModel,
        isLocal: false,
      );
      final trusted = probe.isTrustedWithHosts(settings.trustedLocalHosts);
      sttBlockedByPrivateAi = settings.privateAiMode && !trusted;
      final presetName = switch (sttMode) {
        'openai' => 'OpenAI STT',
        'azure' => 'Azure STT',
        'groq' => 'Groq STT',
        'deepgram' => 'Deepgram STT',
        _ => 'Cloud STT',
      };
      if (hasKey && !sttBlockedByPrivateAi) {
        sttReady = true;
        sttLabel = presetName;
      } else if (sttBlockedByPrivateAi) {
        sttLabel = zh ? '$presetName (隐私模式拦截)' : '$presetName (Private Mode)';
      } else {
        sttLabel = zh ? '$presetName (未配置密钥)' : '$presetName (Needs Key)';
      }
    } else {
      // On-device default mode. Only the *active* ASR model counts: having
      // some other model downloaded does not make transcription work, because
      // the pipeline loads exactly settings.activeAsrModelId.
      final activeAsr = liveLocalModelById(settings.activeAsrModelId);
      final activeAsrInstalled =
          activeAsr != null &&
          activeAsr.kind == LocalModelKind.asr &&
          activeAsr.isInstalled;
      final otherAsrDownloaded = localModels.any(
        (m) => m.kind == LocalModelKind.asr && m.isInstalled,
      );
      final runtimeRunning =
          (runtimeStatuses['onnx']?.running ?? false) ||
          (runtimeStatuses['asr']?.running ?? false);
      if (activeAsrInstalled || runtimeRunning) {
        sttReady = true;
        sttLabel = zh
            ? '端侧 · ${activeAsr?.name ?? "本地语音"}'
            : 'On-Device · ${activeAsr?.name ?? "Local ASR"}';
      } else if (otherAsrDownloaded) {
        sttLabel = zh
            ? '${activeAsr?.name ?? "当前语音模型"} 未下载 · 点击切换已下载模型'
            : '${activeAsr?.name ?? "Active speech model"} not downloaded · switch model';
      } else {
        // Also check if an enabled OpenAI/Cohere BYOK provider has a key and
        // Private AI Mode is off.
        final cloudFallback = providers.any(
          (p) =>
              p.enabled &&
              p.type == AiProviderType.openAiCompatible &&
              p.apiKey.trim().isNotEmpty &&
              (!settings.privateAiMode ||
                  p.isTrustedWithHosts(settings.trustedLocalHosts)),
        );
        if (cloudFallback) {
          sttReady = true;
          sttIsCloud = true;
          sttLabel = zh ? '云端语音就绪' : 'Cloud STT Ready';
        }
      }
    }

    // 2. LLM readiness
    var llmReady = false;
    var llmIsCloud = false;
    var llmBlockedByPrivateAi = false;
    var llmLabel = zh ? '端侧 AI (未下载)' : 'On-Device AI (Not Downloaded)';

    final activeProvId = activeLlmProviderId;
    final activeProvider = providers.cast<AiProviderProfile?>().firstWhere(
      (p) => p?.id == activeProvId,
      orElse: () => providers.isNotEmpty ? providers.first : null,
    );
    final activeLlm = liveLocalModelById(settings.activeLocalModelId);
    final downloadedLlm =
        activeLlm != null &&
        activeLlm.kind == LocalModelKind.llm &&
        activeLlm.isInstalled;

    if (activeProvider != null && !activeProvider.isLocal) {
      llmIsCloud = true;
      final trusted = activeProvider.isTrustedWithHosts(
        settings.trustedLocalHosts,
      );
      llmBlockedByPrivateAi = settings.privateAiMode && !trusted;
      if (activeProvider.apiKey.trim().isNotEmpty && !llmBlockedByPrivateAi) {
        llmReady = true;
        llmLabel = '${activeProvider.name} · ${activeProvider.modelId}';
      } else if (llmBlockedByPrivateAi) {
        llmLabel = zh
            ? '${activeProvider.name} (隐私模式拦截)'
            : '${activeProvider.name} (Private Mode)';
      } else {
        llmLabel = zh
            ? '${activeProvider.name} (未配置密钥)'
            : '${activeProvider.name} (Needs Key)';
      }
    } else {
      final localLlmRunning =
          (runtimeStatuses['llm']?.running ?? false) ||
          (runtimeStatuses['ollama']?.running ?? false);
      if (downloadedLlm || localLlmRunning) {
        llmReady = true;
        final spec = liveLocalModelById(settings.activeLocalModelId);
        llmLabel = zh
            ? '端侧 · ${spec?.name ?? activeProvider?.modelId ?? "本地模型"}'
            : 'On-Device · ${spec?.name ?? activeProvider?.modelId ?? "Local LLM"}';
      }
    }

    final ffi = ffiStatusSnapshot ?? nativeFfi.lastSnapshot;
    var sttEngineReady = sttIsCloud;
    var llmEngineReady = llmIsCloud;
    var sttEngineHint = '';
    var llmEngineHint = '';

    if (!sttIsCloud && sttReady) {
      final spec = liveLocalModelById(settings.activeAsrModelId);
      final engine = (spec?.runtimeEngine ?? '').toLowerCase();
      final ffiOk = engine.contains('crispasr')
          ? (ffi?.isCrispAsrFfiReady ?? false)
          : (ffi?.isSherpaFfiReady ?? false);
      final httpOk =
          (runtimeStatuses['onnx']?.running ?? false) ||
          (runtimeStatuses['asr']?.running ?? false);
      sttEngineReady = ffiOk || httpOk;
      if (ffiOk) {
        sttEngineHint = zh ? '内置 FFI 零依赖引擎' : 'In-process FFI engine';
      } else if (httpOk) {
        sttEngineHint = zh ? '本地服务已连接' : 'Local runtime active';
      } else if (ffi == null) {
        sttEngineHint = zh ? '正在检测内置引擎…' : 'Detecting in-process engine…';
      } else {
        final shimBase = engine.contains('crispasr')
            ? 'voxbar_crispasr'
            : 'voxbar_sherpa';
        final libName = Platform.isWindows
            ? '$shimBase.dll'
            : 'lib$shimBase.so';
        sttEngineHint = zh
            ? '内置语音引擎不可用：未找到 $libName（请使用含原生库的发布包，或运行 scripts/build_native_runtimes）'
            : 'Speech engine unavailable: $libName not found (use a release build with native libraries, or run scripts/build_native_runtimes)';
      }
    }

    if (!llmIsCloud && llmReady) {
      final ffiOk = ffi?.isLlamaFfiReady ?? false;
      final httpOk =
          (runtimeStatuses['llm']?.running ?? false) ||
          (runtimeStatuses['ollama']?.running ?? false);
      llmEngineReady = ffiOk || httpOk;
      if (ffiOk) {
        llmEngineHint = zh ? '内置 FFI 零依赖引擎' : 'In-process FFI engine';
      } else if (httpOk) {
        llmEngineHint = zh ? '本地服务已连接' : 'Local runtime active';
      } else {
        llmEngineHint = zh
            ? '等待内置引擎或本地服务'
            : 'Engine loading / fallback pending';
      }
    }

    return ModelReadinessReport(
      sttReady: sttReady,
      llmReady: llmReady,
      sttIsCloud: sttIsCloud,
      llmIsCloud: llmIsCloud,
      sttBlockedByPrivateAi: sttBlockedByPrivateAi,
      llmBlockedByPrivateAi: llmBlockedByPrivateAi,
      sttModeLabel: sttLabel,
      llmModeLabel: llmLabel,
      recommendedAsrModelId: recommendedDefaultAsrModelId,
      recommendedLlmModelId: recommendedDefaultLlmModelId,
      sttEngineReady: sttEngineReady,
      llmEngineReady: llmEngineReady,
      sttEngineHint: sttEngineHint,
      llmEngineHint: llmEngineHint,
    );
  }

  /// Runs the cross-platform hardware + FFI capability microbenchmark off the
  /// UI thread and caches independent ASR / LLM recommendations (including
  /// Hybrid Mode: Local ASR + Cloud LLM when appropriate).
  Future<DeviceBenchmarkReport> runDeviceBenchmark({
    bool silent = false,
  }) async {
    if (benchmarkRunning && deviceBenchmark != null) {
      return deviceBenchmark!;
    }
    benchmarkRunning = true;
    if (!silent) {
      notifyListeners();
    }
    try {
      ffiStatusSnapshot = await _probeEngines(force: !silent);
      ffiEngineStatuses = ffiStatusSnapshot!.all;
      final engines = LocalEngineAvailability.fromStatus(
        ffiStatus: ffiStatusSnapshot,
        runtimeStatuses: runtimeStatuses,
      );
      // Background (startup) runs reuse the last hardware measurement; an
      // explicit benchmark always measures again.
      final cached = silent ? await _cachedHardwareProbe() : null;
      final report = await deviceBenchmarkService.runBenchmark(
        catalog: localModels.isNotEmpty ? localModels : AppCatalogs.localModels,
        engines: engines,
        uiLocale: settings.uiLocale,
        cachedProbe: cached,
      );
      if (cached == null) {
        unawaited(
          db
              .writeKv(
                _hardwareProbeKey,
                jsonEncode({
                  'savedAt': DateTime.now().toIso8601String(),
                  'probe': report.probe.toJson(),
                }),
              )
              .catchError((Object _) {}),
        );
      }
      deviceBenchmark = report;
      if (!silent) {
        _message(
          _isChineseLocale
              ? '设备评估完成：${report.strategyTitle(isZh: true)}'
              : 'Benchmark complete: ${report.strategyTitle(isZh: false)}',
        );
      }
      return report;
    } finally {
      benchmarkRunning = false;
      notifyListeners();
    }
  }

  /// Returns the latest per-model fit assessment from [deviceBenchmark], or
  /// null if the benchmark has not completed yet.
  ModelFitAssessment? modelFitFor(String modelId) =>
      deviceBenchmark?.fitFor(modelId);

  /// Unified cross-platform activation for ANY local model (ASR, LLM,
  /// Embedding, VAD, Diarizer) on Windows, Linux, Android, and iOS.
  ///
  /// Fixes the issue where selecting a downloaded local model updated the
  /// model ID without switching the active backend (`sttBackendMode` or
  /// `operationProviderMap`) or warming up the in-process FFI engine.
  Future<void> activateLocalModel(String modelId, {bool warmUp = true}) async {
    final spec = localModels.firstWhere(
      (m) => m.id == modelId,
      orElse: () =>
          AppCatalogs.modelById(modelId) ?? AppCatalogs.localModels.first,
    );
    final zh = _isChineseLocale;

    switch (spec.kind) {
      case LocalModelKind.llm:
        final updatedOps = Map<String, String>.from(
          settings.operationProviderMap,
        );
        for (final op in _llmOperationKeys) {
          updatedOps[op] = 'builtin-local';
        }
        settingsController.settings = settings.copyWith(
          activeLocalModelId: spec.id,
          operationProviderMap: updatedOps,
        );
        settingsController.providers = [
          for (final p in providers)
            p.id == 'builtin-local'
                ? p.copyWith(
                    baseUrl: settings.llamaServerUrl,
                    modelId: spec.id,
                    enabled: true,
                  )
                : p,
        ];
        await db.saveProviders(providers);
      case LocalModelKind.embedding:
        settingsController.settings = settings.copyWith(
          activeEmbeddingModelId: spec.id,
        );
      case LocalModelKind.asr:
        settingsController.settings = settings.copyWith(
          activeAsrModelId: spec.id,
          sttBackendMode: 'local',
        );
      case LocalModelKind.vad:
        settingsController.settings = settings.copyWith(
          activeVadModelId: spec.id,
        );
      case LocalModelKind.diarizer:
        settingsController.settings = settings.copyWith(
          diarizationModel: spec.id == nemotronModelId
              ? 'nemotron3'
              : 'sortformer',
        );
      case LocalModelKind.speaker:
        break;
    }
    await db.saveSettings(settings);

    ffiStatusSnapshot ??= await nativeFfi.probeAllEnginesAsync();
    ffiEngineStatuses = ffiStatusSnapshot!.all;

    // Warm up in-process FFI engine off the UI thread when installed.
    final localPath = spec.localPath;
    if (warmUp &&
        spec.isInstalled &&
        localPath != null &&
        localPath.isNotEmpty) {
      final engineLower = spec.runtimeEngine.toLowerCase();
      final canWarmAsr =
          spec.kind == LocalModelKind.asr &&
          ((engineLower == 'crispasr' &&
                  (ffiStatusSnapshot?.isCrispAsrFfiReady ?? false)) ||
              (engineLower == 'onnx-asr' &&
                  (ffiStatusSnapshot?.isSherpaFfiReady ?? false)));
      final canWarmLlama =
          spec.kind == LocalModelKind.llm &&
          engineLower.contains('llama') &&
          (ffiStatusSnapshot?.isLlamaFfiReady ?? false);

      if (canWarmAsr || canWarmLlama) {
        warmingUpLocalModel = true;
        warmingUpModelId = spec.id;
        lastLocalModelActivationNote = zh
            ? '正在后台预热 ${spec.name}（内置 FFI 引擎）…'
            : 'Warming up ${spec.name} in-process (FFI)…';
        notifyListeners();
        try {
          final ok = canWarmAsr
              ? await nativeFfi.warmupAsrModel(
                  runtimeEngine: engineLower,
                  modelPath: localPath,
                )
              : await nativeFfi.warmupLlamaModel(localPath);
          lastLocalModelActivationNote = ok
              ? (zh
                    ? '${spec.name} 已在内置 FFI 引擎就绪，无需额外 .exe'
                    : '${spec.name} ready in-process via FFI (zero external .exe)')
              : (zh
                    ? '${spec.name} 预热失败，请检查模型文件是否完整'
                    : '${spec.name} warm-up failed; verify model file integrity');
        } finally {
          warmingUpLocalModel = false;
          warmingUpModelId = null;
        }
      } else if (spec.kind == LocalModelKind.asr ||
          spec.kind == LocalModelKind.llm) {
        lastLocalModelActivationNote = zh
            ? '已切换至本地 ${spec.name}（将按内置 FFI → 本地服务顺序自动执行）'
            : 'Activated local ${spec.name} (in-process FFI with local runtime fallback)';
      }
    } else if (!spec.isInstalled) {
      lastLocalModelActivationNote = zh
          ? '已选择 ${spec.name}，下载完成后即可离线运行'
          : 'Selected ${spec.name}; download weights to run offline';
    }

    _message(
      lastLocalModelActivationNote ??
          'Active ${spec.kind.name.toUpperCase()} model set to ${spec.name}.',
    );
    notifyListeners();
  }

  /// Applies the current [deviceBenchmark] recommendation:
  /// - Local ASR when recommended (`sttBackendMode = 'local'`, selects best ASR).
  /// - Local LLM when recommended, OR Hybrid Mode (Local ASR + existing Cloud
  ///   LLM) when local LLM is too heavy for this device.
  /// Never permanently locks LLM to remote — the user can switch back anytime.
  Future<void> applyBenchmarkRecommendation() async {
    final report = deviceBenchmark ?? await runDeviceBenchmark(silent: true);
    final zh = _isChineseLocale;

    if (report.recommendedAsrLocation == ModelRunLocation.local &&
        report.recommendedAsrModelId.isNotEmpty) {
      await activateLocalModel(report.recommendedAsrModelId, warmUp: false);
    }

    if (report.recommendedLlmLocation == ModelRunLocation.local &&
        report.recommendedLlmModelId != null) {
      await activateLocalModel(report.recommendedLlmModelId!, warmUp: false);
      _message(
        zh
            ? '已应用推荐配置：全本地模式（语音 + AI）'
            : 'Applied recommendation: Full On-Device (ASR + LLM)',
      );
      notifyListeners();
      return;
    }

    // Hybrid Mode: Local ASR + Cloud LLM (switch LLM ops to first configured
    // cloud provider if available, without locking out future local LLM use).
    final readyCloud = providers.cast<AiProviderProfile?>().firstWhere(
      (p) => p != null && !p.isLocal && p.enabled && p.apiKey.trim().isNotEmpty,
      orElse: () => null,
    );
    if (readyCloud != null) {
      final updatedOps = Map<String, String>.from(
        settings.operationProviderMap,
      );
      for (final op in _llmOperationKeys) {
        updatedOps[op] = readyCloud.id;
      }
      await settingsController.updateSettings(
        settings.copyWith(
          operationProviderMap: updatedOps,
          privateAiMode: false,
        ),
      );
      _message(
        zh
            ? '已应用混合推荐：本地语音转写 + 云端 AI（${readyCloud.name}）'
            : 'Applied Hybrid Mode: Local ASR + Cloud AI (${readyCloud.name})',
      );
    } else {
      _message(
        zh ? '已启用本地语音转写；请配置一个云端 AI 密钥以完成混合模式（也可随时手动选用本地小模型）' : 'Local ASR selected; add a Cloud AI key to complete Hybrid Mode (or override with a small local LLM anytime)',
      );
    }
    notifyListeners();
  }

  /// 1-tap configuration for any curated Cloud LLM preset (OpenAI, Azure
  /// OpenAI, Anthropic Claude, Google Gemini, DeepSeek, Groq, OpenRouter).
  Future<void> configureCloudLlmPreset({
    required CloudLlmPreset preset,
    required String apiKey,
    String? baseUrl,
    String? modelId,
    bool disablePrivateAiIfNeeded = true,
  }) async {
    final effectiveUrl = (baseUrl != null && baseUrl.trim().isNotEmpty)
        ? baseUrl.trim()
        : preset.defaultBaseUrl;
    final effectiveModel = (modelId != null && modelId.trim().isNotEmpty)
        ? modelId.trim()
        : preset.defaultModelId;
    final profile = AiProviderProfile(
      id: preset.id,
      name: preset.name,
      type: preset.providerType,
      baseUrl: effectiveUrl,
      modelId: effectiveModel,
      apiKey: apiKey.trim(),
      isLocal: false,
      enabled: true,
    );

    final idx = providers.indexWhere((p) => p.id == profile.id);
    if (idx >= 0) {
      providers[idx] = profile;
    } else {
      providers.add(profile);
    }
    await db.saveProviders(providers);

    final shouldUnlockCloud =
        disablePrivateAiIfNeeded &&
        settings.privateAiMode &&
        !profile.isTrustedWithHosts(settings.trustedLocalHosts);
    final updatedOps = Map<String, String>.from(settings.operationProviderMap);
    for (final op in _llmOperationKeys) {
      updatedOps[op] = profile.id;
    }
    await settingsController.updateSettings(
      settings.copyWith(
        operationProviderMap: updatedOps,
        privateAiMode: shouldUnlockCloud ? false : settings.privateAiMode,
      ),
    );
    _message('Configured ${preset.name} (${profile.modelId})');
    notifyListeners();
  }

  /// 1-tap configuration for any curated Cloud STT preset (OpenAI Speech,
  /// Azure AI Speech STT, Groq Whisper, Deepgram Nova-3, Custom).
  Future<void> configureCloudSttPreset({
    required String mode,
    required String apiKey,
    String? model,
    String? endpoint,
    String? azureRegion,
    bool disablePrivateAiIfNeeded = true,
  }) async {
    final normalizedMode = mode.trim().toLowerCase();
    final isAzure = normalizedMode == 'azure';
    final nextSettings = settings.copyWith(
      sttBackendMode: normalizedMode,
      cloudSttApiKey: isAzure ? settings.cloudSttApiKey : apiKey.trim(),
      cloudSttModel: (model != null && model.trim().isNotEmpty)
          ? model.trim()
          : settings.cloudSttModel,
      cloudSttEndpoint: endpoint != null
          ? endpoint.trim()
          : settings.cloudSttEndpoint,
      azureSpeechKey: isAzure ? apiKey.trim() : settings.azureSpeechKey,
      azureSpeechRegion: (azureRegion != null && azureRegion.trim().isNotEmpty)
          ? azureRegion.trim()
          : settings.azureSpeechRegion,
      azureSpeechEndpoint: isAzure && endpoint != null
          ? endpoint.trim()
          : settings.azureSpeechEndpoint,
      privateAiMode: (disablePrivateAiIfNeeded && normalizedMode != 'local')
          ? false
          : settings.privateAiMode,
    );
    await settingsController.updateSettings(nextSettings);
    _message('Configured Cloud STT backend: $normalizedMode');
    notifyListeners();
  }

  /// Switches both Speech-to-Text and AI back to built-in on-device defaults
  /// and enables Private AI Mode for zero external network calls.
  Future<void> useOnDeviceDefaultModels({bool enablePrivateAi = true}) async {
    final updatedOps = Map<String, String>.from(settings.operationProviderMap);
    for (final op in _llmOperationKeys) {
      updatedOps[op] = 'builtin-local';
    }
    await settingsController.updateSettings(
      settings.copyWith(
        sttBackendMode: 'local',
        operationProviderMap: updatedOps,
        privateAiMode: enablePrivateAi,
      ),
    );
    _message('Switched STT & LLM to built-in on-device defaults');
    notifyListeners();
  }

  bool isModelActive(LocalModelSpec model) => switch (model.kind) {
    LocalModelKind.llm => settings.activeLocalModelId == model.id,
    LocalModelKind.embedding => settings.activeEmbeddingModelId == model.id,
    LocalModelKind.asr => settings.activeAsrModelId == model.id,
    LocalModelKind.vad => settings.activeVadModelId == model.id,
    LocalModelKind.diarizer => activeDiarizerModelId == model.id,
    LocalModelKind.speaker => model.isInstalled,
  };

  /// The installed diarizer that sessions use (TalkBar's model choice and
  /// speaker mode), or null.
  String? get activeDiarizerModelId => pickDiarizerModel(
    choice: settings.diarizationModel,
    speakerMode: settings.speakerMode,
    isInstalled: (id) => liveLocalModelById(id)?.isInstalled ?? false,
  );

  /// Silero VAD and WeSpeaker: the small models every recording uses to
  /// detect speech and recognize voices.
  Future<void> downloadSpeechHelpers() async {
    for (final id in const [sileroVadModelId, speakerEmbeddingModelId]) {
      final spec = liveLocalModelById(id);
      if (spec == null || spec.isInstalled || isModelDownloading(id)) continue;
      await downloadLocalModel(spec);
    }
  }

  /// Downloads [model] on the background download worker. Byte progress goes
  /// to [downloadProgressListenable] only; [AppState] notifies listeners just
  /// when the download starts and when it settles. Closing the dialog that
  /// started it does not stop it — use [cancelModelDownload].
  Future<void> downloadLocalModel(LocalModelSpec model) async {
    if (isModelDownloading(model.id)) return;
    final progress = _downloadProgress.putIfAbsent(
      model.id,
      () => ValueNotifier<ModelDownloadProgress?>(null),
    );
    progress.value = ModelDownloadProgress(
      modelId: model.id,
      receivedBytes: 0,
      totalBytes: model.sizeBytes,
      isDownloading: true,
      stage: 'starting',
    );
    localModels = [
      for (final m in localModels)
        m.id == model.id
            ? m.copyWith(downloadProgress: 0.0, clearError: true)
            : m,
    ];
    notifyListeners();
    try {
      await modelDownloader.downloadModel(
        spec: model,
        huggingFaceMirror: settings.huggingFaceMirror,
        onProgress: (p) {
          if (!_disposed) progress.value = p;
        },
      );
      if (_disposed) return;
      localModels = await modelDownloader.refreshCatalog(
        AppCatalogs.localModels,
      );
      totalInstalledModelBytes = await modelDownloader.totalInstalledBytes(
        localModels,
      );
      final activated = await _activateIfNoUsableModelOfKind(model.id);
      _message(
        activated
            ? 'Downloaded, verified & activated ${model.name}.'
            : 'Downloaded & SHA-256 verified ${model.name}.',
      );
    } catch (e) {
      if (_disposed) return;
      final cancelled = e is StateError;
      localModels = [
        for (final m in localModels)
          m.id == model.id
              ? m.copyWith(
                  clearProgress: true,
                  downloadError: cancelled ? 'Cancelled by user' : e.toString(),
                )
              : m,
      ];
      _message(
        cancelled
            ? 'Download cancelled: ${model.name}.'
            : 'Download failed for ${model.name}: $e',
      );
    } finally {
      if (!_disposed) progress.value = null;
    }
  }

  /// After a download, makes the new model active when the currently selected
  /// model of the same kind is not installed. Otherwise a freshly downloaded
  /// speech model would sit unused while transcription keeps targeting the
  /// (missing) default model and silently falls back.
  Future<bool> _activateIfNoUsableModelOfKind(String modelId) async {
    final spec = liveLocalModelById(modelId);
    if (spec == null || !spec.isInstalled) return false;
    final activeId = switch (spec.kind) {
      LocalModelKind.asr => settings.activeAsrModelId,
      LocalModelKind.llm => settings.activeLocalModelId,
      LocalModelKind.embedding => settings.activeEmbeddingModelId,
      LocalModelKind.vad => settings.activeVadModelId,
      // Used automatically whenever installed.
      LocalModelKind.diarizer || LocalModelKind.speaker => spec.id,
    };
    if (activeId == spec.id) return false;
    final active = liveLocalModelById(activeId);
    if (active != null && active.isInstalled) return false;
    await activateLocalModel(spec.id, warmUp: false);
    return true;
  }

  void cancelModelDownload(String modelId) {
    modelDownloader.cancelDownload(modelId);
    localModels = [
      for (final m in localModels)
        m.id == modelId
            ? m.copyWith(
                clearProgress: true,
                downloadError: 'Cancelled by user',
              )
            : m,
    ];
    notifyListeners();
  }

  Future<bool> verifyLocalModel(LocalModelSpec model) async {
    final result = await modelDownloader.verifyModel(model);
    localModels = await modelDownloader.refreshCatalog(AppCatalogs.localModels);
    totalInstalledModelBytes = await modelDownloader.totalInstalledBytes(
      localModels,
    );
    _message(
      result.verified
          ? 'SHA-256 verification passed for ${model.name}.'
          : 'Verification failed for ${model.name}: ${result.message}',
    );
    return result.verified;
  }

  Future<void> deleteLocalModel(LocalModelSpec model) async {
    try {
      await nativeFfi.releaseCachedModels().timeout(const Duration(seconds: 3));
    } catch (_) {
      // Best-effort release so Windows releases file handles before unlink.
    }
    await modelDownloader.deleteModel(model);
    localModels = await modelDownloader.refreshCatalog(AppCatalogs.localModels);
    totalInstalledModelBytes = await modelDownloader.totalInstalledBytes(
      localModels,
    );
    _message('Removed local model ${model.name}.');
  }

  Future<void> selectActiveLocalModel(String modelId) =>
      activateLocalModel(modelId);

  Future<void> refreshRuntimeStatuses() async {
    runtimeStatuses = await localRuntime.inspectAllStatuses(settings);
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<LocalRuntimeStatus> startLocalRuntime(String role) async {
    late LocalRuntimeStatus status;
    switch (role) {
      case 'llm':
        final spec = localModels.firstWhere(
          (m) => m.id == settings.activeLocalModelId,
          orElse: () =>
              AppCatalogs.modelById(settings.activeLocalModelId) ??
              AppCatalogs.localModels.first,
        );
        final path = await modelDownloader.resolveRuntimePath(spec);
        if (path == null) {
          _message('Download ${spec.name} before starting llama-server.');
          return localRuntime.inspectRoleStatus('llm', settings);
        }
        status = await localRuntime.startLlmServer(
          settings: settings,
          model: spec,
          modelPath: path,
        );
      case 'embedding':
        final spec = localModels.firstWhere(
          (m) => m.id == settings.activeEmbeddingModelId,
          orElse: () =>
              AppCatalogs.modelById(settings.activeEmbeddingModelId) ??
              AppCatalogs.localModels.firstWhere(
                (m) => m.kind == LocalModelKind.embedding,
              ),
        );
        final path = await modelDownloader.resolveRuntimePath(spec);
        if (path == null) {
          _message(
            'Download ${spec.name} before starting the BGE-M3 embedding server.',
          );
          return localRuntime.inspectRoleStatus('embedding', settings);
        }
        status = await localRuntime.startEmbeddingServer(
          settings: settings,
          model: spec,
          modelPath: path,
        );
      case 'asr':
        final spec = localModels.firstWhere(
          (m) => m.id == settings.activeAsrModelId,
          orElse: () =>
              AppCatalogs.modelById(settings.activeAsrModelId) ??
              AppCatalogs.localModels.firstWhere(
                (m) => m.runtimeEngine == 'crispasr',
              ),
        );
        if (spec.runtimeEngine != 'crispasr') {
          _message(
            '${spec.name} uses the ONNX Speech Worker — start the ONNX runtime instead.',
          );
          return localRuntime.inspectRoleStatus('asr', settings);
        }
        final path = await modelDownloader.resolveRuntimePath(spec);
        if (path == null) {
          _message('Download ${spec.name} before starting crispasr.');
          return localRuntime.inspectRoleStatus('asr', settings);
        }
        status = await localRuntime.startAsrServer(
          settings: settings,
          model: spec,
          modelPath: path,
        );
      case 'onnx':
        final modelsRoot = (await modelDownloader.modelsDirectory()).path;
        final asrSpec = AppCatalogs.modelById(settings.activeAsrModelId);
        final asrPath = asrSpec?.runtimeEngine == 'onnx-asr'
            ? await modelDownloader.resolveRuntimePath(asrSpec!)
            : null;
        status = await localRuntime.startOnnxWorker(
          settings: settings,
          modelsDir: modelsRoot,
          asrModelPath: asrPath,
        );
      default:
        status = await localRuntime.inspectRoleStatus(role, settings);
    }
    runtimeStatuses = {...runtimeStatuses, role: status};
    _message('Runtime [$role]: ${status.message}');
    return status;
  }

  Future<void> stopLocalRuntime(String role) async {
    await localRuntime.stopRole(role);
    await refreshRuntimeStatuses();
    _message('Stopped local runtime [$role].');
  }

  Future<void> autoStartInstalledRuntimes() async {
    if (!localRuntime.supportsProcessManagement) return;
    final llmSpec = AppCatalogs.modelById(settings.activeLocalModelId);
    if (llmSpec != null &&
        await modelDownloader.resolveRuntimePath(llmSpec) != null) {
      await startLocalRuntime('llm');
    }
    final asrSpec = AppCatalogs.modelById(settings.activeAsrModelId);
    if (asrSpec != null &&
        await modelDownloader.resolveRuntimePath(asrSpec) != null) {
      await startLocalRuntime(
        asrSpec.runtimeEngine == 'crispasr' ? 'asr' : 'onnx',
      );
    }
    final embSpec = AppCatalogs.modelById(settings.activeEmbeddingModelId);
    if (embSpec != null &&
        await modelDownloader.resolveRuntimePath(embSpec) != null) {
      await startLocalRuntime('embedding');
    }
  }
}
