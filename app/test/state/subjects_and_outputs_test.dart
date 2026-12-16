import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/ai_capabilities.dart';
import 'package:voxbar/services/local_insights.dart';
import 'package:voxbar/services/meeting_reminder_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

/// An OpenAI-compatible model: answers each capability by its system prompt.
class _Model {
  final calls = <({String system, String user})>[];
  Map<String, Object?> notes = _notes();
  String output = '# Output';

  Future<http.Response> handle(http.Request request) async {
    if (request.url.path.endsWith('/models')) return http.Response('{}', 200);
    final body = jsonDecode(request.body) as Map;
    final messages = body['messages'] as List;
    final system = (messages.first as Map)['content'] as String;
    final user = (messages.last as Map)['content'] as String;
    calls.add((system: system, user: user));
    final text = switch (system) {
      _ when system.startsWith('Reply with OK') => 'OK',
      _ when system.contains('short, current picture') => jsonEncode({
        'state': 'Pilot agreed; pricing due Friday.',
        'highlights': ['Budget \$40k', 'Pilot of 20 seats'],
      }),
      _ when system.contains('prepare the user') => '## Brief\n- Pricing',
      _ when system.contains('produce documents') => output,
      _ => jsonEncode(notes),
    };
    return http.Response(
      jsonEncode({
        'choices': [
          {
            'message': {'content': text},
          },
        ],
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

Map<String, Object?> _notes({Map<String, String>? subject}) => {
  'overview': 'Acme wants a pilot.',
  'sections': [
    {
      'title': 'Pilot',
      'bullets': ['20 seats for a month'],
    },
  ],
  'key_facts': [
    {'text': r'Budget is $40k', 't': 75},
  ],
  'decisions': <String>[],
  'action_items': [
    {'title': 'Send pricing', 'owner': 'Me', 'due': ''},
  ],
  'open_questions': <String>[],
  'topics': ['Pilot'],
  'suggested_outputs': [
    {'id': 'out_crm_update', 'reason': 'A deal moved forward'},
    {'id': 'not_a_skill', 'reason': 'ignored'},
  ],
  'subject': subject,
};

const _provider = AiProviderProfile(
  id: 'byok',
  name: 'My model',
  type: AiProviderType.openAiCompatible,
  baseUrl: 'https://api.example.com/v1',
  modelId: 'model-1',
  apiKey: 'key',
  isLocal: false,
);

const _settings = WorkspaceSettings(
  operationProviderMap: {
    'summary': 'byok',
    'skillRun': 'byok',
    'briefGeneration': 'byok',
  },
);

SessionRecord _session(
  String id, {
  String title = 'Pricing call',
  String? calendarEventId,
  String? projectId,
}) => SessionRecord(
  id: id,
  title: title,
  templateId: '',
  status: SessionStatus.completed,
  audioMode: AudioSourceMode.microphone,
  createdAt: DateTime(2026, 12, 7, 10),
  durationSeconds: 1800,
  calendarEventId: calendarEventId,
  projectId: projectId,
  privateAiOnly: false,
);

void main() {
  late Directory dir;
  late LocalDatabase db;
  late AppState state;
  late _Model model;

  Future<void> addSession(SessionRecord session) async {
    await db.upsertSession(session);
    await db.batchUpsertTurns([
      TranscriptTurn(
        id: 't_${session.id}',
        sessionId: session.id,
        speakerId: 'sp_jo',
        speakerName: 'Jo',
        startSeconds: 75,
        endSeconds: 80,
        text: r'Our budget is $40k for a 20 seat pilot.',
      ),
    ]);
    await state.meetings.load();
  }

  Future<void> settle(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_subjects_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'subjects.db'),
      seedIfEmpty: false,
    );
    model = _Model();
    state = AppState(
      db: db,
      aiRouter: AiRouterService(httpClient: MockClient(model.handle)),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, 'models'),
      ),
    );
    await state.initialize();
    await state.settingsController.upsertProvider(_provider);
    await state.settingsController.updateSettings(_settings);
  });

  tearDown(() async {
    state.dispose();
    await db.close();
    await deleteTempDir(dir);
  });

