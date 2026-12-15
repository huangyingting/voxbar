@Tags(['eval'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_capabilities.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/flashcards.dart';
import 'package:voxbar/services/meeting_docs.dart';

/// The app's AI capabilities through a running VoxBar Cloud server and a
/// real model, with an account whose plan includes briefs. Opt in:
///
///   flutter test test/cloud_capabilities_live_test.dart \
///     --dart-define VOXBAR_CLOUD_LIVE_URL=http://127.0.0.1:8099 \
///     --dart-define VOXBAR_CLOUD_LIVE_TOKEN=ACCESS_TOKEN
class _Session implements CloudSession {
  _Session(this.token);
  final String token;
  final errors = <String>[];

  @override
  Future<String?> accessToken() async => token;

  @override
  void onCloudError(int status, String code) => errors.add('$status $code');
}

TranscriptTurn _turn(int i, String speaker, String text) => TranscriptTurn(
  id: 't$i',
  sessionId: 'live',
  speakerId: 'sp_$speaker',
  speakerName: speaker,
  startSeconds: i * 20,
  endSeconds: i * 20 + 15,
  text: text,
);

void main() {
  const env = bool.hasEnvironment('VOXBAR_CLOUD_LIVE_URL');
  final url = const String.fromEnvironment('VOXBAR_CLOUD_LIVE_URL');
  final token = const String.fromEnvironment('VOXBAR_CLOUD_LIVE_TOKEN');
  final skip = env && token.isNotEmpty
      ? null
      : 'set --dart-define VOXBAR_CLOUD_LIVE_URL and VOXBAR_CLOUD_LIVE_TOKEN';

  final provider = AppCatalogs.voxbarCloudProvider.copyWith(baseUrl: url);
  const settings = WorkspaceSettings(privateAiMode: false);
  late AiRouterService router;
  late _Session cloud;

  setUp(() {
    cloud = _Session(token);
    router = AiRouterService(httpClient: http.Client())..cloud = cloud;
  });

  final session = SessionRecord(
    id: 'live',
    title: 'Acme pricing call',
    templateId: '',
    status: SessionStatus.completed,
    audioMode: AudioSourceMode.micAndSystem,
    createdAt: DateTime(2026, 12, 10, 15),
    durationSeconds: 1500,
    privateAiOnly: false,
  );
  final turns = [
    _turn(0, 'Jo', 'Thanks for the demo. We have budget of 40,000 dollars.'),
    _turn(1, 'Me', 'Great. A pilot with 20 seats could start in January.'),
    _turn(2, 'Jo', 'Our CFO Dana signs off. We also look at Globex.'),
    _turn(3, 'Me', 'I will send pricing by Friday, December 12.'),
    _turn(4, 'Jo', 'Security review is our main concern.'),
  ];

  test(
    'notes, an output, a state and a brief',
    () async {
      final notes = await router.summarizeSession(
        session: session,
        turns: turns,
        template: AppCatalogs.adaptiveFormat,
        settings: settings,
        providers: [provider],
        outputs: [
          for (final o in AiCapabilities.outputs)
            if (o.scope == 'meeting')
              OutputRefJson(id: o.id, name: o.name, description: o.description),
        ],
        subjects: const [SubjectRefJson(name: 'Acme', kind: 'customer')],
      );
      expect(cloud.errors, isEmpty);
      final summary = notes.summary;
      expect(summary.generatedBy, 'VoxBar Cloud');
      expect(summary.overview, isNotEmpty);
      expect(summary.sections, isNotEmpty);
      expect(summary.keyFacts, isNotEmpty);
      expect(summary.subject?.name, 'Acme');
      expect(summary.suggestedOutputs, isNotEmpty);
      expect(
        notes.extractedItems.where((i) => i.kind == ActionItemKind.task),
        isNotEmpty,
      );

      final done = session.copyWith(summary: summary);
      final cards = await router.runOutput(
        request: OutputRequest(
          id: 'out_flashcards',
          language: 'auto',
          meetings: [MeetingDocs.of(done, turns: turns, withTranscript: true)],
        ),
        settings: settings,
        providers: [provider],
      );
      expect(cards.error, isNull);
      expect(Flashcards.parse(cards.text!), isNotEmpty);

      final state = await router.subjectState(
        request: SubjectStateRequest(
          subject: const SubjectRefJson(name: 'Acme', kind: 'customer'),
          language: 'auto',
          meetings: [MeetingDocs.of(done)],
        ),
        settings: settings,
        providers: [provider],
      );
      expect(state?.state, isNotEmpty);

      final brief = await router.prepBrief(
        request: PrepBriefRequest(
          title: 'Acme follow-up',
          startsAt: '2026-12-15 10:00',
          attendees: const ['Jo', 'Dana'],
          language: 'auto',
          subject: const SubjectRefJson(name: 'Acme', kind: 'customer'),
          state: state!.state,
          meetings: [MeetingDocs.of(done)],
        ),
        settings: settings,
        providers: [provider],
      );
      expect(brief, isNotEmpty);
      // ignore: avoid_print
      print(
        '--- notes\n${summary.toMarkdown()}\n--- flashcards\n${cards.text}\n'
        '--- state\n${state.state}\n--- brief\n$brief',
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
