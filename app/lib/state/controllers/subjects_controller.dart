import 'dart:async';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/ai_capabilities.dart';
import '../../services/meeting_docs.dart';
import 'workspace_domain.dart';

/// What a meeting is about, suggested from its notes: an existing subject
/// ([folder]) or a new one to create.
class SubjectSuggestion {
  const SubjectSuggestion({
    required this.name,
    required this.kind,
    this.folder,
  });

  final String name;
  final String kind;
  final Project? folder;

  bool get isNew => folder == null;
}

/// Subjects: folders of a kind (a customer, course, project, hiring role or
/// research study) that keep their meetings together, with where things
/// stand, and that prepare the next meeting about them.
///
/// Meetings are linked to a subject silently only when it is certain (a
/// calendar series that belongs to the folder, or attendees from the
/// customer's company); otherwise the notes suggest it and the user decides.
class SubjectsController extends WorkspaceDomain {
  SubjectsController(super.app);

  /// Folders that are subjects.
  List<Project> get all => [
    for (final p in meetings.projects)
      if (!p.isTrashed && p.isSubject) p,
  ];

  /// The meetings in a folder, oldest first.
  List<SessionRecord> sessionsIn(String projectId) =>
      meetings.sessions
          .where((s) => !s.isTrashed && s.projectId == projectId)
          .toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  // ---- certain links: calendar series and company domains ----

  static final _email = RegExp(r'[\w.+-]+@((?:[\w-]+\.)+[\w-]{2,})');

  /// Mail domains anyone may have: they say nothing about the company.
  static const _publicDomains = {
    'gmail.com',
    'googlemail.com',
    'outlook.com',
    'hotmail.com',
    'live.com',
    'msn.com',
    'yahoo.com',
    'icloud.com',
    'me.com',
    'aol.com',
    'proton.me',
    'protonmail.com',
    'qq.com',
    '163.com',
    '126.com',
    'foxmail.com',
    'sina.com',
    'sohu.com',
    'yeah.net',
    'gmx.com',
    'mail.com',
  };

  /// Company mail domains in [texts] (attendee lists, emails).
  static Set<String> domainsIn(Iterable<String> texts) => {
    for (final t in texts)
      for (final m in _email.allMatches(t))
        if (!_publicDomains.contains(m.group(1)!.toLowerCase()))
          m.group(1)!.toLowerCase(),
  };

  /// The mail domains of [org]: its website's and its people's.
  Set<String> organizationDomains(OrganizationRecord org) {
    final out = <String>{};
    final site = org.website.trim().toLowerCase();
    if (site.isNotEmpty) {
      final host =
          Uri.tryParse(site.contains('://') ? site : 'https://$site')?.host ??
          '';
      if (host.isNotEmpty) out.add(host.replaceFirst(RegExp(r'^www\.'), ''));
    }
    out.addAll(
      domainsIn([
        for (final c in knowledge.contacts)
          if (c.company.trim().toLowerCase() == org.name.trim().toLowerCase())
            c.email,
      ]),
    );
    return out;
  }

  /// The one customer whose company these domains belong to.
  Project? customerForDomains(Set<String> domains) {
    if (domains.isEmpty) return null;
    final matches = <Project>[];
    for (final folder in all) {
      if (folder.kind != SubjectKind.customer) continue;
      final org = knowledge.organizations
          .where((o) => o.id == folder.organizationId)
          .firstOrNull;
      if (org == null) continue;
      final own = organizationDomains(org);
      if (own.any((d) => domains.any((x) => x == d || x.endsWith('.$d')))) {
        matches.add(folder);
      }
    }
    return matches.length == 1 ? matches.first : null;
  }

  CalendarSeries? _series(String? id) => id == null
      ? null
      : calendar.calendarSeries.where((s) => s.id == id).firstOrNull;

  /// The subject an upcoming [event] is about: its folder, its series'
  /// folder, or the customer its attendees work for.
  Project? subjectForEvent(CalendarEventRecord event) {
    final direct = meetings.projectById(event.projectId);
    if (direct != null && !direct.isTrashed) return direct;
    final series = meetings.projectById(
      calendar.seriesFor(event)?.defaultProjectId,
    );
    if (series != null && !series.isTrashed) return series;
    return customerForDomains(domainsIn(event.attendees));
  }