  group('Subjects', () {
    test('the one other person invited names the one other voice', () async {
      await state.settingsController.updateSettings(
        state.settings.copyWith(userName: 'Ana Ruiz'),
      );
      final event = await state.calendar.addCalendarEvent(
        title: '1:1',
        startsAt: DateTime.now(),
        endsAt: DateTime.now().add(const Duration(minutes: 30)),
        attendees: ['Ana Ruiz <ana@acme.com>', 'sam.wu@gmail.com'],
      );
      Future<SessionRecord> named(List<SessionSpeaker> speakers) async {
        await db.upsertSession(
          _session(
            's1',
            calendarEventId: event.id,
          ).copyWith(speakers: speakers),
        );
        await state.meetings.load();
        await state.recording.nameSoleGuest('s1');
        return state.meetings.getSessionById('s1')!;
      }

      const you = SessionSpeaker(
        id: 'sp_you',
        name: 'You',
        colorHex: '#000000',
      );
      const guest = SessionSpeaker(
        id: 'sp_1',
        name: 'Speaker 1',
        colorHex: '#111111',
      );
      final s = await named([you, guest]);
      expect(s.speakers.map((sp) => sp.name), ['You', 'Sam Wu']);

      // Two voices besides the user's, or one already named: left alone.
      final two = await named([
        you,
        guest,
        const SessionSpeaker(id: 'sp_2', name: 'Speaker 2', colorHex: '#2'),
      ]);
      expect(two.speakers.map((sp) => sp.name), [
        'You',
        'Speaker 1',
        'Speaker 2',
      ]);
      final kept = await named([
        you,
        const SessionSpeaker(id: 'sp_1', name: 'Lee', colorHex: '#1'),
      ]);
      expect(kept.speakers.map((sp) => sp.name), ['You', 'Lee']);
    });

    test('a meeting with the customer\'s people joins it, and its state '
        'updates', () async {
      final org = await state.knowledge.createOrganization(
        name: 'Acme',
        website: 'https://www.acme.com',
      );
      final acme = await state.meetings.createProject(
        name: 'Acme',
        kind: SubjectKind.customer,
        organizationId: org.id,
      );
      final event = await state.calendar.addCalendarEvent(
        title: 'Acme pricing',
        startsAt: DateTime.now().add(const Duration(days: 1)),
        endsAt: DateTime.now().add(const Duration(days: 1, hours: 1)),
        // A public mail domain says nothing.
        // As calendars send them: a display name with the address.
        attendees: ['Jo Lee <jo@sales.acme.com>', 'sam.wu@gmail.com'],
      );
      expect(state.subjects.subjectForEvent(event)?.id, acme.id);

      await addSession(_session('s1', calendarEventId: event.id));
      await state.meetings.regenerateSessionSummary('s1');

      final notesCall = model.calls.firstWhere(
        (c) => c.system.startsWith('You are VoxBar and write meeting notes'),
      );
      // The model is told the subjects it may name, and the outputs.
      expect(notesCall.user, contains('Acme (customer)'));
      expect(notesCall.user, contains('out_crm_update'));

      final session = state.meetings.getSessionById('s1')!;
      expect(session.projectId, acme.id);
      // The invited people name the voices; Jo already speaks.
      expect(
        state.subjects.namesFor(
          session.copyWith(
            speakers: const [
              SessionSpeaker(id: 'sp_jo', name: 'Jo Lee', colorHex: '#000000'),
            ],
          ),
        ),
        ['Sam Wu'],
      );
      expect(state.subjects.namesFor(session.copyWith(speakers: const [])), [
        'Jo Lee',
        'Sam Wu',
      ]);
      expect(session.summary!.keyFacts.single.seconds, 75);
      expect(session.summary!.suggestedOutputs.map((o) => o.skillId), [
        'out_crm_update',
      ]);

      await settle(() => state.meetings.projectById(acme.id)!.state.isNotEmpty);
      final folder = state.meetings.projectById(acme.id)!;
      expect(folder.state, 'Pilot agreed; pricing due Friday.');
      expect(folder.stateHighlights, hasLength(2));
      expect(state.subjects.openItemsOf(acme.id).map((i) => i.title), [
        'Send pricing',
      ]);

      // The next meeting with them is prepared from the subject.
      final brief = await state.calendar.generateMeetingPrepForEvent(event);
      expect(brief.summaryMarkdown, contains('## Brief'));
      final prepCall = model.calls.lastWhere(
        (c) => c.system.contains('prepare the user'),
      );
      expect(prepCall.user, contains('Pilot agreed'));
      expect(prepCall.user, contains('Send pricing'));
    });

    test('a meeting in a series goes to the series\' folder', () async {
      final course = await state.meetings.createProject(
        name: 'Calculus 101',
        kind: SubjectKind.course,
      );
      final series = CalendarSeries(
        id: 'series_calc',
        name: 'Calculus',
        defaultProjectId: course.id,
        createdAt: DateTime(2026, 9),
      );
      await db.upsertCalendarSeries(series);
      await state.calendar.load();
      final event = await state.calendar.addCalendarEvent(
        title: 'Lecture 12',
        startsAt: DateTime.now(),
        endsAt: DateTime.now().add(const Duration(hours: 1)),
        seriesId: series.id,
      );
      await addSession(_session('s1', calendarEventId: event.id));
      expect((await state.subjects.autoLink('s1'))?.id, course.id);
      expect(state.meetings.getSessionById('s1')!.projectId, course.id);
    });

    test('synced meetings with the same title follow their folder', () async {
      final course = await state.meetings.createProject(
        name: 'Biology',
        kind: SubjectKind.course,
      );
      CalendarEventRecord lecture(int day) => CalendarEventRecord(
        id: 'bio_$day',
        title: 'BIO 101 Lecture',
        startsAt: DateTime(2026, 12, day, 9),
        endsAt: DateTime(2026, 12, day, 10),
        createdAt: DateTime(2026, 12, 1),
      );
      expect(state.subjects.subjectForEvent(lecture(15)), isNull);
      await state.calendar.setSeriesFolder(
        lecture(15),
        course.id,
        formatId: 'lecture',
      );
      // The next occurrence, synced as its own event.
      final next = lecture(22);
      await db.upsertCalendarEvent(next);
      await state.calendar.load();
      expect(state.subjects.subjectForEvent(next)?.id, course.id);
      final session = await state.calendar.startSessionFromCalendarEvent(
        next.id,
        startImmediately: false,
      );
      expect(session!.projectId, course.id);
      expect(session.templateId, 'lecture');
    });

    test(
      'the subject the notes saw is suggested, and made on accept',
      () async {
        model.notes = _notes(subject: {'name': 'Globex', 'kind': 'customer'});
        await addSession(_session('s1'));
        await addSession(_session('s2', title: 'Globex follow-up'));
        await state.meetings.regenerateSessionSummary('s1');
        await state.meetings.regenerateSessionSummary('s2');

        final s1 = state.meetings.getSessionById('s1')!;
        expect(s1.projectId, isNull);
        final suggestion = state.subjects.suggestionFor(s1)!;
        expect(suggestion.isNew, isTrue);
        expect(suggestion.kind, SubjectKind.customer);

        final globex = (await state.subjects.acceptSuggestion('s1'))!;
        expect(globex.kind, SubjectKind.customer);
        expect(state.meetings.getSessionById('s1')!.projectId, globex.id);

        // The second meeting is now offered the existing folder; "not now"
        // forgets it.
        final s2 = state.meetings.getSessionById('s2')!;
        expect(state.subjects.suggestionFor(s2)!.folder?.id, globex.id);
        await state.subjects.dismissSuggestion('s2');
        expect(
          state.subjects.suggestionFor(state.meetings.getSessionById('s2')!),
          isNull,
        );
        await settle(() => !state.subjects.isRefreshing(globex.id));
      },
    );
  });

