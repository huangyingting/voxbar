part of 'app_state.dart';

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

  bool get anyReady => sttReady || llmReady;
  bool get allReady => sttReady && llmReady;
  bool get needsSttSetup => !sttReady;
  bool get needsLlmSetup => !llmReady;

  /// True when one leg runs on-device and the other runs in the cloud
  /// (most commonly: Local ASR + Cloud LLM on mid-tier devices).
  bool get isHybridMode => sttIsCloud != llmIsCloud;

  String get sttSourceLabel => sttModeLabel;
  String get llmSourceLabel => llmModeLabel;

  String summaryLabel({required bool isChinese}) {
    if (allReady) {
      if (isHybridMode) {
        return isChinese
            ? '混合 · ${sttIsCloud ? "云端语音" : "本地语音"} + ${llmIsCloud ? "云端 AI" : "本地 AI"}'
            : 'Hybrid · ${sttIsCloud ? "Cloud STT" : "Local STT"} + ${llmIsCloud ? "Cloud AI" : "Local AI"}';
      }
      return isChinese
          ? '${sttIsCloud ? "云端语音" : "端侧语音"} · ${llmIsCloud ? "云端 AI" : "端侧 AI"}'
          : '${sttIsCloud ? "Cloud STT" : "On-Device STT"} · ${llmIsCloud ? "Cloud AI" : "On-Device AI"}';
    }
    if (!sttReady && !llmReady) {
      return isChinese ? '模型未配置 · 点击下载或连接' : 'Model setup needed';
    }
    if (!sttReady) {
      return isChinese ? '语音模型未就绪 · 点击配置' : 'Speech model needed';
    }
    return isChinese ? 'AI 模型未就绪 · 点击配置' : 'AI model needed';
  }
}

/// v8 Model Readiness, On-Device Default + Major Cloud Presets (OpenAI, Azure
/// OpenAI, Azure AI Speech STT, Claude, Gemini, DeepSeek, Groq, Deepgram).
extension AppStateModelReadiness on AppState {
  static const List<String> _llmOperationKeys = [
    'summary',
    'liveTimeline',
    'groundedChat',
    'knowledgeScan',
    'dictationPolish',
    'notesAi',
    'translation',
    'briefing',
    'skillRun',
    'briefGeneration',
  ];

  bool get _isChineseLocale =>
      settings.uiLocale.toLowerCase().startsWith('zh');

  bool get isRecording =>
      activeLiveSession != null &&
      (activeLiveSession!.status == SessionStatus.recording ||
          activeLiveSession!.status == SessionStatus.paused);

  bool get isPaused => activeLiveSession?.status == SessionStatus.paused;

  Duration get recordingDuration =>
      Duration(seconds: activeLiveSession?.durationSeconds ?? 0);

  void openSession(String sessionId) => openSessionDetail(sessionId);

  Future<void> togglePrivateAiMode([bool? enabled]) =>
      setPrivateAiMode(enabled ?? !settings.privateAiMode);

