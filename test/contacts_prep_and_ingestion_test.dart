import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/audio_playback_service.dart';
import 'package:voxbar/services/audio_transcode_service.dart';
import 'package:voxbar/services/calendar_sync_service.dart';
import 'package:voxbar/services/document_ingest_service.dart';
import 'package:voxbar/services/external_connectors_service.dart';

import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/services/native_platform_bridge.dart';
import 'package:voxbar/services/vault_security_service.dart';
import 'package:voxbar/services/zip_backup_service.dart';
import 'package:voxbar/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Allow real loopback HttpServer calls in connector & calendar sync tests.
  HttpOverrides.global = null;

  late Directory tempDir;
  late LocalDatabase db;
  late AppState state;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('voxbar_v5_test_');
    db = await LocalDatabase.open(
      customPath: p.join(tempDir.path, 'voxbar_v5.db'),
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

  group('1 & 2. Contacts, Meeting History & Automated Pre-Meeting Prep Briefs', () {
    test('discovers contacts from speakers/events, builds cross-meeting timeline, and generates prep brief', () async {
      final session = state.meetings.sessions.first;
      await db.upsertTurn(
        TranscriptTurn(
          id: 'turn_v5_elena',
          sessionId: session.id,
          speakerId: 'sp_elena',
          speakerName: 'Elena Vance',
          text:
              'We must finalize the Q4 privacy audit checklist before Friday.',
          startSeconds: 1,
          endSeconds: 7,
        ),
      );
      await state.initialize();

      final event = CalendarEventRecord(
        id: 'evt_v5_sync',
        title: 'Q4 Privacy Audit Sync with Elena Vance',
        startsAt: DateTime.now().add(const Duration(minutes: 10)),
        endsAt: DateTime.now().add(const Duration(minutes: 40)),
        meetingUrl: 'https://meet.google.com/abc-defg-hij',
        attendees: const ['elena.vance@acme.io', 'Alex Rivera'],
        source: 'local',
        createdAt: DateTime.now(),
      );
      await db.upsertCalendarEvent(event);
      await state.initialize();

      final discovered = await state.knowledge.discoverContactsFromHistory();
      expect(discovered, greaterThan(0));
      final elena = state.knowledge.contacts.firstWhere(
        (c) => c.name.toLowerCase().contains('elena'),
      );

      final timeline = state.knowledge.timelineForContact(elena);
      expect(timeline.totalMeetings, greaterThanOrEqualTo(1));
      expect(timeline.upcomingEvents.any((e) => e.id == event.id), isTrue);

      // Due-window auto-prep detection via CalendarSyncService
      final due = state.calendarSync.findEventsDueForAutoPrep(
        events: state.calendar.calendarEvents,
        existingPreps: state.calendar.meetingPreps,
        defaultWindowMinutes: 15,
      );
      expect(due.any((e) => e.id == event.id), isTrue);

      // Generate & persist Pre-Meeting Prep Brief
      final brief = await state.calendar.generateMeetingPrepForEvent(event);
      expect(brief.calendarEventId, equals(event.id));
      expect(brief.summaryMarkdown, contains(event.title));
      expect(brief.talkingPoints, isNotEmpty);

      // Persisted in SQLite v5 table
      final stored = await db.listMeetingPreps();
      expect(stored.any((b) => b.id == brief.id), isTrue);
    });
  });

  group('3. Real Document Ingestion (DOCX/PDF/MD) & Chunk-Level RAG', () {
    test('ingests Markdown, synthetic OOXML DOCX, and PDF text streams into indexed chunks', () async {
      final ingest = const DocumentIngestService();

      // 1) Markdown file
      final mdFile = File(p.join(tempDir.path, 'architecture.md'));
      await mdFile.writeAsString(
        '# VoxBar Zero-Cloud Architecture\n\n'
                'All audio frames stay on-device using WASAPI loopback and whisper.cpp.\n'
                'Chunk-level RAG retrieves exact document passages for every Ask AI query.\n' *
            12,
      );
      final mdDoc = await state.knowledge.ingestDocumentFromPath(
        filePath: mdFile.path,
      );
      expect(mdDoc, isNotNull);
      expect(mdDoc!.fileType, equals('md'));
      final mdChunks = await db.listDocumentChunks(documentId: mdDoc.id);
      expect(mdChunks, isNotEmpty);

      // 2) Synthetic OOXML .docx (ZIP containing word/document.xml)
      final docxArchive = Archive();
      const docXml =
          '<?xml version="1.0" encoding="UTF-8"?>'
          '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
          '<w:body><w:p><w:r><w:t>Quarterly Enterprise Security Policy: AES-256 vault backup required.</w:t></w:r></w:p></w:body>'
          '</w:document>';
      final xmlBytes = utf8.encode(docXml);
      docxArchive.addFile(
        ArchiveFile('word/document.xml', xmlBytes.length, xmlBytes),
      );
      final docxPath = p.join(tempDir.path, 'security_policy.docx');
      await File(docxPath).writeAsBytes(ZipEncoder().encode(docxArchive));

      final docxRes = await ingest.ingestFile(filePath: docxPath);
      expect(docxRes.format, equals('docx'));
      expect(
        docxRes.document.content,
        contains('Quarterly Enterprise Security Policy'),
      );
      expect(docxRes.chunks, isNotEmpty);

      // 3) Minimal PDF with Tj text operator
      const pdfContent =
          '%PDF-1.4\n'
          '1 0 obj << /Length 58 >> stream\n'
          'BT /F1 12 Tf 72 720 Td (VoxBar PDF Ingestion Milestone Verified) Tj ET\n'
          'endstream endobj\n%%EOF\n';
      final pdfPath = p.join(tempDir.path, 'milestone.pdf');
      await File(pdfPath).writeAsString(pdfContent);
      final pdfRes = await ingest.ingestFile(filePath: pdfPath);
      expect(pdfRes.format, equals('pdf'));
      expect(
        pdfRes.document.content,
        contains('VoxBar PDF Ingestion Milestone Verified'),
      );

      // 4) Chunk-level RAG search via AppState & DocumentIngestService
      final docxSaved = await state.knowledge.ingestDocumentFromPath(
        filePath: docxPath,
      );
      expect(docxSaved, isNotNull);
      final hits = state.knowledge.searchDocumentChunks(
        'Enterprise Security Policy',
      );
      expect(hits, isNotEmpty);
      expect(hits.first.content, contains('AES-256 vault backup'));
    });
  });

  group(
    '4. Audio Playback, Synced Transcript Scrubber, Import & Mic Self-Test',
    () {
      test('generates WAV, probes duration, imports WAV, syncs playback turns, and evaluates mic test', () async {
        final transcode = const AudioTranscodeService();
        final wavPath = p.join(tempDir.path, 'meeting_clip.wav');
        await transcode.writeSyntheticWav(
          destinationPath: wavPath,
          durationMs: 2000,
          frequencyHz: 440,
        );

        final playback = AudioPlaybackService();
        final durationMs = await playback.probeDurationMs(wavPath);
        expect(durationMs, inInclusiveRange(1950, 2050));

        final imported = await transcode.importAudioToWav(
          sourcePath: wavPath,
          outputDirectoryPath: p.join(tempDir.path, 'imported'),
        );
        expect(imported.sourceFormat, equals('wav'));
        expect(await File(imported.wavPath).exists(), isTrue);

        await playback.load(imported.wavPath, durationMs: durationMs);
        await playback.seekTo(1200);
        expect(playback.state.positionMs, equals(1200));

        const turns = [
          TranscriptTurn(
            id: 't1',
            sessionId: 's1',
            speakerId: 'sp1',
            speakerName: 'You',
            text: 'Opening remarks',
            startSeconds: 0,
            endSeconds: 1,
          ),
          TranscriptTurn(
            id: 't2',
            sessionId: 's1',
            speakerId: 'sp2',
            speakerName: 'Guest',
            text: 'Second turn',
            startSeconds: 1,
            endSeconds: 2,
          ),
        ];
        expect(
          AudioPlaybackService.activeTurnIndexForPosition(
            turns,
            playback.state.positionMs,
          ),
          equals(1),
        );
        await playback.dispose();

        // Mic self-test evaluation
        final goodMic = transcode.evaluateMicSamples(
          rmsSamples: const [0.05, 0.14, 0.22, 0.11],
          recordingPath: wavPath,
        );
        expect(goodMic.passed, isTrue);
        expect(goodMic.peakRms, closeTo(0.22, 0.001));

        final silentMic = transcode.evaluateMicSamples(
          rmsSamples: const [0.001, 0.002],
        );
        expect(silentMic.passed, isFalse);
      });
    },
  );

  group('5. Encrypted Vault, App Lock & .voxvault Authenticated Backup', () {
    test('configures PBKDF2 PIN, locks/unlocks, derives SQLCipher key, and round-trips .voxvault', () async {
      final vault = const VaultSecurityService();

      // Configure PIN via AppState & verify DB persistence
      await state.security.enableVaultPassphrase(
        passphrase: '8426',
        autoLockMinutes: 5,
      );
      expect(state.security.vaultConfig.appLockEnabled, isTrue);
      expect(state.security.vaultConfig.hasPin, isTrue);

      state.security.lockVaultNow();
      expect(state.security.isVaultLocked, isTrue);
      expect(state.security.unlockVaultWithPassphrase('0000'), isFalse);
      expect(state.security.isVaultLocked, isTrue);
      expect(state.security.unlockVaultWithPassphrase('8426'), isTrue);
      expect(state.security.isVaultLocked, isFalse);

      // SQLCipher 256-bit key derivation
      final keyHex = vault.deriveSqlCipherKeyHex(
        passphrase: 'strong-passphrase',
        saltHex: state.security.vaultConfig.pinSaltHex,
        iterations: 2000,
      );
      expect(keyHex.length, equals(64));

      // Export & decrypt .voxvault encrypted ZIP backup
      final vaultPath = p.join(tempDir.path, 'backup.voxvault');
      final zipService = const ZipBackupService();
      final exportSummary = await zipService.exportEncryptedVaultBackup(
        db: db,
        destinationVaultPath: vaultPath,
        passphrase: 'vault-secret-passphrase',
        vault: vault,
      );
      expect(await File(vaultPath).exists(), isTrue);
      expect(exportSummary.totalBytes, greaterThan(64));

      // Wrong passphrase must throw VaultDecryptionException
      await expectLater(
        () => zipService.importEncryptedVaultBackup(
          db: db,
          vaultPath: vaultPath,
          passphrase: 'wrong-passphrase',
          mediaRestoreDirPath: p.join(tempDir.path, 'restore_fail'),
          vault: vault,
        ),
        throwsA(isA<VaultDecryptionException>()),
      );

      // Tampered ciphertext must throw VaultDecryptionException
      final raw = await File(vaultPath).readAsBytes();
      raw[raw.length - 40] ^= 0xFF;
      final tamperedPath = p.join(tempDir.path, 'tampered.voxvault');
      await File(tamperedPath).writeAsBytes(raw);
      await expectLater(
        () => zipService.importEncryptedVaultBackup(
          db: db,
          vaultPath: tamperedPath,
          passphrase: 'vault-secret-passphrase',
          mediaRestoreDirPath: p.join(tempDir.path, 'restore_tampered'),
          vault: vault,
        ),
        throwsA(isA<VaultDecryptionException>()),
      );

      // Valid passphrase restores cleanly
      final restoreSummary = await zipService.importEncryptedVaultBackup(
        db: db,
        vaultPath: vaultPath,
        passphrase: 'vault-secret-passphrase',
        mediaRestoreDirPath: p.join(tempDir.path, 'restore_ok'),
        vault: vault,
      );
      expect(restoreSummary.verifiedChecksum, isTrue);
    });
  });

  group('6 & 7. Native Platform Bridge, Hotkeys, Autostart & Shared Inbox', () {
    test('reports capabilities, registers hotkeys, writes/removes Linux autostart, and scans shared inbox', () async {
      final bridge = NativePlatformBridge();
      final caps = bridge.getCapabilities();
      expect(caps.platform, isNotEmpty);

      final statuses = await bridge.registerGlobalHotkeys(const {
        'toggle_recording': 'Ctrl+Shift+R',
        'toggle_dictation': 'Ctrl+Shift+D',
      });
      expect(statuses.length, equals(2));
      expect(statuses.every((s) => s.registered), isTrue);

      if (Platform.isLinux) {
        final autostartDir = p.join(tempDir.path, 'autostart');
        final enabled = await bridge.setAutoStartEnabled(
          true,
          linuxAutostartDirOverride: autostartDir,
        );
        expect(enabled, isTrue);
        final desktopFile = File(p.join(autostartDir, 'voxbar.desktop'));
        expect(await desktopFile.exists(), isTrue);
        expect(await desktopFile.readAsString(), contains('Name=VoxBar'));

        final disabled = await bridge.setAutoStartEnabled(
          false,
          linuxAutostartDirOverride: autostartDir,
        );
        expect(disabled, isTrue);
        expect(await desktopFile.exists(), isFalse);
      }

      // Shared inbox discovery (ReplayKit / Share Extension staging)
      final inboxDir = Directory(p.join(tempDir.path, 'shared_inbox'));
      await inboxDir.create(recursive: true);
      await File(p.join(inboxDir.path, 'replay_clip.wav'))
          .writeAsBytes(const [1, 2, 3, 4]);
      await File(p.join(inboxDir.path, 'briefing.md')).writeAsString('# Notes');
      final items = await bridge.scanSharedInbox(
        inboxDirectoryOverride: inboxDir.path,
      );
      expect(items.length, equals(2));
      expect(items.any((i) => i.kind == 'audio'), isTrue);
      expect(items.any((i) => i.kind == 'document'), isTrue);

      await bridge.dispose();
    });
  });

  group('8. Native In-Process Local AI via Dart FFI', () {
    test('probes native C-API engines cleanly without crashing when shared libraries are absent', () {
      final ffiService = NativeFfiEngineService(
        additionalSearchPaths: [p.join(tempDir.path, 'no_libs_here')],
      );
      final snap = ffiService.probeAllEngines(modelsDirectory: tempDir.path);
      expect(snap.all.length, equals(8));
      expect(snap.llama.engineName, contains('llama.cpp'));
      expect(snap.whisper.engineName, contains('whisper.cpp'));
      expect(snap.crispAsr.engineName, contains('CrispASR'));
      expect(snap.sherpaOnnx.engineName, contains('sherpa-onnx'));
      expect(snap.voxbarWhisperShim?.engineName, contains('VoxBar'));
      expect(snap.voxbarLlmShim?.engineName, contains('VoxBar'));
      expect(ffiService.tryInitLlamaBackend(), isFalse);
      expect(ffiService.tryReadWhisperSystemInfo(), isNull);
    });
  });

  group(
    '9. Live Calendar Sync & External Export Connectors + Private AI Firewall',
    () {
      test('syncs Google, Outlook, and ICS calendars against local loopback server and enforces Private AI Mode', () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        final baseUrl = 'http://127.0.0.1:${server.port}';
        server.listen((req) async {
          if (req.uri.path.contains('google')) {
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'items': [
                  {
                    'id': 'gcal_101',
                    'summary': 'Google Sync Sprint Review',
                    'start': {'dateTime': '2026-06-15T15:00:00Z'},
                    'end': {'dateTime': '2026-06-15T15:45:00Z'},
                    'hangoutLink': 'https://meet.google.com/sprint-rev',
                    'attendees': [
                      {'displayName': 'Maya Lin', 'email': 'maya@acme.io'},
                    ],
                  },
                ],
              }),
            );
          } else if (req.uri.path.contains('outlook')) {
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'value': [
                  {
                    'id': 'ms_202',
                    'subject': 'Teams Customer Architecture Call',
                    'start': {'dateTime': '2026-06-16T17:00:00Z'},
                    'end': {'dateTime': '2026-06-16T18:00:00Z'},
                    'onlineMeeting': {
                      'joinUrl':
                          'https://teams.microsoft.com/l/meetup-join/xyz',
                    },
                    'attendees': [
                      {
                        'emailAddress': {
                          'name': 'Devon Cho',
                          'address': 'devon@partner.com',
                        },
                      },
                    ],
                  },
                ],
              }),
            );
          } else {
            req.response.headers.contentType = ContentType('text', 'calendar');
            req.response.write(
              'BEGIN:VCALENDAR\r\n'
              'VERSION:2.0\r\n'
              'BEGIN:VEVENT\r\n'
              'UID:ics-303\r\n'
              'SUMMARY:ICS Feed Design Critique\r\n'
              'DTSTART:20260617T140000Z\r\n'
              'DTEND:20260617T150000Z\r\n'
              'LOCATION:https://zoom.us/j/99887766\r\n'
              'ATTENDEE;CN=Priya Patel:mailto:priya@acme.io\r\n'
              'END:VEVENT\r\n'
              'END:VCALENDAR\r\n',
            );
          }
          await req.response.close();
        });

        final syncService = CalendarSyncService();
        addTearDown(syncService.dispose);

        // Private AI Mode blocks external non-loopback endpoints
        final blockedAccount = CalendarAccountRecord(
          id: 'cal_blocked',
          provider: CalendarSyncProvider.google,
          displayName: 'Remote Google',
          serverUrl:
              'https://www.googleapis.com/calendar/v3/calendars/primary/events',
          accessToken: 'tok',
          createdAt: DateTime.now(),
        );
        await expectLater(
          () => syncService.syncAccount(
            account: blockedAccount,
            settings: state.settings.copyWith(privateAiMode: true),
          ),
          throwsA(isA<PrivateAiBlockedException>()),
        );

        // Loopback Google Calendar sync succeeds
        final gOutcome = await syncService.syncAccount(
          account: CalendarAccountRecord(
            id: 'cal_google',
            provider: CalendarSyncProvider.google,
            displayName: 'Local Google Mock',
            serverUrl: '$baseUrl/google/events',
            accessToken: 'demo-token',
            createdAt: DateTime.now(),
          ),
          settings: state.settings,
        );
        expect(gOutcome.syncedCount, equals(1));
        expect(
          gOutcome.events.first.title,
          equals('Google Sync Sprint Review'),
        );

        // Loopback Outlook Graph sync succeeds
        final oOutcome = await syncService.syncAccount(
          account: CalendarAccountRecord(
            id: 'cal_outlook',
            provider: CalendarSyncProvider.outlook,
            displayName: 'Local Outlook Mock',
            serverUrl: '$baseUrl/outlook/calendarView',
            accessToken: 'demo-token',
            createdAt: DateTime.now(),
          ),
          settings: state.settings,
        );
        expect(oOutcome.syncedCount, equals(1));
        expect(
          oOutcome.events.first.title,
          equals('Teams Customer Architecture Call'),
        );

        // Loopback ICS feed sync succeeds
        final icsOutcome = await syncService.syncAccount(
          account: CalendarAccountRecord(
            id: 'cal_ics',
            provider: CalendarSyncProvider.icsUrl,
            displayName: 'Local ICS Mock',
            serverUrl: '$baseUrl/team.ics',
            createdAt: DateTime.now(),
          ),
          settings: state.settings,
        );
        expect(icsOutcome.syncedCount, equals(1));
        expect(
          icsOutcome.events.first.title,
          equals('ICS Feed Design Critique'),
        );
      });

      test('exports to Obsidian vault locally with Private AI Mode ON and publishes to Notion/Slack/Teams mocks', () async {
        final session = state.meetings.sessions.first;
        final turns = state.meetings.turnsForSession(session.id);

        // 1) Obsidian local vault export works even with Private AI Mode ON
        final obsidianDir = p.join(tempDir.path, 'obsidian_vault');
        final obsidianConnector = ExternalConnectorRecord(
          id: 'conn_obsidian',
          kind: ExternalConnectorKind.obsidian,
          name: 'Team Obsidian Vault',
          endpointOrPath: obsidianDir,
          channelOrFolder: 'Meetings',
          createdAt: DateTime.now(),
        );
        await state.automation.saveExternalConnector(obsidianConnector);
        final obsRes = await state.automation.publishSessionToConnector(
          connector: obsidianConnector,
          session: session,
        );
        expect(obsRes.success, isTrue);
        final writtenMd = File(obsRes.destinationRef);
        expect(await writtenMd.exists(), isTrue);
        final mdText = await writtenMd.readAsString();
        expect(mdText, contains('---'));
        expect(mdText, contains(session.title));

        // 2) Private AI Mode blocks external Slack webhook
        final connectorsService = ExternalConnectorsService();
        addTearDown(connectorsService.dispose);
        final remoteSlack = ExternalConnectorRecord(
          id: 'conn_slack_remote',
          kind: ExternalConnectorKind.slack,
          name: 'External Slack',
          endpointOrPath: 'https://hooks.slack.com/services/T00/B00/XXX',
          createdAt: DateTime.now(),
        );
        await expectLater(
          () => connectorsService.publishSession(
            connector: remoteSlack,
            session: session,
            turns: turns,
            actionItems: state.tasks.actionItems,
            contacts: state.knowledge.contacts,
            settings: state.settings.copyWith(privateAiMode: true),
          ),
          throwsA(isA<PrivateAiBlockedException>()),
        );

        // 3) Loopback mock server verifies Notion, Slack & Teams payloads
        final receivedPaths = <String>[];
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final baseUrl = 'http://127.0.0.1:${server.port}';
        server.listen((req) async {
          receivedPaths.add(req.uri.path);
          await utf8.decoder.bind(req).join();
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'id': 'page_99', 'ok': true}));
          await req.response.close();
        });

        for (final item in [
          (ExternalConnectorKind.notion, '$baseUrl/notion/pages'),
          (ExternalConnectorKind.slack, '$baseUrl/slack/hook'),
          (ExternalConnectorKind.teams, '$baseUrl/teams/hook'),
        ]) {
          final res = await connectorsService.publishSession(
            connector: ExternalConnectorRecord(
              id: 'conn_${item.$1.name}',
              kind: item.$1,
              name: 'Mock ${item.$1.label}',
              endpointOrPath: item.$2,
              apiToken: 'secret_token',
              databaseOrParentId: 'db_123',
              createdAt: DateTime.now(),
            ),
            session: session,
            turns: turns,
            actionItems: state.tasks.actionItems,
            contacts: state.knowledge.contacts,
            settings: state.settings,
          );
          expect(
            res.success,
            isTrue,
            reason: '${item.$1.label} failed: ${res.message}',
          );
        }
        expect(
          receivedPaths,
          containsAll(['/notion/pages', '/slack/hook', '/teams/hook']),
        );
      });
    },
  );
}