  test('Private AI meetings stay out of a cloud subject state', () async {
    final project = await state.meetings.createProject(
      name: 'Atlas',
      kind: SubjectKind.project,
    );
    await addSession(_session('open', projectId: project.id));
    await addSession(
      _session(
        'secret',
        title: 'Layoff planning',
        projectId: project.id,
      ).copyWith(privateAiOnly: true),
    );
    await state.meetings.regenerateSessionSummary('open');
    await state.meetings.regenerateSessionSummary('secret');
    await settle(() => !state.subjects.isRefreshing(project.id));
    model.calls.clear();

    expect(await state.subjects.refreshState(project.id), isTrue);
    final call = model.calls.singleWhere(
      (c) => c.system.contains('short, current picture'),
    );
    expect(call.user, contains('Pricing call'));
    expect(call.user, isNot(contains('Layoff planning')));

    // Only private meetings: a state from their notes, on the device.
    await state.meetings.replaceSession(
      state.meetings.getSessionById('open')!.copyWith(privateAiOnly: true),
    );
    await state.meetings.saveProject(
      state.meetings.projectById(project.id)!.copyWith(state: ''),
    );
    model.calls.clear();
    expect(await state.subjects.refreshState(project.id), isTrue);
    expect(model.calls, isEmpty);
    // The latest meeting's overview (its notes were written on the device).
    expect(
      state.meetings.projectById(project.id)!.state,
      startsWith('2026-12-07: Captured 1 transcript turns'),
    );
  });

