import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import 'package:voxbar/ui/onboarding/setup_wizard.dart';
import 'package:voxbar/ui/workspace/cloud_ai.dart';
import 'package:voxbar/ui/workspace/workspace_notepad_view.dart';
import 'package:voxbar/ui/workspace/workspace_transcript_sheet.dart';

import 'screenshot_harness.dart';

/// Screens to capture: name -> (width, height, locale, setup).
final _scenarios =
    <
      String,
      (double, double, String, Future<void> Function(WidgetTester, AppState)?)
    >{
      'desktop_zh': (1280, 800, 'zh-CN', null),
      'desktop_en': (1280, 800, 'en', null),
      'tablet_zh': (900, 700, 'zh-CN', null),
      'phone_zh': (390, 844, 'zh-CN', null),
      'phone_note_zh': (
        390,
        844,
        'zh-CN',
        (t, s) async {
          s.shell.openNote(s.meetings.sessions.first.id);
          await _settle(t);
        },
      ),
      'phone_more_zh': (390, 844, 'zh-CN', (t, s) => _tap(t, '更多')),
      'desktop_tasks': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.goTo(AppDestination.tasks);
          await _settle(t);
        },
      ),
      'desktop_settings_general': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.openSettings();
          await _settle(t);
        },
      ),
      'desktop_settings_models': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.openSettings(SettingsCategory.models);
          await _settle(t);
        },
      ),
      'desktop_settings_diag': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.openSettings(SettingsCategory.diagnostics);
          await _settle(t);
        },
      ),
      'desktop_settings_recording': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.openSettings(SettingsCategory.recording);
          await _settle(t);
        },
      ),
      'desktop_settings_privacy': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.openSettings(SettingsCategory.privacy);
          await _settle(t);
        },
      ),
      'phone_settings': (
        390,
        844,
        'zh-CN',
        (t, s) async {
          s.shell.openSettings();
          await _settle(t);
        },
      ),
      'desktop_wizard_1': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.setSetupWizardVisible(true);
          await _settle(t);
        },
      ),
      'desktop_wizard_2': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.setSetupWizardVisible(true);
          await _settle(t);
          await _tap(t, '下一步');
        },
      ),
      'desktop_wizard_3': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.setSetupWizardVisible(true);
          await _settle(t);
          await _tap(t, '下一步');
          await _tap(t, '下一步');
        },
      ),
      'desktop_wizard_4': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.setSetupWizardVisible(true);
          await _settle(t);
          await _tap(t, '下一步');
          await _tap(t, '下一步');
          await _tap(t, '下一步');
        },
      ),
      for (final d in AppDestination.values)
        for (final size in const [
          (1280.0, 800.0, 'desk'),
          (390.0, 844.0, 'phone'),
        ])
          'page_${d.name}_${size.$3}': (
            size.$1,
            size.$2,
            'zh-CN',
            (t, s) async {
              s.shell.goTo(d);
              await _settle(t);
            },
          ),
      'page_calendar_desk_en': (
        1280,
        800,
        'en',
        (t, s) async {
          s.shell.goTo(AppDestination.calendar);
          await _settle(t);
        },
      ),
      'calendar_menu_zh': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.goTo(AppDestination.calendar);
          await _settle(t);
          await t.tap(find.byTooltip('更多操作').first, warnIfMissed: false);
          await _settle(t);
        },
      ),
      'docs_ai_menu_zh': (
        1280,
        800,
        'zh-CN',
        (t, s) async {
          s.shell.goTo(AppDestination.docs);
          await _settle(t);
          await _tap(t, 'AI');
        },
      ),
      'desktop_dark_en': (
        1280,
        800,
        'en',
        (t, s) async {
          s.shell.goTo(AppDestination.notes);
          await _settle(t);
        },
      ),
      for (final (name, w, h, locale) in const [
        ('recovery_desk_en', 1280.0, 800.0, 'en'),
        ('recovery_phone_zh', 390.0, 844.0, 'zh-CN'),
        ('recovery_dark_en', 1280.0, 800.0, 'en'),
      ])
        name: (w, h, locale, _interruptFirstNote),
      for (final (name, w, h, locale) in const [
        ('cloud_sheet_desk_en', 1280.0, 800.0, 'en'),
        ('cloud_sheet_phone_zh', 390.0, 844.0, 'zh-CN'),
      ])
        name: (
          w,
          h,
          locale,
          (t, s) async {
            await _demoNote(t, s);
            unawaited(
              CloudAi.ensure(
                t.element(find.byType(WorkspaceNotepadView)),
                s,
                feature: CloudAiFeature.translate,
                sessionId: _demoId,
              ),
            );
            await _settle(t);
          },
        ),
      for (final (name, w, h, locale) in const [
        ('catchup_desk_en', 1280.0, 800.0, 'en'),
        ('catchup_phone_zh', 390.0, 844.0, 'zh-CN'),
        ('catchup_dark_en', 1280.0, 800.0, 'en'),
      ])
        name: (
          w,
          h,
          locale,
          (t, s) async {
            await _connectCloud(t, s);
            await _demoNote(t, s, live: true);
            await _tap(t, locale == 'en' ? 'Catch me up' : '刚才说了啥');
            await _settle(t);
          },
        ),
      for (final (name, w, h, locale) in const [
        ('translated_desk_en', 1280.0, 800.0, 'en'),
        ('translated_phone_zh', 390.0, 844.0, 'zh-CN'),
      ])
        name: (
          w,
          h,
          locale,
          (t, s) async {
            await _connectCloud(t, s);
            await _demoNote(t, s);
            await t.runAsync(
              () => s.meetings.translateTranscript(_demoId, 'Spanish'),
            );
            await _openTranscript(t, s);
          },
        ),
      for (final (name, w, h, locale) in const [
        ('polish_desk_en', 1280.0, 800.0, 'en'),
        ('polish_dark_en', 1280.0, 800.0, 'en'),
        ('polish_phone_zh', 390.0, 844.0, 'zh-CN'),
      ])
        name: (
          w,
          h,
          locale,
          (t, s) async {
            await _connectCloud(t, s);
            await _demoNote(t, s);
            await t.runAsync(() => s.meetings.polishTranscript(_demoId));
            await _openTranscript(t, s);
          },
        ),
      'note_cloud_bar_en': (
        1280,
        800,
        'en',
        (t, s) async {
          await _demoNote(t, s);
          await _tap(t, 'Transcript');
        },
      ),
      for (final (name, w, h, locale, query) in const [
        ('palette_desk_en', 1280.0, 800.0, 'en', 'qwen'),
        ('palette_empty_zh', 1280.0, 800.0, 'zh-CN', ''),
        ('palette_dark_en', 1280.0, 800.0, 'en', 'android'),
      ])
        name: (
          w,
          h,
          locale,
          (t, s) async {
            await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
            await t.sendKeyEvent(LogicalKeyboardKey.keyK);
            await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
            await _settle(t);
            if (query.isNotEmpty) {
              await t.enterText(find.byType(TextField).last, query);
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 300)),
              );
              await _settle(t);
            }
          },
        ),
      'settings_cloud_en': (
        1280,
        800,
        'en',
        (t, s) async {
          await _connectCloud(t, s);
          s.shell.openSettings(SettingsCategory.models);
          await _settle(t);
        },
      ),
      'phone_wizard_1': (
        390,
        844,
        'zh-CN',
        (t, s) async {
          s.shell.setSetupWizardVisible(true);
          await _settle(t);
          // ignore: avoid_print
          print(
            'DEBUG wizard=${find.byType(SetupWizard).evaluate().length} visible=${s.shell.setupWizardVisible} exc=${t.takeException()}',
          );
        },
      ),
    };

