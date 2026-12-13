import 'package:uuid/uuid.dart';

import '../models/domain_models.dart';
import 'ai_router_service.dart';

class ContactTimelineSummary {
  const ContactTimelineSummary({
    required this.contact,
    required this.sessions,
    required this.openTasks,
    required this.completedTasks,
    required this.memories,
    required this.upcomingEvents,
    required this.lastInteractionAt,
  });

  final ContactRecord contact;
  final List<SessionRecord> sessions;
  final List<ActionItem> openTasks;
  final List<ActionItem> completedTasks;
  final List<KnowledgeCard> memories;
  final List<CalendarEventRecord> upcomingEvents;
  final DateTime? lastInteractionAt;

  int get totalMeetings => sessions.length;
}

/// Aggregates cross-session contact history and generates automated Pre-Meeting
/// Prep Briefs grounded in past meetings, open action items, memories, and
/// documents. Uses the active local/cloud AI provider via [AiRouterService]
/// when available and falls back to a deterministic local brief generator.
class MeetingPrepService {
  MeetingPrepService({AiRouterService? aiRouter})
    : _aiRouter = aiRouter ?? AiRouterService();

  final AiRouterService _aiRouter;
  static const _uuid = Uuid();

  /// Computes a full cross-meeting timeline for one [contact].
  ContactTimelineSummary buildContactTimeline({
    required ContactRecord contact,
    required List<SessionRecord> sessions,
    required Map<String, List<TranscriptTurn>> turnsBySession,
    required List<ActionItem> actionItems,
    required List<KnowledgeCard> knowledgeCards,
    required List<CalendarEventRecord> calendarEvents,
  }) {
    final tokens = <String>{
      contact.name.trim().toLowerCase(),
      if (contact.email.trim().isNotEmpty) contact.email.trim().toLowerCase(),
      for (final a in contact.speakerAliases)
        if (a.trim().isNotEmpty) a.trim().toLowerCase(),
    }..removeWhere((s) => s.isEmpty);

    bool textMatches(String text) {
      if (tokens.isEmpty) return false;
      final lower = text.toLowerCase();
      for (final t in tokens) {
        if (lower.contains(t)) return true;
      }
      return false;
    }

    final matchedSessions = <SessionRecord>[];
    for (final s in sessions) {
      // Session speakers cover sessions whose transcript is not loaded.
      final turns = turnsBySession[s.id] ?? const <TranscriptTurn>[];
      final hasSpeaker =
          s.speakers.any((sp) => contact.matchesSpeaker(sp.name)) ||
          turns.any((t) => contact.matchesSpeaker(t.speakerName));
      final hasTitleOrNotes =
          textMatches(s.title) ||
          textMatches(s.liveNotes) ||
          textMatches(s.summary?.overview ?? '');
      if (hasSpeaker || hasTitleOrNotes) {
        matchedSessions.add(s);
      }
    }
    matchedSessions.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final matchedSessionIds = matchedSessions.map((s) => s.id).toSet();
    final matchedTasks = actionItems.where((t) {
      if (t.owner.isNotEmpty && contact.matchesSpeaker(t.owner)) return true;
      if (t.sessionId != null && matchedSessionIds.contains(t.sessionId)) {
        return textMatches(t.title) || textMatches(t.owner);
      }
      return textMatches(t.title);
    }).toList();

    final openTasks = matchedTasks.where((t) => !t.isDone).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final completedTasks = matchedTasks.where((t) => t.isDone).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final matchedMemories = knowledgeCards.where((c) {
      if (c.sourceSessionId != null &&
          matchedSessionIds.contains(c.sourceSessionId)) {
        return true;
      }
      return textMatches(c.title) || textMatches(c.body);
    }).toList();

    final now = DateTime.now();
    final upcoming = calendarEvents.where((e) {
      if (e.endsAt.isBefore(now)) return false;
      return e.attendees.any(
            (a) => contact.matchesSpeaker(a) || textMatches(a),
          ) ||
          textMatches(e.title);
    }).toList()..sort((a, b) => a.startsAt.compareTo(b.startsAt));

    DateTime? lastInteraction;
    if (matchedSessions.isNotEmpty) {
      lastInteraction = matchedSessions.first.createdAt;
    }

    return ContactTimelineSummary(
      contact: contact,
      sessions: matchedSessions,
      openTasks: openTasks,
      completedTasks: completedTasks,
      memories: matchedMemories,
      upcomingEvents: upcoming,
      lastInteractionAt: lastInteraction,
    );
  }