  test('attendees keep their name and address', () {
    expect(Attendee.format('Jo Lee', 'jo@acme.com'), 'Jo Lee <jo@acme.com>');
    expect(Attendee.format('', 'jo@acme.com'), 'jo@acme.com');
    expect(Attendee.name('"Jo Lee" <jo@acme.com>'), 'Jo Lee');
    expect(Attendee.name('jo.lee@acme.com'), 'Jo Lee');
    expect(Attendee.name('王芳'), '王芳');
    expect(Attendee.email('Jo Lee <jo@acme.com>'), 'jo@acme.com');
    expect(Attendee.email('Jo Lee'), '');
  });

  group('Outputs', () {
    test('learns what the user makes and offers to automate it', () async {
      final course = await state.meetings.createProject(
        name: 'Biology',
        kind: SubjectKind.course,
      );
      model.output = 'Q: What is a cell?\nA: The unit of life.';
      for (final id in ['s1', 's2', 's3']) {
        await addSession(_session(id, projectId: course.id));
      }
      await state.meetings.regenerateSessionSummary('s1');
      final s1 = state.meetings.getSessionById('s1')!;
      expect(state.automation.automationOffer(s1), isNull);

      for (final id in ['s1', 's2', 's3']) {
        final text = await state.automation.runSkillOnSession(
          'out_flashcards',
          id,
        );
        expect(text, contains('Q: What is a cell?'));
      }
      final outputCall = model.calls.lastWhere(
        (c) => c.system.contains('produce documents'),
      );
      expect(outputCall.user, contains('flashcards'));
      expect(outputCall.user, contains(r'Our budget is $40k'));

      // The notes' suggestion first, then what this user makes for courses.
      expect(state.automation.nextOutputs(s1).map((o) => o.skillId).take(2), [
        'out_crm_update',
        'out_flashcards',
      ]);

      final offer = state.automation.automationOffer(s1)!;
      expect(offer, (skillId: 'out_flashcards', kind: SubjectKind.course));
      final rule = await state.automation.acceptAutomationOffer(offer);
      expect(state.automation.automationOffer(s1), isNull);
      expect(rule.appliesTo(course), isTrue);
      expect(rule.appliesTo(null), isFalse);
      expect(
        rule.appliesTo(course.copyWith(kind: SubjectKind.customer)),
        isFalse,
      );

      // A dismissed offer stays dismissed after a restart.
      final other = await state.meetings.createProject(
        name: 'Hiring PM',
        kind: SubjectKind.hiring,
      );
      for (final id in ['h1', 'h2', 'h3']) {
        await addSession(_session(id, projectId: other.id));
        await state.automation.runSkillOnSession('out_scorecard', id);
      }
      final h1 = state.meetings.getSessionById('h1')!;
      final hiringOffer = state.automation.automationOffer(h1)!;
      await state.automation.dismissAutomationOffer(hiringOffer);
      await state.automation.load();
      expect(state.automation.automationOffer(h1), isNull);
      expect(await db.listOutputUsage(), hasLength(6));
    });

    test('suggests outputs on the device from cue words', () {
      expect(
        LocalInsights.guessKind(
          'Biology lecture',
          'Today we cover the cell. Remember the definition for the exam.',
        ),
        'lecture',
      );
      expect(
        LocalInsights.guessKind('Sync', 'We talked about the budget.'),
        isNull,
      );
      expect(
        LocalInsights.suggestOutputs(
          title: '报价沟通',
          text: '预算和合同条款，下周签约',
          durationSeconds: 3600,
          offered: {'out_crm_update', 'skill_followup_email', 'out_chapters'},
        ),
        ['out_crm_update', 'skill_followup_email', 'out_chapters'],
      );
      final facts = LocalInsights.keyFacts([
        const TranscriptTurn(
          id: 't1',
          sessionId: 's',
          speakerId: 'a',
          speakerName: 'A',
          startSeconds: 12,
          endSeconds: 14,
          text: 'Hello everyone.',
        ),
        const TranscriptTurn(
          id: 't2',
          sessionId: 's',
          speakerId: 'a',
          speakerName: 'A',
          startSeconds: 30,
          endSeconds: 34,
          text: '预算是五千元，6月3日之前交付。',
        ),
      ]);
      expect(facts.single.seconds, 30);
      final repeated = LocalInsights.keyFacts([
        for (var i = 0; i < 3; i++)
          TranscriptTurn(
            id: 'r$i',
            sessionId: 's',
            speakerId: 'a',
            speakerName: 'A',
            startSeconds: 40 * i,
            endSeconds: 40 * i + 5,
            text: i == 1 ? 'Budget is \$40k.' : 'Budget is \$40k',
          ),
      ]);
      expect(repeated.map((f) => f.seconds), [0]);

      const subjects = [
        SubjectRefJson(name: 'Acme', kind: SubjectKind.customer),
        SubjectRefJson(name: 'Acme Europe', kind: SubjectKind.customer),
        SubjectRefJson(name: '高数', kind: SubjectKind.course),
        SubjectRefJson(name: 'QA', kind: SubjectKind.project),
      ];
      expect(
        LocalInsights.subjectIn(
          title: 'Weekly sync',
          text: 'Acme Europe wants it. Acme Europe signs Friday.',
          subjects: subjects,
        )?.name,
        'Acme Europe',
      );
      expect(
        LocalInsights.subjectIn(
          title: '高数第三讲',
          text: '',
          subjects: subjects,
        )?.kind,
        SubjectKind.course,
      );
      // Once in passing, or a short name: no.
      expect(
        LocalInsights.subjectIn(
          title: 'QA review',
          text: 'Acme came up once.',
          subjects: subjects,
        ),
        isNull,
      );
      expect(
        MeetingReminderService.briefLine(
          '## Brief\n\n- **Pricing** is due `Friday`\n- Legal',
        ),
        'Pricing is due Friday',
      );
    });
  });

