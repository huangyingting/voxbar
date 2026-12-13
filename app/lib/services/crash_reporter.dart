import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'diagnostics_service.dart';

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

  /// Starts writing errors to [diagnostics], first the ones kept until now.
  static void attach(DiagnosticsService diagnostics) {
    _sink = diagnostics;
    for (final (error, stack, context) in _pending) {
      _write(diagnostics, error, stack, context);
    }
    _pending.clear();
  }

  static void detach(DiagnosticsService diagnostics) {
    if (identical(_sink, diagnostics)) _sink = null;
  }

  static void record(Object error, StackTrace? stack, [String? context]) {
    count++;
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
