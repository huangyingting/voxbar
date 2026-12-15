import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/update_service.dart';
import 'package:voxbar/state/controllers/settings_controller.dart';
import 'package:voxbar/state/controllers/update_controller.dart';

import '../support/temp_dir.dart';

UpdateService _service(
  String latestTag, {
  String current = '1.4.38',
}) => UpdateService(
  currentVersion: current,
  client: MockClient(
    (_) async => http.Response(
      jsonEncode({
        'tag_name': latestTag,
        'html_url':
            'https://github.com/huangyingting/voxbar/releases/tag/$latestTag',
      }),
      200,
    ),
  ),
);

void main() {
  test('compares versions part by part', () {
    expect(UpdateService.isNewer('1.4.60', '1.4.9'), isTrue);
    expect(UpdateService.isNewer('1.5.0', '1.4.99'), isTrue);
    expect(UpdateService.isNewer('1.4.38', '1.4.38'), isFalse);
    expect(UpdateService.isNewer('1.4.9', '1.4.60'), isFalse);
    expect(UpdateService.isNewer('2.0', '1.9.9'), isTrue);
    // A nightly comes before its release, and after the release before.
    expect(UpdateService.isNewer('1.6.0', '1.6.0-dev.83'), isTrue);
    expect(UpdateService.isNewer('1.6.0-dev.83', '1.6.0'), isFalse);
    expect(UpdateService.isNewer('1.6.0-dev.90', '1.6.0-dev.83'), isFalse);
    expect(UpdateService.isNewer('1.6.0', '1.5.0-dev.70'), isTrue);
  });

  test('finds a newer release, and only a newer one', () async {
    final update = await _service('v1.4.60').check();
    expect(update?.version, '1.4.60');
    expect(update?.pageUrl.path, endsWith('/v1.4.60'));
    expect(await _service('v1.4.38').check(), isNull);
    // Development builds never look.
    expect(await _service('v9.0.0', current: '').check(), isNull);
  });

  test('a skipped version stays skipped; the next one shows', () async {
    if (!UpdateService.supported) return;
    final dir = await Directory.systemTemp.createTemp('voxbar_update_');
    final db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'u.db'),
      seedIfEmpty: false,
    );
    addTearDown(() async {
      await db.close();
      await deleteTempDir(dir);
    });
    final settings = SettingsController(
      db: db,
      aiRouter: AiRouterService(),
      onMessage: (_) {},
    );
    await settings.load();
    UpdateController controller(String tag) => UpdateController(
      db: db,
      settingsController: settings,
      openUrl: (_) async => true,
      service: _service(tag),
    );

    final first = controller('v1.4.60');
    await first.check(force: true);
    expect(first.available?.version, '1.4.60');
    await first.dismiss();
    expect(first.available, isNull);

    final again = controller('v1.4.60');
    await again.check(force: true);
    expect(again.available, isNull);

    final next = controller('v1.4.61');
    await next.check(force: true);
    expect(next.available?.version, '1.4.61');
  });
}
