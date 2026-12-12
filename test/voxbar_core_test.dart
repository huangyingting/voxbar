import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/export_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/local_runtime_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late LocalDatabase db;
  late AppState state;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('voxbar_test_');
    db = await LocalDatabase.open(
      customPath: p.join(tempDir.path, 'voxbar_test.db'),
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

  group('LocalDatabase & FTS5 search', () {
    test(
      'seeds workspace records and finds content across FTS5 tables',
      () async {
        expect(state.isInitialized, isTrue);
        expect(state.meetings.sessions, isNotEmpty);
        expect(state.knowledge.knowledgeCards, isNotEmpty);
        expect(state.docs.notes, isNotEmpty);
        expect(state.knowledge.suggestions, isNotEmpty);

        final hits = await db.searchWorkspace('WASAPI');
        expect(hits, isNotEmpty);
        expect(
          hits.any(
            (h) =>
                h.title.toLowerCase().contains('wasapi') ||
                h.snippet.toLowerCase().contains('wasapi'),
          ),
          isTrue,
        );
      },
    );

    test('persists settings and custom notes across queries', () async {
      await state.settingsController.setThemeMode('dark');
      final reloaded = await db.loadSettings();
      expect(reloaded.themeMode, equals('dark'));

      final note = await state.docs.createNote(
        title: 'Local Release Checklist',
        templateName: 'Blank note',
        content: 'Verify FTS5 indexing and offline GGUF inference.',
      );
      final hits = await db.searchWorkspace('GGUF');
      expect(hits.any((h) => h.entityId == note.id), isTrue);
    });
  });

  group('AiRouterService Private AI Mode firewall', () {
    test(
      'blocks cloud BYOK providers when Private AI Mode is enabled',
      () async {
        final router = AiRouterService();
        addTearDown(router.dispose);

        final cloudProvider = const AiProviderProfile(
          id: 'openai-test',
          name: 'OpenAI Test',
          type: AiProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-4o-mini',
          apiKey: 'sk-test-placeholder',
          isLocal: false,
        );

        final settings = WorkspaceSettings(
          privateAiMode: true,
          operationProviderMap: {AiOperation.summary.name: cloudProvider.id},
        );

        await expectLater(
          () => router.summarizeSession(
            session: state.meetings.sessions.first,
            turns: state.meetings.turnsForSession(
              state.meetings.sessions.first.id,
            ),
            template: AppCatalogs.sessionTemplates.first,
            settings: settings,
            providers: [cloudProvider],
          ),
          throwsA(isA<PrivateAiBlockedException>()),
        );
      },
    );

    test(
      'allows built-in local model summary and grounded citations',
      () async {
        final router = AiRouterService();
        addTearDown(router.dispose);

        final res = await router.answerGroundedQuestion(
          question: 'What was decided about Private AI Mode and WASAPI?',
          sessions: state.meetings.sessions,
          turnsBySession: state.meetings.turnsBySession,
          documents: state.knowledge.documents,
          notes: state.docs.notes,
          cards: state.knowledge.knowledgeCards,
          settings: const WorkspaceSettings(privateAiMode: true),
          providers: AppCatalogs.defaultProviders,
        );

        expect(res.content, isNotEmpty);
        expect(res.citations, isNotEmpty);
        expect(res.content, contains('[#1]'));
      },
    );
  });

  group('ExportService', () {
    test('exports all 5 formats with expected extensions and structure', () {
      final session = state.meetings.completedSessions.first;
      final turns = state.meetings.turnsForSession(session.id);
      final items = state.tasks.actionItemsForSession(session.id);

      expect(ExportService.extensionFor(ExportFormat.markdown), 'md');
      expect(ExportService.extensionFor(ExportFormat.plainText), 'txt');
      expect(ExportService.extensionFor(ExportFormat.html), 'html');
      expect(ExportService.extensionFor(ExportFormat.json), 'json');
      expect(ExportService.extensionFor(ExportFormat.srt), 'srt');

      final md = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: items,
        format: ExportFormat.markdown,
      );
      expect(md, contains('# ${session.title}'));

      final txt = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: items,
        format: ExportFormat.plainText,
      );
      expect(txt, contains(session.title.toUpperCase()));

      final html = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: items,
        format: ExportFormat.html,
      );
      expect(html, contains('<!DOCTYPE html>'));
      expect(html, contains(session.title.replaceAll('&', '&amp;')));

      final rawJson = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: items,
        format: ExportFormat.json,
      );
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      expect(decoded['session']['title'], equals(session.title));
      expect(decoded['transcript'], isA<List<dynamic>>());

      final srt = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: items,
        format: ExportFormat.srt,
      );
      expect(srt, contains('-->'));
    });
  });

  group('AppState end-to-end session, knowledge & chat lifecycle', () {
    test('creates live session, records turns, stops with summary & knowledge scan', () async {
      final session = await state.recording.createSession(
        title: 'Flutter Architecture Sync',
        templateId: 'general',
        audioMode: AudioSourceMode.micAndSystem,
        speakers: const [
          SessionSpeaker(id: 'sp1', name: 'Alex', colorHex: '#D98A1C'),
          SessionSpeaker(id: 'sp2', name: 'Maya Chen', colorHex: '#2563EB'),
        ],
        startImmediately: true,
      );

      expect(state.recording.activeLiveSessionId, equals(session.id));
      expect(session.status, equals(SessionStatus.recording));

      await state.recording.appendLiveTurn(
        speakerId: 'sp1',
        text: 'We decided to keep all voice transcripts inside SQLite WAL with zero cloud telemetry.',
      );
      await state.recording.appendLiveTurn(
        speakerId: 'sp2',
        text: 'Action item: Maya will verify llama.cpp GGUF loading on Windows and Android by Friday.',
      );

      expect(state.meetings.turnsForSession(session.id).length, equals(2));

      await state.recording.stopLiveSession();

      expect(state.recording.activeLiveSessionId, isNull);
      final finished = state.meetings.getSessionById(session.id)!;
      expect(finished.status, equals(SessionStatus.completed));
      expect(finished.summary, isNotNull);
      expect(finished.summary!.overview, isNotEmpty);

      // Approve a pending suggestion from the Review Inbox.
      final pendingBefore = state.knowledge.pendingSuggestions;
      expect(pendingBefore, isNotEmpty);
      final initialCards = state.knowledge.knowledgeCards.length;
      final initialContacts = state.knowledge.contacts.length;
      final initialOrgs = state.knowledge.organizations.length;

      await state.knowledge.approveSuggestion(pendingBefore.first);
      expect(
        state.knowledge.knowledgeCards.length +
            state.knowledge.contacts.length +
            state.knowledge.organizations.length,
        greaterThan(initialCards + initialContacts + initialOrgs),
      );
    });

    test(
      'creates grounded chat thread and receives cited local answer',
      () async {
        final thread = await state.chat.createChatThread(
          title: 'New Grounded Chat',
          includeAllKnowledge: true,
        );
        await state.chat.sendChatMessage(
          thread.id,
          'How does Private AI Mode work?',
        );

        final messages = state.chat.messagesByThread[thread.id] ?? [];
        expect(messages.length, equals(2));
        expect(messages.first.role, equals('user'));
        expect(messages.last.role, equals('assistant'));
        expect(messages.last.citations, isNotEmpty);
      },
    );
  });

  group(
    'TalkBar Parity: Dual-Channel VAD, WAV Codec & Transcript Enhancement',
    () {
      Uint8List synthSinePcm16({
        required int sampleRate,
        required int durationMs,
        required double freqHz,
        double amplitude = 0.5,
      }) {
        final count = (sampleRate * durationMs) ~/ 1000;
        final bd = ByteData(count * 2);
        for (var i = 0; i < count; i++) {
          final v = math.sin(2 * math.pi * freqHz * i / sampleRate) * amplitude;
          bd.setInt16(
            i * 2,
            (v * 32767).round().clamp(-32768, 32767),
            Endian.little,
          );
        }
        return bd.buffer.asUint8List();
      }

      test('WavCodec encodes PCM16 and decodes/resamples to 16 kHz mono', () {
        final pcm48k = synthSinePcm16(
          sampleRate: 48000,
          durationMs: 500,
          freqHz: 440,
        );
        final wavBytes = WavCodec.encodePcm16ToWav(
          pcm48k,
          sampleRate: 48000,
          channels: 1,
        );
        final decoded = WavCodec.decodeWavTo16kMono(wavBytes);
        expect(decoded.sampleRate, equals(16000));
        expect(decoded.originalSampleRate, equals(48000));
        expect(decoded.originalChannels, equals(1));
        expect(decoded.durationMs, inInclusiveRange(480, 520));
      });

      test('ChannelVadBuffer detects speech onset, silence tail, and assigns channel speakers', () {
        final micVad = ChannelVadBuffer(
          channel: AudioChannel.mic,
          silenceTailMs: 300,
          minSegmentMs: 200,
        );
        final speechPcm = synthSinePcm16(
          sampleRate: 16000,
          durationMs: 100,
          freqHz: 350,
          amplitude: 0.4,
        );
        final silencePcm = Uint8List(3200); // 100 ms of zeros at 16 kHz mono

        VadSegment? finalized;
        var ts = 0;
        // 400 ms speech
        for (var i = 0; i < 4; i++) {
          finalized = micVad.ingestFrame(
            AudioPcmFrame(
              channel: AudioChannel.mic,
              pcm16: speechPcm,
              sampleRate: 16000,
              timestampMs: ts,
              rms: ChannelVadBuffer.computeRms(speechPcm),
            ),
          );
          ts += 100;
        }
        expect(micVad.isSpeaking, isTrue);
        expect(finalized, isNull);

        // 400 ms silence triggers settled segment
        for (var i = 0; i < 4 && finalized == null; i++) {
          finalized = micVad.ingestFrame(
            AudioPcmFrame(
              channel: AudioChannel.mic,
              pcm16: silencePcm,
              sampleRate: 16000,
              timestampMs: ts,
              rms: ChannelVadBuffer.computeRms(silencePcm),
            ),
          );
          ts += 100;
        }
        expect(finalized, isNotNull);
        expect(finalized!.channel, equals(AudioChannel.mic));
        expect(finalized.diarizedSpeakerHint, equals('You'));
        expect(finalized.durationMs, greaterThanOrEqualTo(300));
      });

      test('imports WAV audio file into session and enhances transcript with accept flow', () async {
        final speech = synthSinePcm16(
          sampleRate: 16000,
          durationMs: 800,
          freqHz: 300,
          amplitude: 0.45,
        );
        final silence = Uint8List(16000 * 2); // 1s silence
        final combined = Uint8List(speech.length + silence.length)
          ..setAll(0, speech)
          ..setAll(speech.length, silence);
        final wav = WavCodec.encodePcm16ToWav(
          combined,
          sampleRate: 16000,
          channels: 1,
        );

        final imported = await state.recording.importAudioWavBytes(
          wavBytes: wav,
          fileName: 'standup_clip.wav',
          title: 'Imported Standup',
        );
        expect(imported, isNotNull);
        expect(state.meetings.turnsForSession(imported!.id), isNotEmpty);

        // Create a session with filler words so transcript enhancement produces a candidate.
        final dirty = await state.recording.createSession(
          title: 'Enhancement Check',
          templateId: 'general',
          audioMode: AudioSourceMode.micAndSystem,
          speakers: const [
            SessionSpeaker(id: 'sp1', name: 'You', colorHex: '#D98A1C'),
          ],
          startImmediately: true,
        );
        await state.recording.appendLiveTurn(
          speakerId: 'sp1',
          text: 'um uh we basically like need to ship the local model today',
        );
        await state.recording.stopLiveSession();

        await state.meetings.enhanceSessionTranscript(dirty.id);
        expect(
          state.meetings.getSessionById(dirty.id)?.enhancementCandidate,
          isNotNull,
        );
        await state.meetings.acceptEnhancementCandidate(dirty.id);
        expect(
          state.meetings.getSessionById(dirty.id)?.enhancementCandidate,
          isNull,
        );
      });
    },
  );

  group('TalkBar Parity: Dictation, Notes AI/Trash, Tasks, Calendar, Workflows & Backup', () {
    test('dictation saves polished entry, repolishes style, and sends to note', () async {
      final entry = await state.dictation.stopAndSaveDictation(
        style: DictationStyle.email,
        rawOverride:
            'um hey team please ship the offline flutter build tomorrow thanks',
        targetApp: 'Mail',
      );
      expect(entry, isNotNull);
      expect(entry!.polishedText, isNotEmpty);
      expect(entry.style, equals(DictationStyle.email));

      await state.dictation.repolishDictation(entry.id, DictationStyle.concise);
      final updated = state.dictation.dictations.firstWhere(
        (d) => d.id == entry.id,
      );
      expect(updated.style, equals(DictationStyle.concise));

      final note = await state.dictation.sendDictationToNote(entry.id);
      expect(note, isNotNull);
      expect(state.docs.notes.any((n) => n.id == note!.id), isTrue);
    });

    test('notes AI actions, voice memo, soft-delete trash, and restore work end-to-end', () async {
      final memo = await state.docs.addVoiceMemoNote(
        title: 'Quick Design Idea',
        transcript:
            'Add compact floating HUD bar and nine accent color presets.',
        durationSeconds: 18,
      );
      expect(memo.isVoiceMemo, isTrue);

      final aiResult = await state.docs.runNotesAi(
        memo.id,
        NotesAiAction.summarize,
        replaceContent: false,
      );
      expect(aiResult, isNotNull);
      expect(aiResult!.trim(), isNotEmpty);

      await state.docs.deleteNote(memo.id);
      expect(state.docs.activeNotes.any((n) => n.id == memo.id), isFalse);
      expect(state.docs.trashedNotes.any((n) => n.id == memo.id), isTrue);

      await state.docs.restoreNote(memo.id);
      expect(state.docs.activeNotes.any((n) => n.id == memo.id), isTrue);

      await state.docs.deleteNote(memo.id, permanent: true);
      expect(state.docs.notes.any((n) => n.id == memo.id), isFalse);
    });

    test(
      'tasks board supports custom labels, priorities, and Kanban column moves',
      () async {
        await state.tasks.addTaskLabel(
          name: 'Release Blocker',
          colorHex: '#DC2626',
        );
        final label = state.tasks.taskLabels.firstWhere(
          (l) => l.name == 'Release Blocker',
        );

        final sessionId = state.meetings.sessions.first.id;
        await state.tasks.addActionItem(
          sessionId: sessionId,
          kind: ActionItemKind.task,
          title: 'Verify Windows WASAPI loopback capture',
          owner: 'Alex',
        );
        final item = state.tasks.actionItems.firstWhere(
          (i) => i.title.contains('Windows WASAPI loopback'),
        );
        await state.tasks.toggleActionItemLabel(item, label.id);
        await state.tasks.setActionItemPriority(
          state.tasks.actionItems.firstWhere((i) => i.id == item.id),
          TaskPriority.urgent,
        );
        await state.tasks.moveActionItemColumn(
          state.tasks.actionItems.firstWhere((i) => i.id == item.id),
          TaskBoardColumn.done,
        );

        final doneItem = state.tasks.actionItems.firstWhere(
          (i) => i.id == item.id,
        );
        expect(doneItem.labelIds, contains(label.id));
        expect(doneItem.priority, equals(TaskPriority.urgent));
        expect(doneItem.boardColumn, equals(TaskBoardColumn.done));
        expect(doneItem.status, equals(ActionItemStatus.done));
      },
    );

    test(
      'calendar imports ICS events and starts a linked recording session',
      () async {
        const sampleIcs = '''
BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:voxbar-test-1@local
SUMMARY:Q3 Privacy Architecture Review
DESCRIPTION:Review local ASR and SQLite encryption
DTSTART:20260715T140000Z
DTEND:20260715T150000Z
LOCATION:https://meet.local/privacy
END:VEVENT
END:VCALENDAR
''';
        final importedCount = await state.calendar.importIcsContent(sampleIcs);
        expect(importedCount, equals(1));
        final ev = state.calendar.calendarEvents.firstWhere(
          (e) => e.title == 'Q3 Privacy Architecture Review',
        );

        final linked = await state.calendar.startSessionFromCalendarEvent(
          ev.id,
        );
        expect(linked, isNotNull);
        expect(linked!.title, equals('Q3 Privacy Architecture Review'));
        await state.recording.stopLiveSession();
      },
    );

    test('skills, workflows, and daily brief execute locally', () async {
      final session = state.meetings.completedSessions.first;
      final skill = state.automation.skills.first;
      final skillOut = await state.automation.runSkillOnSession(
        skill.id,
        session.id,
      );
      expect(skillOut, isNotEmpty);

      final wf = await state.automation.saveWorkflow(
        name: 'Auto Executive Follow-up',
        trigger: WorkflowTrigger.sessionStopped,
        skillId: skill.id,
        autoSaveNote: true,
        autoScanKnowledge: false,
      );
      expect(state.automation.workflows.any((w) => w.id == wf.id), isTrue);

      final ran = await state.automation.runMatchingWorkflows(
        WorkflowTrigger.sessionStopped,
        session: session,
      );
      expect(ran, greaterThanOrEqualTo(1));

      final brief = await state.automation.generateWorkspaceBrief(
        AppCatalogs.briefPresets.first.id,
        saveAsNote: true,
      );
      expect(brief, isNotEmpty);
    });

    test('ExportService VTT & anonymized export plus workspace JSON backup/restore', () async {
      final session = state.meetings.completedSessions.first;
      final turns = state.meetings.turnsForSession(session.id);
      final items = state.tasks.actionItemsForSession(session.id);

      expect(ExportService.extensionFor(ExportFormat.vtt), equals('vtt'));
      final vtt = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: items,
        format: ExportFormat.vtt,
      );
      expect(vtt, startsWith('WEBVTT'));

      final anon = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: items,
        format: ExportFormat.markdown,
        anonymize: true,
      );
      expect(anon, contains('Speaker '));

      // Workspace backup and restore round-trip
      await state.settingsController.setAccentPreset(AccentPreset.teal);
      final backupJson = await state.security.exportWorkspaceBackupJson();
      final decoded = jsonDecode(backupJson) as Map<String, dynamic>;
      expect(decoded['schema_version'], isNotNull);
      expect(decoded['sessions'], isA<List<dynamic>>());

      await state.settingsController.setAccentPreset(AccentPreset.amber);
      expect(state.settings.accentPreset, equals(AccentPreset.amber));

      await state.security.importWorkspaceBackupJson(backupJson);
      expect(state.settings.accentPreset, equals(AccentPreset.teal));
    });
  });

  group(
    'TalkBar 0.3.7 Local Model Catalog, SHA-256, Runtimes & Hybrid RAG Parity',
    () {
      HttpOverrides? previousHttpOverrides;

      setUp(() {
        previousHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
      });

      tearDown(() {
        HttpOverrides.global = previousHttpOverrides;
      });

      test('catalog contains all 25 local models (21 TalkBar 0.3.7 + SenseVoice Small INT8 + 3 Cohere Transcribe 2.0 Nano) with valid URLs and hashes', () {
        final models = AppCatalogs.localModels;
        expect(models.length, equals(25));
        expect(
          models.where((m) => m.kind == LocalModelKind.llm).length,
          equals(8),
        );
        expect(
          models.where((m) => m.kind == LocalModelKind.embedding).length,
          equals(1),
        );
        expect(
          models.where((m) => m.kind == LocalModelKind.asr).length,
          equals(11),
        );
        expect(
          models.where((m) => m.kind == LocalModelKind.vad).length,
          equals(1),
        );
        expect(
          models.where((m) => m.kind == LocalModelKind.diarizer).length,
          equals(4),
        );

        final shaHex = RegExp(r'^[0-9a-f]{64}$');
        var totalArtifacts = 0;
        for (final m in models) {
          expect(AppCatalogs.modelById(m.id)?.id, equals(m.id));
          expect(m.artifacts, isNotEmpty);
          for (final art in m.artifacts) {
            totalArtifacts++;
            expect(art.downloadUrl, startsWith('https://huggingface.co/'));
            expect(art.sizeBytes, greaterThan(0));
            expect(
              shaHex.hasMatch(art.sha256),
              isTrue,
              reason: '${m.id}/${art.fileName} has invalid SHA-256',
            );
          }
        }
        expect(totalArtifacts, equals(38));

        // Legacy model ID migration
        expect(
          WorkspaceSettings.normalizeLegacyModelId('qwen3.5-4b-q4km'),
          equals('qwen3.5-4b'),
        );
        expect(
          WorkspaceSettings.normalizeLegacyModelId('whisper-small-q5'),
          equals('whisperSmall'),
        );
        expect(
          WorkspaceSettings.normalizeLegacyModelId('sensevoice-small'),
          equals('sensevoice-small-int8'),
        );
        expect(
          WorkspaceSettings.normalizeLegacyModelId('silero-vad-v5'),
          equals('silero-vad'),
        );
        expect(
          WorkspaceSettings.normalizeLegacyModelId('3dspeaker-eres2net-onnx'),
          equals('sortformer-4spk'),
        );
      });

      test('ModelDownloadService supports Range resume, SHA-256 verify, tamper detection, multi-file and safe tar.gz', () async {
        final payload = Uint8List.fromList(
          List<int>.generate(4096, (i) => (i * 31 + 7) & 0xFF),
        );
        final payloadHash = sha256.convert(payload).toString();

        final part2 = Uint8List.fromList(utf8.encode('voxbar-bundle-file-2'));
        final part2Hash = sha256.convert(part2).toString();

        // Build a safe tar.gz archive
        final safeArchive = Archive()
          ..addFile(
            ArchiveFile.bytes('model/vocab.txt', utf8.encode('hello\nworld')),
          );
        final safeTarGz = Uint8List.fromList(
          GZipEncoder().encode(TarEncoder().encode(safeArchive)),
        );
        final safeTarGzHash = sha256.convert(safeTarGz).toString();

        // Build a Zip-Slip tar.gz archive
        final evilArchive = Archive()
          ..addFile(ArchiveFile.bytes('../escape.txt', utf8.encode('pwned')));
        final evilTarGz = Uint8List.fromList(
          GZipEncoder().encode(TarEncoder().encode(evilArchive)),
        );
        final evilTarGzHash = sha256.convert(evilTarGz).toString();

        var sawRangeHeader = false;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        server.listen((req) async {
          Uint8List? data;
          if (req.uri.path == '/single.bin') data = payload;
          if (req.uri.path == '/part2.bin') data = part2;
          if (req.uri.path == '/safe.tar.gz') data = safeTarGz;
          if (req.uri.path == '/evil.tar.gz') data = evilTarGz;
          if (data == null) {
            req.response.statusCode = 404;
            await req.response.close();
            return;
          }
          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range != null && range.startsWith('bytes=')) {
            final start = int.parse(range.substring(6).split('-').first);
            sawRangeHeader = true;
            final slice = data.sublist(start);
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentLengthHeader,
              slice.length,
            );
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-${data.length - 1}/${data.length}',
            );
            req.response.add(slice);
          } else {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.set(
              HttpHeaders.contentLengthHeader,
              data.length,
            );
            req.response.add(data);
          }
          await req.response.close();
        });

        final base = 'http://127.0.0.1:${server.port}';
        final modelsRoot = p.join(tempDir.path, 'dl_models');
        final downloader = ModelDownloadService(customModelsDir: modelsRoot);

        // 1. Resumable single-file download + SHA-256 verification
        final singleSpec = LocalModelSpec(
          id: 'test-single',
          name: 'Test Single',
          family: 'Test',
          kind: LocalModelKind.vad,
          sizeLabel: '4 KB',
          sizeBytes: payload.length,
          ramRequirementGb: 1,
          downloadUrl: '$base/single.bin',
          fileName: 'single.bin',
          sha256: payloadHash,
          description: 'Single file resume test',
        );
        await Directory(modelsRoot).create(recursive: true);
        await File(p.join(modelsRoot, 'single.bin.part'))
            .writeAsBytes(payload.sublist(0, 1024));

        await downloader.downloadModel(spec: singleSpec, onProgress: (_) {});
        expect(sawRangeHeader, isTrue);
        final downloadedPath = await downloader.resolveRuntimePath(singleSpec);
        expect(downloadedPath, isNotNull);
        expect(await File(downloadedPath!).length(), equals(payload.length));
        final verified = await downloader.verifyModel(singleSpec);
        expect(verified.verified, isTrue);

        // Tamper detection
        final tampered = Uint8List.fromList(
          await File(downloadedPath).readAsBytes(),
        );
        tampered[10] ^= 0xFF;
        await File(downloadedPath).writeAsBytes(tampered);
        final tamperedCheck = await downloader.verifyModel(singleSpec);
        expect(tamperedCheck.verified, isFalse);

        // Hash mismatch on download throws ModelIntegrityException
        final badHashSpec = LocalModelSpec(
          id: 'test-bad-hash',
          name: 'Bad Hash',
          family: 'Test',
          kind: LocalModelKind.vad,
          sizeLabel: '4 KB',
          sizeBytes: payload.length,
          ramRequirementGb: 1,
          downloadUrl: '$base/single.bin',
          fileName: 'bad_hash.bin',
          sha256: '0' * 64,
          description: 'Mismatch test',
        );
        await expectLater(
          () => downloader.downloadModel(spec: badHashSpec, onProgress: (_) {}),
          throwsA(isA<ModelIntegrityException>()),
        );
        expect(
          await File(p.join(modelsRoot, 'bad_hash.bin')).exists(),
          isFalse,
        );

        // 2. Multi-file bundle download
        final bundleSpec = LocalModelSpec(
          id: 'test-bundle',
          name: 'Test Bundle',
          family: 'Test',
          kind: LocalModelKind.diarizer,
          sizeLabel: '4 KB',
          sizeBytes: payload.length + part2.length,
          ramRequirementGb: 2,
          downloadUrl: '$base/single.bin',
          fileName: 'test-bundle',
          files: [
            ModelFileArtifact(
              fileName: 'a.bin',
              downloadUrl: '$base/single.bin',
              sizeBytes: payload.length,
              sha256: payloadHash,
            ),
            ModelFileArtifact(
              fileName: 'b.bin',
              downloadUrl: '$base/part2.bin',
              sizeBytes: part2.length,
              sha256: part2Hash,
            ),
          ],
          description: 'Multi-file bundle test',
        );
        await downloader.downloadModel(spec: bundleSpec, onProgress: (_) {});
        final bundleDir = await downloader.directoryForModel(bundleSpec);
        expect(await File(p.join(bundleDir.path, 'a.bin')).exists(), isTrue);
        expect(await File(p.join(bundleDir.path, 'b.bin')).exists(), isTrue);
        expect((await downloader.verifyModel(bundleSpec)).verified, isTrue);

        // 3. Safe tar.gz extraction
        final archiveSpec = LocalModelSpec(
          id: 'test-archive',
          name: 'Test Archive',
          family: 'Test',
          kind: LocalModelKind.asr,
          sizeLabel: '1 KB',
          sizeBytes: safeTarGz.length,
          ramRequirementGb: 2,
          downloadUrl: '$base/safe.tar.gz',
          fileName: 'safe.tar.gz',
          sha256: safeTarGzHash,
          isArchive: true,
          description: 'Safe tar.gz extraction test',
        );
        await downloader.downloadModel(spec: archiveSpec, onProgress: (_) {});
        final extractedDir = await downloader.directoryForModel(archiveSpec);
        expect(
          await File(p.join(extractedDir.path, 'model', 'vocab.txt'))
              .readAsString(),
          equals('hello\nworld'),
        );

        // 4. Zip-Slip rejection
        final evilSpec = LocalModelSpec(
          id: 'test-evil-archive',
          name: 'Evil Archive',
          family: 'Test',
          kind: LocalModelKind.asr,
          sizeLabel: '1 KB',
          sizeBytes: evilTarGz.length,
          ramRequirementGb: 2,
          downloadUrl: '$base/evil.tar.gz',
          fileName: 'evil.tar.gz',
          sha256: evilTarGzHash,
          isArchive: true,
          description: 'Zip-Slip protection test',
        );
        await expectLater(
          () => downloader.downloadModel(spec: evilSpec, onProgress: (_) {}),
          throwsA(isA<ModelIntegrityException>()),
        );
        expect(await File(p.join(modelsRoot, 'escape.txt')).exists(), isFalse);
      });

      test('AiRouterService supports BGE-M3 hybrid RAG embeddings and Ollama /api/ps + unload', () async {
        String? unloadedModel;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        server.listen((req) async {
          final bodyStr = await utf8.decoder.bind(req).join();
          if (req.uri.path == '/api/ps') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'models': [
                  {
                    'name': 'qwen3.5:4b',
                    'size': 2800000000,
                    'size_vram': 2600000000,
                    'expires_at': '2026-08-01T12:00:00Z',
                  },
                ],
              }),
            );
          } else if (req.uri.path == '/api/generate') {
            final parsed = jsonDecode(bodyStr) as Map<String, dynamic>;
            if (parsed['keep_alive'] == 0) {
              unloadedModel = parsed['model'] as String?;
            }
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({'done': true}));
          } else if (req.uri.path == '/v1/embeddings') {
            final parsed = jsonDecode(bodyStr) as Map<String, dynamic>;
            final inputs = List<String>.from(parsed['input'] as List);
            final data = <Map<String, dynamic>>[];
            for (var i = 0; i < inputs.length; i++) {
              final text = inputs[i].toLowerCase();
              // Give query and WASAPI/loopback content aligned vector [1, 0, 0]
              final aligned =
                  text.contains('audio') ||
                  text.contains('wasapi') ||
                  text.contains('capture');
              data.add({
                'index': i,
                'embedding': aligned ? [1.0, 0.0, 0.0] : [0.0, 1.0, 0.0],
              });
            }
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({'data': data}));
          } else {
            req.response.statusCode = 404;
          }
          await req.response.close();
        });

        final base = 'http://127.0.0.1:${server.port}';
        final router = AiRouterService();
        addTearDown(router.dispose);

        // Ollama /api/ps & unload
        final ollamaProfile = AiProviderProfile(
          id: 'ollama-mock',
          name: 'Ollama Mock',
          type: AiProviderType.ollama,
          baseUrl: base,
          modelId: 'qwen3.5:4b',
          isLocal: true,
        );
        final running = await router.listOllamaRunningModels(ollamaProfile);
        expect(running.length, equals(1));
        expect(running.first.name, equals('qwen3.5:4b'));
        expect(running.first.sizeVramBytes, equals(2600000000));

        final unloaded = await router.unloadOllamaModel(
          ollamaProfile,
          'qwen3.5:4b',
        );
        expect(unloaded, isTrue);
        expect(unloadedModel, equals('qwen3.5:4b'));

        // BGE-M3 embeddings + cosine similarity + hybrid RAG
        expect(
          AiRouterService.cosineSimilarity([1, 0], [1, 0]),
          closeTo(1.0, 1e-6),
        );
        expect(
          AiRouterService.cosineSimilarity([1, 0], [0, 1]),
          closeTo(0.0, 1e-6),
        );

        final settings = WorkspaceSettings(
          privateAiMode: true,
          embeddingServerUrl: base,
        );
        final vecs = await router.embedTexts([
          'audio capture',
          'unrelated',
        ], settings);
        expect(vecs, isNotNull);
        expect(vecs!.length, equals(2));

        final rag = await router.answerGroundedQuestion(
          question: 'Explain audio capture strategy',
          sessions: state.meetings.sessions,
          turnsBySession: state.meetings.turnsBySession,
          documents: state.knowledge.documents,
          notes: state.docs.notes,
          cards: state.knowledge.knowledgeCards,
          settings: settings,
          providers: AppCatalogs.defaultProviders,
        );
        expect(rag.citations, isNotEmpty);
        expect(rag.content, contains('[#1]'));
      });

      test('LiveTranscriptionService routes ONNX /transcribe, /diarize and normalizes Whisper /inference URL', () async {
        var sawWhisperInference = false;
        var sawOnnxTranscribe = false;
        var sawOnnxDiarize = false;

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        server.listen((req) async {
          await req.drain<void>();
          req.response.headers.contentType = ContentType.json;
          if (req.uri.path == '/inference') {
            sawWhisperInference = true;
            req.response.write(
              jsonEncode({'text': 'Whisper local caption ok'}),
            );
          } else if (req.uri.path == '/transcribe') {
            sawOnnxTranscribe = true;
            req.response.write(
              jsonEncode({'text': 'Parakeet ONNX caption ok'}),
            );
          } else if (req.uri.path == '/diarize') {
            sawOnnxDiarize = true;
            req.response.write(jsonEncode({'speaker': 'Speaker 2'}));
          } else {
            req.response.statusCode = 404;
          }
          await req.response.close();
        });

        final base = 'http://127.0.0.1:${server.port}';
        final svc = LiveTranscriptionService(
          audioCapture: AudioCaptureService(),
        );
        addTearDown(svc.dispose);

        final seg = VadSegment(
          channel: AudioChannel.system,
          pcm16: Uint8List(3200),
          sampleRate: 16000,
          startMs: 0,
          endMs: 200,
          peakRms: 0.2,
          zeroCrossingRate: 0.05,
          reason: VadTriggerReason.settled,
          diarizedSpeakerHint: 'Remote Speaker',
        );
        final wavBytes = WavCodec.encodePcm16ToWav(
          seg.pcm16,
          sampleRate: 16000,
        );

        // 1. Whisper URL normalization (base URL without /inference)
        final whisperRes = await svc.transcribeSegment(
          segment: seg,
          settings: WorkspaceSettings(
            privateAiMode: true,
            activeAsrModelId: 'whisperTurbo',
            whisperServerUrl: base,
          ),
          providers: AppCatalogs.defaultProviders,
        );
        expect(sawWhisperInference, isTrue);
        expect(whisperRes.text, equals('Whisper local caption ok'));

        // 2. ONNX ASR dispatch (parakeetV3)
        final onnxRes = await svc.transcribeSegment(
          segment: seg,
          settings: WorkspaceSettings(
            privateAiMode: true,
            activeAsrModelId: 'parakeetV3',
            onnxWorkerUrl: base,
          ),
          providers: AppCatalogs.defaultProviders,
        );
        expect(sawOnnxTranscribe, isTrue);
        expect(onnxRes.text, equals('Parakeet ONNX caption ok'));

        // 3. ONNX diarizer dispatch
        final diarSpeaker = await svc.diarizeWithOnnxWorker(
          wavBytes: wavBytes,
          settings: WorkspaceSettings(
            privateAiMode: true,
            activeDiarizerModelId: 'sortformer-4spk',
            onnxWorkerUrl: base,
          ),
        );
        expect(sawOnnxDiarize, isTrue);
        expect(diarSpeaker, equals('Speaker 2'));
      });

      test('AppState supports per-kind model selection, provider CRUD, and runtime status inspection', () async {
        await state.models.selectActiveLocalModel('gemma4-e4b');
        await state.models.selectActiveLocalModel('parakeetV3');
        await state.models.selectActiveLocalModel('ultra-sortformer-8spk');
        await state.models.selectActiveLocalModel('bge-m3-q4-k-m');

        expect(state.settings.activeLocalModelId, equals('gemma4-e4b'));
        expect(state.settings.activeAsrModelId, equals('parakeetV3'));
        expect(
          state.settings.activeDiarizerModelId,
          equals('ultra-sortformer-8spk'),
        );
        expect(state.settings.activeEmbeddingModelId, equals('bge-m3-q4-k-m'));

        // Provider CRUD
        const custom = AiProviderProfile(
          id: 'lan-vllm',
          name: 'LAN vLLM',
          type: AiProviderType.openAiCompatible,
          baseUrl: 'http://192.168.1.25:8000/v1',
          modelId: 'Qwen/Qwen3.5-4B',
          isLocal: true,
        );
        await state.settingsController.upsertProvider(custom);
        expect(state.providers.any((p) => p.id == 'lan-vllm'), isTrue);

        await state.settingsController.updateOperationProvider(
          AiOperation.groundedChat,
          'lan-vllm',
        );
        await state.settingsController.deleteProvider('lan-vllm');
        expect(state.providers.any((p) => p.id == 'lan-vllm'), isFalse);
        expect(
          state.settings.operationProviderMap[AiOperation.groundedChat.name],
          equals('builtin-local'),
        );

        // Cannot delete builtin-local
        await state.settingsController.deleteProvider('builtin-local');
        expect(state.providers.any((p) => p.id == 'builtin-local'), isTrue);

        // LocalRuntimeService status inspection covers all 4 roles
        final statuses = await state.localRuntime.inspectAllStatuses(
          state.settings,
        );
        expect(statuses.keys, containsAll(LocalRuntimeService.allRoles));
      });
    },
  );
}
