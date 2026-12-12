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
import 'package:voxbar/theme/voxbar_theme.dart';
import 'package:voxbar/ui/components/vb_components.dart';
import 'package:voxbar/ui/screens/chats_screen.dart';
import 'package:voxbar/ui/screens/notes_screen.dart';
import 'package:voxbar/ui/workspace/workspace_session_modals.dart';

void main() {
  group('Domain & SQLite v8 feature parity persistence', () {
    late Directory tempDir;
    late String dbPath;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_parity_db_');
      dbPath = p.join(tempDir.path, 'parity.db');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('persists SessionMemoryMode across SQLite v8 reopen and syncs sensitive privateAiOnly', () async {
      final db = await LocalDatabase.open(
        customPath: dbPath,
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
      await state.initialize();

      final note = await state.recording.startNewMeetingNote(
        title: 'Confidential Strategy',
        startRecording: false,
      );
      expect(note.memoryMode, SessionMemoryMode.normal);

      await state.meetings.updateSessionMemoryMode(
        note.id,
        SessionMemoryMode.sensitive,
      );
      final updated = state.meetings.getSessionById(note.id)!;
      expect(updated.memoryMode, SessionMemoryMode.sensitive);
      expect(updated.privateAiOnly, isTrue);

      await state.meetings.updateSessionMemoryMode(
        note.id,
        SessionMemoryMode.manualOnly,
      );
      expect(
        state.meetings.getSessionById(note.id)!.memoryMode,
        SessionMemoryMode.manualOnly,
      );

      state.dispose();
      await db.close();

      // Reopen fresh DB and verify v8 column persisted accurately.
      final db2 = await LocalDatabase.open(
        customPath: dbPath,
        seedIfEmpty: false,
      );
      final state2 = AppState(
        db: db2,
        aiRouter: AiRouterService(),
        audioCapture: AudioCaptureService(),
        modelDownloader: ModelDownloadService(
          customModelsDir: p.join(tempDir.path, 'models'),
        ),
      );
      await state2.initialize();

      final reloaded = state2.meetings.getSessionById(note.id);
      expect(reloaded, isNotNull);
      expect(reloaded!.memoryMode, SessionMemoryMode.manualOnly);

      state2.dispose();
      await db2.close();
    });

    test('supports all 12 KnowledgeCategory memory types and dictationPolishOnInsert setting', () async {
      expect(KnowledgeCategory.values.length, 12);
      for (final category in KnowledgeCategory.values) {
        expect(KnowledgeCategory.values.byName(category.name), category);
        expect(category.label, isNotEmpty);
        expect(category.labelZh, isNotEmpty);
      }

      final db = await LocalDatabase.open(
        customPath: dbPath,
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
      await state.initialize();

      expect(state.settings.dictationPolishOnInsert, isFalse);
      await state.dictation.updateDictationPreferences(polishOnInsert: true);
      expect(state.settings.dictationPolishOnInsert, isTrue);

      // Verify topic and trash filtering on workspaceNotes.
      final topic = await state.meetings.createTopic(
        name: 'Architecture',
        description: 'System design reviews',
        colorHex: '#0EA5E9',
      );
      final tagged = await state.recording.startNewMeetingNote(
        title: 'API Gateway Sync',
        startRecording: false,
      );
      await state.meetings.toggleSessionTopic(tagged.id, topic.id);

      final byTopic = state.meetings.workspaceNotes(topicId: topic.id);
      expect(byTopic.map((s) => s.id), contains(tagged.id));

      await state.meetings.trashSession(tagged.id);
      final trashed = state.meetings.workspaceNotes(onlyTrashed: true);
      expect(trashed.map((s) => s.id), contains(tagged.id));

      state.dispose();
      await db.close();
    });
  });

  group('Pure Vb* framework controls & mobile width resilience', () {
    testWidgets(
      'VbColorSwatchPicker, VbMemoryModeSelector, VbSummaryLengthControl, VbLiveLayoutTabs, VbTopicChip work cleanly at 390px',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var pickedHex = VbColorToken.palette.first.hex;
        var memoryMode = SessionMemoryMode.normal;
        var summaryLength = 'balanced';
        var liveLayout = VbLiveLayoutMode.notes;
        var topicRemoved = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: VoxbarTheme.build(Brightness.light),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        VbColorSwatchPicker(
                          selectedHex: pickedHex,
                          onSelected: (token) =>
                              setState(() => pickedHex = token.hex),
                        ),
                        const SizedBox(height: 12),
                        VbMemoryModeSelector(
                          value: memoryMode,
                          onChanged: (m) => setState(() => memoryMode = m),
                        ),
                        const SizedBox(height: 12),
                        VbSummaryLengthControl(
                          value: summaryLength,
                          onChanged: (v) => setState(() => summaryLength = v),
                        ),
                        const SizedBox(height: 12),
                        VbLiveLayoutTabs(
                          active: liveLayout,
                          transcriptCount: 12,
                          taskCount: 3,
                          onChanged: (m) => setState(() => liveLayout = m),
                        ),
                        const SizedBox(height: 12),
                        VbTopicChip(
                          label: 'Design Review',
                          colorHex: '#0EA5E9',
                          count: 4,
                          selected: true,
                          onRemove: () => setState(() => topicRemoved = true),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(VbColorToken.palette.length, 16);

        // Tap Detailed in VbSummaryLengthControl.
        await tester.tap(find.text('Detailed'));
        await tester.pumpAndSettle();
        expect(summaryLength, 'detailed');

        // Tap Split in VbLiveLayoutTabs.
        await tester.tap(find.text('Split'));
        await tester.pumpAndSettle();
        expect(liveLayout, VbLiveLayoutMode.split);

        // Tap remove icon on VbTopicChip.
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(topicRemoved, isTrue);

        expect(tester.takeException(), isNull);
      },
    );
  });

  group(
    'Unified WorkspaceShell routing, vault lock, and centered VbModals',
    () {
      late Directory tempDir;
      late LocalDatabase db;
      late AppState state;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('voxbar_shell_test_');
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
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      testWidgets(
        'mounts Standalone Docs and Ask AI Chats from WorkspaceShell and enforces Vault Lock',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 820);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(VoxBarApp(state: state));
          await tester.pumpAndSettle();

          // Every module is one tap away in the navigation rail.
          await tester.tap(find.text('Docs').first);
          await tester.pumpAndSettle();
          expect(find.byType(NotesScreen), findsOneWidget);

          // Switch to Ask AI Chats.
          await tester.tap(find.text('Ask AI').first);
          await tester.pumpAndSettle();
          expect(find.byType(ChatsScreen), findsOneWidget);

          // Configure vault passphrase and lock workspace -> Vault Lock gate must appear.
          await tester.runAsync(() async {
            await state.security.enableVaultPassphrase(passphrase: '1234');
            state.security.lockVaultNow();
          });
          await tester.pumpAndSettle();

          expect(find.text('VoxBar Vault Locked'), findsOneWidget);
          expect(find.text('Unlock Workspace'), findsOneWidget);

          // Unlock via AppState and confirm workspace returns.
          final unlocked = state.security.unlockVaultWithPassphrase('1234');
          expect(unlocked, isTrue);
          await tester.pumpAndSettle();
          expect(find.text('VoxBar Vault Locked'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'centered VbModals (Topic, Speakers, Export) open cleanly without overflow',
        (tester) async {
          tester.view.physicalSize = const Size(1024, 760);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          late SessionRecord session;
          await tester.runAsync(() async {
            session = await state.recording.startNewMeetingNote(
              title: 'Modal Smoke Session',
              startRecording: false,
            );
          });

          late BuildContext hostContext;
          await tester.pumpWidget(
            MaterialApp(
              theme: VoxbarTheme.build(Brightness.light),
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    hostContext = context;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          );

          // 1. WorkspaceTopicModal
          final topicFuture = WorkspaceTopicModal.show(
            hostContext,
            state,
            sessionId: session.id,
          );
          await tester.pumpAndSettle();
          expect(find.text('Topics'), findsOneWidget);
          await tester.tap(find.text('Done'));
          await tester.pumpAndSettle();
          await topicFuture;

          // 2. WorkspaceSpeakersModal
          final speakersFuture = WorkspaceSpeakersModal.show(
            hostContext,
            state,
            session,
          );
          await tester.pumpAndSettle();
          expect(find.text('Speaker Labels & AI Scope'), findsOneWidget);
          await tester.tap(find.text('Done'));
          await tester.pumpAndSettle();
          await speakersFuture;

          // 3. WorkspaceExportShareModal
          final exportFuture = WorkspaceExportShareModal.show(
            hostContext,
            state,
            session,
          );
          await tester.pumpAndSettle();
          expect(find.text('Export & Branded Share'), findsOneWidget);
          await tester.tap(find.text('Done'));
          await tester.pumpAndSettle();
          await exportFuture;

          expect(tester.takeException(), isNull);
        },
      );
    },
  );
}
