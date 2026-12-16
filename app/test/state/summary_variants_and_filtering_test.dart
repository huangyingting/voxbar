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

import '../support/temp_dir.dart';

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
      await deleteTempDir(tempDir);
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

      // Editing the notes persists to the session & active variant.
      await state.meetings.editSessionNotes(
        session.id,
        overview: 'Edited executive overview.',
        sections: SessionSummary.parseSections(
          '## Release\n- Ship v4 Friday\n- Freeze on Wednesday\n\n## Risks\n* Flaky CI',
        ),
        decisions: const ['Ship v4 release Friday'],
        openQuestions: const ['Who owns the changelog?'],
      );
      final afterEdit = state.meetings.sessions
          .firstWhere((s) => s.id == session.id)
          .summary!;
      expect(afterEdit.overview, equals('Edited executive overview.'));
      expect(afterEdit.decisions, equals(['Ship v4 release Friday']));
      expect(afterEdit.openQuestions, equals(['Who owns the changelog?']));
      expect(afterEdit.sections.map((s) => s.title), ['Release', 'Risks']);
      expect(afterEdit.takeaways, [
        'Ship v4 Friday',
        'Freeze on Wednesday',
        'Flaky CI',
      ]);
      final reloaded = SessionSummary.fromJson(afterEdit.toJson());
      expect(reloaded.sections.last.bullets, ['Flaky CI']);
      expect(reloaded.openQuestions, ['Who owns the changelog?']);
      expect(afterEdit.toMarkdown(), contains('## Risks\n- Flaky CI'));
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
      });

      test('deletes audio while keeping the transcript', () async {
        final session = state.meetings.sessions.first;

        // Attach a dummy WAV file to delete.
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
        expect(
          state.meetings.turnsForSession(session.id).length,
          equals(initialTurns),
        );

        await state.recording.stopLiveSession();
      });
    },
  );

  group('Keywords & Promote-to-Topic', () {
    test('extracts keywords and promotes one to a topic', () async {
      final session = state.meetings.sessions.first;
      final keywords = await state.meetings.extractSessionKeywords(session.id);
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
    });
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
        await state.chat.updateChatAttachments(
          state.chat.chatThreads
              .firstWhere((t) => t.id == thread.id)
              .copyWith(attachedNoteIds: [note.id]),
        );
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
      expect(jsonDecode(exportedSkill!)['schema'], equals('voxbar.skill.v2'));

      final importedSkill = await state.automation.importSkillJson(
        exportedSkill,
      );
      expect(importedSkill, isNotNull);
      expect(importedSkill!.name, equals(skill.name));
      expect(importedSkill.scope, equals(skill.scope));
      expect(importedSkill.id, isNot(equals(skill.id)));
      expect(state.automation.customSkills.first.id, importedSkill.id);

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

    test(
      'VoxStrings supports all 16 UI locales with fallback normalization',
      () {
        for (final locale in SupportedLocaleInfo.all) {
          final s = VoxStrings.of(locale.code);
          expect(s.locale, locale.code);
          expect(s.settingsTitle, isNotEmpty);
          expect(s.newNote, isNotEmpty);
        }
        expect(
          VoxStrings.of('zh_Hans').settingsTitle,
          equals(VoxStrings.of('zh-CN').settingsTitle),
        );
        expect(
          VoxStrings.of('unknown-xx').settingsTitle,
          equals(VoxStrings.of('en').settingsTitle),
        );
      },
    );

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
