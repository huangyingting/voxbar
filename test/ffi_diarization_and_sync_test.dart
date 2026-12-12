import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/l10n/vox_strings.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/encrypted_sync_service.dart';
import 'package:voxbar/services/external_connectors_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/native_platform_bridge.dart';
import 'package:voxbar/services/vault_security_service.dart';

Uint8List _makeTonePcm16({
  required double frequencyHz,
  required double amplitude,
  int durationMs = 600,
  int sampleRate = 16000,
}) {
  final sampleCount = (sampleRate * durationMs) ~/ 1000;
  final bd = ByteData(sampleCount * 2);
  for (var i = 0; i < sampleCount; i++) {
    final t = i / sampleRate;
    final v = (math.sin(2 * math.pi * frequencyHz * t) * amplitude * 32767)
        .round()
        .clamp(-32768, 32767);
    bd.setInt16(i * 2, v, Endian.little);
  }
  return bd.buffer.asUint8List();
}

Uint8List _makeSilencePcm16({int durationMs = 800, int sampleRate = 16000}) {
  final sampleCount = (sampleRate * durationMs) ~/ 1000;
  return Uint8List(sampleCount * 2);
}

void main() {
  group('Workstream 1: Native FFI Engine & 4D Acoustic Diarization', () {
    test('NativeFfiEngineService probes cleanly and degrades safely when libs absent', () async {
      final tmpDir = await Directory.systemTemp.createTemp('voxbar_ffi_test_');
      try {
        final service = NativeFfiEngineService(
          additionalSearchPaths: [tmpDir.path],
        );
        final snap = service.probeAllEngines(modelsDirectory: tmpDir.path);
        expect(snap.all.length, 8);
        expect(snap.llama.engineName, contains('llama'));
        expect(snap.whisper.engineName, contains('whisper'));
        expect(snap.crispAsr.engineName, contains('CrispASR'));
        expect(snap.sherpaOnnx.engineName, contains('sherpa'));
        expect(snap.voxbarWhisperShim?.engineName, contains('VoxBar'));
        expect(snap.voxbarLlmShim?.engineName, contains('VoxBar'));

        // Calling execution APIs when no shared library is loaded returns null
        // cleanly instead of throwing so LiveTranscription/AiRouter can fall back.
        final pcm = _makeTonePcm16(
          frequencyHz: 440,
          amplitude: 0.4,
          durationMs: 200,
        );
        final pcmSamples = Int16List.sublistView(pcm);
        final sttOut = await service.transcribeWhisperPcm16(
          modelPath: p.join(tmpDir.path, 'missing.bin'),
          pcm16: pcmSamples,
        );
        final crispOut = await service.transcribeCrispAsrPcm16(
          modelPath: p.join(tmpDir.path, 'missing.gguf'),
          pcm16: pcmSamples,
        );
        final sherpaOut = await service.transcribeSherpaOnnxPcm16(
          modelDirOrFile: tmpDir.path,
          pcm16: pcmSamples,
        );
        final llmOut = await service.generateLlamaCompletion(
          modelPath: p.join(tmpDir.path, 'missing.gguf'),
          systemPrompt: 'You are helpful.',
          userPrompt: 'Hello',
        );
        expect(sttOut, isNull);
        expect(crispOut, isNull);
        expect(sherpaOut, isNull);
        expect(llmOut, isNull);
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    test('ChannelVadBuffer separates acoustically distinct speakers with 4D centroids', () {
      final vad = ChannelVadBuffer(
        channel: AudioChannel.system,
        speechThreshold: 0.02,
        silenceTailMs: 300,
        minSegmentMs: 200,
        diarizationEnabled: true,
      )..maxDiarizedSpeakers = 6;

      final silence = _makeSilencePcm16(durationMs: 400);
      final lowVoice = _makeTonePcm16(
        frequencyHz: 180,
        amplitude: 0.25,
        durationMs: 400,
      );
      final highVoice = _makeTonePcm16(
        frequencyHz: 1450,
        amplitude: 0.70,
        durationMs: 400,
      );

      final seg1Speech = vad.ingestFrame(
        AudioPcmFrame(
          channel: AudioChannel.system,
          pcm16: lowVoice,
          sampleRate: 16000,
          timestampMs: 0,
          rms: 0.20,
        ),
      );
      expect(seg1Speech, isNull);
      final seg1Done = vad.ingestFrame(
        AudioPcmFrame(
          channel: AudioChannel.system,
          pcm16: silence,
          sampleRate: 16000,
          timestampMs: 400,
          rms: 0.0,
        ),
      );
      expect(seg1Done, isNotNull);
      expect(seg1Done!.diarizedSpeakerHint, isNotNull);

      vad.ingestFrame(
        AudioPcmFrame(
          channel: AudioChannel.system,
          pcm16: highVoice,
          sampleRate: 16000,
          timestampMs: 1000,
          rms: 0.55,
        ),
      );
      final seg2Done = vad.ingestFrame(
        AudioPcmFrame(
          channel: AudioChannel.system,
          pcm16: silence,
          sampleRate: 16000,
          timestampMs: 1400,
          rms: 0.0,
        ),
      );
      expect(seg2Done, isNotNull);
      expect(seg2Done!.diarizedSpeakerHint, isNotNull);
      expect(
        seg2Done.diarizedSpeakerHint,
        isNot(equals(seg1Done.diarizedSpeakerHint)),
      );
    });
  });

  group(
    'Workstream 3: Schema v6, Attachments, Crash Recovery, Telegram & AI Tools',
    () {
      test('LocalDatabase v6 persists NoteAttachment, RecoverableSessionCheckpoint, and SyncPeerConfig', () async {
        final tmpDir = await Directory.systemTemp.createTemp('voxbar_db_v6_');
        final db = await LocalDatabase.open(
          customPath: p.join(tmpDir.path, 'v6.db'),
          seedIfEmpty: false,
        );
        try {
          final now = DateTime.now();
          final note = NoteRecord(
            id: 'note_att_1',
            title: 'Architecture Review',
            content: 'Attached whiteboard photo',
            createdAt: now,
            updatedAt: now,
            attachments: [
              NoteAttachment(
                id: 'att_1',
                fileName: 'whiteboard.png',
                filePath: '/tmp/whiteboard.png',
                mimeType: 'image/png',
                sizeBytes: 4096,
                createdAt: now,
              ),
            ],
          );
          await db.upsertNote(note);
          final loadedNotes = await db.listNotes();
          expect(loadedNotes.length, 1);
          expect(loadedNotes.first.attachments.length, 1);
          expect(
            loadedNotes.first.attachments.first.fileName,
            'whiteboard.png',
          );
          expect(loadedNotes.first.attachments.first.sizeBytes, 4096);

          final checkpoint = RecoverableSessionCheckpoint(
            sessionId: 'sess_crash_1',
            title: 'Interrupted Standup',
            audioPath: '/tmp/standup.wav',
            durationSeconds: 300,
            turnCount: 14,
            savedAt: now,
          );
          await db.upsertRecoverableSession(checkpoint);
          final pending = await db.listRecoverableSessions();
          expect(pending.length, 1);
          expect(pending.first.sessionId, 'sess_crash_1');
          expect(pending.first.turnCount, 14);

          await db.deleteRecoverableSession('sess_crash_1');
          expect(await db.listRecoverableSessions(), isEmpty);

          const syncCfg = SyncPeerConfig(
            webdavEnabled: true,
            webdavUrl: 'https://dav.jianguoyun.com/dav/voxbar',
            webdavUsername: 'alice@example.com',
            webdavRemotePath: 'voxbar-sync.voxvault',
            lanServerPort: 43125,
            lanPairingCode: '654321',
            lastSyncStatus: 'OK',
          );
          await db.saveSyncPeerConfig(syncCfg);
          final reloadedSync = await db.loadSyncPeerConfig();
          expect(reloadedSync.webdavEnabled, isTrue);
          expect(reloadedSync.webdavUrl, syncCfg.webdavUrl);
          expect(reloadedSync.webdavUsername, 'alice@example.com');
          expect(reloadedSync.lanServerPort, 43125);
          expect(reloadedSync.lanPairingCode, '654321');
        } finally {
          await db.close();
          await tmpDir.delete(recursive: true);
        }
      });

      test(
        'InstalledAiToolsDetector inspects local directories with zero network',
        () async {
          final fakeHome = await Directory.systemTemp.createTemp(
            'voxbar_aitools_',
          );
          try {
            await Directory(p.join(fakeHome.path, '.cursor'))
                .create(recursive: true);
            await Directory(p.join(fakeHome.path, '.config', 'Claude'))
                .create(recursive: true);
            final detected = InstalledAiToolsDetector.detect(
              homeOverride: fakeHome.path,
              envOverride: {'HOME': fakeHome.path, 'PATH': ''},
            );
            expect(detected, isNotEmpty);
            final cursor = detected.firstWhere((t) => t.id == 'cursor');
            final claudeDesktop = detected.firstWhere(
              (t) => t.id == 'claude_desktop',
            );
            expect(cursor.installed, isTrue);
            expect(claudeDesktop.installed, isTrue);
          } finally {
            await fakeHome.delete(recursive: true);
          }
        },
      );

      test('ExternalConnectorsService Telegram probe, chat discovery, and publish work and honor Private AI Mode', () async {
        final capturedRequests = <http.Request>[];
        final mockClient = MockClient((req) async {
          capturedRequests.add(req);
          if (req.url.path.endsWith('/getMe')) {
            return http.Response(
              jsonEncode({
                'ok': true,
                'result': {'username': 'voxbar_bot', 'first_name': 'VoxBar'},
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/getUpdates')) {
            return http.Response(
              jsonEncode({
                'ok': true,
                'result': [
                  {
                    'message': {
                      'chat': {
                        'id': 987654321,
                        'type': 'private',
                        'first_name': 'Alice',
                        'username': 'alice_dev',
                      },
                    },
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/sendMessage')) {
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response('Not found', 404);
        });

        final service = ExternalConnectorsService(httpClient: mockClient);
        const privateSettings = WorkspaceSettings(privateAiMode: true);
        const openSettings = WorkspaceSettings(privateAiMode: false);

        expect(
          () => service.probeTelegramBot(
            botToken: '123:ABC',
            settings: privateSettings,
          ),
          throwsA(isA<PrivateAiBlockedException>()),
        );

        final identity = await service.probeTelegramBot(
          botToken: '123:ABC',
          settings: openSettings,
        );
        expect(identity, contains('@voxbar_bot'));

        final chats = await service.detectTelegramChats(
          botToken: '123:ABC',
          settings: openSettings,
        );
        expect(chats.length, 1);
        expect(chats.first.chatId, '987654321');

        final now = DateTime.now();
        final connector = ExternalConnectorRecord(
          id: 'conn_tg_1',
          kind: ExternalConnectorKind.telegram,
          name: 'My Telegram',
          apiToken: '123:ABC',
          channelOrFolder: '987654321',
          createdAt: now,
        );
        final session = SessionRecord(
          id: 'sess_tg_1',
          title: 'Weekly Sync',
          templateId: 'tpl_general',
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.microphone,
          createdAt: now,
          durationSeconds: 120,
          summary: SessionSummary(
            overview: 'Shipped v6 features.',
            takeaways: const ['Mobile FFI ready'],
            decisions: const ['Ship v6'],
            topics: const ['Release'],
            templateName: 'General',
            generatedBy: 'test',
            updatedAt: now,
          ),
        );
        final result = await service.publishSession(
          connector: connector,
          session: session,
          turns: const [],
          actionItems: const [],
          contacts: const [],
          settings: openSettings,
        );
        expect(result.success, isTrue);
        expect(result.destinationRef, 'telegram:987654321');
      });
    },
  );

  group('Workstream 4: OS Keystore Vault Sealing & Zero-Knowledge Sync', () {
    test('VaultSecurityService seals and unseals SQLite database file with OS keystore master key', () async {
      final tmpDir = await Directory.systemTemp.createTemp('voxbar_vault_');
      final prevHome = Platform.environment['HOME'];
      try {
        final dbPath = p.join(tmpDir.path, 'voxbar.sqlite');
        final fakeDbBytes = Uint8List.fromList(
          utf8.encode('SQLite format 3\x00voxbar-secret-meeting-data'),
        );
        await File(dbPath).writeAsBytes(fakeDbBytes, flush: true);

        final bridge = NativePlatformBridge();
        const vault = VaultSecurityService();

        final summary = await vault.sealDatabaseFile(
          databasePath: dbPath,
          bridge: bridge,
          iterations: 2000,
        );
        expect(await File(summary.vaultPath).exists(), isTrue);
        final sealedBytes = await File(summary.vaultPath).readAsBytes();
        expect(
          utf8.decode(sealedBytes, allowMalformed: true),
          isNot(contains('voxbar-secret-meeting-data')),
        );

        final restoredPath = p.join(tmpDir.path, 'restored.sqlite');
        final restored = await vault.unsealDatabaseFile(
          sealedPath: summary.vaultPath,
          destinationDatabasePath: restoredPath,
          bridge: bridge,
        );
        expect(await restored.readAsBytes(), equals(fakeDbBytes));
      } finally {
        expect(prevHome, anyOf(isNull, isNotEmpty));
        await tmpDir.delete(recursive: true);
      }
    });

    test('EncryptedSyncService WebDAV push/pull round-trip encrypts payload and blocks remote in Private AI Mode', () async {
      Uint8List? remoteVaultBytes;
      final mockHttp = MockClient((req) async {
        if (req.method == 'PUT') {
          remoteVaultBytes = req.bodyBytes;
          return http.Response('', 201);
        }
        if (req.method == 'GET') {
          if (remoteVaultBytes == null) return http.Response('Not found', 404);
          return http.Response.bytes(remoteVaultBytes!, 200);
        }
        return http.Response('Method not allowed', 405);
      });

      final sync = EncryptedSyncService(httpClient: mockHttp);
      const remoteCfg = SyncPeerConfig(
        webdavUrl: 'https://cloud.example.com/remote.php/dav/files/alice',
        webdavUsername: 'alice',
        webdavPassword: 'app-password',
        webdavRemotePath: 'voxbar.voxvault',
      );
      final payload = {
        'version': 6,
        'sessions': [
          {'id': 's1', 'title': 'Secret Board Meeting'},
        ],
      };

      expect(
        () => sync.pushToWebDav(
          config: remoteCfg,
          workspacePayload: payload,
          passphrase: 'strong-passphrase-123',
          settings: const WorkspaceSettings(privateAiMode: true),
          kdfIterations: 2000,
        ),
        throwsA(isA<PrivateAiBlockedException>()),
      );

      final pushRes = await sync.pushToWebDav(
        config: remoteCfg,
        workspacePayload: payload,
        passphrase: 'strong-passphrase-123',
        settings: const WorkspaceSettings(privateAiMode: false),
        kdfIterations: 2000,
      );
      expect(pushRes.success, isTrue);
      expect(remoteVaultBytes, isNotNull);
      expect(
        utf8.decode(remoteVaultBytes!, allowMalformed: true),
        isNot(contains('Secret Board Meeting')),
      );

      final (pullRes, pulled) = await sync.pullFromWebDav(
        config: remoteCfg,
        passphrase: 'strong-passphrase-123',
        settings: const WorkspaceSettings(privateAiMode: false),
      );
      expect(pullRes.success, isTrue);
      expect(pulled, equals(payload));
    });

    test('EncryptedSyncService LAN Wi-Fi server and client exchange encrypted vaults with pairing code', () async {
      final serverSync = EncryptedSyncService();
      final clientSync = EncryptedSyncService();
      const vault = VaultSecurityService();
      const passphrase = 'lan-sync-passphrase';

      Uint8List serverStored = vault.encryptBytes(
        plaintext: utf8.encode(jsonEncode({'origin': 'pc', 'count': 42})),
        passphrase: passphrase,
        iterations: 2000,
      );

      try {
        final started = await serverSync.startLanServer(
          port: 0,
          pairingCode: '654321',
          bindAddress: InternetAddress.loopbackIPv4,
          exportEncryptedVault: () async => serverStored,
          importEncryptedVault: (bytes) async {
            serverStored = bytes;
          },
        );
        expect(started.port, greaterThan(0));
        expect(started.pairingCode, '654321');

        // Wrong pairing code must be rejected with 401
        final (badPull, badData) = await clientSync.pullFromLanPeer(
          peerHost: '127.0.0.1',
          peerPort: started.port,
          pairingCode: '000000',
          passphrase: passphrase,
        );
        expect(badPull.success, isFalse);
        expect(badData, isNull);

        // Correct pairing code pulls and decrypts the vault
        final (okPull, pulledData) = await clientSync.pullFromLanPeer(
          peerHost: '127.0.0.1',
          peerPort: started.port,
          pairingCode: '654321',
          passphrase: passphrase,
        );
        expect(okPull.success, isTrue);
        expect(pulledData?['origin'], 'pc');
        expect(pulledData?['count'], 42);

        // Push updated workspace from phone to PC
        final pushRes = await clientSync.pushToLanPeer(
          peerHost: '127.0.0.1',
          peerPort: started.port,
          pairingCode: '654321',
          workspacePayload: {'origin': 'phone', 'count': 99},
          passphrase: passphrase,
          kdfIterations: 2000,
        );
        expect(pushRes.success, isTrue);

        final (rePull, updatedData) = await clientSync.pullFromLanPeer(
          peerHost: '127.0.0.1',
          peerPort: started.port,
          pairingCode: '654321',
          passphrase: passphrase,
        );
        expect(rePull.success, isTrue);
        expect(updatedData?['origin'], 'phone');
        expect(updatedData?['count'], 99);
      } finally {
        await serverSync.stopLanServer();
      }
    });
  });

  group('Workstream 5: Full Localization Coverage (en / zh-CN / zh-TW)', () {
    test('VoxStrings provides distinct translations for en, zh-CN, and zh-TW v6 strings', () {
      final en = VoxStrings.of('en');
      final zhCn = VoxStrings.of('zh-CN');
      final zhTw = VoxStrings.of('zh-TW');

      expect(en.syncCardTitle, contains('Sync'));
      expect(zhCn.syncCardTitle, contains('同步'));
      expect(zhTw.syncCardTitle, contains('同步'));
      expect(zhCn.syncCardTitle, isNot(equals(zhTw.syncCardTitle)));

      expect(en.vaultCardTitle, isNotEmpty);
      expect(zhCn.vaultCardTitle, isNotEmpty);
      expect(zhTw.vaultCardTitle, isNotEmpty);
      expect(zhCn.vaultCardTitle, isNot(equals(zhTw.vaultCardTitle)));

      expect(en.workflowsTitle, isNotEmpty);
      expect(zhCn.workflowsTitle, contains('工作流'));
      expect(zhTw.workflowsTitle, contains('工作流程'));
    });
  });
}
