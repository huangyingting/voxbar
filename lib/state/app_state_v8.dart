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

  bool get anyReady => sttReady || llmReady;
  bool get allReady => sttReady && llmReady;
  bool get needsSttSetup => !sttReady;
  bool get needsLlmSetup => !llmReady;

  String get sttSourceLabel => sttModeLabel;
  String get llmSourceLabel => llmModeLabel;

  String summaryLabel({required bool isChinese}) {
    if (allReady) {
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
extension AppStateV8 on AppState {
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

  /// Picks a compact, fast, high-accuracy on-device ASR model as the default
  /// download suggestion (SenseVoice Small INT8 for Chinese/multilingual or
  /// Whisper Tiny/Small).
  String get recommendedDefaultAsrModelId {
    final active = liveLocalModelById(settings.activeAsrModelId);
    if (active != null && active.kind == LocalModelKind.asr) {
      return active.id;
    }
    return _isChineseLocale ? 'sensevoice-small-int8' : 'whisper-tiny';
  }

  /// Picks a compact on-device LLM model as the default download suggestion.
  String get recommendedDefaultLlmModelId {
    final active = liveLocalModelById(settings.activeLocalModelId);
    if (active != null && active.kind == LocalModelKind.llm) {
      return active.id;
    }
    return 'qwen3-1.7b';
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
    );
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
