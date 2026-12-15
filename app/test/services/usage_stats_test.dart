import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/services/op_trace.dart';
import 'package:voxbar/services/usage_stats.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late UsageStats stats;
  final requests = <http.Request>[];
  final client = MockClient((r) async {
    requests.add(r);
    return http.Response('', 204);
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vb_stats_');
    stats = UsageStats(File(p.join(dir.path, 'usage_stats.json')));
    UsageStats.instance = stats;
    requests.clear();
    OpTrace.reset();
  });
  tearDown(() async {
    UsageStats.instance = null;
    await deleteTempDir(dir);
  });

  test('nothing is counted or sent until the user opts in', () async {
    stats.count('recordings_started');
    await OpTrace.run('cloud-ai', 'chat ask', (_) async {});
    final later = DateTime.now().add(const Duration(days: 30));
    expect(
      await stats.sendIfDue(
        baseUrl: 'https://cloud.test',
        client: client,
        now: later,
      ),
      isFalse,
    );
    expect(requests, isEmpty);
    expect(stats.payload()['counters'], isEmpty);
    expect(stats.payload()['ops'], isEmpty);
  });

  test('opted in, a week of counts is sent once and starts over', () async {
    stats.setEnabled(true);
    expect(
      stats.install,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ),
      ),
    );
    stats
      ..count('recordings_started', 3)
      ..count('recordings_failed')
      ..count('note_titles') // not a counter: ignored
      ..rtf('sensevoice-small-int8', 0.1)
      ..rtf('sensevoice-small-int8', 0.06);
    await OpTrace.run('cloud-ai', 'chat ask', (_) async {});
    await OpTrace.run(
      'cloud-ai',
      'chat ask',
      (s) async => s.fail('upstream_error'),
    );

    final payload = stats.payload(preset: 'light');
    expect(payload['counters'], {
      'recordings_started': 3,
      'recordings_failed': 1,
    });
    expect(payload['rtf'], {'sensevoice-small-int8': 0.08});
    expect(payload['ops'], {
      'cloud-ai/chat ask': {'ok': 1, 'failed': 1},
    });
    expect(payload['errors'], {'upstream_error': 1});
    expect(payload['preset'], 'light');
    expect(payload['app'], isNotEmpty);

    // Not before the week is up.
    expect(
      await stats.sendIfDue(baseUrl: 'https://cloud.test/', client: client),
      isFalse,
    );
    final due = DateTime.now().add(UsageStats.period);
    expect(
      await stats.sendIfDue(
        baseUrl: 'https://cloud.test/',
        client: client,
        now: due,
      ),
      isTrue,
    );
    final sent = requests.single;
    expect(sent.url.toString(), 'https://cloud.test/v1/telemetry');
    expect(sent.headers['X-VoxBar-Client'], startsWith('voxbar/'));
    final body = jsonDecode(sent.body) as Map<String, dynamic>;
    expect(body['counters'], {'recordings_started': 3, 'recordings_failed': 1});
    expect(body.containsKey('email'), isFalse);
    // The next period starts empty (the send itself is its first operation).
    expect(stats.payload()['counters'], isEmpty);
    expect(stats.periodStart, due);
  });

  test('counts survive a restart; opting out forgets them', () async {
    stats.setEnabled(true);
    stats.count('imports', 2);
    await stats.flush();
    final again = UsageStats(stats.file);
    await again.load();
    expect(again.enabled, isTrue);
    expect(again.install, stats.install);
    expect(again.payload()['counters'], {'imports': 2});

    again.setEnabled(false);
    expect(again.install, isEmpty);
    expect(again.payload()['counters'], isEmpty);
  });

  test("the app's counters are the ones VoxBar Cloud accepts", () {
    final go = File('../server/internal/api/telemetry.go');
    if (!go.existsSync()) return markTestSkipped('no server sources');
    final block = RegExp(r'TelemetryCounters = map\[string\]bool\{([^}]*)\}')
        .firstMatch(go.readAsStringSync())!
        .group(1)!;
    final server = RegExp(r'"(\w+)"')
        .allMatches(block)
        .map((m) => m[1])
        .toSet();
    expect(UsageStats.counters, server);
  });
}
