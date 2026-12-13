import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../data/local_database.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import 'cloud_controller.dart';

/// Why a Cloud AI feature is unavailable.
enum CloudAiBlock {
  /// Not signed in to VoxBar Cloud, and no own key is connected.
  signIn,

  /// The VoxBar Cloud plan doesn't include the feature (Pro).
  upgrade,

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

  /// The VoxBar Cloud account (set by AppState).
  CloudController? cloud;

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
    if (providerId == AppCatalogs.voxbarCloudProviderId) {
      onMessage('VoxBar Cloud cannot be removed.');
      return;
    }
    providerProbes.remove(providerId);
    final updatedMap = Map<String, String>.from(settings.operationProviderMap);
    var mapChanged = false;
    for (final entry in updatedMap.entries.toList()) {
      if (entry.value == providerId) {
        updatedMap[entry.key] = AppCatalogs.voxbarCloudProviderId;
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

  // ---- Cloud AI: features that need a cloud model ----

  /// The user's own cloud chat models (bring your own key).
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

  AiProviderProfile get _voxbarCloud =>
      providers
          .where((p) => p.type == AiProviderType.voxbarCloud)
          .firstOrNull ??
      AppCatalogs.voxbarCloudProvider;

  /// Whether the signed-in VoxBar Cloud plan offers [feature] (assumed
  /// while the account is loading; the server decides).
  bool _cloudOffers(String feature) {
    final c = cloud;
    if (c == null || !c.signedIn) return false;
    return c.account?.includes(feature) ?? true;
  }

  /// The model that runs Cloud AI [feature]: the user's chosen own key,
  /// else VoxBar Cloud, else their first own key; `null` when none can.
  AiProviderProfile? cloudAiProviderFor(String feature) {
    final own = cloudAiProviders;
    final chosen = own
        .where((p) => p.id == settings.cloudAiProviderId)
        .firstOrNull;
    if (chosen != null) return chosen;
    if (_cloudOffers(feature)) return _voxbarCloud;
    return own.firstOrNull;
  }

  /// The model behind the Cloud AI features in general.
  AiProviderProfile? get cloudAiProvider => cloudAiProviderFor('catch_up');

  /// What keeps Cloud AI [feature] off for [session] (or in general), or
  /// `null` when it is available.
  CloudAiBlock? cloudAiBlock([
    SessionRecord? session,
    String feature = 'catch_up',
  ]) {
    if (cloudAiProviderFor(feature) == null) {
      return (cloud?.signedIn ?? false)
          ? CloudAiBlock.upgrade
          : CloudAiBlock.signIn;
    }
    if (settings.privateAiMode) return CloudAiBlock.privateMode;
    if (session?.privateAiOnly ?? false) return CloudAiBlock.privateNote;
    return null;
  }

  /// The model for [session]'s Cloud AI [feature], or `null` when it is
  /// unavailable.
  AiProviderProfile? cloudAiFor(
    SessionRecord? session, [
    String feature = 'catch_up',
  ]) => cloudAiBlock(session, feature) == null
      ? cloudAiProviderFor(feature)
      : null;

  Future<void> setCloudAiProvider(String providerId) =>
      _save(settings.copyWith(cloudAiProviderId: providerId));

  /// Connects a cloud model for the Cloud AI features (all AI with
  /// [routeAllAi]) and turns Private AI mode off so they can reach it.
  /// Returns `null` (and saves nothing) when [verify] finds that the model
  /// does not answer.
  Future<AiProviderProfile?> connectCloudAi({
    required CloudLlmPreset preset,
    required String apiKey,
    String baseUrl = '',
    String modelId = '',
    bool verify = true,
    bool routeAllAi = false,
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
      settings.copyWith(
        cloudAiProviderId: profile.id,
        privateAiMode: false,
        // Notes and Ask AI use this key too.
        operationProviderMap: routeAllAi
            ? {
                for (final op in AiOperation.values)
                  if (op != AiOperation.transcription) op.name: profile.id,
              }
            : null,
      ),
    );
    return profile;
  }

  Future<ProviderProbeResult> probeProvider(AiProviderProfile provider) async {
    final res = await aiRouter.probeProvider(provider);
    providerProbes[provider.id] = res;
    notifyListeners();
    return res;
  }
}