/// Marks the first note as cut off by a crash, which raises the
/// "Recording interrupted" prompt.
Future<void> _interruptFirstNote(WidgetTester t, AppState s) async {
  final session = s.meetings.sessions.first;
  s.recording.recoverableSessions = [
    RecoverableSessionCheckpoint(
      sessionId: session.id,
      title: session.title,
      durationSeconds: 754,
      turnCount: s.meetings.turnsForSession(session.id).length,
      audioMode: session.audioMode.name,
      savedAt: DateTime(2026, 12, 13, 9, 30),
    ),
  ];
  s.recording.notifyListeners();
  await _settle(t);
}

const _demoId = 'sess_cloud_demo';

/// The demo note's lines: speaker, as heard, polished, in Spanish.
const _demoLines = [
  (
    'Maya Chen',
    'Okay so um the beta build is ready for the launch on two stay.',
    'Okay, so the beta build is ready for the launch on Tuesday.',
    'Bien, la versión beta está lista para el lanzamiento del martes.',
  ),
  (
    'You',
    'great uh did we fix the sink bug on android',
    'Great. Did we fix the sync bug on Android?',
    'Genial. ¿Arreglamos el error de sincronización en Android?',
  ),
  (
    'Leo',
    'Yes, the fix landed yesterday and QA signed off this morning.',
    'Yes, the fix landed yesterday and QA signed off this morning.',
    'Sí, la corrección llegó ayer y QA la aprobó esta mañana.',
  ),
  (
    'Maya Chen',
    'We still need the release notes and the pricing page copy.',
    'We still need the release notes and the pricing page copy.',
    'Todavía necesitamos las notas de la versión y el texto de la página de precios.',
  ),
  (
    'Leo',
    'i can draft the release notes by thursday',
    'I can draft the release notes by Thursday.',
    'Puedo redactar las notas de la versión para el jueves.',
  ),
  (
    'Maya Chen',
    'Can you review the pricing copy before friday',
    'Can you review the pricing copy before Friday?',
    '¿Puedes revisar el texto de precios antes del viernes?',
  ),
];

