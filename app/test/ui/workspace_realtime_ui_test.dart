import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/device_kind.dart';
import 'package:voxbar/services/hardware_advisor_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';
import 'package:voxbar/ui/notes/notes_list_pane.dart';
import 'package:voxbar/ui/workspace/workspace_notepad_view.dart';

import '../support/temp_dir.dart';

class _FakeAudioCaptureService extends AudioCaptureService {
  final StreamController<AudioPcmFrame> _pcm =
      StreamController<AudioPcmFrame>.broadcast();

  @override
  Stream<AudioPcmFrame> get pcmFrames => _pcm.stream;

  void emitFrame(AudioPcmFrame frame) => _pcm.add(frame);

  @override
  void dispose() {
    unawaited(_pcm.close());
    super.dispose();
  }
}

/// Generates synthetic 16 kHz mono 16-bit PCM sine wave speech energy.
Uint8List _generateSpeechPcm({required int durationMs, double freqHz = 440}) {
  const sampleRate = 16000;
  final sampleCount = (sampleRate * durationMs) ~/ 1000;
  final data = ByteData(sampleCount * 2);
  for (var i = 0; i < sampleCount; i++) {
    final t = i / sampleRate;
    final sample = (math.sin(2 * math.pi * freqHz * t) * 14000).round();
    data.setInt16(i * 2, sample.clamp(-32768, 32767), Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  group('Real-time rolling interim transcription', () {
    AudioPcmFrame speech(int i, {int ms = 220}) => AudioPcmFrame(
      channel: AudioChannel.mic,
      sampleRate: 16000,
      pcm16: _generateSpeechPcm(durationMs: ms),
      rms: 0.42,
      timestampMs: i * 220,
    );
    AudioPcmFrame silence(int i) => AudioPcmFrame(
      channel: AudioChannel.mic,
      sampleRate: 16000,
      pcm16: Uint8List(220 * 32),
      rms: 0,
      timestampMs: i * 220,
    );

    ({LiveTranscriptionService service, List<int> calls}) newService() {
      final calls = <int>[];
      final mockHttp = MockClient((request) async {
        calls.add(calls.length + 1);
        return http.Response(
          jsonEncode({'text': 'Live words call ${calls.length}'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final capture = _FakeAudioCaptureService();
      addTearDown(capture.dispose);
      final service = LiveTranscriptionService(
        audioCapture: capture,
        httpClient: mockHttp,
      );
      service.start(
        sessionId: 'sess_realtime_test',
        settings: const WorkspaceSettings(
          sttBackendMode: 'custom',
          cloudSttEndpoint: 'http://127.0.0.1:8080/v1/audio/transcriptions',
        ),
        providers: const [],
      );
      return (service: service, calls: calls);
    }

    test(
      'a short pause shows the words so far while the speaker goes on',
      () async {
        final (:service, :calls) = newService();
        final capture = service.audioCapture as _FakeAudioCaptureService;
        final partials = <LivePartialTranscript>[];
        final finals = <TranscriptTurn>[];
        final subPartial = service.partialTranscripts.listen(partials.add);
        final subTurns = service.finalTurns.listen(finals.add);

        // 1.1 s of speech, then a pause starts: decoding begins at once.
        for (var i = 0; i < 5; i++) {
          capture.emitFrame(speech(i));
        }
        capture.emitFrame(silence(5));
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(calls, hasLength(1));

        // The speaker goes on: the early text is the caption.
        capture.emitFrame(speech(6));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        final interim = partials.where((e) => e.isInterimResult).toList();
        expect(interim, isNotEmpty);
        expect(interim.last.text, 'Live words call 1');
        expect(finals, isEmpty);

        // Stopping decodes the whole segment, which has more speech now.
        await service.stop(flush: true);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(finals.single.text, 'Live words call 2');

        await subPartial.cancel();
        await subTurns.cancel();
        await service.dispose();
      },
    );

    test('a pause that holds takes the early decode as the text', () async {
      final (:service, :calls) = newService();
      final capture = service.audioCapture as _FakeAudioCaptureService;
      final finals = <TranscriptTurn>[];
      final sub = service.finalTurns.listen(finals.add);

      for (var i = 0; i < 5; i++) {
        capture.emitFrame(speech(i));
      }
      // Silence until the pause ends the segment.
      for (var i = 5; i < 12; i++) {
        capture.emitFrame(silence(i));
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(finals.single.text, 'Live words call 1');
      // Decoded once, when the pause began.
      expect(calls, hasLength(1));

      await sub.cancel();
      await service.stop(flush: false);
      await service.dispose();
    });

    test(
      'runs HardwareAdvisorService CPU benchmark in worker isolate',
      () async {
        final advisor = HardwareAdvisorService();
        final result = await advisor.runBenchmark(benchmarkIterations: 40000);
        expect(result.cpuCores, greaterThanOrEqualTo(1));
        expect(result.cpuScoreOpsPerSec, greaterThan(0));
        expect(result.recommendedAsrId, isNotEmpty);
      },
    );
  });

  group('Workspace minimalist UI & live caption reactivity', () {
    late Directory tempDir;
    late LocalDatabase db;
    late AppState state;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_workspace_ui_');
      db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'workspace.db'),
        seedIfEmpty: true,
      );
      state = AppState(
        db: db,
        aiRouter: AiRouterService(),
        audioCapture: AudioCaptureService(),
        modelDownloader: ModelDownloadService(
          customModelsDir: p.join(tempDir.path, 'models'),
        ),
      );
      await state.initialize();
    });

    tearDown(() async {
      state.dispose();
      await db.close();
      if (await tempDir.exists()) {
        await deleteTempDir(tempDir);
      }
    });

    testWidgets(
      'live.partial renders spoken interim captions immediately in notepad',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        // Start a fresh note and recording.
        late SessionRecord note;
        await tester.runAsync(() async {
          note = await state.recording.startNewMeetingNote(
            title: 'Product Sync',
            startRecording: true,
          );
        });
        await tester.pumpAndSettle();

        expect(find.byType(WorkspaceNotepadView), findsOneWidget);
        expect(find.text('Live transcript'), findsOneWidget);

        // Simulate a real-time rolling interim transcript update from ASR.
        state.live.partial.value = const LivePartialTranscript(
          channel: AudioChannel.mic,
          speakerLabel: 'You',
          text: 'We should ship the Windows fix today',
          rms: 0.42,
          durationMs: 1400,
          isActive: true,
          isInterimResult: true,
        );
        await tester.pump();

        expect(
          find.text('We should ship the Windows fix today'),
          findsOneWidget,
        );

        // Edit raw notes and enhance into a structured meeting summary.
        await tester.runAsync(() async {
          await state.meetings.updateSessionLiveNotes(
            note.id,
            '- Ship Windows WASAPI fix\n- Verify real-time captions',
          );
          await state.recording.stopLiveSession();
          await state.meetings.regenerateSessionSummary(note.id);
        });
        await tester.pumpAndSettle();

        // Switch to the AI notes tab and verify structured summary exists cleanly.
        await tester.tap(find.text('AI notes'));
        await tester.pumpAndSettle();
        expect(state.meetings.getSessionById(note.id)?.summary, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'mobile 390x844 navigates between feed and notepad without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        expect(find.byType(NotesListPane), findsOneWidget);
        expect(find.byType(WorkspaceNotepadView), findsNothing);

        // Tap "New note" without a configured STT model -> opens ModelSetupSheet prompt.
        await tester.tap(find.text('New note'));
        await tester.pumpAndSettle();
        expect(find.text('Start note anyway'), findsOneWidget);

        // Continue anyway -> creates the note and navigates to the mobile notepad.
        await tester.ensureVisible(find.text('Start note anyway'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Start note anyway'));
        // Allow real SQLite + filesystem + MethodChannel hops to complete.
        for (
          var i = 0;
          i < 8 && find.byType(WorkspaceNotepadView).evaluate().isEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
        }
        // Recording pulse animation repeats continuously, so pump instead of pumpAndSettle.
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(WorkspaceNotepadView), findsOneWidget);
        expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);

        // Stop live recording if started, then navigate back to feed.
        if (state.recording.activeLiveSessionId != null) {
          await tester.runAsync(() => state.recording.stopLiveSession());
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(NotesListPane), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('the transcript view keeps unchanged turns as they were', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final note = state.meetings.sessions.firstWhere(
        (s) => state.meetings.turnsForSession(s.id).isNotEmpty,
      );
      final turn = state.meetings.turnsForSession(note.id).first;
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();
      state.shell.openNote(note.id);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.subject_rounded).first);
      await tester.pumpAndSettle();

      final card = find.byKey(ValueKey(turn.id));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text(turn.text)),
        findsOneWidget,
      );
      // Anything else that rebuilds the note reuses the turn's card.
      final before = tester.widget(card);
      await tester.runAsync(
        () => state.settingsController.updateSettings(
          state.settings.copyWith(lowPowerMode: !state.settings.lowPowerMode),
        ),
      );
      await tester.pumpAndSettle();
      expect(identical(tester.widget(card), before), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('large text on a phone: the main pages lay out', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      DeviceKind.debugIsPhone = true;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(() => DeviceKind.debugIsPhone = null);

      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();
      expect(find.byType(NotesListPane), findsOneWidget);
      expect(tester.takeException(), isNull);

      // A note with its transcript.
      state.shell.openNote(state.meetings.sessions.first.id);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      for (final page in [
        AppDestination.tasks,
        AppDestination.calendar,
        AppDestination.ask,
        AppDestination.memory,
        AppDestination.settings,
      ]) {
        state.shell.goTo(page);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: page.name);
      }
    });
  });
}
