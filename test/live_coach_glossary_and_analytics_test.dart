import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/l10n/vox_strings.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/export_service.dart';
import 'package:voxbar/services/glossary_service.dart';
import 'package:voxbar/services/meeting_analytics_service.dart';
import 'package:voxbar/services/meeting_detector_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/services/wav_waveform_service.dart';
import 'package:voxbar/state/app_state.dart';
import 'package:voxbar/theme/voxbar_theme.dart';
import 'package:voxbar/ui/widgets/vox_design_kit.dart';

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
    test('extracts real PCM16 peak envelope and exports byte-accurate WAV highlight clip', () async {
      final tmpDir = await Directory.systemTemp.createTemp('voxbar_wav_test_');
      try {
        final wavBytes = _buildTestPcm16Wav(durationSeconds: 2.0);
        final srcPath = p.join(tmpDir.path, 'meeting.wav');
        final clipPath = p.join(tmpDir.path, 'clip.wav');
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

        final exportedDuration = await WavWaveformService.exportWavClip(
          sourcePath: srcPath,
          outputPath: clipPath,
          startSeconds: 0.5,
          endSeconds: 1.5,
        );
        expect(exportedDuration, isNotNull);
        expect(exportedDuration!, closeTo(1.0, 0.02));
        expect(await File(clipPath).exists(), isTrue);

        final clipEnv = await WavWaveformService.extractEnvelope(
          clipPath,
          bucketCount: 16,
        );
        expect(clipEnv, isNotNull);
        expect(clipEnv!.durationSeconds, closeTo(1.0, 0.02));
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

  group('v7 Track 5: MeetingAnalyticsService & ExportService', () {
    test('computes speaker ratios, bilingual speaking pace, balance score, and 7-day insights', () {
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

      final analytics = MeetingAnalyticsService.analyzeSession(
        session: session,
        turns: turns,
        actionItems: tasks,
      );
      expect(analytics.speakers.length, equals(2));
      expect(analytics.balanceScore, equals(100)); // equal 60s / 60s talk split
      expect(analytics.questionCount, equals(1));
      expect(
        analytics.decisionCount,
        equals(2),
      ); // 1 summary decision + 1 task decision
      expect(analytics.actionItemCount, equals(2));
      expect(analytics.completedActionItems, equals(1));
      expect(analytics.totalUnits, greaterThan(20));

      final prevSession = SessionRecord(
        id: 'sess-prev',
        title: 'Previous Review',
        templateId: 'general',
        status: SessionStatus.completed,
        createdAt: now.subtract(const Duration(days: 8)),
        durationSeconds: 300,
        audioMode: AudioSourceMode.micAndSystem,
      );
      final workspace = MeetingAnalyticsService.analyzeWorkspace(
        sessions: [session, prevSession],
        actionItems: tasks,
        now: now,
      );
      expect(workspace.totalSessions, equals(2));
      expect(workspace.thisWeekMinutes, closeTo(3.0, 0.01));
      expect(workspace.lastWeekMinutes, closeTo(5.0, 0.01));
      expect(workspace.dailyLoadLast7Days.length, equals(7));
      expect(workspace.taskCompletionRate, closeTo(0.5, 0.01));
      expect(workspace.topTopics.first.$1, anyOf('Launch', 'Mobile'));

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
    test('glossary CRUD + apply, live bilingual/catch-up/coach, and detector controls work', () async {
      final detector = MeetingDetectorService(
        processLister: () async => ['WeMeetApp', 'zoom.us'],
      );
      final (state, tmpDir) = await _createTestState(meetingDetector: detector);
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

        final session = await state.recording.createSession(
          title: 'v7 联调测试',
          templateId: 'general',
          audioMode: AudioSourceMode.microphone,
          speakers: const [
            SessionSpeaker(id: 'sp-me', name: '我', colorHex: '#D98A1C'),
          ],
          startImmediately: true,
        );
        await state.recording.appendLiveTurn(
          speakerId: 'sp-me',
          text: '我们在非书上同步一下进度，明天发版可以吗？',
        );
        final turns = state.meetings.turnsForSession(session.id);
        expect(turns.last.text, contains('飞书'));

        // Live bilingual toggle + catch-up + real-time coach
        await state.recording.setLiveTranslationEnabled(true);
        expect(state.settings.liveTranslationEnabled, isTrue);

        final catchUp = await state.recording.requestLiveCatchUp();
        expect(catchUp, isNotNull);
        expect(catchUp!.bullets, isNotEmpty);

        final cues = await state.recording.refreshLiveCoachCues();
        expect(cues, isNotEmpty);

        // Export Mermaid + CSV from AppStateLiveCoach
        final mermaid = state.meetings.exportSessionAsMermaid(session.id);
        expect(mermaid, startsWith('mindmap'));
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
    });
  });

  group('v7 Visual Design Kit: Desktop & Mobile Responsive Rendering', () {
    testWidgets(
      'renders all VoxDesignKit components cleanly on 390px mobile and 1280px desktop',
      (tester) async {
        final sZh = VoxStrings.of('zh-CN');
        final now = DateTime(2026, 4, 15, 10, 0);
        final workspaceAnalytics = WorkspaceAnalytics(
          totalSessions: 6,
          totalDurationSeconds: 5400,
          thisWeekMinutes: 65,
          lastWeekMinutes: 40,
          averageSessionMinutes: 15,
          totalActionItems: 10,
          completedActionItems: 7,
          taskCompletionRate: 0.7,
          topTopics: const [('移动端', 4), ('语音模型', 2)],
          dailyLoadLast7Days: [
            for (var i = 0; i < 7; i++)
              DailyMeetingLoad(
                day: now.subtract(Duration(days: 6 - i)),
                minutes: (i + 1) * 8.0,
                sessionCount: i.isEven ? 1 : 2,
              ),
          ],
          activeStreakDays: 4,
        );
        const sessionAnalytics = SessionAnalytics(
          sessionId: 's1',
          totalDurationSeconds: 180,
          activeSpeechSeconds: 140,
          totalTurns: 4,
          totalUnits: 210,
          overallUnitsPerMinute: 90,
          speakers: [
            SpeakerMetrics(
              speakerId: 'sp1',
              speakerName: '林经理',
              colorHex: '#D98A1C',
              turnCount: 2,
              talkSeconds: 80,
              talkRatio: 0.57,
              unitCount: 120,
              unitsPerMinute: 90,
              questionCount: 2,
            ),
            SpeakerMetrics(
              speakerId: 'sp2',
              speakerName: '张工',
              colorHex: '#2563EB',
              turnCount: 2,
              talkSeconds: 60,
              talkRatio: 0.43,
              unitCount: 90,
              unitsPerMinute: 90,
              questionCount: 1,
            ),
          ],
          balanceScore: 98,
          actionItemCount: 3,
          completedActionItems: 2,
          questionCount: 3,
          decisionCount: 2,
        );
        final wavEnv = WavWaveformData(
          peaks: List<double>.generate(32, (i) => 0.25 + (i % 5) * 0.15),
          durationSeconds: 90,
          sampleRate: 16000,
          channels: 1,
          bitsPerSample: 16,
          isRealAudio: true,
        );

        for (final size in const [Size(390, 844), Size(1280, 820)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            MaterialApp(
              theme: VoxbarTheme.build(Brightness.dark),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      VoxHeroBanner(
                        eyebrow: '本地优先 · 离线优先 · 随身对话智能工作室',
                        title: '随时开录，沉淀每一场高价值对话',
                        subtitle: '支持实时双语字幕、智能术语纠错与本地大模型洞察。',
                        badge: const VoxStatusPill(
                          label: '本地就绪',
                          color: Colors.green,
                        ),
                        actions: [
                          FilledButton(
                            onPressed: () {},
                            child: const Text('开始录制'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      VoxStudioCard(
                        onTap: () {},
                        child: const ListTile(
                          leading: Icon(Icons.graphic_eq),
                          title: Text('ListTile inside VoxStudioCard'),
                          subtitle: Text('Verifies Material ancestor'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      VoxMeetingDetectorBanner(
                        detected: DetectedMeetingApp(
                          appId: 'wemeet',
                          nameEn: 'Tencent Meeting',
                          nameZh: '腾讯会议',
                          matchedProcess: 'WeMeetApp',
                          detectedAt: now,
                        ),
                        s: sZh,
                        onRecord: () {},
                        onDismiss: () {},
                      ),
                      const SizedBox(height: 12),
                      VoxWeeklyInsightsCard(
                        analytics: workspaceAnalytics,
                        s: sZh,
                      ),
                      const SizedBox(height: 12),
                      VoxSpeakerBalanceCard(
                        analytics: sessionAnalytics,
                        s: sZh,
                      ),
                      const SizedBox(height: 12),
                      VoxWaveformScrubber(
                        waveform: wavEnv,
                        positionSeconds: 30,
                        totalSeconds: 90,
                        onSeek: (_) {},
                        canExportClip: true,
                        onExportClip: (_, _) async {},
                        isZh: true,
                      ),
                      const SizedBox(height: 12),
                      VoxBatchImportQueueCard(
                        items: const [
                          BatchImportItem(
                            id: 'b1',
                            filePath: '/tmp/a.wav',
                            fileName: 'a.wav',
                            status: BatchImportStatus.completed,
                            sessionId: 's1',
                          ),
                          BatchImportItem(
                            id: 'b2',
                            filePath: '/tmp/b.wav',
                            fileName: 'b.wav',
                            status: BatchImportStatus.processing,
                          ),
                        ],
                        isRunning: true,
                        s: sZh,
                        onCancel: () {},
                        onClearFinished: () {},
                        onOpenSession: (_) {},
                      ),
                      const SizedBox(height: 12),
                      VoxLiveCoachPanel(
                        s: sZh,
                        catchUp: LiveCatchUpResult(
                          summary: '讨论了发布计划与质量门禁。',
                          bullets: const ['98 项基础测试已全部通过'],
                          turnCount: 4,
                          usedLlm: false,
                          generatedAt: now,
                        ),
                        cues: const [
                          LiveCoachCue(
                            kind: 'question',
                            headline: '确认 iOS 离线模型体积',
                            suggestion: '建议明确是否默认使用量化 INT8 权重。',
                          ),
                        ],
                        isGeneratingCatchUp: false,
                        isGeneratingCoach: false,
                        onRequestCatchUp: () {},
                        onRefreshCoach: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 250));

          expect(tester.takeException(), isNull);
          expect(find.text('ListTile inside VoxStudioCard'), findsOneWidget);
          expect(find.text('确认 iOS 离线模型体积'), findsOneWidget);
        }

        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
      },
    );
  });
}