  /// Auto-discovers new contacts from speaker turns and calendar attendees that
  /// are not yet in [existingContacts].
  List<ContactRecord> discoverNewContacts({
    required List<ContactRecord> existingContacts,
    required List<TranscriptTurn> turns,
    required List<CalendarEventRecord> calendarEvents,
  }) {
    final discovered = <ContactRecord>[];
    final seenNames = <String>{
      for (final c in existingContacts) c.name.trim().toLowerCase(),
      for (final c in existingContacts)
        for (final a in c.speakerAliases) a.trim().toLowerCase(),
    };
    final ignoredSpeakers = <String>{
      'me',
      'you',
      'remote',
      'speaker',
      'unknown',
      'system',
      'host',
      'guest',
      '我',
      '你',
      '对方',
      '说话人',
      '发言人',
      '未知',
      '系统',
    };

    void maybeAdd(String rawName, {String email = '', String note = ''}) {
      final cleaned = rawName.trim();
      if (cleaned.length < 2) return;
      final lower = cleaned.toLowerCase();
      if (ignoredSpeakers.contains(lower) || seenNames.contains(lower)) return;
      if (lower.startsWith('speaker ')) return;
      seenNames.add(lower);
      discovered.add(
        ContactRecord(
          id: _uuid.v4(),
          name: cleaned,
          email: email,
          notes: note,
          speakerAliases: [cleaned],
          createdAt: DateTime.now(),
        ),
      );
    }

    for (final turn in turns) {
      maybeAdd(turn.speakerName, note: 'Discovered from meeting transcript.');
    }
    for (final event in calendarEvents) {
      for (final attendee in event.attendees) {
        if (attendee.contains('@')) {
          final localPart = attendee.split('@').first;
          final display = localPart
              .split(RegExp(r'[._-]+'))
              .where((p) => p.isNotEmpty)
              .map((p) => p[0].toUpperCase() + p.substring(1))
              .join(' ');
          maybeAdd(
            display.isEmpty ? attendee : display,
            email: attendee.trim(),
            note: 'Discovered from calendar event "${event.title}".',
          );
        } else {
          maybeAdd(
            attendee,
            note: 'Discovered from calendar event "${event.title}".',
          );
        }
      }
    }
    return discovered;
  }

