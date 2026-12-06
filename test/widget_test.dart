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
import 'package:voxbar/ui/widgets/compact_session_bar.dart';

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

  testWidgets('renders VoxBar desktop shell and navigates across sections',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(VoxBarApp(state: state));
    await tester.pumpAndSettle();

    // Home dashboard renders with greeting, Private AI pill, and VoxBar brand.
    expect(find.text('VoxBar'), findsWidgets);
    expect(find.text('Private AI On'), findsWidgets);

    // Navigate to Sessions
    await tester.tap(find.text('Sessions').first);
    await tester.pumpAndSettle();
    expect(state.currentSection, equals(AppSection.sessions));

    // Navigate to Knowledge
    await tester.tap(find.text('Knowledge').first);
    await tester.pumpAndSettle();
    expect(state.currentSection, equals(AppSection.knowledge));

    // Navigate to Chats
    await tester.tap(find.text('Chats').first);
    await tester.pumpAndSettle();
    expect(state.currentSection, equals(AppSection.chats));

    // Navigate to Notes
    await tester.tap(find.text('Notes').first);
    await tester.pumpAndSettle();
    expect(state.currentSection, equals(AppSection.notes));

    // Navigate to Settings and verify Local AI & Private AI Mode sections
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    expect(state.currentSection, equals(AppSection.settings));
    expect(find.textContaining('Private AI Mode'), findsWidgets);

    // Navigate across all additional TalkBar parity sections
    for (final entry in <(String, AppSection)>[
      ('Dictation', AppSection.dictation),
      ('Tasks', AppSection.tasks),
      ('Calendar', AppSection.calendar),
      ('Workflows', AppSection.workflows),
      ('Home', AppSection.home),
    ]) {
      await tester.tap(find.text(entry.$1).first);
      await tester.pumpAndSettle();
      expect(state.currentSection, equals(entry.$2));
    }
  });

  testWidgets('displays CompactSessionBar HUD during live recording and switches accent presets',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(VoxBarApp(state: state));
    await tester.pumpAndSettle();

    // Switch accent preset across multiple TalkBar color palettes
    await tester.runAsync(() => state.setAccentPreset(AccentPreset.violet));
    await tester.pumpAndSettle();
    expect(state.settings.accentPreset, equals(AccentPreset.violet));

    // Start a live session and navigate away so CompactSessionBar HUD docks
    await tester.runAsync(() => state.createSession(
          title: 'HUD Test Recording',
          templateId: 'general',
          audioMode: AudioSourceMode.micAndSystem,
          speakers: const [
            SessionSpeaker(id: 'sp1', name: 'You', colorHex: '#D98A1C'),
          ],
          startImmediately: true,
        ));
    await tester.pumpAndSettle();

    state.navigateTo(AppSection.home);
    await tester.pumpAndSettle();
    expect(find.byType(CompactSessionBar), findsOneWidget);

    await tester.runAsync(() => state.stopLiveSession());
    await tester.pumpAndSettle();
    expect(find.byType(CompactSessionBar), findsNothing);
  });

  testWidgets('renders compact mobile shell with bottom NavigationBar',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(VoxBarApp(state: state));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);

    // Toggle theme mode (wrap real SQLite FFI write in runAsync)
    await tester.runAsync(() => state.setThemeMode('dark'));
    await tester.pumpAndSettle();
    expect(state.themeMode, equals(ThemeMode.dark));
  });
}
