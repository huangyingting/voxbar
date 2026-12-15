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
import 'package:voxbar/ui/workspace/interrupted_recording_dialog.dart';

import '../support/temp_dir.dart';

/// After a crash or a quit mid-recording, the dialog shows the cut-off note
/// and each choice does what it says.
void main() {
  late Directory dir;
  late LocalDatabase db;
  late AppState state;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_recovery_ui_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'recovery.db'),
      seedIfEmpty: false,
    );
    await db.upsertSession(
      SessionRecord(
        id: 'sess_cut',
        title: 'Design review',
        templateId: 'meeting',
        status: SessionStatus.recording,
        audioMode: AudioSourceMode.microphone,
        createdAt: DateTime.now(),
        durationSeconds: 754,
      ),
    );
    await db.batchUpsertTurns([
      const TranscriptTurn(
        id: 't1',
        sessionId: 'sess_cut',
        speakerId: 'sp_you',
        speakerName: 'You',
        startSeconds: 0,
        endSeconds: 6,
        text: 'Let us ship the beta next week.',
      ),
    ]);
    state = AppState(
      db: db,
      aiRouter: AiRouterService(),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, 'models'),
      ),
    );
    await state.initialize();
    for (var i = 0; i < 50 && state.recording.pendingRecoveries.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });

  tearDown(() async {
    state.dispose();
    await db.close();
    await deleteTempDir(dir);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: VoxbarTheme.build(Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButtonLike(
                onTap: () => InterruptedRecordingDialog.show(
                  context,
                  state,
                  state.recording.pendingRecoveries.first,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextButtonLike));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> choose(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('shows the note where it was cut off', (tester) async {
    await open(tester);
    expect(
      find.textContaining('Design review', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('Let us ship the beta'), findsOneWidget);
    expect(find.text('Continue recording'), findsOneWidget);
  });

  testWidgets('"Keep for later" closes the note and the dialog', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, 'Keep for later');
    expect(state.recording.pendingRecoveries, isEmpty);
    expect(find.byType(InterruptedRecordingDialog), findsNothing);
    expect(state.meetings.turnsForSession('sess_cut'), hasLength(1));
  });

  testWidgets('"Decide later" leaves it for the next launch', (tester) async {
    await open(tester);
    await choose(tester, 'Decide later');
    expect(state.recording.pendingRecoveries, isEmpty);
    expect(find.byType(InterruptedRecordingDialog), findsNothing);
    final left = await tester.runAsync(db.listRecoverableSessions);
    expect(left, isNotEmpty);
  });
}

/// A plain tappable box (the design lint keeps Material buttons out of
/// the app; tests don't need one either).
class TextButtonLike extends StatelessWidget {
  const TextButtonLike({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: const SizedBox(width: 80, height: 40, child: Text('open')),
  );
}