  /// Generates a Pre-Meeting Prep Brief for a calendar [event] by matching its
  /// attendees, title, and description against past sessions, open tasks,
  /// contacts, knowledge cards, and documents.
  Future<MeetingPrepRecord> generatePrepBrief({
    required CalendarEventRecord event,
    required List<ContactRecord> contacts,
    required List<SessionRecord> sessions,
    required Map<String, List<TranscriptTurn>> turnsBySession,
    required List<ActionItem> actionItems,
    required List<KnowledgeCard> knowledgeCards,
    required List<DocumentRecord> documents,
    required List<AiProviderProfile> providers,
    required WorkspaceSettings settings,
    String? id,
    Future<Map<String, List<TranscriptTurn>>> Function(List<String> ids)?
    loadTurns,
  }) async {
    final matchedContacts = <ContactRecord>[];
    for (final contact in contacts) {
      final matchesAttendee = event.attendees.any(
        (a) =>
            contact.matchesSpeaker(a) ||
            (contact.email.isNotEmpty &&
                a.toLowerCase().contains(contact.email.toLowerCase())),
      );
      final matchesTitle = event.title.toLowerCase().contains(
        contact.name.toLowerCase(),
      );
      if (matchesAttendee || matchesTitle) {
        matchedContacts.add(contact);
      }
    }

    final titleWords = <String>{
      ...event.title
          .toLowerCase()
          .split(RegExp(r'[^a-z0-9]+'))
          .where((w) => w.length >= 4),
    };
    for (final m in RegExp(
      r'[\u4E00-\u9FFF\u3400-\u4DBF]{2,}',
    ).allMatches(event.title)) {
      final run = m.group(0)!;
      titleWords.add(run);
      for (var i = 0; i + 2 <= run.length; i++) {
        titleWords.add(run.substring(i, i + 2));
      }
    }

    final relatedSessions = <SessionRecord>[];
    for (final s in sessions) {
      final turns = turnsBySession[s.id] ?? const [];
      final contactMatch = matchedContacts.any(
        (c) =>
            s.speakers.any((sp) => c.matchesSpeaker(sp.name)) ||
            turns.any((t) => c.matchesSpeaker(t.speakerName)) ||
            s.title.toLowerCase().contains(c.name.toLowerCase()),
      );
      final topicMatch = titleWords.any(
        (w) =>
            s.title.toLowerCase().contains(w) ||
            (s.summary?.overview.toLowerCase().contains(w) ?? false),
      );
      if (contactMatch || topicMatch) {
        relatedSessions.add(s);
      }
    }
    relatedSessions.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final topSessions = relatedSessions.take(5).toList();
    final topSessionIds = topSessions.map((s) => s.id).toSet();

    final openTasks = actionItems
        .where((item) {
          if (item.isDone) return false;
          if (item.sessionId != null &&
              topSessionIds.contains(item.sessionId)) {
            return true;
          }
          if (matchedContacts.any((c) => c.matchesSpeaker(item.owner))) {
            return true;
          }
          return titleWords.any((w) => item.title.toLowerCase().contains(w));
        })
        .take(8)
        .toList();

    final relevantCards = knowledgeCards
        .where((c) {
          if (c.sourceSessionId != null &&
              topSessionIds.contains(c.sourceSessionId)) {
            return true;
          }
          return titleWords.any(
            (w) =>
                c.title.toLowerCase().contains(w) ||
                c.body.toLowerCase().contains(w),
          );
        })
        .take(6)
        .toList();

    final relevantDocs = documents
        .where((d) {
          return titleWords.any(
            (w) =>
                d.title.toLowerCase().contains(w) ||
                d.content.toLowerCase().contains(w),
          );
        })
        .take(3)
        .toList();

    final talkingPoints = <String>[
      if (openTasks.isNotEmpty)
        'Review ${openTasks.length} open action item(s): ${openTasks.take(3).map((t) => t.title).join('; ')}',
      if (topSessions.isNotEmpty)
        'Follow up on decisions from "${topSessions.first.title}"',
      if (relevantCards.isNotEmpty)
        'Align on key memory: ${relevantCards.first.title}',
      if (event.notes.trim().isNotEmpty)
        'Cover agenda: ${event.notes.trim().split('\n').first}',
      if (matchedContacts.isNotEmpty)
        'Confirm priorities with ${matchedContacts.map((c) => c.name).take(3).join(', ')}',
    ];
    if (talkingPoints.isEmpty) {
      talkingPoints.addAll([
        'Confirm goals and expected outcomes for "${event.title}"',
        'Capture decisions, owners, and deadlines',
      ]);
    }

    final briefMd = _buildDeterministicBriefMarkdown(
      event: event,
      matchedContacts: matchedContacts,
      topSessions: topSessions,
      openTasks: openTasks,
      relevantCards: relevantCards,
      relevantDocs: relevantDocs,
      talkingPoints: talkingPoints,
    );

    String finalMarkdown = briefMd;

    // Try enhancing via active AI provider if reachable and permitted by Private AI Mode.
    final activeProvider = _aiRouter.resolveProvider(
      settings: settings,
      providers: providers,
    );
    if (activeProvider.type != AiProviderType.builtInLocal &&
        (!settings.privateAiMode ||
            activeProvider.isTrustedWithHosts(settings.trustedLocalHosts))) {
      try {
        final answer = await _aiRouter.answerGroundedQuestion(
          question:
              'Create a concise, executive Pre-Meeting Prep Brief in Markdown for the upcoming meeting "${event.title}" '
              'with attendees: ${event.attendees.join(', ')}. Include: 1) Context from Prior Meetings, '
              '2) Open Commitments, 3) Recommended Talking Points, and 4) Risks/Questions.',
          sessions: topSessions,
          turnsBySession: loadTurns != null
              ? await loadTurns(topSessions.map((s) => s.id).toList())
              : {
                  for (final s in topSessions)
                    s.id: turnsBySession[s.id] ?? const [],
                },
          notes: const [],
          documents: relevantDocs,
          cards: relevantCards,
          providers: providers,
          settings: settings,
        );
        if (answer.content.trim().isNotEmpty &&
            !answer.modelLabel.contains('Offline')) {
          finalMarkdown = answer.content.trim();
        }
      } catch (_) {
        // Keep deterministic local brief on provider error or privacy firewall block.
      }
    }

    final now = DateTime.now();
    return MeetingPrepRecord(
      id: id ?? _uuid.v4(),
      calendarEventId: event.id,
      seriesId: event.seriesId,
      title: 'Prep: ${event.title}',
      summaryMarkdown: finalMarkdown,
      talkingPoints: talkingPoints,
      openTasksSummary: openTasks
          .map((t) => '${t.title}${t.owner.isEmpty ? '' : ' (${t.owner})'}')
          .toList(),
      participantContactIds: matchedContacts.map((c) => c.id).toList(),
      sourceSessionIds: topSessions.map((s) => s.id).toList(),
      relevantMemoryIds: relevantCards.map((c) => c.id).toList(),
      generatedAt: now,
      updatedAt: now,
    );
  }

