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
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';
import 'package:voxbar/theme/voxbar_theme.dart';
import 'package:voxbar/ui/workspace/workspace_ask_sheet.dart';
import 'package:voxbar/ui/workspace/workspace_notepad_view.dart';
import 'package:voxbar/ui/screens/settings_screen.dart';
import 'package:voxbar/ui/workspace/workspace_transcript_sheet.dart';
import 'package:voxbar/ui/widgets/model_setup_sheet.dart';

import '../support/temp_dir.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('WCAG AA color contrast audit', () {
    test('inkMuted meets >= 4.5:1 AA contrast on canvas and paper in light and dark modes', () {
      expect(
        _contrastRatio(VoxbarColors.light.inkMuted, VoxbarColors.light.canvas),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(VoxbarColors.light.inkMuted, VoxbarColors.light.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(VoxbarColors.dark.inkMuted, VoxbarColors.dark.canvas),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(VoxbarColors.dark.inkMuted, VoxbarColors.dark.surface),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('UI/UX usability audit interactions', () {
    late Directory tempDir;
    late LocalDatabase db;
    late AppState state;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_ux_audit_');
      db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'ux_audit.db'),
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

    testWidgets(
      'Pause/Resume button toggles label cleanly and live strip shows elapsed timer',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await state.recording.startNewMeetingNote(
            title: 'Pause Resume Audit',
            startRecording: true,
          );
        });
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.text('Pause'), findsOneWidget);
        expect(find.text('Resume'), findsNothing);
        expect(find.text('00:00'), findsOneWidget);

        await tester.tap(find.text('Pause'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();

        expect(find.text('Resume'), findsOneWidget);
        expect(find.text('Pause'), findsNothing);

        await tester.tap(find.text('Resume'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();

        expect(find.text('Pause'), findsOneWidget);

        await tester.runAsync(() => state.recording.stopLiveSession());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Delete note offers 1-tap Undo SnackBar that restores the note',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        late SessionRecord note;
        await tester.runAsync(() async {
          note = await state.recording.startNewMeetingNote(
            title: 'Recoverable Meeting',
            startRecording: false,
          );
        });
        await tester.pumpAndSettle();

        expect(state.meetings.getSessionById(note.id), isNotNull);

        // Select the newly created note in the desktop rail so WorkspaceNotepadView opens it.
        await tester.tap(find.text('Recoverable Meeting').first);
        await tester.pumpAndSettle();

        // Open the overflow menu in WorkspaceNotepadView and tap Move to trash.
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Move to trash'));
        await tester.runAsync(() async {
          for (var i = 0; i < 40; i++) {
            if (state.meetings.getSessionById(note.id)?.isTrashed ?? false) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        await tester.pumpAndSettle();

        expect(state.meetings.getSessionById(note.id)?.isTrashed, isTrue);
        expect(
          state.meetings.activeSessions.any((s) => s.id == note.id),
          isFalse,
        );
        expect(find.text('Undo'), findsOneWidget);
        expect(find.byTooltip('Dismiss'), findsOneWidget);
        final snackBarPill = find
            .descendant(
              of: find.byType(SnackBar),
              matching: find.byType(Material),
            )
            .first;
        expect(tester.getSize(snackBarPill).width, lessThanOrEqualTo(460.0));

        await tester.tap(find.text('Undo'));
        await tester.runAsync(() async {
          for (var i = 0; i < 40; i++) {
            if (!(state.meetings.getSessionById(note.id)?.isTrashed ?? true)) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        await tester.pumpAndSettle();

        expect(state.meetings.getSessionById(note.id)?.isTrashed, isFalse);
        expect(
          state.meetings.activeSessions.any((s) => s.id == note.id),
          isTrue,
        );
        expect(find.byType(WorkspaceNotepadView), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Home search empty state shows Clear filters action and resets search',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        final searchField = find.byType(TextField).first;
        await tester.enterText(searchField, 'zz_nonexistent_meeting_query_999');
        await tester.pumpAndSettle();

        expect(find.text('No matching notes'), findsOneWidget);
        expect(find.text('Clear filters'), findsOneWidget);

        await tester.tap(find.text('Clear filters'));
        await tester.pumpAndSettle();

        expect(find.text('No matching notes'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Transcript sheet filtered-empty state shows Clear filter action',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(420, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Pick a seeded session with >3 transcript turns (so filter box is shown).
        final session = state.meetings.sessions.firstWhere(
          (s) => state.meetings.turnsForSession(s.id).length > 3,
          orElse: () => state.meetings.sessions.first,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: VoxbarTheme.build(Brightness.light),
            home: Scaffold(
              body: WorkspaceTranscriptSheet(
                state: state,
                sessionId: session.id,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextField).first,
          'zz_no_transcript_match_xyz',
        );
        await tester.pumpAndSettle();

        expect(find.text('No matching transcript lines'), findsOneWidget);
        expect(find.text('Clear filter'), findsOneWidget);

        await tester.tap(find.text('Clear filter'));
        await tester.pumpAndSettle();

        expect(find.text('No matching transcript lines'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Enhanced notes view renders 1-tap Copy summary and Template buttons',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        final session = state.meetings.sessions.first;
        await tester.runAsync(() async {
          await state.meetings.regenerateSessionSummary(session.id);
        });
        await tester.pumpAndSettle();

        await tester.tap(find.text('AI notes'));
        await tester.pumpAndSettle();

        // Secondary actions are compact icon buttons with descriptive tooltips.
        expect(find.byTooltip('Copy notes (Markdown)'), findsOneWidget);
        expect(find.byTooltip('Change notes template'), findsOneWidget);
        expect(find.byTooltip('Export & share'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Ask AI sheet displays active AI engine badge and renders without overflow at 390x844',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final session = state.meetings.sessions.first;
        await tester.pumpWidget(
          MaterialApp(
            theme: VoxbarTheme.build(Brightness.light),
            home: Scaffold(
              body: WorkspaceAskSheet(state: state, sessionId: session.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Engine badge is shown in header without overflowing narrow mobile width.
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                const {
                  'Offline fallback',
                  'VoxBar Cloud',
                  'Own key',
                  'Private local',
                }.contains(w.data),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Send a quick question and advance fake + async timers until streaming finishes.
        // The note's earlier conversation continues here, so ask in the box.
        await tester.enterText(
          find.byType(TextField).last,
          'Summarize key takeaways & next steps',
        );
        await tester.tap(find.text('Ask').last);
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          if (state.chat.streamingChatMessageId == null &&
              find.text('Copy').evaluate().isNotEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();

        expect(find.text('Copy'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Settings categories render cleanly at 390x844 and run meeting scan feedback',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: VoxbarTheme.build(Brightness.light),
            home: Scaffold(
              body: SettingsScreen(
                state: state,
                category: SettingsCategory.recording,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Check now'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Check now'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pumpAndSettle();

        // After checking, the toast says whether a call is on.
        expect(find.textContaining('meeting'), findsWidgets);

        // Let the detector's query timeout timer elapse.
        await tester.pump(const Duration(seconds: 4));

        // General category shows the theme picker without overflow.
        await tester.pumpWidget(
          MaterialApp(
            theme: VoxbarTheme.build(Brightness.light),
            home: Scaffold(
              body: SettingsScreen(
                state: state,
                category: SettingsCategory.general,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Theme'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Speech setup cloud key supports show/hide toggle and rejects blank save',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: VoxbarTheme.build(Brightness.light),
            home: Scaffold(body: ModelSetupSheet(state: state)),
          ),
        );
        await tester.pumpAndSettle();

        // Open cloud speech-to-text.
        await tester.ensureVisible(
          find.text('Cloud speech-to-text (your own key)'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cloud speech-to-text (your own key)'));
        await tester.pumpAndSettle();

        // Initially hidden -> visibility icon is shown.
        expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
        await tester.ensureVisible(find.byIcon(Icons.visibility_outlined));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.visibility_outlined));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);

        // Saving without a key shows an inline message.
        final saveBtn = find.text('Save and use');
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(find.text('Enter an API key first'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Desktop keyboard shortcut Ctrl+N triggers new-note flow without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(VoxBarApp(state: state));
        await tester.pumpAndSettle();

        final initialCount = state.meetings.sessions.length;

        // Trigger Ctrl+N via LogicalKeyboardKey simulation.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        // When STT isn't configured yet, Ctrl+N opens ModelSetupSheet with "Start note anyway".
        final continueBtn = find.text('Start note anyway');
        if (continueBtn.evaluate().isNotEmpty) {
          await tester.ensureVisible(continueBtn);
          await tester.pumpAndSettle();
          await tester.tap(continueBtn);
        }
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 2));
          while (state.meetings.sessions.length < initialCount + 1 &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        });
        await tester.pump(const Duration(milliseconds: 120));

        expect(state.meetings.sessions.length, equals(initialCount + 1));

        await tester.runAsync(() => state.recording.stopLiveSession());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Bundled typography & font asset integrity', () {
    test('VoxbarTheme wires bundled Inter + NotoSansSC fallback across light and dark themes', () {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        final theme = VoxbarTheme.build(brightness);
        for (final style in [
          theme.textTheme.headlineMedium,
          theme.textTheme.titleLarge,
          theme.textTheme.bodyLarge,
          theme.textTheme.bodyMedium,
          theme.textTheme.labelMedium,
        ]) {
          expect(style?.fontFamily, equals(VoxbarTypography.sansFamily));
          expect(style?.fontFamilyFallback, isNotNull);
          expect(
            style!.fontFamilyFallback!.first,
            equals(VoxbarTypography.cjkFamily),
          );
        }
      }

      final mono = VoxbarTypography.mono();
      expect(mono.fontFamily, equals(VoxbarTypography.monoFamily));
      expect(
        mono.fontFamilyFallback?.first,
        equals(VoxbarTypography.cjkFamily),
      );
      expect(mono.fontFeatures, contains(const FontFeature.tabularFigures()));
    });

    test('All bundled font assets and OFL licenses exist on disk', () {
      const expectedFiles = <String>[
        'assets/fonts/Inter-Regular.ttf',
        'assets/fonts/Inter-Medium.ttf',
        'assets/fonts/Inter-SemiBold.ttf',
        'assets/fonts/Inter-Bold.ttf',
        'assets/fonts/NotoSansSC-Regular.otf',
        'assets/fonts/NotoSansSC-Medium.otf',
        'assets/fonts/NotoSansSC-Bold.otf',
        'assets/fonts/JetBrainsMono-Regular.ttf',
        'assets/fonts/JetBrainsMono-Medium.ttf',
        'assets/fonts/LICENSE-Inter-OFL.txt',
        'assets/fonts/LICENSE-NotoSansCJK-OFL.txt',
        'assets/fonts/LICENSE-JetBrainsMono-OFL.txt',
      ];
      for (final rel in expectedFiles) {
        final file = File(rel);
        expect(
          file.existsSync(),
          isTrue,
          reason: 'Missing bundled font asset: $rel',
        );
        expect(
          file.lengthSync(),
          greaterThan(1000),
          reason: 'Empty asset: $rel',
        );
      }
    });
  });
}
