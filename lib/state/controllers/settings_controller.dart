import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../data/local_database.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';

/// Why the Cloud AI features are unavailable.
enum CloudAiBlock {
  /// No cloud chat model is connected.
  noModel,

  /// Private AI mode blocks every cloud call.
  privateMode,

  /// The note is limited to on-device AI.
  privateNote,
}

/// Owns workspace preferences and AI provider profiles: theme, language,
/// privacy, trusted hosts, per-operation provider routing, first-run guidance
/// state, and provider CRUD/probing.
///
/// Every mutation persists to SQLite and notifies this controller's listeners.
class SettingsController extends ChangeNotifier {
  SettingsController({
    required this.db,
    required this.aiRouter,
    required this.onMessage,
  });

  final LocalDatabase db;
  final AiRouterService aiRouter;

  /// Surfaces a short user-facing status message (status banner/snackbar).
  final void Function(String message) onMessage;

  WorkspaceSettings settings = const WorkspaceSettings();
  List<AiProviderProfile> providers = [];
  Map<String, ProviderProbeResult> providerProbes = {};
  List<OllamaRunningModel> ollamaRunningModels = [];

  Future<void> load() async {
    settings = await db.loadSettings();
    providers = await db.loadProviders();
  }

  bool get isChinese => settings.uiLocale.toLowerCase().startsWith('zh');

  ThemeMode get themeMode => switch (settings.themeMode) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  Future<void> _save(WorkspaceSettings next, {String? message}) async {
    settings = next;
    await db.saveSettings(settings);
    if (message != null) onMessage(message);
    notifyListeners();
  }

  Future<void> updateSettings(WorkspaceSettings updated) => _save(updated);

  Future<void> setThemeMode(String mode) =>
      _save(settings.copyWith(themeMode: mode));

  Future<void> setAccentPreset(AccentPreset preset) =>
      _save(settings.copyWith(accentPreset: preset));

  Future<void> setPrivateAiMode(bool enabled) => _save(
    settings.copyWith(privateAiMode: enabled),
    message: enabled
        ? 'Private AI Mode enabled — cloud endpoints are now blocked.'
        : 'Private AI Mode off — configured BYOK cloud providers can be selected.',
  );

  Future<void> addTrustedLocalHost(String host) async {
    final clean = host.trim().toLowerCase();
    if (clean.isEmpty || settings.trustedLocalHosts.contains(clean)) return;
    await _save(
      settings.copyWith(
        trustedLocalHosts: [...settings.trustedLocalHosts, clean],
      ),
      message: 'Added "$clean" to Trusted Local Hosts.',
    );
  }

  Future<void> removeTrustedLocalHost(String host) => _save(
    settings.copyWith(
      trustedLocalHosts: settings.trustedLocalHosts
          .where((h) => h != host)
          .toList(),
    ),
  );

  Future<void> updateOperationProvider(AiOperation op, String providerId) {
    final map = Map<String, String>.from(settings.operationProviderMap);
    map[op.name] = providerId;
    return _save(settings.copyWith(operationProviderMap: map));
  }

  // ---- First-run guidance ----

  bool isHintDismissed(String hintId) =>
      settings.dismissedHints.contains(hintId);

  Future<void> dismissHint(String hintId) {
    if (isHintDismissed(hintId)) return Future.value();
    return _save(
      settings.copyWith(dismissedHints: [...settings.dismissedHints, hintId]),
    );
  }

  Future<void> resetHints() =>
      _save(settings.copyWith(dismissedHints: const []));

  Future<void> setOnboardingCompleted(bool completed) =>
      _save(settings.copyWith(onboardingCompleted: completed));

  // ---- AI provider profiles ----

  Future<void> saveProviders(List<AiProviderProfile> next) async {
    providers = next;
    await db.saveProviders(providers);
    notifyListeners();
  }

  Future<void> upsertProvider(AiProviderProfile provider) async {
    final exists = providers.any((p) => p.id == provider.id);
    await saveProviders(
      exists
          ? [for (final p in providers) p.id == provider.id ? provider : p]
          : [...providers, provider],
    );
    onMessage(
      exists
          ? 'Updated provider ${provider.name}.'
          : 'Added provider ${provider.name}.',
    );
  }

