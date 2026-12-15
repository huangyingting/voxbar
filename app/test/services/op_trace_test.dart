import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/op_trace.dart';

void main() {
  late DiagnosticsService diagnostics;
  setUp(() {
    OpTrace.reset();
    diagnostics = DiagnosticsService(enableFileLogging: false);
    OpTrace.diagnostics = diagnostics;
  });
  tearDown(() => OpTrace.diagnostics = null);

  test('an operation is logged once with its duration and outcome', () async {
    final value = await OpTrace.run('models', 'download', (span) async {
      span.attrs['bytes'] = 42;
      return 7;
    }, attrs: {'model': 'silero-vad'});
    expect(value, 7);

    await OpTrace.run('sync', 'webdav push', (span) async {
      span.fail('not_synced');
    });
    await expectLater(
      OpTrace.run('backup', 'restore', (_) async {
        throw const FormatException('bad zip');
      }),
      throwsFormatException,
    );

    expect(OpTrace.recent.map((s) => s.toString()), [
      matches(RegExp(r'^models/download ok in \d+ ms$')),
      matches(RegExp(r'^sync/webdav push failed \(not_synced\) in \d+ ms$')),
      matches(RegExp(r'^backup/restore failed \(FormatException\) in \d+ ms$')),
    ]);
    final lines = diagnostics.entries.map((e) => e.formatLine()).toList();
    expect(
      lines.where((l) => l.contains('download done')).single,
      allOf(
        contains('"model":"silero-vad"'),
        contains('"bytes":42'),
        contains('"trace":'),
      ),
    );
    expect(
      diagnostics.entries.where((e) => e.message.endsWith('failed')).length,
      2,
    );
  });

  test(
    'cloud headers name the app and the trace, with a new request ID each',
    () {
      final span = OpTrace.begin('cloud-ai', 'run notes');
      final a = span.cloudHeaders();
      final b = span.cloudHeaders();
      expect(
        a['X-VoxBar-Client'],
        matches(RegExp(r'^voxbar/\S+ \(\w+( [\d.]+)?; \w+; \w+\)$')),
      );
      expect(a['traceparent'], startsWith('00-${span.traceId}-'));
      expect(b['traceparent'], startsWith('00-${span.traceId}-'));
      expect(a['X-Request-ID'], isNot(b['X-Request-ID']));
      expect(span.requestId, b['X-Request-ID']);
      OpTrace.finish(span);
      OpTrace.finish(span);
      expect(OpTrace.recent, hasLength(1));
    },
  );

  test('only the last ${OpTrace.keep} operations are kept', () async {
    for (var i = 0; i < OpTrace.keep + 5; i++) {
      await OpTrace.run('t', 'op $i', (_) async {});
    }
    expect(OpTrace.recent, hasLength(OpTrace.keep));
    expect(OpTrace.recent.first.name, 'op 5');
  });
}
