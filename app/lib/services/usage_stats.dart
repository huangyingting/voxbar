import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'op_trace.dart';

/// Anonymous usage and health statistics, sent to VoxBar Cloud once a week
/// only when the user has opted in (Settings › Privacy): a random install
/// ID, the app version and platform, and counters (recordings, minutes,
/// transcription results, crashes, which operations ran and how they went,
/// speed per speech model). No content, names, emails or account ID.
///
/// Counting starts when the user opts in; before that nothing is kept.
class UsageStats {
  UsageStats(this.file);

  /// Where the counters are kept between launches.
  final File file;

  /// The app's statistics; [OpTrace] and the crash reporter count into it.
  static UsageStats? instance;

  /// The counters the server accepts (see server/internal/api/telemetry.go).
  static const counters = {
    'launches',
    'recordings_started',
    'recordings_completed',
    'recordings_failed',
    'recorded_minutes',
    'imports',
    'segments_ok',
    'segments_empty',
    'segments_failed',
    'crashes',
    'native_crashes',
    'ui_stalls',
  };

  static const Duration period = Duration(days: 7);

  bool enabled = false;
  String install = '';
  DateTime periodStart = DateTime.now();
  final Map<String, int> _counters = {};
  final Map<String, (double, int)> _rtf = {};
  final Map<String, (int, int)> _ops = {};
  final Map<String, int> _errors = {};
  Timer? _saveTimer;

  /// Loads what was counted (and whether counting is on).
  Future<void> load() async {
    try {
      if (!await file.exists()) return;
      final json =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      enabled = json['enabled'] == true;
      install = (json['install'] as String?) ?? '';
      periodStart =
          DateTime.tryParse((json['periodStart'] as String?) ?? '') ??
          DateTime.now();
      _counters
        ..clear()
        ..addAll((json['counters'] as Map? ?? {}).cast<String, int>());
      _rtf
        ..clear()
        ..addAll({
          for (final e in (json['rtf'] as Map? ?? {}).entries)
            e.key as String: (
              ((e.value as List)[0] as num).toDouble(),
              (e.value as List)[1] as int,
            ),
        });
      _ops
        ..clear()
        ..addAll({
          for (final e in (json['ops'] as Map? ?? {}).entries)
            e.key as String: (
              (e.value as List)[0] as int,
              (e.value as List)[1] as int,
            ),
        });
      _errors
        ..clear()
        ..addAll((json['errors'] as Map? ?? {}).cast<String, int>());
    } catch (_) {
      // Unreadable: start over.
    }
  }

  /// Turns counting (and sending) on or off. Turning it on starts a new
  /// install ID and an empty period; off forgets everything counted.
  void setEnabled(bool on) {
    if (on == enabled) return;
    enabled = on;
    _clear();
    install = on ? _newInstallId() : '';
    _save();
  }

  void count(String counter, [int by = 1]) {
    if (!enabled || !counters.contains(counter) || by <= 0) return;
    _counters[counter] = (_counters[counter] ?? 0) + by;
    _save();
  }

  /// A recording's decode real-time factor with [model].
  void rtf(String model, double value) {
    if (!enabled || model.isEmpty || !value.isFinite || value < 0) return;
    final key = _label(model);
    final (sum, n) = _rtf[key] ?? (0.0, 0);
    _rtf[key] = (sum + value, n + 1);
    _save();
  }

  /// An operation (see [OpTrace]) that finished, and how.
  void op(OpSpan span) {
    if (!enabled) return;
    final key = '${span.area}/${span.name}'.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9._ /-]'),
      '_',
    );
    final k = key.length > 60 ? key.substring(0, 60) : key;
    final (ok, failed) = _ops[k] ?? (0, 0);
    if (_ops.length >= 100 && !_ops.containsKey(k)) return;
    _ops[k] = span.failed ? (ok, failed + 1) : (ok + 1, failed);
    final code = (span.error ?? '').toLowerCase();
    if (span.failed && RegExp(r'^[a-z0-9_]{1,40}$').hasMatch(code)) {
      if (_errors.length < 40 || _errors.containsKey(code)) {
        _errors[code] = (_errors[code] ?? 0) + 1;
      }
    }
    _save();
  }

  /// What would be sent now (the period so far).
  Map<String, Object?> payload({String preset = ''}) {
    final client = OpTrace.client; // voxbar/1.4.57 (macos 15.1; arm64; zh)
    final m = RegExp(r'^voxbar/(\S+) \((\w+)(?: ([\d.]+))?; (\w+); (\w+)\)$')
        .firstMatch(client);
    String day(DateTime d) => d.toIso8601String().substring(0, 10);
    return {
      'install': install,
      'period_start': day(periodStart),
      'period_end': day(DateTime.now()),
      'app': _label(m?.group(1) ?? 'dev'),
      'platform': _label(m?.group(2) ?? Platform.operatingSystem),
      'os': _label(m?.group(3) ?? ''),
      'arch': _label(m?.group(4) ?? ''),
      'lang': _label(m?.group(5) ?? ''),
      'preset': _label(preset),
      'counters': Map.of(_counters),
      'rtf': {
        for (final e in _rtf.entries)
          e.key: double.parse((e.value.$1 / e.value.$2).toStringAsFixed(3)),
      },
      'ops': {
        for (final e in _ops.entries)
          e.key: {'ok': e.value.$1, 'failed': e.value.$2},
      },
      'errors': Map.of(_errors),
    };
  }

  /// Sends the period to VoxBar Cloud when it is a week old (and counting
  /// is on), then starts the next one. Returns whether it sent.
  Future<bool> sendIfDue({
    required String baseUrl,
    required http.Client client,
    String preset = '',
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    if (!enabled || install.isEmpty || at.difference(periodStart) < period) {
      return false;
    }
    return OpTrace.run('telemetry', 'send', (span) async {
      final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
      final resp = await client
          .post(
            Uri.parse('$base/v1/telemetry'),
            headers: {
              'Content-Type': 'application/json',
              ...span.cloudHeaders(),
            },
            body: jsonEncode(payload(preset: preset)),
          )
          .timeout(const Duration(seconds: 20));
      span.attrs['status'] = resp.statusCode;
      if (resp.statusCode >= 300) {
        span.fail('http_${resp.statusCode}');
        return false;
      }
      _clear();
      periodStart = at;
      _save();
      return true;
    });
  }

  void _clear() {
    _counters.clear();
    _rtf.clear();
    _ops.clear();
    _errors.clear();
    periodStart = DateTime.now();
  }

  static String _label(String s) {
    final clean = s.replaceAll(RegExp(r'[^A-Za-z0-9._+-]'), '-');
    return clean.length > 40 ? clean.substring(0, 40) : clean;
  }

  static String _newInstallId() =>
      '${OpTrace.randomHex(4)}-${OpTrace.randomHex(2)}-'
      '${OpTrace.randomHex(2)}-${OpTrace.randomHex(2)}-${OpTrace.randomHex(6)}';

  /// Saves soon (counts come in bursts).
  void _save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), flush);
  }

  /// Saves now.
  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'enabled': enabled,
          'install': install,
          'periodStart': periodStart.toIso8601String(),
          'counters': _counters,
          'rtf': {
            for (final e in _rtf.entries) e.key: [e.value.$1, e.value.$2],
          },
          'ops': {
            for (final e in _ops.entries) e.key: [e.value.$1, e.value.$2],
          },
          'errors': _errors,
        }),
      );
    } catch (_) {}
  }
}
