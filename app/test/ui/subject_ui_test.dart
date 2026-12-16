import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';
import 'package:voxbar/theme/voxbar_theme.dart';
import 'package:voxbar/ui/notes/note_outputs.dart';
import 'package:voxbar/ui/notes/subject_page.dart';

import '../support/temp_dir.dart';

SessionSummary _summary({SubjectRef? subject}) => SessionSummary(
  overview: 'Acme wants a pilot of 20 seats.',
  decisions: const ['Run a pilot'],
  topics: const ['Pilot'],
  templateName: '',
  generatedBy: 'Test',
  updatedAt: DateTime(2026, 12, 7),
  keyFacts: const [KeyFact(text: r'Budget is $40k', seconds: 75)],
  suggestedOutputs: const [
    SuggestedOutput(skillId: 'out_crm_update', reason: 'A deal moved'),
    SuggestedOutput(skillId: 'skill_followup_email'),
  ],
  subject: subject,
);

void main() {
  late Directory dir;
  late LocalDatabase db;
  late AppState state;
  late Project acme;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_subject_ui_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'ui.db'),
      seedIfEmpty: false,
    );
    state = AppState(
      db: db,
      aiRouter: AiRouterService(),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, 'models'),
      ),
    );
    await state.initialize();
    acme = await state.meetings.createProject(
      name: 'Acme Corporation International Holdings',
      kind: SubjectKind.customer,
    );
    await state.meetings.saveProject(
      acme.copyWith(
        state: 'Pilot agreed; pricing due Friday. Legal review next week.',
        stateHighlights: [r'Budget $40k', 'Pilot of 20 seats'],
        stateUpdatedAt: DateTime(2026, 12, 8),
      ),
    );
    for (final (i, id) in ['s1', 's2'].indexed) {
      await db.upsertSession(
        SessionRecord(
          id: id,
          title: 'Pricing call $i with a rather long meeting title',
          templateId: '',
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.microphone,
          createdAt: DateTime(2026, 12, 1 + i),
          durationSeconds: 1800,
          projectId: i == 0 ? acme.id : null,
          summary: _summary(
            subject: i == 0
                ? null
                : const SubjectRef(name: 'Globex', kind: SubjectKind.customer),
          ),
          speakers: const [
            SessionSpeaker(id: 'sp_jo', name: 'Jo Lee', colorHex: '#2563EB'),
          ],
        ),
      );
    }
    await state.meetings.load();
    await state.tasks.addActionItem(
      kind: ActionItemKind.task,
      title: 'Send pricing to Jo before the pilot starts',
      sessionId: 's1',
    );
  });

  tearDown(() async {
    state.dispose();
    await db.close();
    await deleteTempDir(dir);
  });

  Widget app(Widget child, {double scale = 1}) => MaterialApp(
    theme: VoxbarTheme.build(Brightness.light),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child,
      ),
    ),
  );

  testWidgets('the subject page fits a phone with large text', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      app(SubjectPage(state: state, projectId: acme.id), scale: 1.6),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Pilot agreed'), findsOneWidget);
    expect(find.text(r'Budget $40k'), findsOneWidget);
    expect(find.text('Customer history'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('TIMELINE'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Send pricing to Jo'), findsOneWidget);
    expect(find.text('Jo Lee'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a note offers its subject, next outputs, facts and brief', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ran = <String>[];
    final s1 = state.meetings.getSessionById('s1')!;
    final s2 = state.meetings.getSessionById('s2')!;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              NoteSubjectChip(state: state, session: s1),
              NoteSubjectChip(state: state, session: s2),
              NextOutputsStrip(
                state: state,
                session: s1,
                onRun: ran.add,
                onMore: () {},
              ),
              KeyFactsList(
                state: state,
                session: s1,
                facts: s1.summary!.keyFacts,
              ),
              const PrepBriefCard(markdown: '## Brief\n- Bring the pricing'),
            ],
          ),
        ),
        scale: 1.4,
      ),
    );
    await tester.pumpAndSettle();

    // In its customer already: the chip names it.
    expect(find.textContaining('Acme Corporation'), findsOneWidget);
    // Not in one yet: the notes' subject is offered.
    expect(
      find.text('New customer: "Globex"? Keep its meetings together.'),
      findsOneWidget,
    );
    expect(find.text('01:15'), findsOneWidget);

    await tester.tap(find.text('CRM update'));
    expect(ran, ['out_crm_update']);
    expect(find.text('Follow-up email'), findsOneWidget);

    expect(find.text('Bring the pricing'), findsNothing);
    await tester.tap(find.text('Brief for this meeting'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bring the pricing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
