import 'package:intl/intl.dart';

import '../models/domain_models.dart';
import 'ai_capabilities.dart';

/// Meetings as material for the AI capabilities: their notes, items and
/// (for a single meeting) transcript.
class MeetingDocs {
  const MeetingDocs._();

  static String date(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  static MeetingDoc of(
    SessionRecord session, {
    List<ActionItem> items = const [],
    List<TranscriptTurn> turns = const [],
    bool withTranscript = false,
  }) {
    final summary = session.summary;
    final excluded = {
      for (final s in session.speakers)
        if (s.isExcluded) s.id,
    };
    return MeetingDoc(
      title: session.title,
      date: date(session.createdAt),
      overview: summary?.overview ?? '',
      sections: [
        if (summary != null)
          if (summary.sections.isNotEmpty)
            for (final s in summary.sections)
              SectionJson(title: s.title, bullets: s.bullets)
          else if (summary.takeaways.isNotEmpty)
            SectionJson(title: 'Key points', bullets: summary.takeaways),
      ],
      keyFacts: [
        for (final f in summary?.keyFacts ?? const <KeyFact>[])
          KeyFactJson(text: f.text, seconds: f.seconds),
      ],
      decisions: [
        ...?summary?.decisions,
        for (final i in items)
          if (i.kind == ActionItemKind.decision &&
              !(summary?.decisions.contains(i.title) ?? false))
            i.title,
      ],
      actionItems: [
        for (final i in items)
          if (i.kind == ActionItemKind.task ||
              i.kind == ActionItemKind.followUp)
            ActionItemJson(
              title: i.isDone ? '${i.title} (done)' : i.title,
              owner: i.owner,
              due: i.dueDate == null ? '' : date(i.dueDate!),
            ),
      ],
      openQuestions: [
        for (final i in items)
          if (i.kind == ActionItemKind.question && !i.isDone) i.title,
      ],
      userNotes: session.liveNotes,
      attendees: [
        for (final s in session.speakers)
          if (!s.isExcluded && s.name.trim().isNotEmpty) s.name,
      ],
      transcript: withTranscript
          ? [
              for (final t in turns)
                if (!t.isExcluded && !excluded.contains(t.speakerId))
                  TranscriptLine(
                    seconds: t.startSeconds,
                    speaker: t.speakerName,
                    text: t.text,
                  ),
            ]
          : const [],
    );
  }

  /// The language to write in for [settings] and [session]: the session's
  /// summary language, Chinese for a Chinese UI, else the conversation's.
  static String language(WorkspaceSettings settings, [SessionRecord? s]) {
    final lang = s?.summaryLanguage ?? 'auto';
    if (lang.isNotEmpty && lang != 'auto') return lang;
    final ui = settings.uiLocale.toLowerCase();
    if (ui == 'zh-tw') return 'zh-TW';
    if (ui.startsWith('zh')) return 'zh-CN';
    return 'auto';
  }
}
