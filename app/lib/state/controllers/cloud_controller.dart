import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/voxbar_cloud_api.dart';
import 'settings_controller.dart';
import '../../services/update_service.dart';

/// Where the VoxBar Cloud refresh token is kept between launches.
abstract interface class CloudSecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// The VoxBar Cloud account: signing in and out, the plan and this month's
/// usage, upgrading, and the access tokens the AI router calls with.
class CloudController extends ChangeNotifier implements CloudSession {
  CloudController({
    required this.api,
    required this.secrets,
    required this.settingsController,
    required this.openUrl,
  });

  final VoxbarCloudApi api;
  final CloudSecretStore secrets;
  final SettingsController settingsController;

  /// Opens a web page (checkout, billing) in the browser.
  final Future<bool> Function(Uri url) openUrl;

  static const _refreshKey = 'voxbar_cloud_refresh_token';

  CloudAccount? account;
  bool busy = false;

  String? _refreshToken;
  String? _accessToken;
  DateTime? _accessExpiresAt;
  Future<String?>? _refreshing;
  bool _disposed = false;

  bool get signedIn => _refreshToken != null;

  /// The API address: the VoxBar Cloud provider's (editable under Advanced
  /// for a self-hosted server).
  String get baseUrl =>
      settingsController.providers
          .where((p) => p.type == AiProviderType.voxbarCloud)
          .firstOrNull
          ?.baseUrl ??
      AppCatalogs.voxbarCloudProvider.baseUrl;

  /// Restores the session saved by an earlier launch.
  Future<void> load() async {
    _refreshToken = await secrets.read(_refreshKey);
    if (_refreshToken != null) unawaited(refreshAccount());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _start(CloudTokens tokens) async {
    _refreshToken = tokens.refreshToken;
    _accessToken = tokens.accessToken;
    _accessExpiresAt = tokens.expiresAt;
    await secrets.write(_refreshKey, tokens.refreshToken);
  }

  /// Signs in, or creates the account when [create] is set. Throws
  /// [CloudApiException] with what went wrong.
  Future<void> signIn(
    String email,
    String password, {
    bool create = false,
  }) async {
    busy = true;
    _notify();
    try {
      final tokens = create
          ? await api.signUp(baseUrl, email.trim(), password)
          : await api.signIn(baseUrl, email.trim(), password);
      await _start(tokens);
      account = await api.account(baseUrl, tokens.accessToken);
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> signOut() async {
    final refresh = _refreshToken;
    await _clear();
    if (refresh != null) {
      unawaited(api.signOut(baseUrl, refresh).catchError((Object _) {}));
    }
  }

  Future<void> _clear() async {
    _refreshToken = null;
    _accessToken = null;
    _accessExpiresAt = null;
    account = null;
    await secrets.delete(_refreshKey);
    _notify();
  }

  /// Deletes the account and everything VoxBar Cloud keeps for it.
  Future<void> deleteAccount() async {
    final token = await accessToken();
    if (token == null) return;
    await api.deleteAccount(baseUrl, token);
    await _clear();
  }

  @override
  Future<String?> accessToken() {
    final token = _accessToken;
    final expires = _accessExpiresAt;
    if (token != null &&
        expires != null &&
        DateTime.now().isBefore(expires.subtract(const Duration(minutes: 1)))) {
      return Future.value(token);
    }
    if (_refreshToken == null) return Future.value(null);
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<String?> _refresh() async {
    final refresh = _refreshToken;
    if (refresh == null) return null;
    try {
      await _start(await api.refresh(baseUrl, refresh));
      return _accessToken;
    } on CloudApiException catch (e) {
      // Offline: stay signed in and try again later.
      if (e.code != 'network') await _clear();
      return null;
    }
  }

  /// Reloads the plan and usage.
  Future<void> refreshAccount() async {
    final token = await accessToken();
    if (token == null) return;
    try {
      account = await api.account(baseUrl, token);
      _notify();
    } on CloudApiException {
      // Shown as signed in without details until the next try.
    }
  }

  @override
  void onCloudError(int status, String code) {
    if (status == 401) {
      _accessToken = null;
    } else if (code == 'quota_exceeded' || code == 'upgrade_required') {
      unawaited(refreshAccount());
    } else if (code == 'app_update_required' && !_updateRequired) {
      _updateRequired = true;
      _notify();
    }
  }

  /// What VoxBar Cloud last told every app (a notice, the minimum version).
  ServiceStatus status = ServiceStatus.none;

  /// The notice the user closed (until it changes).
  String _dismissedNotice = '';
  bool _updateRequired = false;

  /// Asks VoxBar Cloud for its notice and the oldest version it serves.
  Future<void> refreshStatus() async {
    try {
      status = await api.status(baseUrl);
      _notify();
    } on CloudApiException {
      // Unreachable: keep what it said last.
    }
  }

  /// The operators' notice to show, or empty.
  String notice({required bool zh}) {
    final text = status.notice(zh: zh);
    return text == _dismissedNotice ? '' : text;
  }

  bool get noticeIsWarning => status.noticeLevel == 'warning';

  void dismissNotice({required bool zh}) {
    _dismissedNotice = status.notice(zh: zh);
    _notify();
  }

  /// Whether this version is older than VoxBar Cloud still serves (it
  /// said so, or refused a request for it).
  bool get appUpdateRequired {
    if (_updateRequired) return true;
    const version = UpdateService.appVersion;
    final min = status.minAppVersion;
    return version.isNotEmpty &&
        min.isNotEmpty &&
        UpdateService.isNewer(min, version);
  }

  /// Opens Stripe Checkout for VoxBar Pro.
  Future<void> upgrade() => _openBilling(api.checkoutUrl);

  /// Opens the Stripe page to change or cancel the subscription.
  Future<void> manageSubscription() => _openBilling(api.portalUrl);

  Future<void> _openBilling(
    Future<String> Function(String baseUrl, String token) page,
  ) async {
    final token = await accessToken();
    if (token == null) return;
    final url = Uri.tryParse(await page(baseUrl, token));
    if (url != null) await openUrl(url);
  }

  @override
  void dispose() {
    _disposed = true;
    api.dispose();
    super.dispose();
  }
}
