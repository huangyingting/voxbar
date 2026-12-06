import 'dart:convert';

import 'package:intl/intl.dart';

import '../models/domain_models.dart';

enum ExportFormat { markdown, plainText, html, json, srt, vtt }

class ExportService {
  static String extensionFor(ExportFormat format) => switch (format) {
        ExportFormat.markdown => 'md',
        ExportFormat.plainText => 'txt',
        ExportFormat.html => 'html',
        ExportFormat.json => 'json',
        ExportFormat.srt => 'srt',
        ExportFormat.vtt => 'vtt',
      };

  static String exportSession({
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
    required ExportFormat format,
    bool anonymize = false,
    List<String> extraPeopleNames = const [],
    List<String> extraOrgNames = const [],
  }) {
    final activeTurns = turns.where((t) => !t.isExcluded).toList();
    String raw;
    switch (format) {
      case ExportFormat.markdown:
        raw = _toMarkdown(session, activeTurns, actionItems);
      case ExportFormat.plainText:
        raw = _toPlainText(session, activeTurns, actionItems);
      case ExportFormat.html:
        raw = _toHtml(session, activeTurns, actionItems);
      case ExportFormat.json:
        raw = _toJson(session, activeTurns, actionItems);
      case ExportFormat.srt:
        raw = _toSrt(activeTurns);
      case ExportFormat.vtt:
        raw = _toVtt(activeTurns);
    }
    if (!anonymize) return raw;
    return anonymizeText(
      raw,
      speakerNames: session.speakers.map((s) => s.name).toList(),
      contactNames: extraPeopleNames,
      orgNames: extraOrgNames,
    );
  }

