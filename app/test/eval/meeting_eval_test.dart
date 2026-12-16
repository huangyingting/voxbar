@Tags(['eval'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/performance_monitor.dart';

import '../support/native_env.dart';

/// Real meetings through the app's import path (speech detection,
/// recognition, speaker separation, voiceprints), scored against their
/// reference transcripts:
///
/// - text: CER (Chinese, characters) or WER (English, words) of the whole
///   meeting, both in time order, after normalization (punctuation, case
///   and filler words removed);
/// - speakers: a diarization error rate from the turns' times and speakers
///   (missed speech, false alarms and confusion, at 1 s steps, the best
///   one-to-one mapping of found to true speakers), and speakers found;
/// - terms (English, with VOXBAR_MEETING_HOTWORDS): how many occurrences of
///   each meeting's domain words come out right, given to the recognizer
///   as hotwords ('on') or not ('off').
///
/// Data: `app/tool/meeting_eval/prepare.py` (AliMeeting far field for
/// Chinese, AMI distant microphone for English). Opt in:
///
///   VOXBAR_BENCH=1 VOXBAR_MEETING_DIR=/tmp/meeting_eval/data/zh \
///   [VOXBAR_MEETING_MODEL=sensevoice-small-int8] [VOXBAR_MEETING_LIMIT=4] \
///   [VOXBAR_MEETING_SPEAKERS=normal|solo|large] [VOXBAR_MEETING_GAIN=0] \
///   [VOXBAR_MEETING_HOTWORDS=on|off] \
///   flutter test test/eval/meeting_eval_test.dart
///
/// Prints one line per meeting and the totals; with GITHUB_STEP_SUMMARY set
/// the totals go there too.
void main() {
  final env = Platform.environment;
  final dir = env['VOXBAR_MEETING_DIR'] ?? '';
  final modelId = env['VOXBAR_MEETING_MODEL'] ?? 'sensevoice-small-int8';
  final limit = int.tryParse(env['VOXBAR_MEETING_LIMIT'] ?? '') ?? 1 << 20;
  final speakerMode = env['VOXBAR_MEETING_SPEAKERS'] ?? 'normal';
  final speechGain = env['VOXBAR_MEETING_GAIN'] != '0';
  // Hotwords: each meeting's domain words (see _domainWords), measured by
  // how many of their occurrences come out right; 'off' measures the same
  // words without giving them to the recognizer.
  final hotwords = env['VOXBAR_MEETING_HOTWORDS'] ?? '';
  final skip = env['VOXBAR_BENCH'] != '1' || dir.isEmpty
      ? 'set VOXBAR_BENCH=1 and VOXBAR_MEETING_DIR to run'
      : NativeEnv.skipUnless(
          libs: ['voxbar_sherpa', 'voxbar_crispasr'],
          models: [modelId],
        );

  test(
    'meetings',
    () async {
      final diagnostics = DiagnosticsService(enableFileLogging: false);
      final ffi = NativeFfiEngineService(
        additionalSearchPaths: [NativeEnv.libDir],
        diagnostics: diagnostics,
      );
      await ffi.probeAllEnginesAsync();
      final capture = AudioCaptureService(diagnostics: diagnostics);
      final live = LiveTranscriptionService(
        audioCapture: capture,
        ffiEngine: ffi,
        modelPathResolver: NativeEnv.model,
        diagnostics: diagnostics,
      );
      final meetings =
          (Directory(dir)
                  .listSync()
                  .whereType<File>()
                  .where((f) => f.path.endsWith('.json'))
                  .toList()
                ..sort((a, b) => a.path.compareTo(b.path)))
              .take(limit);
      final total = _Score();
      final allRefs = {
        for (final f in meetings)
          f.path: jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
      };
      final docFreq = <String, int>{};
      for (final r in allRefs.values) {
        final words = {
          for (final s in (r['segments'] as List).cast<Map<String, dynamic>>())
            ..._units(s['text'] as String, r['language'] as String),
        };
        for (final w in words) {
          docFreq[w] = (docFreq[w] ?? 0) + 1;
        }
      }
      // ignore: avoid_print
      print(
        '[meeting] meeting,lang,minutes,error,errors,ref_units,der,missed,false_alarm,confusion,speakers,found,rtf,cpu_s',
      );
      for (final json in meetings) {
        final ref = allRefs[json.path]!;
        final language = ref['language'] as String;
        final segments = [
          for (final s
              in (ref['segments'] as List).cast<Map<String, dynamic>>())
            (
              start: (s['start'] as num).toDouble(),
              end: (s['end'] as num).toDouble(),
              speaker: s['speaker'] as String,
              text: s['text'] as String,
            ),
        ];
        final wav = File(json.path.replaceFirst(RegExp(r'\.json$'), '.wav'))
            .readAsBytesSync();
        final seconds = (wav.length - 44) / 32000;
        final cpu = ProcessCpuTime.seconds();
        final clock = Stopwatch()..start();
        final refWords = [
          for (final s in segments) ..._units(s.text, language),
        ];
        final terms = hotwords.isEmpty
            ? const <String>[]
            : _domainWords(refWords, docFreq, allRefs.length);
        final turns = await live.importWavBytes(
          names: hotwords == 'on' ? terms : const [],
          wavBytes: wav,
          sessionId: 'meeting_${ref['id']}',
          settings: WorkspaceSettings(
            activeAsrModelId: modelId,
            sttBackendMode: 'local',
            transcriptionLanguage: language,
            privateAiMode: true,
            speakerMode: speakerMode,
            speechGain: speechGain,
          ),
          providers: const [],
          sessionPrivateOnly: true,
        );
        final wall = clock.elapsedMilliseconds / 1000;
        final now = ProcessCpuTime.seconds();
        final cpuSeconds = cpu == null || now == null ? null : now - cpu;

        final score = _Score();
        final refText = [for (final s in segments) s.text].join(' ');
        final hypText = [for (final t in turns) t.text].join(' ');
        final refUnits = _units(refText, language);
        score.errors = _distance(refUnits, _units(hypText, language));
        score.refUnits = refUnits.length;
        final hypUnits = _units(hypText, language);
        for (final t in terms) {
          final inRef = refUnits.where((u) => u == t).length;
          final inHyp = hypUnits.where((u) => u == t).length;
          score.termRef += inRef;
          score.termHit += math.min(inRef, inHyp);
        }
        _scoreSpeakers(score, segments, turns, seconds);
        total.add(score);
        // ignore: avoid_print
        print(
          '[meeting] ${ref['id']},$language,${(seconds / 60).toStringAsFixed(1)},'
          '${score.errorRate.toStringAsFixed(4)},${score.errors},${score.refUnits},'
          '${score.der.toStringAsFixed(4)},${score.missed},${score.falseAlarm},${score.confusion},'
          '${score.speakers},${score.found},${(wall / seconds).toStringAsFixed(3)},'
          '${terms.length},${score.termRecall.toStringAsFixed(3)},'
          '${cpuSeconds?.toStringAsFixed(1) ?? '-'}',
        );
      }
      // ignore: avoid_print
      print(
        '[meeting] total,$modelId,speakers=$speakerMode,error=${total.errorRate.toStringAsFixed(4)},'
        'der=${total.der.toStringAsFixed(4)},terms=${total.termRecall.toStringAsFixed(3)},'
        'meetings=${total.meetings}',
      );
      final summary = env['GITHUB_STEP_SUMMARY'];
      if (summary != null && summary.isNotEmpty) {
        File(summary).writeAsStringSync(
          '| meetings | $modelId | $speakerMode | ${total.meetings} | '
          '${(total.errorRate * 100).toStringAsFixed(1)}% | ${(total.der * 100).toStringAsFixed(1)}% |\n',
          mode: FileMode.append,
        );
      }
      expect(total.meetings, greaterThan(0));
      await live.dispose();
      capture.dispose();
      await ffi.releaseCachedModels();
      diagnostics.dispose();
    },
    skip: skip,
    timeout: const Timeout(Duration(hours: 4)),
  );
}

class _Score {
  int errors = 0, refUnits = 0;
  int missed = 0, falseAlarm = 0, confusion = 0, refFrames = 0;
  int speakers = 0, found = 0, meetings = 0;
  int termRef = 0, termHit = 0;

  double get termRecall => termRef == 0 ? 0 : termHit / termRef;

  double get errorRate => refUnits == 0 ? 0 : errors / refUnits;
  double get der =>
      refFrames == 0 ? 0 : (missed + falseAlarm + confusion) / refFrames;

  void add(_Score s) {
    errors += s.errors;
    refUnits += s.refUnits;
    missed += s.missed;
    falseAlarm += s.falseAlarm;
    confusion += s.confusion;
    refFrames += s.refFrames;
    termRef += s.termRef;
    termHit += s.termHit;
    meetings += 1;
  }
}

/// A meeting's domain words, as a glossary would hold them: words of 6
/// letters or more said at least twice in it and in at most a quarter of
/// the meetings (English; up to 30).
List<String> _domainWords(
  List<String> words,
  Map<String, int> docFreq,
  int meetings,
) {
  final counts = <String, int>{};
  for (final w in words) {
    if (w.length >= 6 && RegExp(r'^[a-z]+$').hasMatch(w)) {
      counts[w] = (counts[w] ?? 0) + 1;
    }
  }
  final picked =
      counts.entries
          .where((e) => e.value >= 2 && (docFreq[e.key] ?? 0) <= meetings / 4)
          .toList()
        ..sort((a, b) => b.value.compareTo(a.value));
  return [for (final e in picked.take(30)) e.key];
}

/// Words a recognizer may or may not write, which say nothing.
const _fillers = {
  'um',
  'uh',
  'hmm',
  'mm',
  'mhm',
  'uh-huh',
  'ah',
  'oh',
  'eh',
  'hm',
  'mm-hmm',
  '嗯',
  '啊',
  '呃',
  '哦',
  '唔',
  '诶',
  '哎',
};

/// Characters (Chinese) or words (English) after normalization.
List<String> _units(String text, String language) {
  final lower = text.toLowerCase();
  if (language == 'zh' || language == 'yue' || language == 'ja') {
    return [
      for (final r in lower.runes)
        if (RegExp(
              r'[\p{L}\p{N}]',
              unicode: true,
            ).hasMatch(String.fromCharCode(r)) &&
            !_fillers.contains(String.fromCharCode(r)))
          String.fromCharCode(r),
    ];
  }
  return [
    for (final w
        in lower
            .replaceAll(RegExp(r"[^\p{L}\p{N}' -]", unicode: true), ' ')
            .split(RegExp(r'\s+')))
      if (w.isNotEmpty && !_fillers.contains(w)) w.replaceAll("'", ''),
  ];
}

int _distance(List<String> a, List<String> b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      cur[j] = math.min(
        math.min(cur[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
    }
    prev = cur;
  }
  return prev[b.length];
}

/// Diarization error at 1 s steps (the turns' resolution): for each second,
/// the true speakers (any number) against the speaker of the turn there.
void _scoreSpeakers(
  _Score score,
  List<({double start, double end, String speaker, String text})> ref,
  List<TranscriptTurn> turns,
  double seconds,
) {
  final n = seconds.ceil();
  final truth = List.generate(n, (_) => <String>{});
  for (final s in ref) {
    for (var t = s.start.floor(); t < s.end.ceil() && t < n; t++) {
      truth[t].add(s.speaker);
    }
  }
  final found = List<String?>.filled(n, null);
  for (final turn in turns) {
    for (
      var t = turn.startSeconds;
      t <= math.max(turn.startSeconds, turn.endSeconds - 1) && t < n;
      t++
    ) {
      if (t >= 0) found[t] = turn.speakerId;
    }
  }
  // Best one-to-one mapping by overlap, greedily.
  final overlap = <(String, String), int>{};
  for (var t = 0; t < n; t++) {
    final f = found[t];
    if (f == null) continue;
    for (final s in truth[t]) {
      overlap[(f, s)] = (overlap[(f, s)] ?? 0) + 1;
    }
  }
  final pairs = overlap.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final map = <String, String>{};
  final used = <String>{};
  for (final p in pairs) {
    if (map.containsKey(p.key.$1) || used.contains(p.key.$2)) continue;
    map[p.key.$1] = p.key.$2;
    used.add(p.key.$2);
  }
  for (var t = 0; t < n; t++) {
    final f = found[t];
    final s = truth[t];
    if (s.isEmpty) {
      if (f != null) score.falseAlarm++;
      continue;
    }
    score.refFrames += s.length;
    if (f == null) {
      score.missed += s.length;
    } else {
      // One speaker per turn: the others talking over are missed.
      score.missed += s.length - 1;
      if (!s.contains(map[f])) score.confusion++;
    }
  }
  score.speakers = {for (final s in ref) s.speaker}.length;
  score.found = {for (final t in turns) t.speakerId}.length;
}
