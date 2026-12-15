import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalDatabase db;
  late AppState state;

  Future<void> openApp() async {
    state = AppState(
      db: db,
      aiRouter: AiRouterService(),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, 'models'),
      ),
    );
    await state.initialize();
    // Interrupted recordings are settled in the background after start.
    for (var i = 0; i < 50 && state.recording.pendingRecoveries.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_recovery_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'recovery.db'),
      seedIfEmpty: false,
    );
    // The app quit while this note was recording.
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
    await openApp();
  });

  tearDown(() async {
    state.dispose();
    await db.close();
    await deleteTempDir(dir);
  });

  test('a recording cut off by a quit is kept and offered for recovery', () {
    expect(state.recording.pendingRecoveries.map((c) => c.sessionId), [
      'sess_cut',
    ]);
    final session = state.meetings.getSessionById('sess_cut')!;
    // Not shown as a live recording any more.
    expect(session.status, SessionStatus.completed);
    expect(state.recording.activeLiveSessionId, isNull);
  });

  test('"Decide later" asks again on the next launch', () async {
    state.recording.deferInterruptedSession('sess_cut');
    expect(state.recording.pendingRecoveries, isEmpty);
    state.dispose();
    await openApp();
    expect(state.recording.pendingRecoveries, hasLength(1));
  });

  test('"Keep for later" closes the note with its transcript', () async {
    await state.recording.finishInterruptedSession(
      'sess_cut',
      summarize: false,
    );
    expect(state.recording.pendingRecoveries, isEmpty);
    expect(await db.listRecoverableSessions(), isEmpty);
    expect(state.meetings.turnsForSession('sess_cut'), hasLength(1));
  });
}
