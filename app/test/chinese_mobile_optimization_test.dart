import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/l10n/vox_strings.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/device_kind.dart';
import 'package:voxbar/services/hardware_advisor_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

void main() {
  group('Chinese & Mobile Pocket Optimizations', () {
    test('VoxStrings normalizes locales and provides zh-CN and zh-TW copy', () {
      expect(VoxStrings.normalizeLocale('zh'), equals('zh-CN'));
      expect(VoxStrings.normalizeLocale('zh-Hans'), equals('zh-CN'));
      expect(VoxStrings.normalizeLocale('zh_TW'), equals('zh-TW'));
      expect(VoxStrings.normalizeLocale('zh-Hant'), equals('zh-TW'));
      expect(VoxStrings.normalizeLocale('en-US'), equals('en'));

      final cn = VoxStrings.of('zh-CN');
      final tw = VoxStrings.of('zh-TW');
      final en = VoxStrings.of('en');

      expect(cn.isChinese, isTrue);
      expect(cn.locale, equals('zh-CN'));
      expect(cn.settingsTitle, equals('设置'));
      expect(cn.pocketCardTitle, contains('手机随身'));

      expect(tw.isChinese, isTrue);
      expect(tw.locale, equals('zh-TW'));
      expect(tw.settingsTitle, equals('設定'));
      expect(tw.pocketCardTitle, contains('手機隨身'));

      expect(en.isChinese, isFalse);
      expect(en.settingsTitle, equals('Settings'));
    });

    test(
      'WorkspaceSettings persists pocket preferences and the SenseVoice model',
      () {
        final original = const WorkspaceSettings().copyWith(
          uiLocale: 'zh-CN',
          transcriptionLanguage: 'zh',
          activeAsrModelId: 'sensevoice-small-int8',
          pocketMode: true,
          wifiOnlyModelDownloads: false,
          keepScreenAwakeWhileRecording: false,
        );
        final roundTrip = WorkspaceSettings.fromJson(original.toJson());
        expect(roundTrip.uiLocale, equals('zh-CN'));
        expect(roundTrip.transcriptionLanguage, equals('zh'));
        expect(roundTrip.activeAsrModelId, equals('sensevoice-small-int8'));
        expect(roundTrip.pocketMode, isTrue);
        expect(roundTrip.wifiOnlyModelDownloads, isFalse);
        expect(roundTrip.keepScreenAwakeWhileRecording, isFalse);
      },
    );

    test('HardwareAdvisorService & AiRouterService recommend mobile Chinese models', () async {
      final advisor = HardwareAdvisorService();
      final ai = AiRouterService();

      final phone8Gb = await advisor.runBenchmark(
        preferredLanguage: 'zh-CN',
        isMobileOverride: true,
        ramGbOverride: 8,
      );
      expect(phone8Gb.recommendedAsrId, equals('sensevoice-small-int8'));
      expect(phone8Gb.recommendedDiarizerId, equals('nemotron3-diarization'));
      expect(phone8Gb.recommendedComputeMode, equals('low_power'));

      final phone12Gb = await advisor.runBenchmark(
        preferredLanguage: 'zh-CN',
        isMobileOverride: true,
        ramGbOverride: 12,
      );
      expect(phone12Gb.recommendedAsrId, equals('sensevoice-small-int8'));
      expect(phone12Gb.recommendedComputeMode, equals('balanced'));

      const androidHw = HardwareProfile(
        platform: 'android',
        cpuCores: 8,
        estimatedRamGb: 8,
        tierLabel: 'Mobile Compact',
      );
      final recZh = ai.recommendModels(androidHw, preferredLocale: 'zh-CN');
      expect(recZh.asrModelId, equals('sensevoice-small-int8'));
      expect(recZh.rationale, contains('手机随身模式'));

      const iosFlagshipHw = HardwareProfile(
        platform: 'ios',
        cpuCores: 6,
        estimatedRamGb: 12,
        tierLabel: 'Mobile Balanced',
      );
      final recIosZh = ai.recommendModels(
        iosFlagshipHw,
        preferredLocale: 'zh-TW',
      );
      expect(recIosZh.asrModelId, equals('sensevoice-small-int8'));
    });

    test('LocalDatabase.searchWorkspace supports Chinese substrings alongside ASCII FTS5', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'voxbar_cjk_search_',
      );
      final db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'cjk.db'),
        seedIfEmpty: true,
      );
      addTearDown(() async {
        await db.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final now = DateTime.now();
      final session = SessionRecord(
        id: 'sess_zh_mobile',
        title: '产品需求评审会',
        templateId: 'general',
        status: SessionStatus.completed,
        audioMode: AudioSourceMode.microphone,
        createdAt: now,
        durationSeconds: 320,
        privateAiOnly: true,
        speakers: const [
          SessionSpeaker(id: 'sp_1', name: '张伟', colorHex: '#D98A1C'),
          SessionSpeaker(id: 'sp_2', name: '林敏', colorHex: '#2563EB'),
        ],
      );
      await db.upsertSession(session);
      await db.upsertTurn(
        const TranscriptTurn(
          id: 'turn_zh_1',
          sessionId: 'sess_zh_mobile',
          speakerId: 'sp_1',
          speakerName: '张伟',
          text: '我们需要在手机上离线记录客户访谈，并且支持中英混合字幕和全文搜索。',
          startSeconds: 0,
          endSeconds: 4,
          channel: 'mic',
          confidence: 0.96,
        ),
      );
      // Re-index session search entry after turns are written
      await db.upsertSession(session);
      await db.upsertNote(
        NoteRecord(
          id: 'note_zh_1',
          title: '客户访谈随身笔记',
          content: '重点跟进微信支付接口与离线缓存同步机制。',
          createdAt: now,
          updatedAt: now,
        ),
      );

      // Pure Chinese single-phrase search
      final hit1 = await db.searchWorkspace('客户访谈');
      expect(hit1.any((h) => h.entityId == 'sess_zh_mobile'), isTrue);
      expect(hit1.any((h) => h.entityId == 'note_zh_1'), isTrue);

      // Multi-term Chinese search
      final hit2 = await db.searchWorkspace('离线 字幕');
      expect(hit2.any((h) => h.entityId == 'sess_zh_mobile'), isTrue);

      // Note-specific Chinese search
      final hit3 = await db.searchWorkspace('微信支付');
      expect(hit3.length, equals(1));
      expect(hit3.first.entityId, equals('note_zh_1'));
      expect(hit3.first.snippet, contains('微信支付'));

      // ASCII FTS5 search still works
      final hitEn = await db.searchWorkspace('Private');
      expect(hitEn, isNotEmpty);
    });

    test('AiRouterService generates Chinese summaries, action items, and CJK bigram RAG answers', () async {
      final ai = AiRouterService();
      final now = DateTime.now();
      final settings = const WorkspaceSettings().copyWith(
        uiLocale: 'zh-CN',
        transcriptionLanguage: 'zh',
        privateAiMode: true,
      );
      const providers = AppCatalogs.defaultProviders;
      final template = AppCatalogs.sessionTemplates.first;

      final session = SessionRecord(
        id: 'sess_zh_ai',
        title: '季度架构同步会',
        templateId: template.id,
        status: SessionStatus.completed,
        audioMode: AudioSourceMode.microphone,
        createdAt: now,
        durationSeconds: 480,
        privateAiOnly: true,
        speakers: const [
          SessionSpeaker(id: 'sp_a', name: '陈明', colorHex: '#D98A1C'),
          SessionSpeaker(id: 'sp_b', name: '王芳', colorHex: '#2563EB'),
        ],
      );
      const turns = [
        TranscriptTurn(
          id: 't_1',
          sessionId: 'sess_zh_ai',
          speakerId: 'sp_a',
          speakerName: '陈明',
          text: '我们决定在移动端默认集成 SenseVoice Small 模型来优化中文会议记录体验。',
          startSeconds: 1,
          endSeconds: 6,
          channel: 'mic',
          confidence: 0.95,
        ),
        TranscriptTurn(
          id: 't_2',
          sessionId: 'sess_zh_ai',
          speakerId: 'sp_b',
          speakerName: '王芳',
          text: '好的，我负责本周四之前完成 iOS 和 Android 的麦克风权限与息屏保活验证，需要确保省电模式稳定。',
          startSeconds: 7,
          endSeconds: 13,
          channel: 'mic',
          confidence: 0.94,
        ),
      ];

      final result = await ai.summarizeSession(
        session: session,
        turns: turns,
        template: template,
        settings: settings,
        providers: providers,
      );
      expect(result.summary.overview, isNotEmpty);
      expect(
        RegExp(r'[\u4E00-\u9FFF]').hasMatch(result.summary.overview),
        isTrue,
      );
      expect(result.extractedItems, isNotEmpty);
      expect(
        result.extractedItems.any(
          (item) => item.owner == '王芳' || item.title.contains('权限'),
        ),
        isTrue,
      );

      final answer = await ai.answerGroundedQuestion(
        question: '谁负责安卓麦克风权限与息屏保活验证？',
        sessions: [session],
        turnsBySession: {session.id: turns},
        documents: const [],
        notes: const [],
        cards: const [],
        settings: settings,
        providers: providers,
      );
      expect(answer.citations, isNotEmpty);
      expect(answer.content, contains('王芳'));
    });

    test('AppState pocket preset, preferences, and one-tap pocket recording work end-to-end', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'voxbar_pocket_state_',
      );
      final db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'pocket.db'),
        seedIfEmpty: true,
      );
      final state = AppState(
        db: db,
        aiRouter: AiRouterService(),
        audioCapture: AudioCaptureService(),
        modelDownloader: ModelDownloadService(
          customModelsDir: p.join(tempDir.path, 'models'),
        ),
      );
      addTearDown(() async {
        state.dispose();
        await db.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      await state.initialize();
      await state.system.applyChineseMobilePocketPreset(localeCode: 'zh-CN');

      expect(state.settings.uiLocale, equals('zh-CN'));
      expect(state.settings.transcriptionLanguage, equals('zh,en'));
      expect(state.settings.activeAsrModelId, equals('sensevoice-small-int8'));
      expect(state.settings.pocketMode, isTrue);
      expect(state.settings.wifiOnlyModelDownloads, isTrue);
      expect(state.settings.keepScreenAwakeWhileRecording, isTrue);
      expect(state.settings.computeMode, equals('low_power'));

      await state.system.updatePocketPreferences(wifiOnlyModelDownloads: false);
      expect(state.settings.wifiOnlyModelDownloads, isFalse);

      final recorded = await state.recording.quickStartPocketRecording(
        title: '地铁灵感速记',
      );
      expect(recorded.title, equals('地铁灵感速记'));
      expect(recorded.audioMode, equals(AudioSourceMode.microphone));
      expect(state.recording.activeLiveSession?.id, equals(recorded.id));

      await state.recording.stopLiveSession();
      expect(state.recording.activeLiveSession, isNull);
    });
  });

  group('Mobile Chinese UI Viewport Verification', () {
    late Directory tempDir;
    late LocalDatabase db;
    late AppState state;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_mobile_zh_ui_');
      db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'mobile_zh.db'),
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
      await state.system.applyChineseMobilePocketPreset(localeCode: 'zh-CN');
    });

    tearDown(() async {
      state.dispose();
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets(
      'renders Chinese mobile Home, Settings pocket card, and live strip on 390x844 phone without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // A phone (pocket mode and the other phone settings show).
        DeviceKind.debugIsPhone = true;
        addTearDown(() => DeviceKind.debugIsPhone = null);
        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        // Phone layout: labelled bottom navigation + thumb-reachable New note.
        expect(find.byType(NavigationBar), findsOneWidget);
        for (final label in ['笔记', '日程', '问答', '待办', '更多']) {
          expect(
            find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text(label),
            ),
            findsOneWidget,
          );
        }
        expect(find.text('新建笔记'), findsOneWidget);

        // Settings live under More › Settings, grouped into categories; the
        // pocket-mode switch is in General.
        await tester.tap(find.text('更多'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('设置').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('常规'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('手机随身模式（单手快捷交互）'),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.text('手机随身模式（单手快捷交互）'), findsOneWidget);
        await tester.tap(find.byTooltip('返回设置'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('笔记'));
        await tester.pumpAndSettle();

        // Start one-tap pocket recording and verify live banner + notepad live strip at 390px width.
        await tester.runAsync(
          () => state.recording.quickStartPocketRecording(title: '随身测试录音'),
        );
        await tester.pumpAndSettle();
        expect(find.text('返回实时笔记'), findsOneWidget);
        await tester.tap(find.text('返回实时笔记'));
        await tester.pumpAndSettle();
        // No speech model in tests: the strip says audio is captured and
        // offers to set one up.
        expect(find.textContaining('未配置本地语音模型'), findsWidgets);

        await tester.runAsync(() => state.recording.stopLiveSession());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
