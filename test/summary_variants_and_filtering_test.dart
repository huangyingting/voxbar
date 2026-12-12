import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/l10n/vox_strings.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late LocalDatabase db;
  late AppState state;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('voxbar_v4_parity_test_');
    db = await LocalDatabase.open(
      customPath: p.join(tempDir.path, 'voxbar_v4.db'),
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
    if (state.mcpServer.isRunning) {
      await state.automation.stopMcpServer();
    }
    state.dispose();
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Summary Variants, Inline Section Edit & Custom Session Templates', () {
    test('caches summary variants per template/length/language and supports inline edit + section regen', () async {
      final session = state.meetings.sessions.first;

      // Custom session template wired into summary generation
      final customTpl = await state.meetings.saveCustomTemplate(
        kind: 'session',
        name: 'Board Briefing',
        description: 'Executive board packet',
        sections: const ['Highlights', 'Risks', 'Next Steps'],
        promptHint: 'Keep numbers crisp and executive-ready.',
      );

      await state.meetings.selectOrGenerateSummaryVariant(
        session.id,
        templateId: customTpl.id,
        summaryLength: 'concise',
        summaryLanguage: 'en',
      );
      final v1 = state.meetings
          .summaryVariantsForSession(session.id)
          .firstWhere(
            (v) =>
                v.templateId == customTpl.id &&
                v.summaryLength == 'concise' &&
                v.summaryLanguage == 'en',
          );
      expect(v1.templateId, equals(customTpl.id));
      expect(v1.summaryLength, equals('concise'));

      await state.meetings.selectOrGenerateSummaryVariant(
        session.id,
        templateId: 'general',
        summaryLength: 'detailed',
        summaryLanguage: 'es',
      );
      final v2 = state.meetings
          .summaryVariantsForSession(session.id)
          .firstWhere(
            (v) =>
                v.templateId == 'general' &&
                v.summaryLength == 'detailed' &&
                v.summaryLanguage == 'es',
          );
      expect(v2.summaryLength, equals('detailed'));
      expect(v2.summaryLanguage, equals('es'));

      final cached = state.meetings.summaryVariantsForSession(session.id);
      expect(cached.length, greaterThanOrEqualTo(2));

      // Switching back to v1 hits cache without creating duplicate
      final countBefore = cached.length;
      await state.meetings.selectOrGenerateSummaryVariant(
        session.id,
        templateId: customTpl.id,
        summaryLength: 'concise',
        summaryLanguage: 'en',
      );
      expect(
        state.meetings.summaryVariantsForSession(session.id).length,
        equals(countBefore),
      );
      expect(
        state.meetings.sessions
            .firstWhere((s) => s.id == session.id)
            .summary
            ?.overview,
        equals(SessionSummary.fromJson(v1.summaryJson).overview),
      );

      // Inline section edit persists to session & active variant
      await state.meetings.updateSessionSummarySection(
        session.id,
        overview: 'Edited executive overview.',
        decisions: const ['Ship v4 release Friday'],
      );
      final afterEdit = state.meetings.sessions
          .firstWhere((s) => s.id == session.id)
          .summary!;
      expect(afterEdit.overview, equals('Edited executive overview.'));
      expect(afterEdit.decisions, equals(['Ship v4 release Friday']));

      // Single-section AI regeneration preserves untouched sections
      await state.meetings.regenerateSessionSummarySection(
        session.id,
        'takeaways',
      );
      final afterRegen = state.meetings.sessions
          .firstWhere((s) => s.id == session.id)
          .summary!;
      expect(afterRegen.overview, equals('Edited executive overview.'));
      expect(afterRegen.decisions, equals(['Ship v4 release Friday']));
      expect(afterRegen.takeaways, isNotEmpty);
    });
  });

  group(
    'Excluded Turns & Speakers AI Filtering, Translation & Audio Actions',
    () {
      test('excludes turns and excluded speakers from AI context', () async {
        final session = state.meetings.sessions.first;
        final turns = state.meetings.turnsForSession(session.id);
        expect(turns.length, greaterThanOrEqualTo(2));
        expect(session.speakers, isNotEmpty);

        final targetSpeaker = session.speakers.first;
        await state.meetings.setSpeakerExcludedFromAi(
          session.id,
          targetSpeaker.id,
          true,
        );
        final updatedSession = state.meetings.sessions.firstWhere(
          (s) => s.id == session.id,
        );
        expect(
          updatedSession.speakers
              .firstWhere((sp) => sp.id == targetSpeaker.id)
              .isExcluded,
          isTrue,
        );

        final included = state.meetings.aiIncludedTurnsForSession(session.id);
        expect(
          included.any(
            (t) =>
                t.speakerName.toLowerCase() == targetSpeaker.name.toLowerCase(),
          ),
          isFalse,
        );

        // Re-enable speaker and exclude a single turn instead
        await state.meetings.setSpeakerExcludedFromAi(
          session.id,
          targetSpeaker.id,
          false,
        );
        final firstTurn = turns.first;
        await state.meetings.editTranscriptTurn(
          session.id,
          firstTurn.id,
          isExcluded: true,
        );
        final afterTurnExcl = state.meetings.aiIncludedTurnsForSession(
          session.id,
        );
        expect(afterTurnExcl.any((t) => t.id == firstTurn.id), isFalse);
      });

      test('translates transcript, clears translations, exports & deletes audio while keeping transcript', () async {
        final session = state.meetings.sessions.first;

        await state.meetings.translateSessionTranscript(session.id, 'Spanish');
        final translatedTurns = state.meetings.turnsForSession(session.id);
        expect(
          translatedTurns.every((t) => t.translatedText.isNotEmpty),
          isTrue,
        );
        expect(
          state.meetings.sessions
              .firstWhere((s) => s.id == session.id)
              .translationTarget,
          equals('Spanish'),
        );

        await state.meetings.clearSessionTranslations(session.id);
        expect(
          state.meetings
              .turnsForSession(session.id)
              .every((t) => t.translatedText.isEmpty),
          isTrue,
        );
        expect(
          state.meetings.sessions
              .firstWhere((s) => s.id == session.id)
              .translationTarget,
          isEmpty,
        );

        // Attach a dummy WAV file to test Export WAV & Delete Audio
        final wavPath = p.join(tempDir.path, 'session_recording.wav');
        await File(wavPath).writeAsBytes(const [82, 73, 70, 70, 0, 0, 0, 0]);
        final withAudio = state.meetings.sessions
            .firstWhere((s) => s.id == session.id)
            .copyWith(audioFilePath: wavPath);
        await db.upsertSession(withAudio);
        state.meetings.sessions = [
          for (final s in state.meetings.sessions)
            s.id == session.id ? withAudio : s,
        ];

        final exportDest = p.join(tempDir.path, 'exported.wav');
        final exportedPath = await state.recording.exportSessionAudioWav(
          session.id,
          destinationPath: exportDest,
        );
        expect(exportedPath, equals(exportDest));
        expect(await File(exportDest).exists(), isTrue);

        final turnCountBefore = state.meetings
            .turnsForSession(session.id)
            .length;
        await state.recording.deleteSessionAudio(session.id);
        expect(await File(wavPath).exists(), isFalse);
        expect(
          state.meetings.sessions
              .firstWhere((s) => s.id == session.id)
              .audioFilePath,
          isNull,
        );
        expect(
          state.meetings.turnsForSession(session.id).length,
          equals(turnCountBefore),
        );
      });

      test('continues recording on a completed session without discarding prior turns', () async {
        final session = state.meetings.sessions.first;
        final initialTurns = state.meetings.turnsForSession(session.id).length;

        await state.recording.continueSessionRecording(session.id);
        expect(state.recording.activeLiveSessionId, equals(session.id));
        expect(state.currentSection, equals(AppSection.sessions));
        expect(
          state.meetings.turnsForSession(session.id).length,
          equals(initialTurns),
        );

        await state.recording.stopLiveSession();
      });
    },
  );

  group('Keywords, Promote-to-Topic & Series Navigation', () {
    test(
      'extracts keywords, promotes to topic, and dismisses keyword',
      () async {
        final session = state.meetings.sessions.first;
        final keywords = await state.meetings.extractSessionKeywords(
          session.id,
        );
        expect(keywords, isNotEmpty);

        final firstKw = keywords.first;
        final topic = await state.meetings.convertSessionKeywordToTopic(
          session.id,
          firstKw.id,
        );
        expect(topic, isNotNull);
        expect(state.meetings.topics.any((t) => t.id == topic!.id), isTrue);
        expect(
          state.meetings.sessions.firstWhere((s) => s.id == session.id).topics,
          contains(topic!.id),
        );

        if (keywords.length >= 2) {
          final secondKw = keywords[1];
          await state.meetings.dismissSessionKeyword(session.id, secondKw.id);
          expect(
            state.meetings
                .keywordsForSession(session.id)
                .any((k) => k.id == secondKw.id),
            isFalse,
          );
        }
      },
    );

    test(
      'computes previous/next navigation across a recurring session series',
      () async {
        final now = DateTime.now();
        final s1 = SessionRecord(
          id: 'ser_1',
          title: 'Weekly Sync #1',
          createdAt: now.subtract(const Duration(days: 14)),
          durationSeconds: 1800,
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.micAndSystem,
          templateId: 'general',
          seriesId: 'series_weekly',
          seriesName: 'Weekly Sync',
        );
        final s2 = SessionRecord(
          id: 'ser_2',
          title: 'Weekly Sync #2',
          createdAt: now.subtract(const Duration(days: 7)),
          durationSeconds: 1800,
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.micAndSystem,
          templateId: 'general',
          seriesId: 'series_weekly',
          seriesName: 'Weekly Sync',
        );
        final s3 = SessionRecord(
          id: 'ser_3',
          title: 'Weekly Sync #3',
          createdAt: now.subtract(const Duration(days: 1)),
          durationSeconds: 1800,
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.micAndSystem,
          templateId: 'general',
          seriesId: 'series_weekly',
          seriesName: 'Weekly Sync',
        );
        for (final s in [s1, s2, s3]) {
          await db.upsertSession(s);
        }
        state.meetings.sessions = [s3, s2, s1, ...state.meetings.sessions];

        final navMid = state.meetings.seriesNavigationFor('ser_2');
        expect(navMid, isNotNull);
        expect(navMid!.index, equals(1));
        expect(navMid.total, equals(3));
        expect(navMid.previous?.id, equals('ser_1'));
        expect(navMid.next?.id, equals('ser_3'));
      },
    );
  });

  group(
    'Chat Grounding Modes, Attached Notes/Docs & Follow-up Suggestions',
    () {
      test('switches grounding mode, attaches note/doc, honors them in chat & produces follow-up suggestions', () async {
        final thread = await state.chat.createChatThread(
          title: 'Grounding Test',
        );
        expect(thread.groundingMode, equals('workspace'));

        await state.chat.setChatGroundingMode(thread.id, 'sources');
        expect(
          state.chat.chatThreads
              .firstWhere((t) => t.id == thread.id)
              .groundingMode,
          equals('sources'),
        );

        final note = await state.docs.createNote(
          title: 'Secret Launch Codeword',
          content: 'The launch codeword for Q4 is ORION-99.',
        );
        await state.chat.toggleChatAttachedNote(thread.id, note.id);
        expect(
          state.chat.chatThreads
              .firstWhere((t) => t.id == thread.id)
              .attachedNoteIds,
          contains(note.id),
        );

        await state.chat.sendChatMessage(
          thread.id,
          'What is the launch codeword?',
        );
        final messages = state.chat.messagesByThread[thread.id] ?? const [];
        expect(messages.length, greaterThanOrEqualTo(2));
        expect(messages.last.role, equals('assistant'));
        expect(
          messages.last.content.contains('ORION-99') ||
              messages.last.citations.any(
                (c) => c.sourceTitle.contains('Secret Launch Codeword'),
              ),
          isTrue,
        );

        final suggestions = state.chat.followUpSuggestionsForThread(thread.id);
        expect(suggestions, isNotEmpty);

        // Assistant mode skips workspace retrieval
        await state.chat.setChatGroundingMode(thread.id, 'assistant');
        await state.chat.sendChatMessage(thread.id, 'Brainstorm release names');
        final assistantReply =
            (state.chat.messagesByThread[thread.id] ?? const []).last;
        expect(assistantReply.citations, isEmpty);
      });
    },
  );

  group('Skill & Custom Template JSON Import/Export, Calendar Snooze, VoxStrings & v4 Backup', () {
    test('exports and imports skills and custom templates via JSON', () async {
      final skill = state.automation.skills.first;
      final exportedSkill = state.automation.exportSkillJson(skill.id);
      expect(exportedSkill, isNotNull);
      expect(jsonDecode(exportedSkill!)['schema'], equals('voxbar.skill.v1'));

      final importedSkill = await state.automation.importSkillJson(
        exportedSkill,
      );
      expect(importedSkill, isNotNull);
      expect(importedSkill!.name, equals(skill.name));
      expect(importedSkill.id, isNot(equals(skill.id)));

      final tpl = await state.meetings.saveCustomTemplate(
        kind: 'note',
        name: 'RFC Draft',
        description: 'Engineering RFC',
        sections: const ['Context', 'Proposal', 'Trade-offs'],
      );
      final exportedTpl = state.meetings.exportCustomTemplateJson(tpl.id);
      expect(exportedTpl, isNotNull);
      expect(jsonDecode(exportedTpl!)['schema'], equals('voxbar.template.v1'));

      final importedTpl = await state.meetings.importCustomTemplateJson(
        exportedTpl,
      );
      expect(importedTpl, isNotNull);
      expect(importedTpl!.name, equals('RFC Draft'));
      expect(
        importedTpl.sections,
        equals(['Context', 'Proposal', 'Trade-offs']),
      );
    });

    test('snoozes and clears snooze on a calendar event', () async {
      final ev = state.calendar.calendarEvents.first;
      await state.calendar.snoozeCalendarEvent(
        ev.id,
        const Duration(minutes: 15),
      );
      final snoozed = state.calendar.calendarEvents.firstWhere(
        (e) => e.id == ev.id,
      );
      expect(snoozed.snoozedUntil, isNotNull);
      expect(snoozed.snoozedUntil!.isAfter(DateTime.now()), isTrue);

      await state.calendar.clearCalendarEventSnooze(ev.id);
      final cleared = state.calendar.calendarEvents.firstWhere(
        (e) => e.id == ev.id,
      );
      expect(cleared.snoozedUntil, isNull);
    });

    test('VoxStrings supports all 16 TalkBar UI locales with fallback normalization', () {
      for (final code in VoxStrings.supportedLocales) {
        final s = VoxStrings.of(code);
        expect(s.navHome, isNotEmpty);
        expect(s.navSettings, isNotEmpty);
        expect(s.commandPalette, isNotEmpty);
      }
      expect(
        VoxStrings.of('zh_Hans').navHome,
        equals(VoxStrings.of('zh-CN').navHome),
      );
      expect(
        VoxStrings.of('unknown-xx').navHome,
        equals(VoxStrings.of('en').navHome),
      );
    });

    test('v4 JSON backup/restore preserves summary variants, keywords, and chat groundingMode', () async {
      final session = state.meetings.sessions.first;
      await state.meetings.selectOrGenerateSummaryVariant(
        session.id,
        templateId: 'general',
        summaryLength: 'concise',
        summaryLanguage: 'fr',
      );
      await state.meetings.extractSessionKeywords(session.id);
      final thread = await state.chat.createChatThread(title: 'Backup Thread');
      await state.chat.setChatGroundingMode(thread.id, 'sources');

      final dump = await db.exportWorkspaceJson();
      expect(dump['schema_version'], greaterThanOrEqualTo(4));
      expect((dump['session_summary_variants'] as List), isNotEmpty);
      expect((dump['session_keywords'] as List), isNotEmpty);

      // Restore into a fresh DB
      final db2 = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'voxbar_v4_restored.db'),
        seedIfEmpty: false,
      );
      await db2.importWorkspaceJson(dump);
      final restoredVariants = await db2.listSessionSummaryVariants();
      final restoredKeywords = await db2.listSessionKeywords();
      final restoredThreads = await db2.listChatThreads();
      expect(
        restoredVariants.any(
          (v) =>
              v.sessionId == session.id &&
              v.summaryLength == 'concise' &&
              v.summaryLanguage == 'fr',
        ),
        isTrue,
      );
      expect(restoredKeywords.any((k) => k.sessionId == session.id), isTrue);
      expect(
        restoredThreads.firstWhere((t) => t.id == thread.id).groundingMode,
        equals('sources'),
      );
      await db2.close();
    });
  });
}
