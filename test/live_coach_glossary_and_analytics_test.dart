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
        MeetingDetectorService(processLister: () async => const []),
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

  group('v7 Track 6: MeetingDetectorService', () {
    test('detects common conferencing apps and ignores VoxBar itself', () {
      final detected = MeetingDetectorService.matchProcessLines([
        'voxbar_flutter',
        'WeMeetApp.exe',
        'zoom.us',
        'Feishu',
        'bash',
      ]);
      final ids = detected.map((d) => d.appId).toSet();
      expect(ids, containsAll(['wemeet', 'zoom', 'feishu']));
      expect(detected.length, equals(3));

      final empty = MeetingDetectorService.matchProcessLines([
        'voxbar',
        'code',
        'systemd',
      ]);
      expect(empty, isEmpty);
    });
  });

  group('AppStateLiveCoach End-to-End Flows', () {
    test(
      'glossary, meeting detector and task export work on a live note',
      () async {
        final detector = MeetingDetectorService(
          processLister: () async => ['WeMeetApp', 'zoom.us'],
        );
        final (state, tmpDir) = await _createTestState(
          meetingDetector: detector,
        );
        try {
          // Meeting detector detects mocked Tencent Meeting
          await state.recording.setMeetingDetectorEnabled(true);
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