/// A cloud model with canned answers for the demo note.
final _cannedCloud = MockClient((request) async {
  final messages = (jsonDecode(request.body) as Map)['messages'] as List;
  final system = (messages.first as Map)['content'] as String;
  final user = (messages.last as Map)['content'] as String;
  String answer;
  if (system.contains('catch up')) {
    final zh = system.contains('Simplified Chinese');
    answer = jsonEncode(
      zh
          ? {
              'summary': 'Beta 版已为周二发布准备就绪，Android 同步问题已修复。',
              'bullets': ['QA 今早已验收同步修复', 'Leo 周四前起草发布说明', '定价页文案还没定'],
              'for_you': 'Maya 请你在周五前审阅定价文案。',
            }
          : {
              'summary': "The beta is ready for Tuesday's launch and the Android sync bug is fixed.",
              'bullets': [
                'QA signed off on the sync fix this morning',
                'Leo drafts the release notes by Thursday',
                'The pricing page copy is still open',
              ],
              'for_you':
                  'Maya asked you to review the pricing copy before Friday.',
            },
    );
  } else {
    final spanish = system.contains('into Spanish');
    answer = jsonEncode({
      'lines': [
        for (final line in (jsonDecode(user) as Map)['lines'] as List)
          _demoLines
                  .where((l) => l.$2 == line)
                  .map((l) => spanish ? l.$4 : l.$3)
                  .firstOrNull ??
              '$line',
      ],
    });
  }
  return http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {'content': answer},
        },
      ],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
});

Future<void> _connectCloud(WidgetTester t, AppState s) async {
  await t.runAsync(
    () => s.settingsController.connectCloudAi(
      preset: AppCatalogs.cloudLlmPresets.first,
      apiKey: 'sk-demo',
      verify: false,
    ),
  );
}

/// Opens a "Launch sync" note; [live] makes it the note being recorded.
Future<void> _demoNote(WidgetTester t, AppState s, {bool live = false}) async {
  final speakers = {for (final l in _demoLines) l.$1};
  final session = SessionRecord(
    id: _demoId,
    title: 'Launch sync',
    templateId: 'general',
    status: live ? SessionStatus.recording : SessionStatus.completed,
    audioMode: AudioSourceMode.micAndSystem,
    createdAt: DateTime(2026, 12, 13, 10),
    durationSeconds: 262,
    privateAiOnly: false,
    speakers: [
      for (final (i, name) in speakers.indexed)
        SessionSpeaker(
          id: 'sp_$i',
          name: name,
          colorHex: const ['#2563EB', '#D98A1C', '#16A34A'][i],
        ),
    ],
  );
  final turns = [
    for (final (i, l) in _demoLines.indexed)
      TranscriptTurn(
        id: 'demo_$i',
        sessionId: _demoId,
        speakerId: 'sp_${speakers.toList().indexOf(l.$1)}',
        speakerName: l.$1,
        startSeconds: i * 41,
        endSeconds: i * 41 + 12,
        text: l.$2,
      ),
  ];
  await t.runAsync(() async {
    await s.db.upsertSession(session);
    await s.db.batchUpsertTurns(turns);
  });
  s.meetings.sessions = [session, ...s.meetings.sessions];
  s.meetings.turnsBySession[_demoId] = turns;
  if (live) s.recording.activeLiveSessionId = _demoId;
  s.shell.openNote(_demoId);
  await _settle(t);
}

Future<void> _openTranscript(WidgetTester t, AppState s) async {
  await _settle(t);
  unawaited(
    WorkspaceTranscriptSheet.show(
      t.element(find.byType(WorkspaceNotepadView)),
      s,
      _demoId,
    ),
  );
  await _settle(t);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester t, String text) async {
  await t.tap(find.text(text).first, warnIfMissed: false);
  await _settle(t);
}

void main() {
  setUpAll(loadAppFonts);

  for (final entry in _scenarios.entries) {
    final (width, height, locale, setup) = entry.value;
    testWidgets('capture ${entry.key}', (tester) async {
      late Directory tempDir;
      late LocalDatabase db;
      late AppState state;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('voxbar_shots_');
        db = await LocalDatabase.open(
          customPath: p.join(tempDir.path, 'shots.db'),
          seedIfEmpty: true,
          systemLocale: locale,
        );
        state = AppState(
          db: db,
          aiRouter: AiRouterService(httpClient: _cannedCloud),
          audioCapture: AudioCaptureService(),
          modelDownloader: ModelDownloadService(
            customModelsDir: p.join(tempDir.path, 'models'),
          ),
        );
        await state.initialize();
        final quiet =
            entry.key.startsWith('page_') || entry.key.contains('dark');
        await state.settingsController.updateSettings(
          state.settings.copyWith(
            uiLocale: locale,
            themeMode: entry.key.contains('dark') ? 'dark' : null,
            dismissedHints: quiet
                ? [for (final d in AppDestination.values) 'page:${d.name}']
                : null,
          ),
        );
      });
      await setWindow(tester, width, height);
      await tester.pumpWidget(VoxBarApp(state: state));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (setup != null) await setup(tester, state);
      await captureScreen(tester, entry.key);
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
      await tester.runAsync(() async {
        await db.close();
        await tempDir.delete(recursive: true);
      });
    });
  }
}