  Future<void> setLiveTranslation({
    required bool enabled,
    String? targetLanguage,
  }) async {
    final target = (targetLanguage != null && targetLanguage.trim().isNotEmpty)
        ? targetLanguage.trim()
        : (enabled && settings.liveTranslationTarget.trim().isEmpty
            ? (_isChineseLocale ? 'English' : 'Chinese')
            : settings.liveTranslationTarget);
    await updateSettings(
      settings.copyWith(
        liveTranslationEnabled: enabled,
        liveTranslationTarget: target,
      ),
    );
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
    if (active != null && active.kind == LocalModelKind.asr) {
      return active.id;
    }
    return _isChineseLocale ? 'sensevoice-small-int8' : 'whisperSmall';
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
        'azure' => settings.azureSpeechEndpoint.trim().isNotEmpty
            ? settings.azureSpeechEndpoint.trim()
            : 'https://${settings.azureSpeechRegion}.stt.speech.microsoft.com',
        'groq' => settings.cloudSttEndpoint.trim().isNotEmpty
            ? settings.cloudSttEndpoint.trim()
            : 'https://api.groq.com/openai/v1/audio/transcriptions',
        'deepgram' => settings.cloudSttEndpoint.trim().isNotEmpty
            ? settings.cloudSttEndpoint.trim()
            : 'https://api.deepgram.com/v1/listen',
        _ => settings.cloudSttEndpoint.trim().isNotEmpty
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
      // On-device default mode
      final downloadedAsr = localModels.any(
        (m) => m.kind == LocalModelKind.asr && m.isInstalled,
      );
      final runtimeRunning = (runtimeStatuses['whisper']?.running ?? false) ||
          (runtimeStatuses['onnx']?.running ?? false) ||
          (runtimeStatuses['asr']?.running ?? false);
      if (downloadedAsr || runtimeRunning) {
        sttReady = true;
        final spec = liveLocalModelById(settings.activeAsrModelId);
        sttLabel = zh
            ? '端侧 · ${spec?.name ?? "本地语音"}'
            : 'On-Device · ${spec?.name ?? "Local ASR"}';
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
    final downloadedLlm = localModels.any(
      (m) => m.kind == LocalModelKind.llm && m.isInstalled,
    );

    if (activeProvider != null && !activeProvider.isLocal) {
      llmIsCloud = true;
      final trusted =
          activeProvider.isTrustedWithHosts(settings.trustedLocalHosts);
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
      final localLlmRunning = (runtimeStatuses['llm']?.running ?? false) ||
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
      final ffiOk = engine.contains('whisper')
          ? (ffi?.isWhisperFfiReady ?? false)
          : engine.contains('crispasr')
              ? (ffi?.isCrispAsrFfiReady ?? false)
              : (ffi?.isSherpaFfiReady ?? false);
      final httpOk = (runtimeStatuses['whisper']?.running ?? false) ||
          (runtimeStatuses['onnx']?.running ?? false) ||
          (runtimeStatuses['asr']?.running ?? false);
      sttEngineReady = ffiOk || httpOk;
      if (ffiOk) {
        sttEngineHint = zh ? '内置 FFI 零依赖引擎' : 'In-process FFI engine';
      } else if (httpOk) {
        sttEngineHint = zh ? '本地服务已连接' : 'Local runtime active';
      } else {
        sttEngineHint =
            zh ? '等待内置引擎或本地服务' : 'Engine loading / fallback pending';
      }
    }

    if (!llmIsCloud && llmReady) {
      final ffiOk = ffi?.isLlamaFfiReady ?? false;
      final httpOk = (runtimeStatuses['llm']?.running ?? false) ||
          (runtimeStatuses['ollama']?.running ?? false);
      llmEngineReady = ffiOk || httpOk;
      if (ffiOk) {
        llmEngineHint = zh ? '内置 FFI 零依赖引擎' : 'In-process FFI engine';
      } else if (httpOk) {
        llmEngineHint = zh ? '本地服务已连接' : 'Local runtime active';
      } else {
        llmEngineHint =
            zh ? '等待内置引擎或本地服务' : 'Engine loading / fallback pending';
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
      _notify();
    }
    try {
      ffiStatusSnapshot = await nativeFfi.probeAllEnginesAsync();
      ffiEngineStatuses = ffiStatusSnapshot!.all;
      final engines = LocalEngineAvailability.fromStatus(
        ffiStatus: ffiStatusSnapshot,
        runtimeStatuses: runtimeStatuses,
      );
      final report = await deviceBenchmarkService.runBenchmark(
        catalog: localModels.isNotEmpty ? localModels : AppCatalogs.localModels,
        engines: engines,
        uiLocale: settings.uiLocale,
      );
      deviceBenchmark = report;
      if (!silent) {
        statusBanner = _isChineseLocale
            ? '设备评估完成：${report.strategyTitle(isZh: true)}'
            : 'Benchmark complete: ${report.strategyTitle(isZh: false)}';
      }
      return report;
    } finally {
      benchmarkRunning = false;
      _notify();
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
  Future<void> activateLocalModel(
    String modelId, {
    bool warmUp = true,
  }) async {
    final spec = localModels.firstWhere(
      (m) => m.id == modelId,
      orElse: () =>
          AppCatalogs.modelById(modelId) ?? AppCatalogs.localModels.first,
    );
    final zh = _isChineseLocale;

    switch (spec.kind) {
      case LocalModelKind.llm:
        final updatedOps =
            Map<String, String>.from(settings.operationProviderMap);
        for (final op in _llmOperationKeys) {
          updatedOps[op] = 'builtin-local';
        }
        settings = settings.copyWith(
          activeLocalModelId: spec.id,
          operationProviderMap: updatedOps,
        );
        providers = [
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
        settings = settings.copyWith(activeEmbeddingModelId: spec.id);
      case LocalModelKind.asr:
        settings = settings.copyWith(
          activeAsrModelId: spec.id,
          sttBackendMode: 'local',
        );
      case LocalModelKind.vad:
        settings = settings.copyWith(activeVadModelId: spec.id);
      case LocalModelKind.diarizer:
        settings = settings.copyWith(activeDiarizerModelId: spec.id);
    }
    await db.saveSettings(settings);

    ffiStatusSnapshot ??= await nativeFfi.probeAllEnginesAsync();
    ffiEngineStatuses = ffiStatusSnapshot!.all;

    // Warm up in-process FFI engine off the UI thread when installed.
    final localPath = spec.localPath;
    if (warmUp && spec.isInstalled && localPath != null && localPath.isNotEmpty) {
      final engineLower = spec.runtimeEngine.toLowerCase();
      final canWarmWhisper = spec.kind == LocalModelKind.asr &&
          engineLower.contains('whisper') &&
          (ffiStatusSnapshot?.isWhisperFfiReady ?? false);
      final canWarmLlama = spec.kind == LocalModelKind.llm &&
          engineLower.contains('llama') &&
          (ffiStatusSnapshot?.isLlamaFfiReady ?? false);

      if (canWarmWhisper || canWarmLlama) {
        warmingUpLocalModel = true;
        warmingUpModelId = spec.id;
        lastLocalModelActivationNote = zh
            ? '正在后台预热 ${spec.name}（内置 FFI 引擎）…'
            : 'Warming up ${spec.name} in-process (FFI)…';
        _notify();
        try {
          final ok = canWarmWhisper
              ? await nativeFfi.warmupWhisperModel(localPath)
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

    statusBanner = lastLocalModelActivationNote ??
        'Active ${spec.kind.name.toUpperCase()} model set to ${spec.name}.';
    _notify();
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
      statusBanner = zh
          ? '已应用推荐配置：全本地模式（语音 + AI）'
          : 'Applied recommendation: Full On-Device (ASR + LLM)';
      _notify();
      return;
    }

    // Hybrid Mode: Local ASR + Cloud LLM (switch LLM ops to first configured
    // cloud provider if available, without locking out future local LLM use).
    final readyCloud = providers.cast<AiProviderProfile?>().firstWhere(
          (p) =>
              p != null &&
              !p.isLocal &&
              p.enabled &&
              p.apiKey.trim().isNotEmpty,
          orElse: () => null,
        );
    if (readyCloud != null) {
      final updatedOps =
          Map<String, String>.from(settings.operationProviderMap);
      for (final op in _llmOperationKeys) {
        updatedOps[op] = readyCloud.id;
      }
      await updateSettings(
        settings.copyWith(
          operationProviderMap: updatedOps,
          privateAiMode: false,
        ),
      );
      statusBanner = zh
          ? '已应用混合推荐：本地语音转写 + 云端 AI（${readyCloud.name}）'
          : 'Applied Hybrid Mode: Local ASR + Cloud AI (${readyCloud.name})';
    } else {
      statusBanner = zh
          ? '已启用本地语音转写；请配置一个云端 AI 密钥以完成混合模式（也可随时手动选用本地小模型）'
          : 'Local ASR selected; add a Cloud AI key to complete Hybrid Mode (or override with a small local LLM anytime)';
    }
    _notify();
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
    final effectiveUrl =
        (baseUrl != null && baseUrl.trim().isNotEmpty)
            ? baseUrl.trim()
            : preset.defaultBaseUrl;
    final effectiveModel =
        (modelId != null && modelId.trim().isNotEmpty)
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

    final shouldUnlockCloud = disablePrivateAiIfNeeded &&
        settings.privateAiMode &&
        !profile.isTrustedWithHosts(settings.trustedLocalHosts);
    final updatedOps = Map<String, String>.from(settings.operationProviderMap);
    for (final op in _llmOperationKeys) {
      updatedOps[op] = profile.id;
    }
    await updateSettings(
      settings.copyWith(
        operationProviderMap: updatedOps,
        privateAiMode: shouldUnlockCloud ? false : settings.privateAiMode,
      ),
    );
    statusBanner = 'Configured ${preset.name} (${profile.modelId})';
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
      cloudSttEndpoint:
          endpoint != null ? endpoint.trim() : settings.cloudSttEndpoint,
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
    await updateSettings(nextSettings);
    statusBanner = 'Configured Cloud STT backend: $normalizedMode';
    notifyListeners();
  }

  /// Switches both Speech-to-Text and AI back to built-in on-device defaults
  /// and enables Private AI Mode for zero external network calls.
  Future<void> useOnDeviceDefaultModels({
    bool enablePrivateAi = true,
  }) async {
    final updatedOps = Map<String, String>.from(settings.operationProviderMap);
    for (final op in _llmOperationKeys) {
      updatedOps[op] = 'builtin-local';
    }
    await updateSettings(
      settings.copyWith(
        sttBackendMode: 'local',
        operationProviderMap: updatedOps,
        privateAiMode: enablePrivateAi,
      ),
    );
    statusBanner = 'Switched STT & LLM to built-in on-device defaults';
    notifyListeners();
  }
}
