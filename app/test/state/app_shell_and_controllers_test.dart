import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/device_kind.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';
import 'package:voxbar/ui/foundation/state_selector.dart';
import 'package:voxbar/ui/onboarding/setup_wizard.dart';
import 'package:voxbar/ui/settings/settings_page.dart';
import 'package:voxbar/ui/shell/hint_card.dart';
import 'package:voxbar/ui/workspace/command_palette.dart';

import '../support/temp_dir.dart';

class _Counter extends ChangeNotifier {
  int a = 0;
  int b = 0;
  void bumpA() {
    a++;
    notifyListeners();
  }

  void bumpB() {
    b++;
    notifyListeners();
  }
}

void main() {
  group('StateSelector', () {
    testWidgets('rebuilds only when the selected slice changes', (
      tester,
    ) async {
      final counter = _Counter();
      var builds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: StateSelector<int>(
            listenable: counter,
            selector: () => counter.a,
            builder: (context, value, _) {
              builds++;
              return Text('$value');
            },
          ),
        ),
      );
      expect(builds, 1);
      counter.bumpB();
      await tester.pump();
      expect(builds, 1, reason: 'unrelated change must not rebuild');
      counter.bumpA();
      await tester.pump();
      expect(builds, 2);
      expect(find.text('1'), findsOneWidget);
    });

    test('compares lists element-wise', () {
      final x = Object();
      expect(selectionEquals([1, x, 'a'], [1, x, 'a']), isTrue);
      expect(selectionEquals([1, x], [1, Object()]), isFalse);
      expect(
        selectionEquals(
          {
            'k': [1],
          },
          {
            'k': [1],
          },
        ),
        isTrue,
      );
    });
  });

  group('First launch locale', () {
    test(
      'Chinese systems get the Chinese UI and Chinese sample content',
      () async {
        final dir = await Directory.systemTemp.createTemp('voxbar_locale_');
        final db = await LocalDatabase.open(
          customPath: p.join(dir.path, 'zh.db'),
          systemLocale: 'zh-Hans-CN',
        );
        try {
          expect((await db.loadSettings()).uiLocale, 'zh-CN');
          // Meetings are transcribed in Chinese and English, with the model
          // that does Chinese meetings best.
          expect((await db.loadSettings()).transcriptionLanguage, 'zh,en');
          expect(
            (await db.loadSettings()).activeAsrModelId,
            'sensevoice-small-int8',
          );
          final sessions = await db.listSessions();
          expect(sessions.map((s) => s.title), contains('语音模型与跨平台录音架构评审'));
          expect(await db.hasSampleData(), isTrue);
        } finally {
          await db.close();
          await deleteTempDir(dir);
        }
      },
    );

    test('an older workspace gets the system languages once', () async {
      final dir = await Directory.systemTemp.createTemp('voxbar_locale_');
      final path = p.join(dir.path, 'old.db');
      var db = await LocalDatabase.open(customPath: path);
      await db.saveSettings(const WorkspaceSettings());
      await db.close();
      db = await LocalDatabase.open(customPath: path, systemLocale: 'ja-JP');
      try {
        expect((await db.loadSettings()).transcriptionLanguage, 'ja,en');
        // The user's later choice stays.
        await db.saveSettings(
          (await db.loadSettings()).copyWith(transcriptionLanguage: 'auto'),
        );
        await db.close();
        db = await LocalDatabase.open(customPath: path, systemLocale: 'ja-JP');
        expect((await db.loadSettings()).transcriptionLanguage, 'auto');
      } finally {
        await db.close();
        await deleteTempDir(dir);
      }
    });

    test(
      'other systems keep English and an existing choice is respected',
      () async {
        final dir = await Directory.systemTemp.createTemp('voxbar_locale_');
        final path = p.join(dir.path, 'en.db');
        var db = await LocalDatabase.open(
          customPath: path,
          systemLocale: 'en-US',
        );
        expect((await db.loadSettings()).uiLocale, 'en');
        expect((await db.loadSettings()).transcriptionLanguage, 'en');
        expect(
          (await db.loadSettings()).activeAsrModelId,
          'cohere-transcribe-2-nano-q5_k',
        );
        await db.close();
        // A later launch on a Chinese system must not override the saved UI.
        db = await LocalDatabase.open(customPath: path, systemLocale: 'zh-CN');
        try {
          expect((await db.loadSettings()).uiLocale, isNot('zh-CN'));
          expect((await db.loadSettings()).transcriptionLanguage, 'en');
        } finally {
          await db.close();
          await deleteTempDir(dir);
        }
      },
    );
  });

  group('Controllers and shell', () {
    late Directory tempDir;
    late LocalDatabase db;
    late AppState state;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_shell_');
      db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'shell.db'),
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
      if (await tempDir.exists()) await deleteTempDir(tempDir);
    });

    test('AppState is a facade over focused controllers', () async {
      var appNotifications = 0;
      var settingsNotifications = 0;
      state.addListener(() => appNotifications++);
      state.settingsController.addListener(() => settingsNotifications++);

      await state.settingsController.setThemeMode('dark');
      expect(state.settingsController.settings.themeMode, 'dark');
      expect(state.settingsController.themeMode, ThemeMode.dark);
      expect(settingsNotifications, 1);
      expect(appNotifications, greaterThanOrEqualTo(1));

      // Writes through the facade land in the owning controller.
      state.models.localModels = const [];
      expect(state.models.localModels, isEmpty);
      expect(identical(state.live.levels, state.live.levels), isTrue);
    });

    test('hint dismissal is persisted and can be reset', () async {
      final settings = state.settingsController;
      expect(settings.isHintDismissed('page:tasks'), isFalse);
      await settings.dismissHint('page:tasks');
      expect(settings.isHintDismissed('page:tasks'), isTrue);
      expect((await db.loadSettings()).dismissedHints, contains('page:tasks'));
      await settings.resetHints();
      expect(settings.isHintDismissed('page:tasks'), isFalse);
    });

    test('sample content can be removed without re-seeding', () async {
      expect(state.system.hasSampleData, isTrue);
      final own = await state.docs.createNote(title: 'My own note');
      await state.system.clearSampleData();

      expect(state.system.hasSampleData, isFalse);
      expect(await db.hasSampleData(), isFalse);
      final ids = LocalDatabase.sampleRecordIds;
      expect(
        state.meetings.sessions.where((s) => ids['sessions']!.contains(s.id)),
        isEmpty,
      );
      expect(state.knowledge.contacts, isEmpty);
      expect(state.calendar.calendarEvents, isEmpty);
      expect(state.docs.notes.map((n) => n.id), contains(own.id));

      // Reopening the (now session-less) database must not seed again.
      final path = db.dbPath;
      state.dispose();
      await db.close();
      db = await LocalDatabase.open(customPath: path, seedIfEmpty: true);
      expect(await db.hasSampleData(), isFalse);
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

    test('navigation and opening a note update the shell', () {
      state.navigateTo(AppDestination.tasks);
      expect(state.shell.destination, AppDestination.tasks);
      state.navigateTo(AppDestination.memory);
      expect(state.shell.destination, AppDestination.memory);
      final note = state.meetings.sessions.first;
      state.openSessionDetail(note.id);
      expect(state.shell.destination, AppDestination.notes);
      expect(state.shell.openNoteId, note.id);
    });

    testWidgets('status messages surface as snackbars', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();
      state.shell.showMessage('Model downloaded');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.widgetWithText(SnackBar, 'Model downloaded'), findsOneWidget);
    });

    testWidgets('Ctrl+K searches everything and opens the pick', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();
      state.shell.goTo(AppDestination.tasks);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(CommandPalette), findsOneWidget);

      final note = state.meetings.sessions.first;
      await tester.enterText(
        find.descendant(
          of: find.byType(CommandPalette),
          matching: find.byType(TextField),
        ),
        note.title,
      );
      // The search runs on the database (real I/O), and ranks again when it
      // answers: give it time, generously for a busy machine.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 900)),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byType(CommandPalette), findsNothing);
      expect(state.shell.destination, AppDestination.notes);
      expect(state.shell.openNoteId, note.id);
      // Let debounced work started by the last keystrokes run out.
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('page hint appears on first visit and stays dismissed', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();

      state.shell.goTo(AppDestination.tasks);
      await tester.pumpAndSettle();
      expect(find.byType(HintCard), findsOneWidget);
      expect(
        find.text('Action items, decisions, and open questions from meetings'),
        findsOneWidget,
      );
      await tester.tap(find.text('Got it'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Action items, decisions, and open questions from meetings'),
        findsNothing,
      );
      expect(state.settingsController.isHintDismissed('page:tasks'), isTrue);
    });

    testWidgets(
      'setup wizard walks through five steps and completes onboarding',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        state.shell.setSetupWizardVisible(true);
        await tester.pumpAndSettle();
        expect(find.byType(SetupWizard), findsOneWidget);
        expect(find.text('Welcome to VoxBar'), findsOneWidget);

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('Pick the models for this device'), findsOneWidget);
        expect(find.text('Light'), findsOneWidget);

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('VoxBar Cloud'), findsOneWidget);
        expect(find.text('Sign in or create account'), findsOneWidget);

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('Where do you usually record?'), findsOneWidget);
        await tester.tap(find.text('In person / just me'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('You are all set'), findsOneWidget);

        await tester.tap(find.text('Get started'));
        // Completing saves the settings (real I/O): wait for it.
        for (
          var i = 0;
          i < 100 && find.byType(SetupWizard).evaluate().isNotEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byType(SetupWizard), findsNothing);
        expect(state.settings.onboardingCompleted, isTrue);
        expect(state.shell.setupWizardVisible, isFalse);
      },
    );

    testWidgets('settings deep link opens the requested category', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();

      state.shell.openSettings(SettingsCategory.models);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.text('How VoxBar runs on this device'), findsOneWidget);
      expect(find.text('Balanced'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('back steps out of a note or settings page, then to Notes', () {
      final shell = state.shell;
      shell.openSettings(SettingsCategory.recording);
      expect(shell.settingsPageOpen, isTrue);
      expect(shell.back(), isTrue);
      expect(shell.destination, AppDestination.settings);
      expect(shell.settingsPageOpen, isFalse);
      expect(shell.back(), isTrue);
      expect(shell.destination, AppDestination.notes);

      shell.openNote(state.meetings.sessions.first.id);
      expect(shell.back(), isTrue);
      expect(shell.openNoteId, isNull);
      // Nothing left: the system may close the app.
      expect(shell.back(), isFalse);
    });

    testWidgets('a phone: system back closes the note, menus are sheets', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      DeviceKind.debugIsPhone = true;
      addTearDown(() => DeviceKind.debugIsPhone = null);
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();

      state.shell.openNote(state.meetings.sessions.first.id);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);

      // Android's back button (or the iOS edge swipe) pops the note.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(state.shell.openNoteId, isNull);
      expect(find.byType(NavigationBar), findsOneWidget);

      // On another tab, back returns to Notes before leaving the app.
      state.shell.goTo(AppDestination.tasks);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(state.shell.destination, AppDestination.notes);

      // A "⋯" menu opens from the bottom.
      state.shell.goTo(AppDestination.tasks);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_horiz_rounded).last);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone "More" sheet reaches secondary destinations', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();

      // Calendar is on the bar; Memory and Skills are under "More".
      expect(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Calendar'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Memory'), findsOneWidget);
      expect(find.text('Skills'), findsOneWidget);
      expect(find.text('Docs'), findsNothing);
      await tester.tap(find.text('Memory'));
      await tester.pumpAndSettle();
      expect(state.shell.destination, AppDestination.memory);
      expect(tester.takeException(), isNull);
    });
  });
}
