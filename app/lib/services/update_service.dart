import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'op_trace.dart';

/// A release newer than the running app.
class AvailableUpdate {
  const AvailableUpdate({required this.version, required this.pageUrl});

  /// `1.4.60`.
  final String version;

  /// The release's download page.
  final Uri pageUrl;
}

/// Finds out whether a newer VoxBar is published on GitHub Releases. Only
/// the release list is fetched; nothing about the user is sent.
class UpdateService {
  UpdateService({http.Client? client, String? currentVersion})
    : _client = client ?? http.Client(),
      currentVersion = currentVersion ?? appVersion;

  /// The version CI builds carry (`--dart-define=VOXBAR_VERSION=…`); empty
  /// in development builds, which never look for updates.
  static const appVersion = String.fromEnvironment('VOXBAR_VERSION');

  static final Uri latestReleaseUrl = Uri.parse(
    'https://api.github.com/repos/huangyingting/voxbar/releases/latest',
  );

  final http.Client _client;
  final String currentVersion;

  /// Platforms that install from the release page (iOS doesn't).
  static bool get supported =>
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux ||
      Platform.isAndroid;

  /// The newer release, or null when up to date or unknown.
  Future<AvailableUpdate?> check() async {
    if (currentVersion.isEmpty) return null;
    return OpTrace.run('update', 'check', (span) async {
      final update = await _check();
      span.attrs['newer'] = update?.version ?? '';
      return update;
    });
  }

  Future<AvailableUpdate?> _check() async {
    try {
      final res = await _client
          .get(
            latestReleaseUrl,
            headers: {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final tag = (json['tag_name'] as String? ?? '').trim();
      final page = json['html_url'] as String? ?? '';
      final version = tag.startsWith('v') ? tag.substring(1) : tag;
      if (version.isEmpty || page.isEmpty) return null;
      if (!isNewer(version, currentVersion)) return null;
      return AvailableUpdate(version: version, pageUrl: Uri.parse(page));
    } catch (_) {
      return null; // Offline or rate-limited: try another day.
    }
  }

  /// Whether version [a] comes after [b] (`1.4.60` > `1.4.9`). A
  /// pre-release (`1.6.0-dev.83`, a nightly) comes before its release
  /// (`1.6.0`), so nightly testers are offered the release.
  static bool isNewer(String a, String b) {
    List<int> parts(String v) => [
      for (final p in v.split('+').first.split('-').first.split('.'))
        int.tryParse(p) ?? 0,
    ];
    bool pre(String v) => v.split('+').first.contains('-');
    final x = parts(a);
    final y = parts(b);
    for (var i = 0; i < x.length || i < y.length; i++) {
      final xi = i < x.length ? x[i] : 0;
      final yi = i < y.length ? y[i] : 0;
      if (xi != yi) return xi > yi;
    }
    return pre(b) && !pre(a);
  }

  void close() => _client.close();
}
