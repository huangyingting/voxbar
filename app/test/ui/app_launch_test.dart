import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';
import 'package:voxbar/ui/notes/notes_list_pane.dart';
import 'package:voxbar/ui/shell/app_navigation.dart';
import 'package:voxbar/ui/workspace/workspace_notepad_view.dart';
import 'package:voxbar/ui/workspace/workspace_shell.dart';

void main() {
  late Directory tempDir;
  late LocalDatabase db;
  late AppState state;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('voxbar_widget_test_');
    db = await LocalDatabase.open(
      customPath: p.join(tempDir.path, 'voxbar_widget.db'),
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
    // Windows keeps a file open a moment after a recording stops.
    for (var attempt = 1; await tempDir.exists(); attempt++) {
      try {
        await tempDir.delete(recursive: true);
      } on FileSystemException {
        if (attempt == 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  });

  testWidgets(
    'renders desktop rail + list + note and reaches settings and Ask AI',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();

      // Desktop: labelled navigation rail, notes list, and the open note.
      expect(find.byType(WorkspaceShell), findsOneWidget);
      expect(find.byType(AppNavigationRail), findsOneWidget);
      expect(find.byType(NotesListPane), findsOneWidget);
      expect(find.byType(WorkspaceNotepadView), findsOneWidget);
      for (final label in [
        'Notes',
        'Tasks',
        'Calendar',
        'Ask AI',
        'Memory',
        'Settings',
      ]) {
        expect(
          find.descendant(
            of: find.byType(AppNavigationRail),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
      expect(find.text('My Notes'), findsOneWidget);
      expect(find.text('AI notes'), findsOneWidget);

      // Settings is a rail destination with named categories.
      await tester.tap(
        find.descendant(
          of: find.byType(AppNavigationRail),
          matching: find.text('Settings'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Speech & models'), findsOneWidget);
      expect(find.text('Privacy & data'), findsOneWidget);

      // Ask AI from an open note.
      await tester.tap(
        find.descendant(
          of: find.byType(AppNavigationRail),
          matching: find.text('Notes'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ask AI').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Ask'), findsWidgets);
      await tester.tap(find.byIcon(Icons.close_rounded).first);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'displays live caption strip during recording and switches accent presets',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pumpAndSettle();

      // Switch accent preset cleanly.
      await tester.runAsync(
        () => state.settingsController.setAccentPreset(AccentPreset.violet),
      );
      await tester.pumpAndSettle();
      expect(state.settings.accentPreset, equals(AccentPreset.violet));

      // Start a live note recording and verify the live caption strip appears.
      await tester.runAsync(
        () => state.recording.startNewMeetingNote(
          title: 'Live Caption Verification',
          startRecording: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Live transcript'), findsOneWidget);

      await tester.runAsync(() => state.recording.stopLiveSession());
      await tester.pumpAndSettle();
      expect(find.text('Live transcript'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('renders compact mobile Workspace shell and toggles dark theme', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(VoxBarApp(state: state));
    await tester.pumpAndSettle();

    // Phone: single-column note list with bottom navigation.
    expect(find.byType(WorkspaceShell), findsOneWidget);
    expect(find.byType(NotesListPane), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(AppNavigationRail), findsNothing);

    // Toggle theme mode (wrap real SQLite FFI write in runAsync).
    await tester.runAsync(() => state.settingsController.setThemeMode('dark'));
    await tester.pumpAndSettle();
    expect(state.settingsController.themeMode, equals(ThemeMode.dark));
    expect(tester.takeException(), isNull);
  });
}