  /// Anonymizes emails, phone numbers, and named speakers/contacts/orgs for
  /// TalkBar-style privacy-safe share previews.
  static String anonymizeText(
    String input, {
    List<String> speakerNames = const [],
    List<String> contactNames = const [],
    List<String> orgNames = const [],
  }) {
    var out = input;
    out = out.replaceAll(
      RegExp(r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b'),
      '[redacted-email]',
    );
    out = out.replaceAll(
      RegExp(r'\b(?:\+?\d{1,3}[\s.-]?)?\(?\d{3}\)?[\s.-]?\d{3}[\s.-]?\d{4}\b'),
      '[redacted-phone]',
    );

    final seenNames = <String>{};
    var spIndex = 1;
    for (final name in speakerNames) {
      final clean = name.trim();
      if (clean.length < 2 ||
          clean.toLowerCase() == 'you' ||
          clean.toLowerCase() == 'others' ||
          !seenNames.add(clean.toLowerCase())) {
        continue;
      }
      out = out.replaceAll(
        RegExp(RegExp.escape(clean), caseSensitive: false),
        'Speaker $spIndex',
      );
      spIndex++;
    }

    var personIndex = 1;
    for (final name in contactNames) {
      final clean = name.trim();
      if (clean.length < 2 || !seenNames.add(clean.toLowerCase())) continue;
      out = out.replaceAll(
        RegExp(RegExp.escape(clean), caseSensitive: false),
        'Person $personIndex',
      );
      personIndex++;
    }

    var orgIndex = 1;
    for (final org in orgNames) {
      final clean = org.trim();
      if (clean.length < 2 || !seenNames.add(clean.toLowerCase())) continue;
      out = out.replaceAll(
        RegExp(RegExp.escape(clean), caseSensitive: false),
        'Org $orgIndex',
      );
      orgIndex++;
    }
    return out;
  }

  /// Exports local calendar events to standard RFC 5545 iCalendar (.ics).
  static String exportCalendarToIcs(List<CalendarEventRecord> events) {
    String fmtUtc(DateTime dt) {
      final u = dt.toUtc();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
    }

    String esc(String s) => s
        .replaceAll('\\', '\\\\')
        .replaceAll('\n', '\\n')
        .replaceAll(',', '\\,')
        .replaceAll(';', '\\;');

    final buf = StringBuffer()
      ..writeln('BEGIN:VCALENDAR')
      ..writeln('VERSION:2.0')
      ..writeln('PRODID:-//VoxBar//Local Calendar//EN');

    for (final e in events) {
      buf
        ..writeln('BEGIN:VEVENT')
        ..writeln('UID:${e.id}@voxbar.local')
        ..writeln('DTSTAMP:${fmtUtc(e.createdAt)}')
        ..writeln('DTSTART:${fmtUtc(e.startsAt)}')
        ..writeln('DTEND:${fmtUtc(e.endsAt)}')
        ..writeln('SUMMARY:${esc(e.title)}');
      if (e.location.isNotEmpty) buf.writeln('LOCATION:${esc(e.location)}');
      if (e.meetingUrl.isNotEmpty) buf.writeln('URL:${e.meetingUrl}');
      if (e.notes.isNotEmpty) buf.writeln('DESCRIPTION:${esc(e.notes)}');
      for (final a in e.attendees) {
        buf.writeln('ATTENDEE;CN=${esc(a)}:mailto:${a.toLowerCase().replaceAll(RegExp(r"[^a-z0-9]+"), ".")}@example.local');
      }
      buf.writeln('END:VEVENT');
    }
    buf.writeln('END:VCALENDAR');
    return buf.toString();
  }

  /// Parses an RFC 5545 `.ics` calendar string into [CalendarEventRecord] rows.
  static List<CalendarEventRecord> parseIcsEvents(String icsText) {
    final unfolded = icsText
        .replaceAll('\r\n ', '')
        .replaceAll('\r\n\t', '')
        .replaceAll('\n ', '')
        .replaceAll('\n\t', '');
    final lines = unfolded.split(RegExp(r'\r?\n'));
    final results = <CalendarEventRecord>[];
    Map<String, String>? current;
    List<String> attendees = [];
    var idx = 0;

    DateTime? parseIcsDate(String? raw) {
      if (raw == null || raw.trim().isEmpty) return null;
      final v = raw.trim();
      final m = RegExp(
        r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$',
      ).firstMatch(v);
      if (m == null) return DateTime.tryParse(v);
      final year = int.parse(m.group(1)!);
      final month = int.parse(m.group(2)!);
      final day = int.parse(m.group(3)!);
      final hour = m.group(4) != null ? int.parse(m.group(4)!) : 9;
      final minute = m.group(5) != null ? int.parse(m.group(5)!) : 0;
      final second = m.group(6) != null ? int.parse(m.group(6)!) : 0;
      final isUtc = m.group(7) == 'Z';
      return isUtc
          ? DateTime.utc(year, month, day, hour, minute, second).toLocal()
          : DateTime(year, month, day, hour, minute, second);
    }

    String unesc(String s) => s
        .replaceAll('\\n', '\n')
        .replaceAll('\\,', ',')
        .replaceAll('\\;', ';')
        .replaceAll('\\\\', '\\');

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line == 'BEGIN:VEVENT') {
        current = {};
        attendees = [];
      } else if (line == 'END:VEVENT' && current != null) {
        idx++;
        final start = parseIcsDate(current['DTSTART']) ?? DateTime.now();
        final end =
            parseIcsDate(current['DTEND']) ?? start.add(const Duration(minutes: 45));
        final title = unesc(current['SUMMARY'] ?? 'Imported Meeting');
        final uid = (current['UID'] ?? 'ics_$idx')
            .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
        results.add(CalendarEventRecord(
          id: 'cal_ics_$uid',
          title: title,
          startsAt: start,
          endsAt: end.isAfter(start) ? end : start.add(const Duration(minutes: 30)),
          location: unesc(current['LOCATION'] ?? ''),
          meetingUrl: current['URL'] ?? '',
          notes: unesc(current['DESCRIPTION'] ?? ''),
          attendees: List<String>.from(attendees),
          source: 'ics',
          createdAt: DateTime.now(),
        ));
        current = null;
      } else if (current != null && line.contains(':')) {
        final colon = line.indexOf(':');
        final keyPart = line.substring(0, colon);
        final value = line.substring(colon + 1);
        final baseKey = keyPart.split(';').first.toUpperCase();
        if (baseKey == 'ATTENDEE') {
          final cnMatch = RegExp(r'CN=([^;:]+)').firstMatch(keyPart);
          final name = cnMatch != null
              ? unesc(cnMatch.group(1)!)
              : value.replaceFirst(RegExp(r'^mailto:', caseSensitive: false), '');
          if (name.trim().isNotEmpty) attendees.add(name.trim());
        } else {
          current[baseKey] = value;
        }
      }
    }
    return results;
  }

  static String exportDictationsMarkdown(List<DictationEntry> entries) {
    final fmt = DateFormat('yyyy-MM-dd HH:mm');
    final buf = StringBuffer('# VoxBar Dictation History\n\n');
    for (final d in entries) {
      buf.writeln('## ${fmt.format(d.createdAt)} · ${d.style.label}${d.isStarred ? " ★" : ""}');
      buf.writeln();
      buf.writeln(d.displayText);
      buf.writeln();
    }
    return buf.toString().trim();
  }

  static String exportTasksMarkdown(
    List<ActionItem> items,
    List<TaskLabel> labels,
  ) {
    final labelMap = {for (final l in labels) l.id: l.name};
    final buf = StringBuffer('# VoxBar Action Items & Tasks\n\n');
    for (final col in TaskBoardColumn.values) {
      final colItems = items.where((i) => i.boardColumn == col).toList();
      if (colItems.isEmpty) continue;
      buf.writeln('## ${col.label}');
      for (final i in colItems) {
        final mark = i.isDone ? 'x' : ' ';
        final tagNames = i.labelIds
            .map((id) => labelMap[id])
            .whereType<String>()
            .map((n) => '#$n')
            .join(' ');
        buf.writeln(
          '- [$mark] **[${i.priority.label}]** ${i.title}${i.owner.isNotEmpty ? " (@${i.owner})" : ""}${tagNames.isNotEmpty ? " $tagNames" : ""}',
        );
      }
      buf.writeln();
    }
    return buf.toString().trim();
  }

  static String _toMarkdown(
    SessionRecord session,
    List<TranscriptTurn> turns,
    List<ActionItem> items,
  ) {
    final buf = StringBuffer();
    final dateFmt = DateFormat('yyyy-MM-dd HH:mm');
    buf.writeln('# ${session.title}');
    buf.writeln();
    buf.writeln('- **Date:** ${dateFmt.format(session.createdAt)}');
    buf.writeln('- **Duration:** ${session.durationLabel}');
    buf.writeln('- **Audio Mode:** ${session.audioMode.name}');
    buf.writeln(
      '- **Private AI Mode:** ${session.privateAiOnly ? "Enabled (Local-only)" : "Standard"}',
    );
    if (session.topics.isNotEmpty) {
      buf.writeln('- **Topics:** ${session.topics.join(", ")}');
    }
    buf.writeln();

    if (session.summary != null) {
      buf.writeln('## Summary');
      buf.writeln(session.summary!.overview);
      buf.writeln();
      if (session.summary!.takeaways.isNotEmpty) {
        buf.writeln('### Key Takeaways');
        for (final t in session.summary!.takeaways) {
          buf.writeln('- $t');
        }
        buf.writeln();
      }
      if (session.summary!.decisions.isNotEmpty) {
        buf.writeln('### Decisions');
        for (final d in session.summary!.decisions) {
          buf.writeln('- $d');
        }
        buf.writeln();
      }
    }

    if (items.isNotEmpty) {
      buf.writeln('## Action Items');
      for (final item in items) {
        final mark = item.status == ActionItemStatus.done ? 'x' : ' ';
        final owner = item.owner.isNotEmpty ? ' (@${item.owner})' : '';
        buf.writeln('- [$mark] **[${item.kind.label}]** ${item.title}$owner');
      }
      buf.writeln();
    }

    if (session.liveNotes.trim().isNotEmpty) {
      buf.writeln('## Notes');
      buf.writeln(session.liveNotes.trim());
      buf.writeln();
    }

    if (turns.isNotEmpty) {
      buf.writeln('## Transcript');
      for (final t in turns) {
        buf.writeln('**[${t.timestampLabel}] ${t.speakerName}:** ${t.text}');
        buf.writeln();
      }
    }

    return buf.toString().trim();
  }

  static String _toPlainText(
    SessionRecord session,
    List<TranscriptTurn> turns,
    List<ActionItem> items,
  ) {
    final buf = StringBuffer();
    buf.writeln(session.title.toUpperCase());
    buf.writeln('Duration: ${session.durationLabel}');
    buf.writeln();
    if (session.summary != null) {
      buf.writeln('SUMMARY');
      buf.writeln(session.summary!.overview);
      buf.writeln();
    }
    if (items.isNotEmpty) {
      buf.writeln('ACTION ITEMS');
      for (final i in items) {
        buf.writeln(
          '[${i.status == ActionItemStatus.done ? "DONE" : "OPEN"}] (${i.kind.label}) ${i.title}',
        );
      }
      buf.writeln();
    }
    if (turns.isNotEmpty) {
      buf.writeln('TRANSCRIPT');
      for (final t in turns) {
        buf.writeln('[${t.timestampLabel}] ${t.speakerName}: ${t.text}');
      }
    }
    return buf.toString().trim();
  }

  static String _toHtml(
    SessionRecord session,
    List<TranscriptTurn> turns,
    List<ActionItem> items,
  ) {
    String esc(String s) => const HtmlEscape().convert(s);
    final buf = StringBuffer();
    buf.writeln('<!DOCTYPE html>');
    buf.writeln('<html lang="en"><head><meta charset="utf-8">');
    buf.writeln('<title>${esc(session.title)}</title>');
    buf.writeln(
      '<style>body{font-family:system-ui,sans-serif;max-width:780px;margin:2rem auto;background:#F5F4F0;color:#1C1B18;line-height:1.55;padding:0 1rem;}'
      '.card{background:#fff;border:1px solid #EAE8E1;border-radius:12px;padding:1.25rem;margin-bottom:1rem;}'
      '.badge{display:inline-block;background:#FDF4E7;color:#B86F12;padding:2px 8px;border-radius:999px;font-size:12px;}</style>',
    );
    buf.writeln('</head><body>');
    buf.writeln('<h1>${esc(session.title)}</h1>');
    if (session.summary != null) {
      buf.writeln('<div class="card"><h2>Summary</h2>');
      buf.writeln('<p>${esc(session.summary!.overview)}</p>');
      if (session.summary!.takeaways.isNotEmpty) {
        buf.writeln('<ul>');
        for (final t in session.summary!.takeaways) {
          buf.writeln('<li>${esc(t)}</li>');
        }
        buf.writeln('</ul>');
      }
      buf.writeln('</div>');
    }
    if (items.isNotEmpty) {
      buf.writeln('<div class="card"><h2>Action Items</h2><ul>');
      for (final i in items) {
        buf.writeln(
          '<li><span class="badge">${esc(i.kind.label)}</span> ${esc(i.title)}</li>',
        );
      }
      buf.writeln('</ul></div>');
    }
    if (turns.isNotEmpty) {
      buf.writeln('<div class="card"><h2>Transcript</h2>');
      for (final t in turns) {
        buf.writeln(
          '<p><strong>[${esc(t.timestampLabel)}] ${esc(t.speakerName)}:</strong> ${esc(t.text)}</p>',
        );
      }
      buf.writeln('</div>');
    }
    buf.writeln('</body></html>');
    return buf.toString();
  }

  static String _toJson(
    SessionRecord session,
    List<TranscriptTurn> turns,
    List<ActionItem> items,
  ) {
    final payload = {
      'session': session.toMap(),
      'transcript': turns.map((t) => t.toMap()).toList(),
      'action_items': items.map((a) => a.toMap()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static String _toSrt(List<TranscriptTurn> turns) {
    String srtTime(int totalSeconds) {
      final h = (totalSeconds ~/ 3600).toString().padLeft(2, '0');
      final m = ((totalSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
      final s = (totalSeconds % 60).toString().padLeft(2, '0');
      return '$h:$m:$s,000';
    }

    final buf = StringBuffer();
    for (var i = 0; i < turns.length; i++) {
      final t = turns[i];
      final end = t.endSeconds > t.startSeconds
          ? t.endSeconds
          : t.startSeconds + 4;
      buf.writeln(i + 1);
      buf.writeln('${srtTime(t.startSeconds)} --> ${srtTime(end)}');
      buf.writeln('${t.speakerName}: ${t.text}');
      buf.writeln();
    }
    return buf.toString().trim();
  }

  static String _toVtt(List<TranscriptTurn> turns) {
    String vttTime(int totalSeconds) {
      final h = (totalSeconds ~/ 3600).toString().padLeft(2, '0');
      final m = ((totalSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
      final s = (totalSeconds % 60).toString().padLeft(2, '0');
      return '$h:$m:$s.000';
    }

    final buf = StringBuffer('WEBVTT\n\n');
    for (final t in turns) {
      final end = t.endSeconds > t.startSeconds
          ? t.endSeconds
          : t.startSeconds + 4;
      buf.writeln('${vttTime(t.startSeconds)} --> ${vttTime(end)}');
      buf.writeln('<v ${t.speakerName}>${t.text}');
      buf.writeln();
    }
    return buf.toString().trim();
  }
}
