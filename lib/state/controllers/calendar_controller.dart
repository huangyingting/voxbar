import 'dart:async';

import '../../models/domain_models.dart';
import '../../services/calendar_sync_service.dart';
import '../../services/export_service.dart';
import '../app_state.dart';
import 'workspace_domain.dart';
import '../../l10n/ui_text.dart';

class CalendarController extends WorkspaceDomain {
  CalendarController(super.app);

  @override
  Future<void> load() async {
    calendarSeries = await db.listCalendarSeries();
    calendarEvents = await db.listCalendarEvents();
    meetingPreps = await db.listMeetingPreps();
    calendarAccounts = await db.listCalendarAccounts();
  }

  /// Generates due pre-meeting briefs every two minutes.
  @override
  void start() {
    _autoPrepTimer?.cancel();
    _autoPrepTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (isDisposed || _autoPrepInFlight) return;
      _autoPrepInFlight = true;
      unawaited(
        runDueAutoMeetingPreps()
            .catchError((_) => const <MeetingPrepRecord>[])
            .whenComplete(() => _autoPrepInFlight = false),
      );
    });
  }

  @override
  void dispose() {
    _autoPrepTimer?.cancel();
    super.dispose();
  }

  bool _autoPrepInFlight = false;

  List<MeetingPrepRecord> meetingPreps = [];

  List<CalendarAccountRecord> calendarAccounts = [];

  Timer? _autoPrepTimer;

  List<CalendarSeries> calendarSeries = [];

  List<CalendarEventRecord> calendarEvents = [];

  List<CalendarEventRecord> get upcomingCalendarEvents {
    final cutoff = DateTime.now().subtract(const Duration(hours: 1));
    return calendarEvents.where((e) => e.endsAt.isAfter(cutoff)).toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  }

  Future<CalendarEventRecord> addCalendarEvent({
    required String title,
    required DateTime startsAt,
    required DateTime endsAt,
    String? seriesId,
    String? projectId,
    String location = '',
    String meetingUrl = '',
    List<String> attendees = const [],
    String notes = '',
  }) async {
    final ev = CalendarEventRecord(
      id: 'cal_${uuid.v4().substring(0, 8)}',
      seriesId: seriesId,
      projectId: projectId,
      title: title.trim(),
      startsAt: startsAt,
      endsAt: endsAt.isAfter(startsAt)
          ? endsAt
          : startsAt.add(const Duration(minutes: 45)),
      location: location.trim(),
      meetingUrl: meetingUrl.trim(),
      attendees: attendees,
      notes: notes.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertCalendarEvent(ev);
    calendarEvents = [...calendarEvents, ev]
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    notifyListeners();
    return ev;
  }

  Future<void> deleteCalendarEvent(String id) async {
    await db.deleteCalendarEvent(id);
    calendarEvents = calendarEvents.where((e) => e.id != id).toList();
    notifyListeners();
  }

  Future<CalendarSeries> addCalendarSeries({
    required String name,
    String cadence = 'Weekly',
    String defaultTemplateId = 'weekly_sync',
    String? projectId,
    List<String> defaultAttendees = const [],
  }) async {
    final series = CalendarSeries(
      id: 'ser_${uuid.v4().substring(0, 8)}',
      name: name.trim(),
      cadence: cadence,
      defaultTemplateId: defaultTemplateId,
      projectId: projectId,
      defaultAttendees: defaultAttendees,
      createdAt: DateTime.now(),
    );
    await db.upsertCalendarSeries(series);
    calendarSeries = [...calendarSeries, series];
    notifyListeners();
    return series;
  }

  Future<int> importIcsContent(String icsText) async {
    final parsed = ExportService.parseIcsEvents(icsText);
    for (final ev in parsed) {
      await db.upsertCalendarEvent(ev);
    }
    calendarEvents = await db.listCalendarEvents();
    message(txf('Imported {0} calendar event(s) from ICS.', [parsed.length]));
    return parsed.length;
  }

  String exportCalendarIcs() =>
      ExportService.exportCalendarToIcs(calendarEvents);

  Future<SessionRecord?> startSessionFromCalendarEvent(
    String eventId, {
    bool startImmediately = true,
  }) async {
    final ev = calendarEvents.cast<CalendarEventRecord?>().firstWhere(
      (e) => e?.id == eventId,
      orElse: () => null,
    );
    if (ev == null) return null;
    final series = ev.seriesId != null
        ? calendarSeries.cast<CalendarSeries?>().firstWhere(
            (s) => s?.id == ev.seriesId,
            orElse: () => null,
          )
        : null;
    final speakers = <SessionSpeaker>[
      SessionSpeaker(
        id: 'sp_me',
        name: settings.userName,
        colorHex: '#D98A1C',
        role: 'Host',
      ),
      for (var i = 0; i < ev.attendees.length; i++)
        SessionSpeaker(
          id: 'sp_att_$i',
          name: ev.attendees[i],
          colorHex: i.isEven ? '#2563EB' : '#16A34A',
          role: 'Attendee',
        ),
    ];
    final session = await recording.createSession(
      title: ev.title,
      templateId: series?.defaultTemplateId ?? 'general',
      audioMode: AudioSourceMode.micAndSystem,
      speakers: speakers,
      projectId: ev.projectId ?? series?.projectId,
      seriesName: series?.name ?? '',
      privateAiOnly: settings.privateAiMode,
      startImmediately: startImmediately,
      prepNotes: ev.notes,
      scheduledFor: ev.startsAt,
    );
    final linked = ev.copyWith(linkedSessionId: session.id);
    await db.upsertCalendarEvent(linked);
    calendarEvents = [
      for (final e in calendarEvents) e.id == linked.id ? linked : e,
    ];
    notifyListeners();
    return session;
  }

  MeetingPrepRecord? prepBriefForEvent(String eventId) {
    for (final b in meetingPreps) {
      if (b.calendarEventId == eventId) return b;
    }
    return null;
  }

  Future<MeetingPrepRecord> generateMeetingPrepForEvent(
    CalendarEventRecord event,
  ) async {
    final turnsMap = {
      for (final s in meetings.activeSessions)
        s.id: meetings.turnsForSession(s.id),
    };
    final brief = await meetingPrep.generatePrepBrief(
      event: event,
      contacts: knowledge.contacts,
      sessions: meetings.activeSessions,
      turnsBySession: turnsMap,
      actionItems: tasks.actionItems,
      knowledgeCards: knowledge.knowledgeCards,
      documents: knowledge.documents,
      providers: providers,
      settings: settings,
      id: 'prep_${event.id}',
    );
    await db.upsertMeetingPrep(brief);
    meetingPreps = [brief, ...meetingPreps.where((b) => b.id != brief.id)];
    message(txf('Pre-meeting prep brief generated for "{0}".', [event.title]));
    return brief;
  }

  Future<List<MeetingPrepRecord>> runDueAutoMeetingPreps({
    int leadMinutes = 15,
  }) async {
    final due = calendarSync.findEventsDueForAutoPrep(
      events: calendarEvents,
      existingPreps: meetingPreps,
      defaultWindowMinutes: leadMinutes,
    );
    final created = <MeetingPrepRecord>[];
    for (final event in due) {
      final brief = await generateMeetingPrepForEvent(event);
      created.add(brief);
    }
    return created;
  }

  Future<CalendarAccountRecord> saveCalendarAccount(
    CalendarAccountRecord account,
  ) async {
    await db.upsertCalendarAccount(account);
    final exists = calendarAccounts.any((a) => a.id == account.id);
    calendarAccounts = exists
        ? [for (final a in calendarAccounts) a.id == account.id ? account : a]
        : [...calendarAccounts, account];
    message(txf('Saved calendar account "{0}".', [account.displayName]));
    return account;
  }

  Future<void> deleteCalendarAccount(String id) async {
    await db.deleteCalendarAccount(id);
    calendarAccounts = calendarAccounts.where((a) => a.id != id).toList();
    message(tx('Removed calendar account.'));
  }

  Future<CalendarSyncOutcome> syncCalendarAccount(
    CalendarAccountRecord account,
  ) async {
    isBusy = true;
    notifyListeners();
    try {
      final result = await calendarSync.syncAccount(
        account: account,
        settings: settings,
      );
      for (final evt in result.events) {
        await db.upsertCalendarEvent(evt);
      }
      final updatedAccount = result.account.copyWith(
        lastSyncedAt: DateTime.now(),
        lastSyncStatus: result.message,
      );
      await db.upsertCalendarAccount(updatedAccount);
      calendarAccounts = [
        for (final a in calendarAccounts)
          a.id == updatedAccount.id ? updatedAccount : a,
      ];
      calendarEvents = await db.listCalendarEvents();
      message(
        txf('Synced {0} event(s) from {1}.', [
          result.events.length,
          account.displayName,
        ]),
      );
      return result;
    } catch (e) {
      final failed = account.copyWith(lastSyncStatus: 'Error: $e');
      await db.upsertCalendarAccount(failed);
      calendarAccounts = [
        for (final a in calendarAccounts) a.id == failed.id ? failed : a,
      ];
      message(txf('Calendar sync failed: {0}', [e]));
      rethrow;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  /// Creates and starts a live meeting note linked to a calendar event,
  /// preserving its attendees and pre-meeting brief.
  Future<SessionRecord?> takeNotesForCalendarEvent(
    CalendarEventRecord event,
  ) async {
    final existing = meetings.sessions
        .where((s) => !s.isTrashed && s.calendarEventId == event.id)
        .firstOrNull;
    if (existing != null) {
      meetings.selectedSessionId = existing.id;
      notifyListeners();
      return existing;
    }
    final session = await startSessionFromCalendarEvent(event.id);
    if (session != null) {
      meetings.selectedSessionId = session.id;
      notifyListeners();
    }
    return session;
  }

  Future<void> updateCalendarOccurrenceStatus({
    required String eventId,
    required String status, // scheduled | completed | cancelled
  }) async {
    final target = calendarEvents.where((e) => e.id == eventId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(occurrenceStatus: status);
    await db.upsertCalendarEvent(updated);
    calendarEvents = [
      for (final e in calendarEvents) e.id == eventId ? updated : e,
    ];
    message(txf('Marked "{0}" as {1}.', [target.title, status]));
  }

  Future<void> snoozeCalendarEvent(String eventId, Duration duration) async {
    final target = calendarEvents.where((e) => e.id == eventId).firstOrNull;
    if (target == null) return;
    final until = DateTime.now().add(duration);
    final updated = target.copyWith(snoozedUntil: until);
    await db.upsertCalendarEvent(updated);
    calendarEvents = [
      for (final e in calendarEvents) e.id == eventId ? updated : e,
    ];
    final mins = duration.inMinutes;
    message(txf('Snoozed "{0}" for {1}m.', [target.title, mins]));
  }

  Future<void> clearCalendarEventSnooze(String eventId) async {
    final target = calendarEvents.where((e) => e.id == eventId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(clearSnooze: true);
    await db.upsertCalendarEvent(updated);
    calendarEvents = [
      for (final e in calendarEvents) e.id == eventId ? updated : e,
    ];
    message(txf('Cleared snooze on "{0}".', [target.title]));
  }
}