  /// Puts a meeting without a folder into its subject when that is certain.
  /// Returns the folder it went into.
  Future<Project?> autoLink(String sessionId) async {
    final session = meetings.getSessionById(sessionId);
    if (session == null || session.projectId != null) return null;
    final event = calendar.calendarEvents
        .where((e) => e.id == session.calendarEventId)
        .firstOrNull;
    final folder = event != null
        ? subjectForEvent(event)
        : meetings.projectById(_series(session.seriesId)?.defaultProjectId);
    if (folder == null || folder.isTrashed) return null;
    await meetings.updateSessionFolder(sessionId, folder.id);
    return folder;
  }

  /// Names for a meeting's unnamed voices: its calendar attendees and, for
  /// a customer, the company's people, minus the user and names in use.
  List<String> namesFor(SessionRecord session) {
    final event = calendar.calendarEvents
        .where((e) => e.id == session.calendarEventId)
        .firstOrNull;
    final folder = meetings.projectById(session.projectId);
    final org = folder?.organizationId == null
        ? null
        : knowledge.organizations
              .where((o) => o.id == folder!.organizationId)
              .firstOrNull;
    final taken = {
      settings.userName.trim().toLowerCase(),
      for (final s in session.speakers) s.name.trim().toLowerCase(),
    };
    final names = <String>[];
    void add(String name) {
      final n = name.trim();
      if (n.isEmpty || n.contains('@')) return;
      if (taken.add(n.toLowerCase())) names.add(n);
    }

    for (final a in event?.attendees ?? const <String>[]) {
      add(Attendee.name(a));
    }
    if (org != null) {
      for (final c in knowledge.contacts) {
        if (!c.isArchived &&
            c.company.trim().toLowerCase() == org.name.trim().toLowerCase()) {
          add(c.name);
        }
      }
    }
    return names.take(12).toList();
  }

  // ---- suggested links ----

  /// The subject the notes saw in a meeting that has no folder yet.
  SubjectSuggestion? suggestionFor(SessionRecord session) {
    if (session.projectId != null) return null;
    final subject = session.summary?.subject;
    if (subject == null) return null;
    final name = subject.name.trim().toLowerCase();
    final folder =
        all
            .where(
              (p) =>
                  p.name.trim().toLowerCase() == name && p.kind == subject.kind,
            )
            .firstOrNull ??
        meetings.projects
            .where((p) => !p.isTrashed && p.name.trim().toLowerCase() == name)
            .firstOrNull;
    return SubjectSuggestion(
      name: subject.name,
      kind: subject.kind,
      folder: folder,
    );
  }

  static String colorFor(String kind) => switch (kind) {
    SubjectKind.customer => '#2563EB',
    SubjectKind.course => '#7C3AED',
    SubjectKind.project => '#D97706',
    SubjectKind.hiring => '#0D9488',
    SubjectKind.research => '#DB2777',
    _ => '#D98A1C',
  };

  /// Adds the meeting to the suggested subject, creating it if new.
  Future<Project?> acceptSuggestion(String sessionId) async {
    final session = meetings.getSessionById(sessionId);
    if (session == null) return null;
    final suggestion = suggestionFor(session);
    if (suggestion == null) return null;
    var folder = suggestion.folder;
    if (folder == null) {
      folder = await meetings.createProject(
        name: suggestion.name,
        kind: suggestion.kind,
        colorHex: colorFor(suggestion.kind),
        silent: true,
      );
    } else if (!folder.isSubject) {
      // A plain folder of that name becomes the subject.
      folder = folder.copyWith(kind: suggestion.kind);
      await meetings.saveProject(folder);
    }
    await meetings.updateSessionFolder(sessionId, folder.id);
    message(txf('Added to "{0}".', [folder.name]));
    unawaited(refreshState(folder.id));
    notifyListeners();
    return folder;
  }

  /// Forgets the suggestion for this meeting.
  Future<void> dismissSuggestion(String sessionId) async {
    final session = meetings.getSessionById(sessionId);
    final summary = session?.summary;
    if (session == null || summary == null) return;
    await meetings.replaceSession(
      session.copyWith(summary: summary.copyWith(clearSubject: true)),
      reindex: false,
    );
    notifyListeners();
  }

