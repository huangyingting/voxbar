import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/local_database.dart';
import '../../services/update_service.dart';
import 'settings_controller.dart';

/// Tells the user when a newer VoxBar is out: checked at most once a day,
/// shown until they download it or dismiss that version.
class UpdateController extends ChangeNotifier {
  UpdateController({
    required this.db,
    required this.settingsController,
    required this.openUrl,
    UpdateService? service,
  }) : _service = service ?? UpdateService();

  final LocalDatabase db;
  final SettingsController settingsController;
  final Future<bool> Function(Uri url) openUrl;
  final UpdateService _service;

  static const _checkedKey = 'update_checked_at';
  static const _dismissedKey = 'update_dismissed_version';
  static const _foundKey = 'update_available';

  AvailableUpdate? available;
  bool _disposed = false;

  String get currentVersion => _service.currentVersion;

  /// Checks when due (or [force]d), and restores a newer release found by
  /// an earlier check.
  Future<void> check({bool force = false}) async {
    if (!UpdateService.supported || currentVersion.isEmpty) return;
    if (!settingsController.settings.checkForUpdates && !force) return;
    final dismissed = await db.readKv(_dismissedKey);
    final saved = await db.readKv(_foundKey);
    final last = DateTime.tryParse(await db.readKv(_checkedKey) ?? '');
    AvailableUpdate? found;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(hours: 20)) {
      found = _decode(saved);
    } else {
      found = await _service.check();
      await db.writeKv(_checkedKey, DateTime.now().toIso8601String());
      await db.writeKv(
        _foundKey,
        found == null ? '' : '${found.version} ${found.pageUrl}',
      );
    }
    if (_disposed) return;
    // Installed since, or the user said no to this one.
    if (found != null &&
        (!UpdateService.isNewer(found.version, currentVersion) ||
            found.version == dismissed)) {
      found = null;
    }
    available = found;
    notifyListeners();
  }

  static AvailableUpdate? _decode(String? raw) {
    final parts = (raw ?? '').split(' ');
    if (parts.length != 2 || parts[0].isEmpty) return null;
    final url = Uri.tryParse(parts[1]);
    return url == null
        ? null
        : AvailableUpdate(version: parts[0], pageUrl: url);
  }

  Future<void> download() async {
    final update = available;
    if (update != null) await openUrl(update.pageUrl);
  }

  /// The newest release's page (the one found, or the latest).
  Future<void> openLatest() => openUrl(
    available?.pageUrl ??
        Uri.parse('https://github.com/huangyingting/voxbar/releases/latest'),
  );

  Future<void> dismiss() async {
    final update = available;
    if (update == null) return;
    available = null;
    notifyListeners();
    await db.writeKv(_dismissedKey, update.version);
  }

  @override
  void dispose() {
    _disposed = true;
    _service.close();
    super.dispose();
  }
}
