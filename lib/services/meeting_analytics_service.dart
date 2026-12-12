import 'dart:math';

import '../models/domain_models.dart';

/// Per-speaker conversational breakdown for a single session.
class SpeakerMetrics {
  const SpeakerMetrics({
    required this.speakerId,
    required this.speakerName,
    required this.colorHex,
    required this.turnCount,
    required this.talkSeconds,
    required this.talkRatio,
    required this.unitCount,
    required this.unitsPerMinute,
    required this.questionCount,
  });

  final String speakerId;
  final String speakerName;
  final String colorHex;
  final int turnCount;
  final int talkSeconds;
  final double talkRatio; // 0.0 .. 1.0
  final int unitCount; // CJK characters + Latin words
  final double unitsPerMinute;
  final int questionCount;
}

/// Complete analytics snapshot for a single session.
class SessionAnalytics {
  const SessionAnalytics({
    required this.sessionId,
    required this.totalDurationSeconds,
    required this.activeSpeechSeconds,
    required this.totalTurns,
    required this.totalUnits,
    required this.overallUnitsPerMinute,
    required this.speakers,
    required this.balanceScore,
    required this.actionItemCount,
    required this.completedActionItems,
    required this.questionCount,
    required this.decisionCount,
  });

  final String sessionId;
  final int totalDurationSeconds;
  final int activeSpeechSeconds;
  final int totalTurns;
  final int totalUnits;
  final double overallUnitsPerMinute;
  final List<SpeakerMetrics> speakers;
  final int
  balanceScore; // 0..100 (higher = more balanced multi-speaker discussion)
  final int actionItemCount;
  final int completedActionItems;
  final int questionCount;
  final int decisionCount;

  SpeakerMetrics? get dominantSpeaker =>
      speakers.isEmpty ? null : speakers.first;
}

/// Daily recorded-minutes point for sparkline/bar chart rendering.
class DailyMeetingLoad {
  const DailyMeetingLoad({
    required this.day,
    required this.minutes,
    required this.sessionCount,
  });

  final DateTime day;
  final double minutes;
  final int sessionCount;
}

/// Cross-session workspace insights summary.
class WorkspaceAnalytics {
  const WorkspaceAnalytics({
    required this.totalSessions,
    required this.totalDurationSeconds,
    required this.thisWeekMinutes,
    required this.lastWeekMinutes,
    required this.averageSessionMinutes,
    required this.totalActionItems,
    required this.completedActionItems,
    required this.taskCompletionRate,
    required this.topTopics,
    required this.dailyLoadLast7Days,
    required this.activeStreakDays,
  });

  final int totalSessions;
  final int totalDurationSeconds;
  final double thisWeekMinutes;
  final double lastWeekMinutes;
  final double averageSessionMinutes;
  final int totalActionItems;
  final int completedActionItems;
  final double taskCompletionRate; // 0.0 .. 1.0
  final List<(String, int)> topTopics;
  final List<DailyMeetingLoad> dailyLoadLast7Days;
  final int activeStreakDays;
}