  Future<void> deleteProvider(String providerId) async {
    if (providerId == 'builtin-local') {
      onMessage('Built-in local provider cannot be removed.');
      return;
    }
    providerProbes.remove(providerId);
    final updatedMap = Map<String, String>.from(settings.operationProviderMap);
    var mapChanged = false;
    for (final entry in updatedMap.entries.toList()) {
      if (entry.value == providerId) {
        updatedMap[entry.key] = 'builtin-local';
        mapChanged = true;
      }
    }
    if (mapChanged) {
      settings = settings.copyWith(operationProviderMap: updatedMap);
      await db.saveSettings(settings);
    }
    await saveProviders(providers.where((p) => p.id != providerId).toList());
    onMessage('Removed provider $providerId.');
  }

  // ---- Cloud AI: advanced features that need a cloud model ----

  /// Connected cloud chat models that can run the Cloud AI features.
  List<AiProviderProfile> get cloudAiProviders => [
    for (final p in providers)
      if (p.enabled &&
          p.apiKey.trim().isNotEmpty &&
          p.modelId.trim().isNotEmpty &&
          // Speech-to-text only.
          p.id != 'cohere-transcribe-byok' &&
          const {
            AiProviderType.openAiCompatible,
            AiProviderType.anthropic,
            AiProviderType.azureOpenAi,
          }.contains(p.type) &&
          !p.isTrustedWithHosts(settings.trustedLocalHosts))
        p,
  ];

  /// The cloud model the Cloud AI features use, if one is connected.
  AiProviderProfile? get cloudAiProvider {
    final all = cloudAiProviders;
    return all.where((p) => p.id == settings.cloudAiProviderId).firstOrNull ??
        all.firstOrNull;
  }

  /// What keeps the Cloud AI features off for [session] (or in general),
  /// or `null` when they are available.
  CloudAiBlock? cloudAiBlock([SessionRecord? session]) {
    if (cloudAiProvider == null) return CloudAiBlock.noModel;
    if (settings.privateAiMode) return CloudAiBlock.privateMode;
    if (session?.privateAiOnly ?? false) return CloudAiBlock.privateNote;
    return null;
  }

  /// The cloud model for [session]'s Cloud AI features, or `null` when
  /// they are unavailable.
  AiProviderProfile? cloudAiFor(SessionRecord? session) =>
      cloudAiBlock(session) == null ? cloudAiProvider : null;

  Future<void> setCloudAiProvider(String providerId) =>
      _save(settings.copyWith(cloudAiProviderId: providerId));

  /// Connects a cloud model for the Cloud AI features and turns Private AI
  /// mode off so they can reach it. Other AI features keep their providers.
  /// Returns `null` (and saves nothing) when [verify] finds that the model
  /// does not answer.
  Future<AiProviderProfile?> connectCloudAi({
    required CloudLlmPreset preset,
    required String apiKey,
    String baseUrl = '',
    String modelId = '',
    bool verify = true,
  }) async {
    final profile = AiProviderProfile(
      id: preset.id,
      name: preset.name,
      type: preset.providerType,
      baseUrl: baseUrl.trim().isEmpty ? preset.defaultBaseUrl : baseUrl.trim(),
      modelId: modelId.trim().isEmpty ? preset.defaultModelId : modelId.trim(),
      apiKey: apiKey.trim(),
      isLocal: false,
    );
    if (verify && !await aiRouter.checkCloud(profile)) return null;
    final exists = providers.any((p) => p.id == profile.id);
    await saveProviders(
      exists
          ? [for (final p in providers) p.id == profile.id ? profile : p]
          : [...providers, profile],
    );
    await _save(
      settings.copyWith(cloudAiProviderId: profile.id, privateAiMode: false),
    );
    return profile;
  }

  Future<ProviderProbeResult> probeProvider(AiProviderProfile provider) async {
    final res = await aiRouter.probeProvider(provider);
    providerProbes[provider.id] = res;
    if (provider.type == AiProviderType.ollama && res.reachable) {
      ollamaRunningModels = await aiRouter.listOllamaRunningModels(provider);
    }
    notifyListeners();
    return res;
  }

  Future<void> refreshOllamaRunningModels() async {
    final ollama = providers.where((p) => p.type == AiProviderType.ollama);
    ollamaRunningModels = ollama.isEmpty
        ? const []
        : await aiRouter.listOllamaRunningModels(ollama.first);
    notifyListeners();
  }

  Future<void> unloadOllamaModel(String modelName) async {
    final ollama = providers.where((p) => p.type == AiProviderType.ollama);
    if (ollama.isEmpty) return;
    final ok = await aiRouter.unloadOllamaModel(ollama.first, modelName);
    await refreshOllamaRunningModels();
    onMessage(
      ok
          ? 'Unloaded Ollama model $modelName from memory.'
          : 'Failed to unload Ollama model $modelName.',
    );
  }
}
