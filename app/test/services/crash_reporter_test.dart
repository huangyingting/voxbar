import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/services/crash_reporter.dart';
import 'package:voxbar/services/diagnostics_service.dart';

void main() {
  test('errors before the log exists are written once it does', () {
    CrashReporter.record(StateError('early'), StackTrace.current, 'startup');
    final diagnostics = DiagnosticsService(enableFileLogging: false);
    addTearDown(diagnostics.dispose);
    CrashReporter.attach(diagnostics);
    addTearDown(() => CrashReporter.detach(diagnostics));

    CrashReporter.record(ArgumentError('later'), StackTrace.current);

    final crashes = diagnostics.entries
        .where((e) => e.category == 'crash')
        .toList();
    expect(crashes.map((e) => e.message), [
      contains('early'),
      contains('later'),
    ]);
    expect(crashes.first.data['context'], 'startup');
    expect(crashes.first.data['stack'], isNotEmpty);
  });

  test('stalls are watched only while someone could notice', () {
    final diagnostics = DiagnosticsService(enableFileLogging: false);
    addTearDown(diagnostics.dispose);
    CrashReporter.attach(diagnostics);
    addTearDown(() => CrashReporter.detach(diagnostics));
    expect(CrashReporter.watchingStalls, isTrue);
    CrashReporter.watchingStalls = false;
    expect(CrashReporter.watchingStalls, isFalse);
    CrashReporter.watchingStalls = true;
    expect(CrashReporter.watchingStalls, isTrue);
  });
}
