import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/export_service.dart';
import 'package:voxbar/services/glossary_service.dart';
import 'package:voxbar/services/meeting_detector_service.dart';
import 'package:voxbar/services/meeting_reminder_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/services/wav_waveform_service.dart';
import 'package:voxbar/state/app_state.dart';

/// Generates a valid mono PCM16 RIFF/WAVE buffer with a 440Hz tone burst in the
/// middle half and near-silence at the edges so peak extraction & clipping can
/// be verified deterministically.
Uint8List _buildTestPcm16Wav({
  int sampleRate = 16000,
  double durationSeconds = 2.0,
}) {
  final totalSamples = (sampleRate * durationSeconds).round();
  final dataSize = totalSamples * 2;
  final bytes = Uint8List(44 + dataSize);
  final bd = ByteData.sublistView(bytes);

  // RIFF header
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bd.setUint32(4, 36 + dataSize, Endian.little);
  bytes.setRange(8, 12, 'WAVE'.codeUnits);
  // fmt chunk
  bytes.setRange(12, 16, 'fmt '.codeUnits);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little); // PCM
  bd.setUint16(22, 1, Endian.little); // mono
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * 2, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  // data chunk
  bytes.setRange(36, 40, 'data'.codeUnits);
  bd.setUint32(40, dataSize, Endian.little);

  final startLoud = totalSamples ~/ 4;
  final endLoud = (totalSamples * 3) ~/ 4;
  for (var i = 0; i < totalSamples; i++) {
    final amp = (i >= startLoud && i < endLoud) ? 24000.0 : 400.0;
    final sample = (sin(2 * pi * 440.0 * i / sampleRate) * amp).round();
    bd.setInt16(44 + i * 2, sample.clamp(-32768, 32767), Endian.little);
  }
  return bytes;
}

