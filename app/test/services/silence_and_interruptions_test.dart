import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

/// A recording goes on through silence (nothing pauses it), asks "Still
/// recording?" after a long quiet stretch and stops only much later; a call
/// taking the microphone is said and marked in the note.
void main() {
  group('Silence', () {
    test('asks once, then stops; speech, Keep and calls start over', () async {
      final capture = AudioCaptureService();
      final live = LiveTranscriptionService(audioCapture: capture);
      final alerts = <InactivityAlert>[];
      final sub = live.inactivityAlerts.listen(alerts.add);
      live.start(
        sessionId: 's',
        settings: const WorkspaceSettings(),
        providers: const [],
      );
      final t0 = DateTime.now();
      Future<void> at(int minutes) async {
        live.checkSilenceAt(t0.add(Duration(minutes: minutes)));
        await Future<void>.delayed(Duration.zero);
      }

      await at(29);
      expect(alerts, isEmpty);
      await at(31);
      await at(40);
      expect(alerts.where((a) => a.shouldRemind), hasLength(1));
      expect(alerts.any((a) => a.shouldAutoStop), isFalse);

      // Keep: the count starts again, and the next reminder comes later.
      live.keepRecording();
      alerts.clear();
      await at(29);
      expect(alerts, isEmpty);
      await at(61);
      expect(alerts.single.shouldAutoStop, isTrue);

      // A call holds the microphone: its quiet isn't counted.
      alerts.clear();
      live.micInterrupted = true;
      await at(200);
      expect(alerts, isEmpty);
      live.micInterrupted = false;

      // Off: never asks nor stops.
      await live.stop(flush: false);
      live.start(
        sessionId: 's2',
        settings: const WorkspaceSettings(
          silenceReminderMinutes: 0,
          silenceStopMinutes: 0,
        ),
        providers: const [],
      );
      alerts.clear();
      await at(600);
      expect(alerts, isEmpty);

      await sub.cancel();
      await live.stop(flush: false);
      await live.dispose();
      capture.dispose();
    });
  });

  group('Recording through silence and calls', () {
    late Directory dir;
    late LocalDatabase db;
    late AppState state;
    late AudioCaptureService capture;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('voxbar_silence_');
      db = await LocalDatabase.open(
        customPath: p.join(dir.path, 'silence.db'),
        seedIfEmpty: false,
      );
      capture = AudioCaptureService();
      state = AppState(
        db: db,
        aiRouter: AiRouterService(),
        audioCapture: capture,
        modelDownloader: ModelDownloadService(
          customModelsDir: p.join(dir.path, 'models'),
        ),
      );
      await state.initialize();
    });

    tearDown(() async {
      if (state.recording.activeLiveSessionId != null) {
        await state.recording.stopLiveSession();
      }
      state.dispose();
      await db.close();
      await deleteTempDir(dir);
    });

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('a long quiet stretch asks, Keep goes on, and only much later '
        'it stops', () async {
      final note = await state.recording.startNewMeetingNote(
        title: 'Workshop',
        startRecording: true,
      );
      final t0 = DateTime.now();
      state.liveTranscription.checkSilenceAt(
        t0.add(const Duration(minutes: 31)),
      );
      await settle();
      expect(state.live.notice.value?.kind, LiveNoticeKind.stillRecording);
      expect(state.live.notice.value?.minutes, 31);
      // Never paused: talk after the quiet is transcribed as it comes.
      expect(
        state.meetings.getSessionById(note.id)!.status,
        SessionStatus.recording,
      );

      state.recording.keepRecording();
      expect(state.live.notice.value, isNull);

      state.liveTranscription.checkSilenceAt(
        DateTime.now().add(const Duration(minutes: 61)),
      );
      await settle();
      expect(state.recording.activeLiveSessionId, isNull);
      expect(state.live.notice.value, isNull);
    });

    test(
      'a call taking the microphone is said and marked in the note',
      () async {
        final note = await state.recording.startNewMeetingNote(
          title: 'Client visit',
          startRecording: true,
        );
        capture.debugInterrupt(true);
        await settle();
        expect(state.live.notice.value?.kind, LiveNoticeKind.micInterrupted);
        expect(state.liveTranscription.micInterrupted, isTrue);

        capture.debugInterrupt(false);
        await settle();
        expect(state.live.notice.value, isNull);
        expect(state.liveTranscription.micInterrupted, isFalse);
        final markers = state.meetings.getSessionById(note.id)!.markers;
        expect(markers.single.kind, 'interruption');
        expect(markers.single.label, startsWith('Phone call'));
      },
    );
  });
}