  test('a v9 workspace gains subjects and adaptive notes', () async {
    await state.meetings.saveProject(
      (await state.meetings.createProject(name: 'Old folder')),
    );
    await addSession(_session('old').copyWith(templateId: 'tpl-general'));
    state.dispose();
    await db.close();

    // Back to version 9: without the new columns and table.
    final path = p.join(dir.path, 'subjects.db');
    sqfliteFfiInit();
    final raw = await databaseFactoryFfi.openDatabase(path);
    for (final column in [
      'kind',
      'organization_id',
      'pinned_format_id',
      'state',
      'state_highlights_json',
      'state_updated_at',
    ]) {
      await raw.execute('ALTER TABLE projects DROP COLUMN $column');
    }
    await raw.execute(
      'ALTER TABLE automation_rules DROP COLUMN condition_kind',
    );
    await raw.execute(
      'ALTER TABLE automation_rules DROP COLUMN condition_project_id',
    );
    await raw.execute('DROP TABLE output_usage');
    await raw.execute(
      "UPDATE sessions SET template_id = 'tpl-general' WHERE id = 'old'",
    );
    await raw.setVersion(9);
    await raw.close();

    db = await LocalDatabase.open(customPath: path, seedIfEmpty: false);
    state = AppState(
      db: db,
      aiRouter: AiRouterService(httpClient: MockClient(model.handle)),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, 'models'),
      ),
    );
    await state.initialize();
    expect(state.meetings.getSessionById('old')!.templateId, '');
    final folder = state.meetings.projects.firstWhere(
      (f) => f.name == 'Old folder',
    );
    expect(folder.kind, SubjectKind.general);
    expect(folder.isSubject, isFalse);
    await state.meetings.saveProject(
      folder.copyWith(kind: SubjectKind.project, state: 'On track'),
    );
    expect(
      (await db.listProjects()).firstWhere((f) => f.id == folder.id).state,
      'On track',
    );
    expect(await db.listOutputUsage(), isEmpty);
    expect(File('${p.withoutExtension(path)}.v9.bak').existsSync(), isTrue);
  });
}
