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
import 'package:voxbar/ui/workspace/workspace_home_view.dart';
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
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('renders Workspace desktop split shell and opens folded sheets',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(VoxBarApp(state: state));
    await tester.pumpAndSettle();

    // Desktop split shell shows notes rail alongside centered notepad.
    expect(find.byType(WorkspaceShell), findsOneWidget);
    expect(find.byType(WorkspaceHomeView), findsOneWidget);
    expect(find.byType(WorkspaceNotepadView), findsOneWidget);
    expect(find.text('VoxBar'), findsOneWidget);
    expect(find.text('My Notes'), findsOneWidget);
    expect(find.text('Enhanced'), findsOneWidget);

    // Open folded Settings sheet via top-bar tune icon.
    await tester.tap(find.byIcon(Icons.tune_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('On-Device & Cloud Models'), findsOneWidget);
    expect(find.text('On-device only privacy'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pumpAndSettle();

    // Open folded Ask AI sheet via sparkles icon.
    await tester.tap(find.byIcon(Icons.auto_awesome_outlined).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Ask'), findsWidgets);
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('displays live caption strip during recording and switches accent presets',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(VoxBarApp(state: state));
    await tester.pumpAndSettle();

    // Switch accent preset cleanly.
    await tester.runAsync(() => state.setAccentPreset(AccentPreset.violet));
    await tester.pumpAndSettle();
    expect(state.settings.accentPreset, equals(AccentPreset.violet));

    // Start a live note recording and verify the live caption strip appears.
    await tester.runAsync(() => state.startNewMeetingNote(
          title: 'Live Caption Verification',
          startRecording: true,
        ));
    await tester.pumpAndSettle();

    expect(find.text('Live transcript'), findsOneWidget);

    await tester.runAsync(() => state.stopLiveSession());
    await tester.pumpAndSettle();
    expect(find.text('Live transcript'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders compact mobile Workspace shell and toggles dark theme',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(VoxBarApp(state: state));
    await tester.pumpAndSettle();

    // Single-column mobile feed on narrow viewport (no legacy bottom tabs).
    expect(find.byType(WorkspaceShell), findsOneWidget);
    expect(find.byType(WorkspaceHomeView), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    // Toggle theme mode (wrap real SQLite FFI write in runAsync).
    await tester.runAsync(() => state.setThemeMode('dark'));
    await tester.pumpAndSettle();
    expect(state.themeMode, equals(ThemeMode.dark));
    expect(tester.takeException(), isNull);
  });
}
