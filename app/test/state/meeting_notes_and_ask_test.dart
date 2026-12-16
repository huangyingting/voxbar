import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

/// An OpenAI-compatible model that records what it is asked and answers
/// with [reply].
class _FakeModel {
  final prompts = <({String system, String user})>[];
  String Function(String system, String user) reply = (_, _) => '';
  bool down = false;

  Future<http.Response> handle(http.Request request) async {
    if (request.url.path.endsWith('/models')) return http.Response('{}', 200);
    if (down) return http.Response('{"error": "overloaded"}', 503);
    final body = jsonDecode(request.body) as Map;
    final messages = body['messages'] as List;
    final system = (messages.first as Map)['content'] as String;
    final user = (messages.last as Map)['content'] as String;
    prompts.add((system: system, user: user));
    final text = system.startsWith('Reply with OK')
        ? 'OK'
        : reply(system, user);
    if (body['stream'] == true) {
      return http.Response(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': text},
            },
          ],
        })}\n\ndata: [DONE]\n\n',
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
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
  operationProviderMap: {'summary': 'byok', 'groundedChat': 'byok'},
);

SessionRecord _session({
  String id = 'sess_1',
  String title = 'Launch sync',
  String liveNotes = '',
  bool private = false,
}) => SessionRecord(
  id: id,
  title: title,
  templateId: 'meeting',
  status: SessionStatus.completed,
  audioMode: AudioSourceMode.microphone,
  createdAt: DateTime(2026, 12, 7, 10),
  durationSeconds: 1800,
  liveNotes: liveNotes,
  privateAiOnly: private,
);

TranscriptTurn _turn(int i, String text, {String speaker = 'Maya'}) =>
    TranscriptTurn(
      id: 't$i',
      sessionId: 'sess_1',
      speakerId: 'sp_$speaker',
      speakerName: speaker,
      startSeconds: i * 10,
      endSeconds: i * 10 + 8,
      text: text,
    );

final _notesJson = jsonEncode({
  'overview': 'The team agreed to ship the beta on Friday.',
  'sections': [
    {
      'title': 'Discussion',
      'bullets': ['Beta scope is frozen', 'Docs still need review'],
    },
    {'title': 'Risks', 'bullets': []},
  ],
  'decisions': ['Ship the beta on Friday'],
  'action_items': [
    {'title': 'Review the docs', 'owner': 'Maya', 'due': '2026-12-10'},
    {'title': 'Write release notes', 'owner': '', 'due': ''},
  ],
  'open_questions': ['Who announces the beta?'],
  'topics': ['Beta', 'Docs'],
});