  String _buildDeterministicBriefMarkdown({
    required CalendarEventRecord event,
    required List<ContactRecord> matchedContacts,
    required List<SessionRecord> topSessions,
    required List<ActionItem> openTasks,
    required List<KnowledgeCard> relevantCards,
    required List<DocumentRecord> relevantDocs,
    required List<String> talkingPoints,
  }) {
    final buf = StringBuffer()
      ..writeln('# Pre-Meeting Prep: ${event.title}')
      ..writeln()
      ..writeln(
        '- **Scheduled:** ${event.startsAt.toLocal()} (${event.endsAt.difference(event.startsAt).inMinutes} min)',
      );
    if (event.meetingUrl.isNotEmpty) {
      buf.writeln('- **Meeting Link:** ${event.meetingUrl}');
    }
    if (event.attendees.isNotEmpty) {
      buf.writeln('- **Attendees:** ${event.attendees.join(', ')}');
    }
    buf.writeln();

    if (matchedContacts.isNotEmpty) {
      buf.writeln('## Attendee Profiles');
      for (final c in matchedContacts) {
        final meta = [
          if (c.role.isNotEmpty) c.role,
          if (c.company.isNotEmpty) c.company,
          if (c.email.isNotEmpty) c.email,
        ].join(' · ');
        buf.writeln('- **${c.name}**${meta.isNotEmpty ? ' ($meta)' : ''}');
        if (c.notes.isNotEmpty) {
          buf.writeln('  - ${c.notes}');
        }
      }
      buf.writeln();
    }

    buf.writeln('## Prior Meeting Context');
    if (topSessions.isEmpty) {
      buf.writeln(
        '- No prior sessions matched yet — first recorded meeting on this topic.',
      );
    } else {
      for (final s in topSessions) {
        final overview =
            s.summary?.overview ??
            (s.liveNotes.isNotEmpty ? s.liveNotes : 'Transcript archived.');
        buf.writeln(
          '- **${s.title}** (${s.createdAt.toLocal().toIso8601String().split('T').first}): $overview',
        );
      }
    }
    buf.writeln();

    buf.writeln('## Open Action Items (${openTasks.length})');
    if (openTasks.isEmpty) {
      buf.writeln('- No open action items linked to these attendees or topic.');
    } else {
      for (final t in openTasks) {
        final owner = t.owner.isEmpty ? 'Unassigned' : t.owner;
        buf.writeln('- [ ] **${t.title}** (_${owner}_)');
      }
    }
    buf.writeln();

    if (relevantCards.isNotEmpty) {
      buf.writeln('## Relevant Memories & Decisions');
      for (final c in relevantCards) {
        buf.writeln('- **${c.title}**: ${c.body}');
      }
      buf.writeln();
    }

    if (relevantDocs.isNotEmpty) {
      buf.writeln('## Referenced Documents');
      for (final d in relevantDocs) {
        buf.writeln('- ${d.title} (${d.fileType.toUpperCase()})');
      }
      buf.writeln();
    }

    buf.writeln('## Suggested Talking Points');
    for (final pt in talkingPoints) {
      buf.writeln('- $pt');
    }
    return buf.toString().trimRight();
  }
}
