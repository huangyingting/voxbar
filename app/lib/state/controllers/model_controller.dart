import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../data/app_catalogs.dart';
import '../../data/local_database.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/device_benchmark_service.dart';
import '../../services/disk_space.dart';
import '../../services/model_download_service.dart';
import '../../services/native_ffi_engine_service.dart';
import '../../services/speaker_pipeline.dart';
import '../../services/transcription_languages.dart';
import 'settings_controller.dart';
import '../../services/op_trace.dart';

/// Snapshot of whether speech-to-text (on-device or cloud) and AI (VoxBar
/// Cloud or the user's own provider) are ready.
class ModelReadinessReport {
  const ModelReadinessReport({
    required this.sttReady,
    required this.llmReady,
    required this.sttIsCloud,
    required this.llmIsVoxbarCloud,
    required this.sttBlockedByPrivateAi,
    required this.llmBlockedByPrivateAi,
    required this.sttModeLabel,
    required this.llmModeLabel,
    required this.recommendedAsrModelId,
    this.sttEngineReady = false,
    this.sttEngineHint = '',
  });

  final bool sttReady;
  final bool llmReady;
  final bool sttIsCloud;

  /// AI runs on VoxBar Cloud (rather than the user's own key).
  final bool llmIsVoxbarCloud;
  final bool sttBlockedByPrivateAi;
  final bool llmBlockedByPrivateAi;
  final String sttModeLabel;
  final String llmModeLabel;
  final String recommendedAsrModelId;
  final bool sttEngineReady;
  final String sttEngineHint;

  bool get allReady => sttReady && llmReady;
  bool get needsSttSetup => !sttReady;
  bool get needsLlmSetup => !llmReady;
}

/// Owns the on-device speech models: the catalog and install state,
/// background downloads (with per-model progress notifiers), presets,
/// activation, speech/AI readiness, the hardware benchmark advisor, and
/// in-process FFI engine status.
class ModelController extends ChangeNotifier {
  ModelController({
    required this.db,
    required this.settingsController,
    required this.aiRouter,
    required this.modelDownloader,
    required this.nativeFfi,
    required this.deviceBenchmarkService,
    required this.onMessage,
    this.isCloudSignedIn,
  });

  final LocalDatabase db;
  final SettingsController settingsController;
  final AiRouterService aiRouter;
  final ModelDownloadService modelDownloader;
  final NativeFfiEngineService nativeFfi;
  final DeviceBenchmarkService deviceBenchmarkService;
  final void Function(String message) onMessage;

  /// Whether a VoxBar Cloud account is signed in (AI readiness).
  final bool Function()? isCloudSignedIn;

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

  bool get _chineseMeetings => TranscriptionLanguages.chineseMeetings(
    settings.transcriptionLanguage,
    locale: settings.uiLocale,
  );

