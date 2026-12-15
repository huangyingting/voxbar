import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'diagnostics_service.dart';
import 'usage_stats.dart';

/// Operations a user starts (a cloud AI request, a model download, an
/// import, a sync…), traced: each is logged once with its duration and
/// outcome, so a problem report says what happened. VoxBar Cloud requests
/// carry the operation's trace (W3C `traceparent`) and a request ID, which
/// the server logs too: a failure shown to the user quotes the request ID.
///
/// Attributes are IDs, sizes, codes and durations: never note or
/// transcript text, emails or keys (the log redacts keys anyway).
class OpTrace {
  OpTrace._();

  /// Where spans are logged; set when the app starts.
  static DiagnosticsService? diagnostics;

  /// The most recent finished operations, newest last.
  static List<OpSpan> get recent => List.unmodifiable(_recent);
  static final List<OpSpan> _recent = [];
  static const int keep = 100;

  static final Random _random = Random.secure();

  static String randomHex(int bytes) {
    final b = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      b.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return b.toString();
  }

  /// Starts the operation [name] in [area] by hand, for one [run] can't
  /// wrap (a stream); [finish] ends it.
  static OpSpan begin(
    String area,
    String name, {
    Map<String, Object?> attrs = const {},
  }) => OpSpan._(area, name, Map.of(attrs));

  /// Ends a span from [begin].
  static void finish(OpSpan span) {
    if (span.end == null) _finish(span);
  }

  /// Runs [fn] as the operation [name] in [area] ("cloud-ai", "models"…).
  /// It fails when [fn] throws (rethrown) or calls [OpSpan.fail].
  static Future<T> run<T>(
    String area,
    String name,
    Future<T> Function(OpSpan span) fn, {
    Map<String, Object?> attrs = const {},
  }) async {
    final span = OpSpan._(area, name, Map.of(attrs));
    try {
      final result = await fn(span);
      _finish(span);
      return result;
    } catch (e) {
      span.error ??= e.runtimeType.toString();
      span._failed = true;
      _finish(span);
      rethrow;
    }
  }

  static void _finish(OpSpan span) {
    span.end = DateTime.now();
    _recent.add(span);
    if (_recent.length > keep) _recent.removeAt(0);
    UsageStats.instance?.op(span);
    final d = diagnostics;
    if (d == null) return;
    final data = <String, Object?>{
      'ms': span.duration.inMilliseconds,
      'trace': span.traceId,
      ...span.attrs,
      if (span.error != null) 'error': span.error,
    };
    if (span.failed) {
      d.warn(span.area, '${span.name} failed', data: data);
    } else {
      d.info(span.area, '${span.name} done', data: data);
    }
  }

  /// Forgets the recorded operations (tests).
  static void reset() => _recent.clear();

  /// The app as VoxBar Cloud sees it: `voxbar/1.4.57 (macos 15.1; arm64; zh)`.
  static String get client {
    const version = String.fromEnvironment(
      'VOXBAR_VERSION',
      defaultValue: 'dev',
    );
    final os = Platform.operatingSystem;
    final osVersion = RegExp(r'\d+(\.\d+)?')
        .firstMatch(Platform.operatingSystemVersion)
        ?.group(0);
    final arch = Abi.current().toString().split('_').last;
    final lang = Platform.localeName.split(RegExp(r'[_.-]')).first;
    return 'voxbar/${version.isEmpty ? 'dev' : version} '
        '($os${osVersion == null ? '' : ' $osVersion'}; $arch; $lang)';
  }
}

/// One traced operation; see [OpTrace].
class OpSpan {
  OpSpan._(this.area, this.name, this.attrs)
    : traceId = OpTrace.randomHex(16),
      start = DateTime.now();

  final String area;
  final String name;
  final String traceId;
  final DateTime start;
  DateTime? end;

  /// What the operation was about and how it went (IDs, sizes, codes).
  final Map<String, Object?> attrs;

  /// Why it failed: an error code or the exception's type.
  String? error;
  bool _failed = false;

  bool get failed => _failed;
  Duration get duration => (end ?? DateTime.now()).difference(start);

  /// Marks the operation failed with [code] (without throwing).
  void fail(String code) {
    _failed = true;
    error = code;
  }

  /// Headers for one VoxBar Cloud request in this operation: who is
  /// asking, the trace, and a new request ID (kept in [attrs] as the
  /// operation's last `request_id`).
  Map<String, String> cloudHeaders() {
    final requestId = OpTrace.randomHex(8);
    attrs['request_id'] = requestId;
    return {
      'X-VoxBar-Client': OpTrace.client,
      'X-Request-ID': requestId,
      'traceparent': '00-$traceId-${OpTrace.randomHex(8)}-01',
    };
  }

  /// The request ID support can look up (the last cloud request's).
  String? get requestId => attrs['request_id'] as String?;

  @override
  String toString() =>
      '$area/$name ${failed ? 'failed${error == null ? '' : ' ($error)'}' : 'ok'} '
      'in ${duration.inMilliseconds} ms';
}
