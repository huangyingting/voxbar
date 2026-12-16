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
import 'package:voxbar/theme/voxbar_theme.dart';
import 'package:voxbar/ui/components/vb_components.dart';
import 'package:voxbar/ui/workspace/workspace_ask_sheet.dart';
import 'package:voxbar/ui/onboarding/setup_wizard.dart';
import 'package:voxbar/ui/workspace/workspace_transcript_sheet.dart';
import 'package:voxbar/ui/screens/calendar_screen.dart';
import 'package:voxbar/ui/screens/dictation_screen.dart';
import 'package:voxbar/ui/screens/knowledge_screen.dart';
import 'package:voxbar/ui/screens/settings_screen.dart';
import 'package:voxbar/ui/screens/tasks_board_screen.dart';
import 'package:voxbar/ui/screens/workflows_screen.dart';
import 'package:voxbar/ui/widgets/model_setup_sheet.dart';

import '../support/temp_dir.dart';

Widget _wrapTheme(Widget child, {ThemeMode mode = ThemeMode.light}) {
  return MaterialApp(
    theme: VoxbarTheme.build(Brightness.light),
    darkTheme: VoxbarTheme.build(Brightness.dark),
    themeMode: mode,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Vb controls', () {
    testWidgets('VbSwitch and VbSwitchTile toggle cleanly on tap', (
      tester,
    ) async {
      bool toggled = false;
      await tester.pumpWidget(
        _wrapTheme(
          StatefulBuilder(
            builder: (context, setState) => VbSwitchTile(
              title: 'Auto-detect meetings',
              subtitle: 'Detect Zoom, Teams, and Meet automatically',
              leadingIcon: Icons.videocam_outlined,
              value: toggled,
              onChanged: (v) => setState(() => toggled = v),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(toggled, isFalse);
      await tester.tap(find.byType(VbSwitch));
      await tester.pumpAndSettle();
      expect(toggled, isTrue);

      await tester.tap(find.text('Auto-detect meetings'));
      await tester.pumpAndSettle();
      expect(toggled, isFalse);
    });

    testWidgets('VbSegmentedControl switches selected option cleanly', (
      tester,
    ) async {
      String selected = 'notes';
      await tester.pumpWidget(
        _wrapTheme(
          Center(
            child: StatefulBuilder(
              builder: (context, setState) => VbSegmentedControl<String>(
                value: selected,
                options: const [
                  VbSegmentOption(value: 'notes', label: 'Notes'),
                  VbSegmentOption(
                    value: 'transcript',
                    label: 'Transcript',
                    badge: '4',
                  ),
                  VbSegmentOption(value: 'ai', label: 'AI'),
                ],
                onChanged: (v) => setState(() => selected = v),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Transcript'));
      await tester.pumpAndSettle();
      expect(selected, 'transcript');

      await tester.tap(find.text('AI'));
      await tester.pumpAndSettle();
      expect(selected, 'ai');
    });

    testWidgets(
      'VbSelect opens centered searchable VbPickerModal and updates value',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String current = 'whisper';
        await tester.pumpWidget(
          _wrapTheme(
            Center(
              child: SizedBox(
                width: 320,
                child: StatefulBuilder(
                  builder: (context, setState) => VbSelect<String>(
                    label: 'STT Engine',
                    value: current,
                    searchable: true,
                    options: const [
                      VbSelectOption(value: 'whisper', label: 'Whisper Base'),
                      VbSelectOption(
                        value: 'sensevoice',
                        label: 'SenseVoice Small',
                      ),
                      VbSelectOption(
                        value: 'moonshine',
                        label: 'Moonshine Tiny',
                      ),
                    ],
                    onChanged: (v) => setState(() => current = v),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Whisper Base'));
        await tester.pumpAndSettle();

        expect(find.byType(VbModalFrame), findsOneWidget);
        final frameRect = tester.getRect(find.byType(VbModalFrame));
        expect((frameRect.center.dx - 512).abs(), lessThan(40));
        expect((frameRect.center.dy - 360).abs(), lessThan(60));

        await tester.enterText(find.byType(TextField), 'Sense');
        await tester.pumpAndSettle();
        expect(find.text('SenseVoice Small'), findsOneWidget);
        expect(find.text('Moonshine Tiny'), findsNothing);

        await tester.tap(find.text('SenseVoice Small'));
        await tester.pumpAndSettle();
        expect(current, 'sensevoice');
        expect(find.byType(VbModalFrame), findsNothing);
      },
    );

    testWidgets('VbInput supports label, errorText, and clear action', (
      tester,
    ) async {
      final ctrl = TextEditingController(text: 'initial');
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        _wrapTheme(
          Padding(
            padding: const EdgeInsets.all(20),
            child: VbInput(
              controller: ctrl,
              label: 'Workspace Name',
              hint: 'Enter name',
              errorText: 'Name is required',
              showClear: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Workspace Name'), findsOneWidget);
      expect(find.text('Name is required'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(ctrl.text, isEmpty);
    });

    testWidgets('VbConfirmModal renders centered and resolves confirm/cancel', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      bool? result;
      await tester.pumpWidget(
        _wrapTheme(
          Builder(
            builder: (ctx) => Center(
              child: VbButton(
                label: 'Delete Item',
                variant: VbButtonVariant.danger,
                onPressed: () async {
                  result = await VbConfirmModal.show(
                    ctx,
                    title: 'Delete note?',
                    message: 'This action cannot be undone.',
                    confirmLabel: 'Delete',
                    destructive: true,
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Delete Item'));
      await tester.pumpAndSettle();

      final frameRect = tester.getRect(find.byType(VbModalFrame));
      expect((frameRect.center.dx - 500).abs(), lessThan(24));
      expect((frameRect.center.dy - 350).abs(), lessThan(40));
      expect(frameRect.width, lessThanOrEqualTo(441));

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });

  group('Centered modals and multi-viewport zero-overflow layout sweeps', () {
    late Directory tempDir;
    late LocalDatabase db;
    late AppState state;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_v10_layout_');
      db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'v10_layout.db'),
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
        await deleteTempDir(tempDir);
      }
    });

    Future<void> pumpAndVerifyZeroErrors(
      WidgetTester tester,
      Widget widget,
      Size size,
    ) async {
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details);
      };
      try {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(widget);
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 240));
        expect(
          errors,
          isEmpty,
          reason:
              'Expected 0 Flutter/layout errors at ${size.width}x${size.height}, '
              'got:\n${errors.map((e) => e.exceptionAsString()).join('\n')}',
        );
      } finally {
        FlutterError.onError = previousOnError;
      }
    }

    testWidgets(
      'WorkspaceShell renders without overflow on mobile (375x812), compact desktop (860x640), and wide desktop (1280x800)',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final size in const [
          Size(375, 812),
          Size(860, 640),
          Size(1280, 800),
        ]) {
          await pumpAndVerifyZeroErrors(tester, VoxBarApp(state: state), size);
        }

        // Enter notepad view and verify all 3 viewports as well.
        await tester.runAsync(() async {
          await state.recording.startNewMeetingNote(
            title: 'Multi-viewport Architecture Review',
            startRecording: false,
          );
        });
        for (final size in const [
          Size(375, 812),
          Size(860, 640),
          Size(1280, 800),
        ]) {
          await pumpAndVerifyZeroErrors(tester, VoxBarApp(state: state), size);
        }
      },
    );

    testWidgets(
      'WorkspaceAskSheet, SetupWizard, WorkspaceTranscriptSheet, and ModelSetupSheet open centered with zero overflow',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        late final String sessionId;
        await tester.runAsync(() async {
          final created = await state.recording.startNewMeetingNote(
            title: 'Modal Centering Check',
            startRecording: false,
          );
          sessionId = created.id;
        });

        for (final size in const [Size(375, 812), Size(1280, 800)]) {
          final errors = <FlutterErrorDetails>[];
          final prevOnError = FlutterError.onError;
          FlutterError.onError = errors.add;
          try {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;

            late BuildContext hostCtx;
            await tester.pumpWidget(
              _wrapTheme(
                Builder(
                  builder: (ctx) {
                    hostCtx = ctx;
                    return const SizedBox.expand();
                  },
                ),
              ),
            );
            await tester.pump();

            final modalLaunchers =
                <String, ({Future<void> Function() open, Finder finder})>{
                  'WorkspaceAskSheet': (
                    open: () => WorkspaceAskSheet.show(hostCtx, state),
                    finder: find.byType(WorkspaceAskSheet),
                  ),
                  'SetupWizard': (
                    open: () => SetupWizard.show(hostCtx, state),
                    finder: find.byType(SetupWizard),
                  ),
                  'WorkspaceTranscriptSheet': (
                    open: () => WorkspaceTranscriptSheet.show(
                      hostCtx,
                      state,
                      sessionId,
                    ),
                    finder: find.byType(WorkspaceTranscriptSheet),
                  ),
                  'ModelSetupSheet': (
                    open: () => ModelSetupSheet.show(hostCtx, state),
                    finder: find.byType(ModelSetupSheet),
                  ),
                };

            for (final entry in modalLaunchers.entries) {
              final future = entry.value.open();
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 260));

              final modalFinder = entry.value.finder;
              expect(
                modalFinder,
                findsOneWidget,
                reason: '${entry.key} should be mounted inside VbModal.show',
              );
              final rect = tester.getRect(modalFinder);
              // Geometrically centered horizontally and vertically (never pinned to bottom edge).
              expect(
                (rect.center.dx - size.width / 2).abs(),
                lessThan(30),
                reason: '${entry.key} should be horizontally centered at $size',
              );
              expect(
                (rect.center.dy - size.height / 2).abs(),
                lessThan(size.height * 0.16),
                reason: '${entry.key} should be vertically centered at $size',
              );
              expect(
                rect.bottom,
                lessThan(size.height - 8),
                reason:
                    '${entry.key} should float centered rather than dock flush to the bottom edge',
              );

              Navigator.of(hostCtx).pop();
              await tester.pumpAndSettle();
              await future;
            }

            expect(
              errors,
              isEmpty,
              reason:
                  'Expected 0 errors opening modals at $size, got:\n'
                  '${errors.map((e) => e.exceptionAsString()).join('\n')}',
            );
          } finally {
            FlutterError.onError = prevOnError;
          }
        }
      },
    );

    testWidgets(
      'Secondary workspace screens render with zero overflow on compact (375x812) and desktop (1280x800)',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final screens = <String, Widget Function()>{
          'TasksBoardScreen': () => TasksBoardScreen(state: state),
          'CalendarScreen': () => CalendarScreen(state: state),
          'DictationScreen': () => DictationScreen(state: state),
          'WorkflowsScreen': () => WorkflowsScreen(state: state),
          'KnowledgeScreen': () => KnowledgeScreen(state: state),
          'SettingsScreen': () => SettingsScreen(state: state),
        };

        for (final entry in screens.entries) {
          for (final size in const [Size(375, 812), Size(1280, 800)]) {
            await pumpAndVerifyZeroErrors(
              tester,
              _wrapTheme(entry.value()),
              size,
            );
          }
        }
      },
    );
  });
}
