import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'diagnostics_service.dart';
import 'usage_stats.dart';

/// Records errors nothing else caught (a failed build, an async error) in
/// the diagnostics log, so a problem a user reports can be found, and keeps
/// a broken widget from turning its whole page grey in release builds.
///
/// Errors before the diagnostics log exists (startup) are kept and written
/// once it is attached.
class CrashReporter {
  CrashReporter._();

  static DiagnosticsService? _sink;
  static final List<(Object, StackTrace?, String)> _pending = [];
  static const _maxPending = 50;

  /// Errors recorded since launch.
  static int count = 0;

  /// The native crash that ended the last run (its record), if one did.
  static String? lastNativeCrash;

  /// UI stalls (the UI isolate busy for more than [stallMs]) since launch.
  static int stalls = 0;
  static const int stallMs = 2000;
  static Timer? _stallTimer;

  static void install() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      // Debug builds still print it in full.
      if (kDebugMode) previous?.call(details);
      record(details.exception, details.stack, details.context?.toString());
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack, 'uncaught asynchronous error');
      // Handled: the app keeps running.
      return true;
    };
    if (kReleaseMode) {
      ErrorWidget.builder = (details) => const _BrokenPart();
    }
  }

  /// Starts writing errors to [diagnostics], first the ones kept until now,
  /// and watching the UI isolate for stalls.
  static void attach(DiagnosticsService diagnostics) {
    _sink = diagnostics;
    for (final (error, stack, context) in _pending) {
      _write(diagnostics, error, stack, context);
    }
    _pending.clear();
    _watchStalls();
  }

  static void detach(DiagnosticsService diagnostics) {
    if (identical(_sink, diagnostics)) {
      _sink = null;
      _stallTimer?.cancel();
      _stallTimer = null;
    }
  }

  /// Watches for stalls only while someone could notice one (the app in
  /// front, or recording): elsewhere the one-second tick would only keep
  /// waking the device.
  static bool get watchingStalls => _stallTimer != null;
  static set watchingStalls(bool on) {
    if (on == (_stallTimer != null) || _sink == null) return;
    if (on) {
      _watchStalls();
    } else {
      _stallTimer?.cancel();
      _stallTimer = null;
    }
  }

  /// A one-second tick that arrives more than [stallMs] late means the UI
  /// isolate was busy (frozen) that long: logged when it is free again.
  static void _watchStalls() {
    _stallTimer?.cancel();
    var expected = DateTime.now().add(const Duration(seconds: 1));
    _stallTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      final late = now.difference(expected).inMilliseconds;
      expected = now.add(const Duration(seconds: 1));
      if (late > stallMs) noteStall(late);
    });
  }

  @visibleForTesting
  static void noteStall(int ms) {
    stalls++;
    UsageStats.instance?.count('ui_stalls');
    _sink?.warn('ui', 'UI stalled', data: {'ms': ms});
  }

  /// Reads the record native code wrote when it crashed in the last run
  /// (`native_crash.txt` in [dir]), logs it, and keeps it as
  /// `crash-<time>.txt` (the last 5); null when the last run didn't crash.
  static Future<String?> takeNativeCrash(String dir) async {
    final file = File(p.join(dir, 'native_crash.txt'));
    try {
      if (!await file.exists()) return null;
      final record = (await file.readAsString()).trim();
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      await file.rename(p.join(dir, 'crash-$stamp.txt'));
      final kept =
          Directory(dir)
              .listSync()
              .whereType<File>()
              .where((f) => p.basename(f.path).startsWith('crash-'))
              .toList()
            ..sort((a, b) => b.path.compareTo(a.path));
      for (final old in kept.skip(5)) {
        old.deleteSync();
      }
      if (record.isEmpty) return null;
      lastNativeCrash = record;
      count++;
      UsageStats.instance?.count('native_crashes');
      _sink?.error(
        'crash',
        'VoxBar closed unexpectedly last time (native crash)',
        data: {'record': record},
      );
      return record;
    } catch (_) {
      return null;
    }
  }

  /// What a native crash [record] says was running ("transcribing with
  /// SenseVoice"), for the user; empty when it doesn't say.
  static String crashActivity(String record) => [
    for (final line in record.split('\n'))
      if (line.startsWith('doing ')) line.substring(6).trim(),
  ].join('; ');

  static void record(Object error, StackTrace? stack, [String? context]) {
    count++;
    UsageStats.instance?.count('crashes');
    final sink = _sink;
    if (sink != null) {
      _write(sink, error, stack, context);
    } else if (_pending.length < _maxPending) {
      _pending.add((error, stack, context ?? ''));
    }
  }

  static void _write(
    DiagnosticsService sink,
    Object error,
    StackTrace? stack,
    String? context,
  ) {
    final frames = (stack?.toString() ?? '')
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .take(25)
        .join('\n');
    sink.error(
      'crash',
      '${error.runtimeType}: $error',
      data: {
        if (context != null && context.isNotEmpty) 'context': context,
        if (frames.isNotEmpty) 'stack': frames,
      },
    );
  }
}

/// What a widget that failed to build shows instead (release builds).
class _BrokenPart extends StatelessWidget {
  const _BrokenPart();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(12),
        child: Text(
          'This part could not be shown. It was saved in the diagnostics log.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: Color(0xFF8A8A80)),
          textDirection: TextDirection.ltr,
        ),
      ),
    );
  }
}
