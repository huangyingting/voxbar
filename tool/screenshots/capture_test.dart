import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import 'package:voxbar/ui/onboarding/setup_wizard.dart';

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
          aiRouter: AiRouterService(),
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