  List<LocalModelSpec> localModels = [];
  int totalInstalledModelBytes = 0;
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
  /// limit is 0). Returns the released engine families (`asr`).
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
      chineseMeetings: _chineseMeetings,
    );
    await _installBundledVad();
    localModels = await modelDownloader.refreshCatalog(
      AppCatalogs.localModels,
      superseded: AppCatalogs.supersededModelFiles,
    );
    totalInstalledModelBytes = await modelDownloader.totalInstalledBytes(
      localModels,
    );
    if (nativeFfi.lastSnapshot != null) {
      ffiStatusSnapshot = nativeFfi.lastSnapshot;
      ffiEngineStatuses = ffiStatusSnapshot!.all;
    }
  }

  /// Silero VAD ships with the app: put it where installed models live, so
  /// speech detection works from the first recording.
  Future<void> _installBundledVad() async {
    final spec = AppCatalogs.modelById(sileroVadModelId);
    if (spec == null) return;
    try {
      final file = await modelDownloader.fileForModel(spec);
      if (await file.exists()) return;
      final data = await rootBundle.load('assets/models/${spec.fileName}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    } catch (_) {
      // Not bundled (tests) or not writable: it can still be downloaded.
    }
  }

  // ---- Model presets: everything a recording needs, in one choice ----

  /// The preset to suggest for this device: the light one on phones and
  /// smaller computers, balanced from 12 GB of memory. Chinese meetings get
  /// the light one everywhere: SenseVoice does them best.
  String get recommendedModelPresetId {
    if (_chineseMeetings) return 'light';
    final hw = hardwareProfile;
    final mobile = hw.platform == 'android' || hw.platform == 'ios';
    return !mobile && deviceRamGb >= 12 ? 'balanced' : 'light';
  }

  /// Memory of this device: measured by the device check (it runs at
  /// startup), estimated from the CPU until then.
  int get deviceRamGb {
    final mb = deviceBenchmark?.probe.totalRamMb ?? 0;
    return mb > 0 ? (mb / 1024).round() : hardwareProfile.estimatedRamGb;
  }

  /// The preset the current on-device models match, or null (cloud or a
  /// custom pick).
  String? get activeModelPresetId {
    if (settings.sttBackendMode != 'local') return null;
    for (final p in AppCatalogs.modelPresets) {
      if (settings.activeAsrModelId == p.asrModelId) return p.id;
    }
    return null;
  }

  /// Download size of [preset]'s models and how much of it is on disk.
  ({int total, int installed}) modelPresetBytes(ModelPreset preset) {
    var total = 0;
    var installed = 0;
    for (final id in preset.modelIds) {
      final spec = liveLocalModelById(id);
      if (spec == null) continue;
      total += spec.sizeBytes;
      if (spec.isInstalled) installed += spec.sizeBytes;
    }
    return (total: total, installed: installed);
  }

  /// The [preset] model downloading now, if any.
  String? downloadingPresetModel(ModelPreset preset) =>
      preset.modelIds.where(isModelDownloading).firstOrNull;

  int _presetRun = 0;

  /// Uses [preset]'s models on this device and downloads the missing ones,
  /// speech recognition first so recording works as soon as possible.
  Future<void> applyModelPreset(ModelPreset preset) async {
    final run = ++_presetRun;
    await settingsController.updateSettings(
      settings.copyWith(
        sttBackendMode: 'local',
        activeAsrModelId: preset.asrModelId,
        activeVadModelId: sileroVadModelId,
        diarizationModel: preset.diarizationModel,
      ),
    );
    notifyListeners();
    for (final id in preset.modelIds) {
      // Another preset was picked meanwhile.
      if (run != _presetRun || _disposed) return;
      final spec = liveLocalModelById(id);
      if (spec == null || spec.isInstalled) continue;
      await downloadLocalModel(spec);
      if (!(liveLocalModelById(id)?.isInstalled ?? false)) return;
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
      AppCatalogs.voxbarCloudProviderId;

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
    return _chineseMeetings
        ? TranscriptionLanguages.chineseModelId
        : 'cohere-transcribe-2-nano-q5_k';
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
      if (activeAsrInstalled) {
        sttReady = true;
        sttLabel = zh
            ? '端侧 · ${activeAsr.name}'
            : 'On-Device · ${activeAsr.name}';
      } else if (otherAsrDownloaded) {
        sttLabel = zh
            ? '${activeAsr?.name ?? "当前语音模型"} 未下载 · 点击切换已下载模型'
            : '${activeAsr?.name ?? "Active speech model"} not downloaded · switch model';
      }
    }

    // 2. AI readiness: VoxBar Cloud (signed in) or the user's own key.
    var llmReady = false;
    var llmBlockedByPrivateAi = false;
    final activeProvId = activeLlmProviderId;
    final activeProvider =
        providers.where((p) => p.id == activeProvId).firstOrNull ??
        AppCatalogs.voxbarCloudProvider;
    final llmIsVoxbarCloud = activeProvider.type == AiProviderType.voxbarCloud;
    String llmLabel;
    llmBlockedByPrivateAi =
        settings.privateAiMode &&
        !activeProvider.isTrustedWithHosts(settings.trustedLocalHosts);
    final hasAccess = llmIsVoxbarCloud
        ? (isCloudSignedIn?.call() ?? false)
        : activeProvider.apiKey.trim().isNotEmpty;
    if (llmBlockedByPrivateAi) {
      llmLabel = zh
          ? '${activeProvider.name}（隐私模式拦截）'
          : '${activeProvider.name} (Private Mode)';
    } else if (hasAccess) {
      llmReady = true;
      llmLabel = llmIsVoxbarCloud
          ? activeProvider.name
          : '${activeProvider.name} · ${activeProvider.modelId}';
    } else {
      llmLabel = llmIsVoxbarCloud
          ? (zh ? 'VoxBar Cloud（未登录）' : 'VoxBar Cloud (not signed in)')
          : (zh
                ? '${activeProvider.name}（未配置密钥）'
                : '${activeProvider.name} (Needs Key)');
    }

    final ffi = ffiStatusSnapshot ?? nativeFfi.lastSnapshot;
    var sttEngineReady = sttIsCloud;
    var sttEngineHint = '';

    if (!sttIsCloud && sttReady) {
      final spec = liveLocalModelById(settings.activeAsrModelId);
      final engine = (spec?.runtimeEngine ?? '').toLowerCase();
      final ffiOk = engine.contains('crispasr')
          ? (ffi?.isCrispAsrFfiReady ?? false)
          : (ffi?.isSherpaFfiReady ?? false);
      sttEngineReady = ffiOk;
      if (ffiOk) {
        sttEngineHint = zh ? '内置 FFI 零依赖引擎' : 'In-process FFI engine';
      } else if (ffi == null) {
        sttEngineHint = zh ? '正在检测内置引擎…' : 'Detecting in-process engine…';
      } else {
        final shimBase = engine.contains('crispasr')
            ? 'voxbar_crispasr'
            : 'voxbar_sherpa';
        final libName = Platform.isWindows
            ? '$shimBase.dll'
            : Platform.isMacOS
            ? 'lib$shimBase.dylib'
            : 'lib$shimBase.so';
        sttEngineHint = zh
            ? '内置语音引擎不可用：未找到 $libName（请使用含原生库的发布包，或运行 scripts/build_native_runtimes）'
            : 'Speech engine unavailable: $libName not found (use a release build with native libraries, or run scripts/build_native_runtimes)';
      }
    }

    return ModelReadinessReport(
      sttReady: sttReady,
      llmReady: llmReady,
      sttIsCloud: sttIsCloud,
      llmIsVoxbarCloud: llmIsVoxbarCloud,
      sttBlockedByPrivateAi: sttBlockedByPrivateAi,
      llmBlockedByPrivateAi: llmBlockedByPrivateAi,
      sttModeLabel: sttLabel,
      llmModeLabel: llmLabel,
      recommendedAsrModelId: recommendedDefaultAsrModelId,
      sttEngineReady: sttEngineReady,
      sttEngineHint: sttEngineHint,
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
      );
      // Background (startup) runs reuse the last hardware measurement; an
      // explicit benchmark always measures again.
      final cached = silent ? await _cachedHardwareProbe() : null;
      final report = await deviceBenchmarkService.runBenchmark(
        catalog: localModels.isNotEmpty ? localModels : AppCatalogs.localModels,
        engines: engines,
        uiLocale: settings.uiLocale,
        chineseMeetings: _chineseMeetings,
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

  /// Makes a local speech model active (ASR, VAD, diarizer) and warms the
  /// in-process engine up, switching transcription to on-device.
  Future<void> activateLocalModel(String modelId, {bool warmUp = true}) async {
    final spec = localModels.firstWhere(
      (m) => m.id == modelId,
      orElse: () =>
          AppCatalogs.modelById(modelId) ?? AppCatalogs.localModels.first,
    );
    final zh = _isChineseLocale;

    switch (spec.kind) {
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
      case LocalModelKind.speaker || LocalModelKind.denoiser:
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
      if (canWarmAsr) {
        warmingUpLocalModel = true;
        warmingUpModelId = spec.id;
        lastLocalModelActivationNote = zh
            ? '正在后台预热 ${spec.name}（内置 FFI 引擎）…'
            : 'Warming up ${spec.name} in-process (FFI)…';
        notifyListeners();
        try {
          final ok = await nativeFfi.warmupAsrModel(
            runtimeEngine: engineLower,
            modelPath: localPath,
          );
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
      } else if (spec.kind == LocalModelKind.asr) {
        lastLocalModelActivationNote = zh
            ? '已切换至本地 ${spec.name}'
            : 'Activated local ${spec.name}';
      }
    } else if (!spec.isInstalled) {
      lastLocalModelActivationNote = zh
          ? '已选择 ${spec.name}，下载完成后即可离线运行'
          : 'Selected ${spec.name}; download weights to run offline';
    }

    _message(
      lastLocalModelActivationNote ?? txf('Now using {0}.', [spec.name]),
    );
    notifyListeners();
  }

  /// Applies the current [deviceBenchmark] speech model recommendation.
  Future<void> applyBenchmarkRecommendation() async {
    final report = deviceBenchmark ?? await runDeviceBenchmark(silent: true);
    if (report.recommendedAsrLocation == ModelRunLocation.local &&
        report.recommendedAsrModelId.isNotEmpty) {
      await activateLocalModel(report.recommendedAsrModelId, warmUp: false);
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
    _message(txf('Set up {0} ({1}).', [preset.name, profile.modelId]));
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
    _message(txf('Speech-to-text now uses {0}.', [normalizedMode]));
    notifyListeners();
  }

  /// Switches speech-to-text back to the on-device models.
  Future<void> useOnDeviceSpeech() async {
    await settingsController.updateSettings(
      settings.copyWith(sttBackendMode: 'local'),
    );
    _message(tx('Speech-to-text now runs on this device.'));
    notifyListeners();
  }

  bool isModelActive(LocalModelSpec model) => switch (model.kind) {
    LocalModelKind.asr => settings.activeAsrModelId == model.id,
    LocalModelKind.vad => settings.activeVadModelId == model.id,
    LocalModelKind.diarizer => activeDiarizerModelId == model.id,
    LocalModelKind.speaker || LocalModelKind.denoiser => model.isInstalled,
  };

  /// The installed diarizer that sessions use (from the model choice and
  /// speaker mode), or null.
  String? get activeDiarizerModelId => pickDiarizerModel(
    choice: settings.diarizationModel,
    speakerMode: settings.speakerMode,
    isInstalled: (id) => liveLocalModelById(id)?.isInstalled ?? false,
  );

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
      await OpTrace.run(
        'models',
        'download',
        (_) => modelDownloader.downloadModel(
          spec: model,
          huggingFaceMirror: settings.huggingFaceMirror,
          onProgress: (p) {
            if (!_disposed) progress.value = p;
          },
        ),
        attrs: {
          'model': model.id,
          'bytes': model.sizeBytes,
          'mirror': settings.huggingFaceMirror,
        },
      );
      if (_disposed) return;
      localModels = await modelDownloader.refreshCatalog(
        AppCatalogs.localModels,
        superseded: AppCatalogs.supersededModelFiles,
      );
      totalInstalledModelBytes = await modelDownloader.totalInstalledBytes(
        localModels,
      );
      final activated = await _activateIfNoUsableModelOfKind(model.id);
      _message(
        activated
            ? txf('{0} is downloaded and in use.', [model.name])
            : txf('{0} is downloaded.', [model.name]),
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
            ? txf('Download cancelled: {0}.', [model.name])
            : e is InsufficientDiskSpaceException
            ? txf(
                'Not enough disk space for {0}: it needs {1}, and {2} is free.',
                [
                  model.name,
                  DiskSpace.format(e.needed),
                  DiskSpace.format(e.free),
                ],
              )
            : txf('Download failed for {0}: {1}', [model.name, e]),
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
      LocalModelKind.vad => settings.activeVadModelId,
      // Used automatically whenever installed.
      LocalModelKind.diarizer ||
      LocalModelKind.speaker ||
      LocalModelKind.denoiser => spec.id,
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

  Future<void> deleteLocalModel(LocalModelSpec model) async {
    try {
      await nativeFfi.releaseCachedModels().timeout(const Duration(seconds: 3));
    } catch (_) {
      // Best-effort release so Windows releases file handles before unlink.
    }
    await modelDownloader.deleteModel(model);
    localModels = await modelDownloader.refreshCatalog(
      AppCatalogs.localModels,
      superseded: AppCatalogs.supersededModelFiles,
    );
    totalInstalledModelBytes = await modelDownloader.totalInstalledBytes(
      localModels,
    );
    _message(txf('Removed {0}.', [model.name]));
  }

  Future<void> selectActiveLocalModel(String modelId) =>
      activateLocalModel(modelId);
}