/// Pure-Dart analytics engine for single-session speaker balance, pace (WPM/CPM),
/// and cross-session weekly insights.
class MeetingAnalyticsService {
  static final _cjkRegex = RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF]');
  static final _latinWordRegex = RegExp(r'[A-Za-z0-9]+');

  /// Counts speaking units accurately for both Chinese (each CJK ideograph = 1)
  /// and English/Latin (each alphanumeric word = 1).
  static int countSpokenUnits(String text) {
    if (text.trim().isEmpty) return 0;
    final cjk = _cjkRegex.allMatches(text).length;
    final latin = _latinWordRegex.allMatches(text).length;
    return cjk + latin;
  }

  static bool _isQuestion(String text) {
    final t = text.trim();
    return t.contains('?') || t.contains('？');
  }

  static SessionAnalytics analyzeSession({
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
  }) {
    final activeTurns = turns.where((t) => !t.isExcluded).toList();
    final colorById = {for (final sp in session.speakers) sp.id: sp.colorHex};

    final turnCounts = <String, int>{};
    final talkSecs = <String, int>{};
    final units = <String, int>{};
    final questions = <String, int>{};
    final names = <String, String>{};

    var totalSpeechSec = 0;
    var totalUnits = 0;
    var totalQuestions = 0;

    for (final t in activeTurns) {
      final spId = t.speakerId.isEmpty ? 'unknown' : t.speakerId;
      names[spId] = t.speakerName.isNotEmpty ? t.speakerName : spId;
      final segSec = max(1, t.endSeconds - t.startSeconds);
      final u = countSpokenUnits(t.text);
      final isQ = _isQuestion(t.text);

      turnCounts[spId] = (turnCounts[spId] ?? 0) + 1;
      talkSecs[spId] = (talkSecs[spId] ?? 0) + segSec;
      units[spId] = (units[spId] ?? 0) + u;
      if (isQ) {
        questions[spId] = (questions[spId] ?? 0) + 1;
        totalQuestions++;
      }
      totalSpeechSec += segSec;
      totalUnits += u;
    }

    final speakerMetrics = <SpeakerMetrics>[];
    for (final spId in turnCounts.keys) {
      final sec = talkSecs[spId] ?? 0;
      final u = units[spId] ?? 0;
      final ratio = totalSpeechSec > 0 ? sec / totalSpeechSec : 0.0;
      final upm = sec > 0 ? (u / (sec / 60.0)) : 0.0;
      speakerMetrics.add(
        SpeakerMetrics(
          speakerId: spId,
          speakerName: names[spId] ?? spId,
          colorHex: colorById[spId] ?? '#D98A1C',
          turnCount: turnCounts[spId] ?? 0,
          talkSeconds: sec,
          talkRatio: double.parse(ratio.toStringAsFixed(3)),
          unitCount: u,
          unitsPerMinute: double.parse(upm.toStringAsFixed(1)),
          questionCount: questions[spId] ?? 0,
        ),
      );
    }
    speakerMetrics.sort((a, b) => b.talkSeconds.compareTo(a.talkSeconds));

    // Normalized Shannon entropy across speaker ratios: 100 = perfectly balanced,
    // 0 = monologue (1 speaker).
    var balanceScore = 0;
    if (speakerMetrics.length > 1 && totalSpeechSec > 0) {
      var entropy = 0.0;
      for (final sp in speakerMetrics) {
        if (sp.talkRatio > 0) {
          entropy -= sp.talkRatio * log(sp.talkRatio);
        }
      }
      final maxEntropy = log(speakerMetrics.length);
      balanceScore = maxEntropy > 0
          ? ((entropy / maxEntropy) * 100).round().clamp(0, 100)
          : 0;
    }

    final effectiveSec = max(totalSpeechSec, session.durationSeconds);
    final overallUpm = totalSpeechSec > 0
        ? (totalUnits / (totalSpeechSec / 60.0))
        : 0.0;

    final completedItems = actionItems
        .where((i) => i.status == ActionItemStatus.done)
        .length;
    final decisionCount =
        actionItems.where((i) => i.kind == ActionItemKind.decision).length +
        (session.summary?.decisions.length ?? 0);

    return SessionAnalytics(
      sessionId: session.id,
      totalDurationSeconds: effectiveSec,
      activeSpeechSeconds: totalSpeechSec,
      totalTurns: activeTurns.length,
      totalUnits: totalUnits,
      overallUnitsPerMinute: double.parse(overallUpm.toStringAsFixed(1)),
      speakers: speakerMetrics,
      balanceScore: balanceScore,
      actionItemCount: actionItems.length,
      completedActionItems: completedItems,
      questionCount: totalQuestions,
      decisionCount: decisionCount,
    );
  }

  static WorkspaceAnalytics analyzeWorkspace({
    required List<SessionRecord> sessions,
    required List<ActionItem> actionItems,
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    final todayStart = DateTime(ref.year, ref.month, ref.day);
    final weekStart = todayStart.subtract(const Duration(days: 6));
    final prevWeekStart = weekStart.subtract(const Duration(days: 7));

    final activeSessions = sessions.where((s) => !s.isTrashed).toList();
    var totalSec = 0;
    var thisWeekSec = 0;
    var lastWeekSec = 0;
    final topicCounts = <String, int>{};
    final activeDays = <DateTime>{};

    final dayMinutes = <DateTime, double>{};
    final dayCounts = <DateTime, int>{};
    for (var i = 0; i < 7; i++) {
      final d = weekStart.add(Duration(days: i));
      dayMinutes[d] = 0.0;
      dayCounts[d] = 0;
    }

    for (final s in activeSessions) {
      totalSec += s.durationSeconds;
      final d = DateTime(s.createdAt.year, s.createdAt.month, s.createdAt.day);
      activeDays.add(d);
      if (!d.isBefore(weekStart) && !d.isAfter(todayStart)) {
        thisWeekSec += s.durationSeconds;
        dayMinutes[d] = (dayMinutes[d] ?? 0.0) + (s.durationSeconds / 60.0);
        dayCounts[d] = (dayCounts[d] ?? 0) + 1;
      } else if (!d.isBefore(prevWeekStart) && d.isBefore(weekStart)) {
        lastWeekSec += s.durationSeconds;
      }
      for (final topic in s.topics) {
        final clean = topic.trim();
        if (clean.isEmpty) continue;
        topicCounts[clean] = (topicCounts[clean] ?? 0) + 1;
      }
    }

    final topTopics = topicCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    var streak = 0;
    var cursor = todayStart;
    while (activeDays.contains(cursor)) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }

    final activeTasks = actionItems;
    final doneTasks = activeTasks
        .where((i) => i.status == ActionItemStatus.done)
        .length;
    final completionRate = activeTasks.isEmpty
        ? 0.0
        : doneTasks / activeTasks.length;

    final dailyLoad = [
      for (var i = 0; i < 7; i++)
        () {
          final d = weekStart.add(Duration(days: i));
          return DailyMeetingLoad(
            day: d,
            minutes: double.parse((dayMinutes[d] ?? 0.0).toStringAsFixed(1)),
            sessionCount: dayCounts[d] ?? 0,
          );
        }(),
    ];

    return WorkspaceAnalytics(
      totalSessions: activeSessions.length,
      totalDurationSeconds: totalSec,
      thisWeekMinutes: double.parse((thisWeekSec / 60.0).toStringAsFixed(1)),
      lastWeekMinutes: double.parse((lastWeekSec / 60.0).toStringAsFixed(1)),
      averageSessionMinutes: activeSessions.isEmpty
          ? 0.0
          : double.parse(
              ((totalSec / 60.0) / activeSessions.length).toStringAsFixed(1),
            ),
      totalActionItems: activeTasks.length,
      completedActionItems: doneTasks,
      taskCompletionRate: double.parse(completionRate.toStringAsFixed(3)),
      topTopics: topTopics.take(8).map((e) => (e.key, e.value)).toList(),
      dailyLoadLast7Days: dailyLoad,
      activeStreakDays: streak,
    );
  }
}