  // ---- what may go to the model ----

  /// The meetings that may be sent to the model for [operation]: Private AI
  /// meetings only to a model on this device or a trusted host.
  List<SessionRecord> shareable(
    Iterable<SessionRecord> sessions,
    AiOperation operation,
  ) {
    final provider = aiRouter.resolveProvider(
      settings: settings,
      providers: providers,
      operation: operation,
    );
    final trusted =
        provider.type != AiProviderType.voxbarCloud &&
        provider.isTrustedWithHosts(settings.trustedLocalHosts);
    return [
      for (final s in sessions)
        if (trusted || !s.privateAiOnly) s,
    ];
  }

  // ---- where things stand ----

  final Set<String> _refreshing = {};

  /// Subjects whose state was written on the device this run, which a
  /// model's may replace.
  final Set<String> _onDevice = {};

  bool isRefreshing(String projectId) => _refreshing.contains(projectId);

  /// Rewrites where a subject stands from its meetings (the newest 25).
  /// Keeps the previous state when no model answers.
  Future<bool> refreshState(String projectId) async {
    final folder = meetings.projectById(projectId);
    if (folder == null || !folder.isSubject || !_refreshing.add(projectId)) {
      return false;
    }
    notifyListeners();
    try {
      final withNotes = sessionsIn(projectId)
          .where((s) => s.summary != null)
          .toList();
      if (withNotes.isEmpty) return false;
      final sessions = shareable(withNotes, AiOperation.briefGeneration);
      final recent = sessions.length > 25
          ? sessions.sublist(sessions.length - 25)
          : sessions;
      final result = recent.isEmpty
          ? null
          : await aiRouter.subjectState(
              request: SubjectStateRequest(
                subject: SubjectRefJson(name: folder.name, kind: folder.kind),
                language: MeetingDocs.language(settings),
                previous: folder.state,
                meetings: [
                  for (final s in recent)
                    MeetingDocs.of(s, items: tasks.actionItemsForSession(s.id)),
                ],
              ),
              settings: settings,
              providers: providers,
            );
      final latest = meetings.projectById(projectId) ?? folder;
      if (result == null) {
        // Without a model (Private AI, offline): the latest meeting's
        // overview and the open items, unless the model wrote one before.
        if (latest.state.isNotEmpty && !_onDevice.contains(projectId)) {
          return false;
        }
        final last = withNotes.last;
        final overview = last.summary!.overview.trim();
        if (overview.isEmpty) return false;
        _onDevice.add(projectId);
        await meetings.saveProject(
          latest.copyWith(
            state: '${MeetingDocs.date(last.createdAt)}: $overview',
            stateHighlights: [
              for (final i in openItemsOf(projectId).take(5)) i.title,
            ],
            stateUpdatedAt: DateTime.now(),
          ),
        );
        return true;
      }
      _onDevice.remove(projectId);
      await meetings.saveProject(
        latest.copyWith(
          state: result.state,
          stateHighlights: result.highlights,
          stateUpdatedAt: DateTime.now(),
        ),
      );
      return true;
    } catch (e) {
      diagnostics.warn('subjects', 'State refresh failed: $e');
      return false;
    } finally {
      _refreshing.remove(projectId);
      notifyListeners();
    }
  }

  /// After a meeting's notes are written: link it when certain (before the
  /// rules that run after a meeting look at its folder), and bring its
  /// subject's state up to date in the background.
  Future<void> afterNotes(String sessionId) async {
    try {
      final linked = await autoLink(sessionId);
      if (linked != null) {
        message(txf('Added to "{0}".', [linked.name]));
      }
      final folder = meetings.projectById(
        meetings.getSessionById(sessionId)?.projectId,
      );
      if (folder != null && folder.isSubject) {
        unawaited(refreshState(folder.id));
      }
    } catch (e) {
      diagnostics.warn('subjects', 'After-notes linking failed: $e');
    }
  }

  /// Open tasks and questions of a subject's meetings.
  List<ActionItem> openItemsOf(String projectId) => [
    for (final i in tasks.actionItems)
      if (!i.isDone &&
          i.kind != ActionItemKind.decision &&
          (i.projectId == projectId ||
              meetings.getSessionById(i.sessionId)?.projectId == projectId))
        i,
  ];
}