Future<(AppState, Directory)> _createTestState({
  MeetingDetectorService? meetingDetector,
}) async {
  final tmpDir = await Directory.systemTemp.createTemp('voxbar_v7_test_');
  final dbPath = p.join(tmpDir.path, 'voxbar.db');
  final db = await LocalDatabase.open(customPath: dbPath);
  final state = AppState(
    db: db,
    modelDownloader: ModelDownloadService(
      customModelsDir: p.join(tmpDir.path, 'models'),
    ),
    meetingDetector:
        meetingDetector ??
        MeetingDetectorService(
          micUsersLister: () async => const [],
          playbackAppsLister: () async => const [],
        ),
  );
  await state.initialize();
  return (state, tmpDir);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('v7 Track 3: GlossaryService', () {
    test('applies CJK and word-boundary ASCII replacements longest-first without cascading', () {
      final rules = <String, String>{
        '非书': '飞书',
        'k8s': 'Kubernetes',
        'grpc': 'gRPC',
        'vox': 'VoxBar',
        'vox bar': 'VoxBar Studio',
      };
      final output = GlossaryService.applyReplacements(
        '我们在非书上讨论 k8s 和 grpc 部署，vox bar 比 vox 和 voxbox 都好用。',
        rules,
      );
      expect(output, contains('飞书'));
      expect(output, contains('Kubernetes'));
      expect(output, contains('gRPC'));
      expect(output, contains('VoxBar Studio'));
      expect(output, contains('比 VoxBar'));
      // Word boundary protects substrings inside larger ASCII words.
      expect(output, contains('voxbox'));
    });

    test('parses and formats bulk glossary text across common separators', () {
      const raw = '''
# Comment line
// Another comment
非书 -> 飞书
k8s => Kubernetes
grpc = gRPC
腾训会议，腾讯会议
ignored line without separator
''';
      final parsed = GlossaryService.parseBulkText(raw);
      expect(parsed['非书'], equals('飞书'));
      expect(parsed['k8s'], equals('Kubernetes'));
      expect(parsed['grpc'], equals('gRPC'));
      expect(parsed['腾训会议'], equals('腾讯会议'));
      expect(parsed.length, equals(4));

      final formatted = GlossaryService.formatBulkText(parsed);
      expect(formatted, contains('k8s -> Kubernetes'));
      expect(formatted, contains('非书 -> 飞书'));
    });
  });

  group('v7 Track 4: WavWaveformService', () {
    test('extracts real PCM16 peak envelope', () async {
      final tmpDir = await Directory.systemTemp.createTemp('voxbar_wav_test_');
      try {
        final wavBytes = _buildTestPcm16Wav(durationSeconds: 2.0);
        final srcPath = p.join(tmpDir.path, 'meeting.wav');
        await File(srcPath).writeAsBytes(wavBytes);

        final env = await WavWaveformService.extractEnvelope(
          srcPath,
          bucketCount: 32,
        );
        expect(env, isNotNull);
        expect(env!.isRealAudio, isTrue);
        expect(env.peaks.length, equals(32));
        expect(env.durationSeconds, closeTo(2.0, 0.01));
        expect(env.sampleRate, equals(16000));
        expect(env.channels, equals(1));
        // Middle buckets should be noticeably louder than quiet edge buckets.
        expect(env.peaks[16], greaterThan(env.peaks[0] * 3));
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    test('builds deterministic synthetic envelope when WAV file is absent', () {
      final turns = [
        const TranscriptTurn(
          id: 't1',
          sessionId: 's1',
          speakerId: 'sp1',
          speakerName: 'Alice',
          startSeconds: 5,
          endSeconds: 25,
          text: 'Hello everyone, let us review the Q2 launch milestones.',
        ),
      ];
      final env = WavWaveformService.syntheticEnvelopeForTurns(
        turns,
        60,
        bucketCount: 48,
      );
      expect(env.isRealAudio, isFalse);
      expect(env.peaks.length, equals(48));
      expect(env.peaks.every((p) => p >= 0.0 && p <= 1.0), isTrue);
    });
  });

  group('v7 Track 5: ExportService', () {
    test('exports a Mermaid mindmap and a task CSV', () {
      final now = DateTime(2026, 4, 15, 14, 0);
      final session = SessionRecord(
        id: 'sess-analytics',
        title: 'Q2 Product Review',
        templateId: 'general',
        status: SessionStatus.completed,
        createdAt: now,
        durationSeconds: 180,
        audioMode: AudioSourceMode.micAndSystem,
        topics: const ['Launch', 'Mobile'],
        speakers: const [
          SessionSpeaker(id: 'sp1', name: 'Alice', colorHex: '#D98A1C'),
          SessionSpeaker(id: 'sp2', name: 'Bob', colorHex: '#2563EB'),
        ],
        summary: SessionSummary(
          overview: 'Aligned on Q2 mobile release.',
          takeaways: const ['Ship Chinese pocket UX'],
          decisions: const ['Approve Cohere 2.0 Nano beta'],
          topics: const ['Launch', 'Mobile'],
          templateName: 'General',
          generatedBy: 'test',
          updatedAt: now,
        ),
      );
      final turns = [
        const TranscriptTurn(
          id: 't1',
          sessionId: 'sess-analytics',
          speakerId: 'sp1',
          speakerName: 'Alice',
          startSeconds: 0,
          endSeconds: 60,
          text: '我们今天同步一下移动端的发布节奏，请问测试通过了吗？',
        ),
        const TranscriptTurn(
          id: 't2',
          sessionId: 'sess-analytics',
          speakerId: 'sp2',
          speakerName: 'Bob',
          startSeconds: 60,
          endSeconds: 120,
          text: 'Yes, all ninety-eight Flutter checks are green on Android and Windows.',
        ),
      ];
      final tasks = [
        ActionItem(
          id: 'a1',
          sessionId: 'sess-analytics',
          title: 'Publish release notes',
          kind: ActionItemKind.task,
          status: ActionItemStatus.done,
          owner: 'Alice',
          createdAt: now,
        ),
        ActionItem(
          id: 'a2',
          sessionId: 'sess-analytics',
          title: 'Verify iOS offline bundle',
          kind: ActionItemKind.decision,
          status: ActionItemStatus.open,
          owner: 'Bob',
          createdAt: now,
        ),
      ];

      // Mermaid mindmap & CSV export
      final mermaid = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: tasks,
        format: ExportFormat.mermaidMindmap,
      );
      expect(mermaid, startsWith('mindmap'));
      expect(mermaid, contains('Q2 Product Review'));
      expect(mermaid, contains('Approve Cohere 2.0 Nano beta'));

      final csv = ExportService.exportTasksCsv(tasks, const []);
      expect(csv, contains('Title,Status,Column,Priority'));
      expect(csv, contains('Publish release notes'));
      expect(csv, contains('Verify iOS offline bundle'));
    });
  });

  group('Call detection', () {
    test('a meeting app using the microphone is a call; VoxBar is not', () {
      final calls = MeetingDetectorService.matchMicUsers([
        'C:#Users#Clark#AppData#Local#Programs#VoxBar#voxbar.exe',
        'C:#Users#Clark#AppData#Roaming#Zoom#bin#Zoom.exe',
        'MSTeams_8wekyb3d8bbwe',
        'C:#Program Files#Google#Chrome#Application#chrome.exe',
        // A folder or user name is not the app.
        'C:#Users#slack#Tools#recorder.exe',
      ]);
      // Meeting apps come before a browser.
      expect(calls.map((c) => c.appId), ['zoom', 'teams', 'browser']);
      expect(
        MeetingDetectorService.matchMicUsers(['voxbar', 'obs64.exe']),
        isEmpty,
      );
    });

    test('reads the Windows microphone consent store', () async {
      // CI machines have no call on: the query must run and find none.
      final calls = await MeetingDetectorService().detectActiveMeetings();
      expect(calls, isA<List<DetectedMeetingApp>>());
    }, skip: !Platform.isWindows);

    test('reads PulseAudio / PipeWire recording streams', () {
      const pactl = '''
Source Output #41
	Driver: protocol-native.c
	Corked: no
	Properties:
		application.name = "ZOOM VoiceEngine"
		application.process.binary = "zoom"
Source Output #42
	Corked: yes
	Properties:
		application.name = "Firefox"
		application.process.binary = "firefox"
''';
      final users = MeetingDetectorService.parsePactlStreams(pactl);
      expect(users, ['zoom|ZOOM VoiceEngine']);
      expect(MeetingDetectorService.matchMicUsers(users).single.appId, 'zoom');
      const sinks = '''
Sink Input #7
	Corked: no
	Properties:
		application.name = "Microsoft Teams"
		application.process.binary = "teams-for-linux"
''';
      expect(MeetingDetectorService.parsePactlStreams(sinks), [
        'teams-for-linux|Microsoft Teams',
      ]);
    });

    test('muted or listening in: the call audio counts', () async {
      var playing = <String>[];
      final (state, tmpDir) = await _createTestState(
        meetingDetector: MeetingDetectorService(
          micUsersLister: () async => const [],
          playbackAppsLister: () async => playing,
        ),
      );
      try {
        final recording = state.recording;
        await recording.setMeetingDetectorEnabled(true);
        // Waits for the startup check, which sees no call.
        await recording.pollMeetingDetectorNow();

        // Teams plays the call while your microphone is off: a call, once
        // it lasts a little longer than with the microphone.
        playing = ['ms-teams.exe'];
        await recording.pollMeetingDetectorNow();
        expect(await recording.pollMeetingDetectorNow(), isNull);
        final call = await recording.pollMeetingDetectorNow();
        expect(call?.appId, 'teams');
        expect(call?.usingMic, isFalse);

        // A browser or WeChat making sound is a video or a voice message…
        playing = ['chrome.exe', 'WeChat.exe'];
        for (var i = 0; i < 4; i++) {
          await recording.pollMeetingDetectorNow();
        }
        expect(recording.detectedMeetingApp, isNull);

        // …but a browser during a calendar meeting with a join link is the
        // web meeting.
        await state.calendar.addCalendarEvent(
          title: 'Design review',
          startsAt: DateTime.now().subtract(const Duration(minutes: 1)),
          endsAt: DateTime.now().add(const Duration(minutes: 30)),
          meetingUrl: 'https://meet.google.com/abc-defg-hij',
        );
        for (var i = 0; i < 3; i++) {
          await recording.pollMeetingDetectorNow();
        }
        expect(recording.detectedMeetingApp?.appId, 'browser');
        expect(recording.detectedMeetingEvent?.title, 'Design review');
      } finally {
        state.dispose();
        // Windows keeps an open database file locked.
        await state.db.close();
        await tmpDir.delete(recursive: true);
      }
    });

    test('recording a detected call stops after the call ends', () async {
      var micUsers = <String>[];
      final (state, tmpDir) = await _createTestState(
        meetingDetector: MeetingDetectorService(
          micUsersLister: () async => micUsers,
          playbackAppsLister: () async => const [],
        ),
      );
      try {
        final recording = state.recording;
        await recording.setMeetingDetectorEnabled(true);
        // Waits for the startup check, which sees no call.
        await recording.pollMeetingDetectorNow();
        micUsers = ['C:#Program Files#Zoom#bin#Zoom.exe'];
        await recording.pollMeetingDetectorNow();
        await recording.pollMeetingDetectorNow();
        final session = await recording.startMeetingNoteForDetectedCall();
        expect(session, isNotNull);
        expect(recording.activeLiveSessionId, session!.id);
        expect(
          state.meetings.getSessionById(session.id)!.audioMode,
          recording.audioCapture.capability.supportsSystemAudio
              ? AudioSourceMode.micAndSystem
              : isNotNull,
        );

        // A short gap (reconnecting) does not stop it; a minute does.
        micUsers = [];
        for (var i = 0; i < 3; i++) {
          await recording.pollMeetingDetectorNow();
        }
        micUsers = ['C:#Program Files#Zoom#bin#Zoom.exe'];
        await recording.pollMeetingDetectorNow();
        expect(recording.activeLiveSessionId, session.id);
        micUsers = [];
        for (var i = 0; i < 6; i++) {
          await recording.pollMeetingDetectorNow();
        }
        expect(recording.activeLiveSessionId, isNull);
      } finally {
        state.dispose();
        // Windows keeps an open database file locked.
        await state.db.close();
        await tmpDir.delete(recursive: true);
      }
    });

    test(
      'prompts once a call lasts, again after it ends, and finds its event',
      () async {
        var micUsers = <String>[];
        final (state, tmpDir) = await _createTestState(
          meetingDetector: MeetingDetectorService(
            micUsersLister: () async => micUsers,
          ),
        );
        try {
          final recording = state.recording;
          await recording.setMeetingDetectorEnabled(true);
          // Before the call: this waits for the startup check, so the
          // checks below are the first ones that see the call.
          await recording.pollMeetingDetectorNow();
          micUsers = ['MSTeams_8wekyb3d8bbwe'];
          // One check is not a call yet (a device test, a voice message).
          expect(await recording.pollMeetingDetectorNow(), isNull);
          expect((await recording.pollMeetingDetectorNow())?.appId, 'teams');

          await state.calendar.addCalendarEvent(
            title: 'Weekly sync',
            startsAt: DateTime.now().subtract(const Duration(minutes: 3)),
            endsAt: DateTime.now().add(const Duration(minutes: 27)),
            meetingUrl: 'https://teams.microsoft.com/l/meetup-join/abc',
          );
          expect(recording.detectedMeetingEvent?.title, 'Weekly sync');

          // Dismissed: quiet for the rest of this call…
          recording.dismissDetectedMeeting();
          await recording.pollMeetingDetectorNow();
          expect(recording.detectedMeetingApp, isNull);
          // …and the call ending clears it.
          micUsers = [];
          await recording.pollMeetingDetectorNow();
          // The next call prompts again.
          micUsers = ['MSTeams_8wekyb3d8bbwe'];
          await recording.pollMeetingDetectorNow();
          expect((await recording.pollMeetingDetectorNow())?.appId, 'teams');
        } finally {
          state.dispose();
          await state.db.close();
          await tmpDir.delete(recursive: true);
        }
      },
    );
  });

  test('stopping a recording never offers it as interrupted', () async {
    final (state, tmpDir) = await _createTestState();
    try {
      final recording = state.recording;
      final note = await recording.startNewMeetingNote(title: 'Stand-up');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(recording.activeLiveSessionId, note.id);
      var offered = false;
      void watch() {
        if (recording.pendingRecoveries.isNotEmpty) offered = true;
      }

      recording.addListener(watch);
      await recording.stopLiveSession();
      recording.removeListener(watch);
      expect(offered, isFalse);
      expect(recording.recoverableSessions, isEmpty);
    } finally {
      state.dispose();
      await state.db.close();
      await tmpDir.delete(recursive: true);
    }
  });

  group('Meeting reminders', () {
    CalendarEventRecord event(
      String id,
      DateTime start, {
      int reminder = 5,
      String status = 'scheduled',
    }) => CalendarEventRecord(
      id: id,
      title: id,
      startsAt: start,
      endsAt: start.add(const Duration(minutes: 30)),
      reminderMinutes: reminder,
      occurrenceStatus: status,
      createdAt: start,
    );

    test('reminds of the coming week, at each reminder time', () {
      final now = DateTime(2026, 12, 14, 9);
      final due = MeetingReminderService.upcoming([
        event('later', now.add(const Duration(days: 2))),
        event('soon', now.add(const Duration(minutes: 30))),
        // Its reminder time has passed.
        event('starting', now.add(const Duration(minutes: 3))),
        event(
          'cancelled',
          now.add(const Duration(hours: 1)),
          status: 'cancelled',
        ),
        event('next month', now.add(const Duration(days: 30))),
      ], now);
      expect(due.map((e) => e.id), ['soon', 'later']);
      expect(
        MeetingReminderService.remindAt(due.first),
        now.add(const Duration(minutes: 25)),
      );
    });

    test('a reminder opens the meeting note, and Record records', () async {
      final (state, tmpDir) = await _createTestState();
      try {
        final ev = await state.calendar.addCalendarEvent(
          title: 'Board prep',
          startsAt: DateTime.now().add(const Duration(minutes: 5)),
          endsAt: DateTime.now().add(const Duration(minutes: 35)),
          attendees: const ['Maya'],
        );
        final note = await state.calendar.openCalendarEventNote(
          ev,
          record: false,
        );
        expect(note!.calendarEventId, ev.id);
        expect(state.recording.activeLiveSessionId, isNull);
        expect(state.shell.openNoteId, note.id);

        // The Record action reuses the note and starts recording.
        final again = await state.calendar.openCalendarEventNote(
          ev,
          record: true,
        );
        expect(again!.id, note.id);
        expect(state.recording.activeLiveSessionId, note.id);
        await state.recording.stopLiveSession();
      } finally {
        state.dispose();
        // Windows keeps an open database file locked.
        await state.db.close();
        await tmpDir.delete(recursive: true);
      }
    });
  });

  group('AppStateLiveCoach End-to-End Flows', () {
    test(
      'glossary, meeting detector and task export work on a live note',
      () async {
        final detector = MeetingDetectorService(
          micUsersLister: () async => [
            'C:#Program Files#Tencent#WeMeet#wemeetapp.exe',
          ],
          playbackAppsLister: () async => const [],
        );
        final (state, tmpDir) = await _createTestState(
          meetingDetector: detector,
        );
        try {
          // A Tencent Meeting call (it holds the microphone) is detected.
          await state.recording.setMeetingDetectorEnabled(true);
          await state.recording.pollMeetingDetectorNow();
          final found = await state.recording.pollMeetingDetectorNow();
          expect(found, isNotNull);
          expect(found!.appId, equals('wemeet'));
          state.recording.dismissDetectedMeeting();
          expect(state.recording.detectedMeetingApp, isNull);

          // Glossary upsert & apply to existing session turns
          await state.meetings.upsertGlossaryReplacement('非书', '飞书');
          expect(state.settings.glossaryReplacements['非书'], equals('飞书'));

          await state.recording.createSession(
            title: 'v7 联调测试',
            templateId: 'general',
            audioMode: AudioSourceMode.microphone,
            speakers: const [
              SessionSpeaker(id: 'sp-me', name: '我', colorHex: '#D98A1C'),
            ],
            startImmediately: true,
          );
          expect(
            GlossaryService.applyReplacements(
              '我们在非书上同步一下进度',
              state.settings.glossaryReplacements,
            ),
            contains('飞书'),
          );

          final csv = state.tasks.exportActionItemsCsv();
          expect(csv, contains('Title,Status'));

          // End live session cleanly
          await state.recording.stopLiveSession();
          expect(state.recording.activeLiveSessionId, isNull);
        } finally {
          state.dispose();
          await state.db.close();
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        }
      },
    );
  });
}