void main() {
  final meetingTemplate = AppCatalogs.sessionTemplates.firstWhere(
    (t) => t.id == 'meeting',
  );

  group('AI meeting notes', () {
    late _FakeModel model;
    late AiRouterService router;

    setUp(() {
      model = _FakeModel()..reply = (_, _) => '```json\n$_notesJson\n```';
      router = AiRouterService(httpClient: MockClient(model.handle));
    });

    test('writes template sections, decisions, tasks and questions', () async {
      final result = await router.summarizeSession(
        session: _session(liveNotes: 'beta friday?\nmaya -> docs'),
        turns: [
          _turn(0, 'We freeze the beta scope today.'),
          _turn(1, "Let's ship on Friday.", speaker: 'Leo'),
        ],
        template: meetingTemplate,
        settings: _settings,
        providers: const [_provider],
      );

      final prompt = model.prompts.single;
      // The user's notes and the whole transcript go to the model; the
      // template's own sections are asked for, the built-in parts are not.
      expect(prompt.user, contains('maya -> docs'));
      expect(prompt.user, contains("[00:10] Leo: Let's ship on Friday."));
      expect(
        prompt.user,
        contains('Sections, in this order: Discussion, Risks'),
      );

      final notes = result.summary;
      expect(notes.overview, 'The team agreed to ship the beta on Friday.');
      // Empty sections are dropped.
      expect(notes.sections.map((s) => s.title), ['Discussion']);
      expect(notes.takeaways, [
        'Beta scope is frozen',
        'Docs still need review',
      ]);
      expect(notes.decisions, ['Ship the beta on Friday']);
      expect(notes.openQuestions, ['Who announces the beta?']);
      expect(notes.topics, ['Beta', 'Docs']);
      expect(notes.generatedBy, 'My model · model-1');
      expect(result.aiError, isNull);

      final tasks = result.extractedItems
          .where((i) => i.kind == ActionItemKind.task)
          .toList();
      expect(tasks.map((t) => t.title), [
        'Review the docs',
        'Write release notes',
      ]);
      expect(tasks.first.owner, 'Maya');
      expect(tasks.first.dueDate, DateTime(2026, 12, 10));
      expect(tasks.last.dueDate, isNull);
      expect(
        result.extractedItems.map((i) => i.kind),
        containsAll([ActionItemKind.decision, ActionItemKind.question]),
      );
    });

    test('condenses a long meeting part by part, keeping the middle', () async {
      model.reply = (system, user) => system.contains('condense')
          ? '- condensed ${RegExp(r'Part (\d+)').firstMatch(user)![1]}'
          : _notesJson;
      final turns = [
        for (var i = 0; i < 2500; i++)
          _turn(i, 'Point number $i about the launch plan and its budget.'),
      ];
      await router.summarizeSession(
        session: _session(),
        turns: turns,
        template: meetingTemplate,
        settings: _settings,
        providers: const [_provider],
      );
      final parts = model.prompts.where((p) => p.system.contains('condense'));
      expect(parts.length, greaterThan(1));
      // Every turn went to some part.
      expect(
        parts.map((p) => p.user).join('\n'),
        contains('Point number 1300 about'),
      );
      final last = model.prompts.last.user;
      expect(last, contains('Condensed notes of the transcript'));
      expect(last, contains('- condensed ${parts.length}'));
    });

    test('a plain-text reply still becomes notes', () async {
      model.reply = (_, _) =>
          'The team agreed on Friday.\n- Scope frozen\n- Docs review';
      final result = await router.summarizeSession(
        session: _session(),
        turns: [_turn(0, 'We freeze the scope.')],
        template: meetingTemplate,
        settings: _settings,
        providers: const [_provider],
      );
      expect(result.summary.overview, 'The team agreed on Friday.');
      expect(result.summary.takeaways, ['Scope frozen', 'Docs review']);
    });

    test('says why when the model does not answer', () async {
      model.down = true;
      final result = await router.summarizeSession(
        session: _session(),
        turns: [_turn(0, 'We decided to ship on Friday.')],
        template: meetingTemplate,
        settings: _settings,
        providers: const [_provider],
      );
      expect(result.usedRemoteEndpoint, isFalse);
      expect(result.aiError?.userMessage, contains('My model'));

      // Private AI Mode is not a failure.
      final private = await router.summarizeSession(
        session: _session(),
        turns: [_turn(0, 'We decided to ship on Friday.')],
        template: meetingTemplate,
        settings: _settings.copyWith(privateAiMode: true),
        providers: const [_provider],
      );
      expect(private.aiError, isNull);
    });
  });

  group('Ask AI', () {
    late _FakeModel model;
    late AiRouterService router;

    setUp(() {
      model = _FakeModel()..reply = (_, _) => 'Friday [#1].';
      router = AiRouterService(httpClient: MockClient(model.handle));
    });

    test('reads a meeting whole, with notes, tasks and history', () async {
      final session = _session(liveNotes: 'remember the budget');
      final answer = await router.streamGroundedQuestion(
        // No word of the question appears in the meeting.
        question: 'When?',
        sessions: [session],
        turnsBySession: {
          session.id: [
            _turn(0, 'We freeze the scope today.'),
            _turn(1, 'Shipping happens Friday.', speaker: 'Leo'),
          ],
        },
        itemsBySession: {
          session.id: [
            ActionItem(
              id: 'a1',
              sessionId: session.id,
              kind: ActionItemKind.task,
              title: 'Review the docs',
              owner: 'Maya',
              createdAt: DateTime(2026, 12, 7),
            ),
          ],
        },
        history: [
          ChatMessage(
            id: 'm1',
            threadId: 'th',
            role: 'user',
            content: 'What did Leo say about shipping?',
            createdAt: DateTime(2026, 12, 7),
          ),
        ],
        documents: const [],
        notes: const [],
        cards: const [],
        settings: _settings,
        providers: const [_provider],
      );
      expect(answer.content, 'Friday [#1].');
      expect(answer.citations.single.sourceId, session.id);
      final user = model.prompts.single.user;
      expect(user, contains('[00:10] Leo: Shipping happens Friday.'));
      expect(user, contains('remember the budget'));
      expect(user, contains('Review the docs (Maya)'));
      expect(user, contains('User: What did Leo say about shipping?'));
      expect(user, endsWith('Question: When?'));
    });

    test('ranks passages by rare words across many meetings', () async {
      final sessions = [
        for (var i = 0; i < 5; i++)
          _session(id: 's$i', title: 'Weekly sync $i'),
      ];
      final answer = await router.streamGroundedQuestion(
        question: 'What is the budget for the offsite?',
        sessions: sessions,
        turnsBySession: {
          for (var i = 0; i < 5; i++)
            's$i': [
              _turn(0, 'The status of the work is fine.'),
              if (i == 3) _turn(1, 'The offsite budget is 12k.'),
            ],
        },
        documents: const [],
        notes: const [],
        cards: const [],
        settings: _settings,
        providers: const [_provider],
      );
      expect(answer.citations.first.sourceId, 's3');
      expect(model.prompts.single.user, contains('The offsite budget is 12k.'));
    });

    test('keeps Private AI meetings off the cloud model', () async {
      final open = _session(id: 'open', title: 'Open sync');
      final private = _session(
        id: 'secret',
        title: 'Board review',
        private: true,
      );
      final answer = await router.streamGroundedQuestion(
        question: 'What about the acquisition?',
        sessions: [open, private],
        turnsBySession: {
          'open': [_turn(0, 'The acquisition rumor is unfounded.')],
          'secret': [_turn(0, 'We sign the acquisition on Monday.')],
        },
        documents: const [],
        notes: const [],
        cards: const [],
        settings: _settings,
        providers: const [_provider],
      );
      expect(model.prompts.single.user, isNot(contains('Monday')));
      expect(answer.citations.map((c) => c.sourceId), ['open']);
    });

    test('lists the passages and says why when the model fails', () async {
      model.down = true;
      final session = _session();
      final answer = await router.streamGroundedQuestion(
        question: 'When do we ship?',
        sessions: [session],
        turnsBySession: {
          session.id: [_turn(0, 'We ship on Friday.')],
        },
        documents: const [],
        notes: const [],
        cards: const [],
        settings: _settings,
        providers: const [_provider],
      );
      expect(answer.citations, isNotEmpty);
      expect(answer.content, contains('[#1]'));
      expect(answer.aiError, isNotNull);
    });
  });

  group('Regenerating notes', () {
    late Directory dir;
    late LocalDatabase db;
    late AppState state;
    late _FakeModel model;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('voxbar_notes_');
      db = await LocalDatabase.open(
        customPath: p.join(dir.path, 'notes.db'),
        seedIfEmpty: false,
      );
      model = _FakeModel()..reply = (_, _) => _notesJson;
      state = AppState(
        db: db,
        aiRouter: AiRouterService(httpClient: MockClient(model.handle)),
        audioCapture: AudioCaptureService(),
        modelDownloader: ModelDownloadService(
          customModelsDir: p.join(dir.path, 'models'),
        ),
      );
      await state.initialize();
      await db.upsertSession(_session());
      await db.batchUpsertTurns([_turn(0, "Let's ship on Friday.")]);
      await state.meetings.load();
      await state.settingsController.upsertProvider(_provider);
      await state.settingsController.updateSettings(_settings);
    });

    tearDown(() async {
      state.dispose();
      await db.close();
      await deleteTempDir(dir);
    });

    test('notes the model could not write wait, and are written when it '
        'answers', () async {
      final meetings = state.meetings;
      model.down = true;
      await meetings.regenerateSessionSummary('sess_1');
      SessionSummary notes() => meetings.getSessionById('sess_1')!.summary!;
      expect(notes().cloudPending, isTrue);
      expect(notes().sections, isEmpty); // basic on-device notes

      // Still unreachable: the basic notes stay, still waiting.
      await meetings.writeWaitingCloudNotes();
      expect(notes().cloudPending, isTrue);

      model.down = false;
      await meetings.writeWaitingCloudNotes();
      expect(notes().cloudPending, isFalse);
      expect(notes().sections, isNotEmpty);

      // Written: nothing more to do.
      final asked = model.prompts.length;
      await meetings.writeWaitingCloudNotes();
      expect(model.prompts.length, asked);
    });

    test('keeps tags and worked-on items, replaces the rest', () async {
      final meetings = state.meetings;
      final tag = await meetings.createTopic(name: 'Launch');
      await meetings.toggleSessionTopic('sess_1', tag.id);

      await meetings.regenerateSessionSummary('sess_1');
      List<ActionItem> items() => state.tasks.actionItemsForSession('sess_1');
      expect(items().where((i) => i.kind == ActionItemKind.task), hasLength(2));
      expect(meetings.getSessionById('sess_1')!.topics, [tag.id]);
      expect(meetings.getSessionById('sess_1')!.summary!.sections, isNotEmpty);

      // The user finishes one task; the model then rewords the other.
      final review = items().firstWhere((i) => i.title == 'Review the docs');
      await state.tasks.toggleActionItemDone(review);
      model.reply = (_, _) => _notesJson.replaceAll(
        'Write release notes',
        'Draft the release notes',
      );
      await meetings.regenerateSessionSummary('sess_1');

      final tasks = items()
          .where((i) => i.kind == ActionItemKind.task)
          .map((i) => '${i.title}:${i.isDone}')
          .toList();
      expect(
        tasks,
        unorderedEquals([
          'Review the docs:true',
          'Draft the release notes:false',
        ]),
      );
      expect(
        items().where((i) => i.kind == ActionItemKind.decision),
        hasLength(1),
      );
      expect(meetings.getSessionById('sess_1')!.topics, [tag.id]);

      final md = meetings.buildShareMarkdown('sess_1');
      expect(md, contains('## Discussion'));
      expect(md, contains('## Open questions'));
      expect(md, contains('- [x] Review the docs (@Maya) — 2026-12-10'));
    });
  });
}
