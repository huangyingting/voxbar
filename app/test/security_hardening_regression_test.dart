import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/l10n/vox_strings.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/audio_transcode_service.dart';
import 'package:voxbar/services/calendar_sync_service.dart';
import 'package:voxbar/services/encrypted_sync_service.dart';
import 'package:voxbar/services/mcp_server_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/services/native_platform_bridge.dart';
import 'package:voxbar/services/vault_security_service.dart';
import 'package:voxbar/services/zip_backup_service.dart';
import 'package:voxbar/state/app_state.dart';

Uint8List _sinePcm16({
  double frequencyHz = 440,
  double amplitude = 0.25,
  int durationMs = 200,
  int sampleRate = 16000,
}) {
  final sampleCount = (sampleRate * durationMs) ~/ 1000;
  final bd = ByteData(sampleCount * 2);
  for (var i = 0; i < sampleCount; i++) {
    final t = i / sampleRate;
    final sample = (math.sin(2 * math.pi * frequencyHz * t) * amplitude * 32767)
        .round()
        .clamp(-32768, 32767);
    bd.setInt16(i * 2, sample, Endian.little);
  }
  return bd.buffer.asUint8List();
}

void main() {
  group('Sprint 10 #97: Vault, ZIP, MCP & Sync Security Hardening', () {
    test('VaultSecurityService encrypts, verifies tamper, and bounds KDF iterations', () {
      const vault = VaultSecurityService();
      final cfg = vault.configurePasscode(
        current: const VaultSecurityConfig(),
        pinOrPassphrase: 'correct-horse-99',
        iterations: 2000,
      );
      expect(
        vault.verifyPasscode(config: cfg, candidate: 'correct-horse-99'),
        isTrue,
      );
      expect(
        vault.verifyPasscode(config: cfg, candidate: 'wrong-passcode'),
        isFalse,
      );

      final plaintext = utf8.encode('VoxBar zero-knowledge payload 中文数据');
      final sealed = vault.encryptBytes(
        plaintext: plaintext,
        passphrase: 'correct-horse-99',
        iterations: 2000,
      );
      final restored = vault.decryptBytes(
        encrypted: sealed,
        passphrase: 'correct-horse-99',
      );
      expect(
        utf8.decode(restored),
        equals('VoxBar zero-knowledge payload 中文数据'),
      );

      // Tampering a single byte must fail authenticated decryption.
      final tampered = Uint8List.fromList(sealed);
      tampered[tampered.length - 1] ^= 0xFF;
      expect(
        () => vault.decryptBytes(
          encrypted: tampered,
          passphrase: 'correct-horse-99',
        ),
        throwsA(isA<VaultDecryptionException>()),
      );

      // Iteration bounds guard against DoS or weak KDF parameters.
      expect(
        () => vault.encryptBytes(
          plaintext: plaintext,
          passphrase: 'secret',
          iterations: 50,
        ),
        throwsRangeError,
      );
    });

    test(
      'ZipBackupService blocks zip-slip traversal paths during restore',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp('voxbar_zipslip_');
        final db = await LocalDatabase.open(
          customPath: p.join(tmpDir.path, 'zipslip.db'),
          seedIfEmpty: false,
        );
        addTearDown(() async {
          await db.close();
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        });

        final evilArchive = Archive()
          ..addFile(ArchiveFile('workspace.json', 2, utf8.encode('{}')))
          ..addFile(ArchiveFile('../escape.txt', 4, utf8.encode('evil')));
        final zipBytes = ZipEncoder().encode(evilArchive);
        final zipPath = p.join(tmpDir.path, 'evil.zip');
        await File(zipPath).writeAsBytes(zipBytes);

        const svc = ZipBackupService();
        await expectLater(
          () => svc.importZipBackup(
            db: db,
            archivePath: zipPath,
            mediaRestoreDirPath: p.join(tmpDir.path, 'media'),
          ),
          throwsStateError,
        );
        expect(await File(p.join(tmpDir.path, 'escape.txt')).exists(), isFalse);
      },
    );

    test(
      'McpServerService enforces Bearer token authentication on /mcp',
      () async {
        final tmpDir = await Directory.systemTemp.createTemp(
          'voxbar_mcp_auth_',
        );
        final db = await LocalDatabase.open(
          customPath: p.join(tmpDir.path, 'mcp.db'),
          seedIfEmpty: true,
        );
        final server = McpServerService(db, authToken: 'test-token-42');
        final port = await server.start(port: 0);
        addTearDown(() async {
          await server.stop();
          await db.close();
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        });

        final endpoint = Uri.parse('http://127.0.0.1:$port/mcp');
        final body = jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/list',
          'params': {},
        });

        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        try {
          final unauthResp = await http.post(
            endpoint,
            headers: {'Content-Type': 'application/json'},
            body: body,
          );
          expect(unauthResp.statusCode, equals(HttpStatus.unauthorized));
          expect(
            unauthResp.headers['access-control-allow-origin'],
            equals('http://127.0.0.1'),
          );

          final authResp = await http.post(
            endpoint,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer test-token-42',
            },
            body: body,
          );
          expect(authResp.statusCode, equals(HttpStatus.ok));
          final decoded = jsonDecode(authResp.body) as Map<String, dynamic>;
          expect(decoded['result'], isNotNull);
        } finally {
          HttpOverrides.global = prevOverrides;
        }
      },
    );

    test('EncryptedSyncService validates LAN addresses and pairing codes', () {
      expect(
        EncryptedSyncService.isLocalNetworkAddress('http://127.0.0.1:8080'),
        isTrue,
      );
      expect(
        EncryptedSyncService.isLocalNetworkAddress('http://192.168.1.42:41900'),
        isTrue,
      );
      expect(
        EncryptedSyncService.isLocalNetworkAddress('http://10.0.0.5:41900'),
        isTrue,
      );
      expect(
        EncryptedSyncService.isLocalNetworkAddress('https://example.com/sync'),
        isFalse,
      );

      final code = EncryptedSyncService.generatePairingCode();
      expect(code.length, greaterThanOrEqualTo(6));
      expect(
        EncryptedSyncService.hashPairingCode(code),
        equals(EncryptedSyncService.hashPairingCode(code)),
      );
    });
  });

  group(
    'Sprint 10 #98: Database v7, Calendar, Audio & AI Firewall Regressions',
    () {
      test(
        'LocalDatabase handles punctuation FTS5 queries safely without errors',
        () async {
          final tmpDir = await Directory.systemTemp.createTemp(
            'voxbar_fts_safe_',
          );
          final db = await LocalDatabase.open(
            customPath: p.join(tmpDir.path, 'fts.db'),
            seedIfEmpty: true,
          );
          addTearDown(() async {
            await db.close();
            if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
          });

          // Queries with SQLite FTS5 operators/quotes must never crash.
          for (final tricky in const [
            '""',
            'AND OR NOT (foo:bar*)',
            'C++ / C# (v2.0) "quoted"',
            '项目进度 AND "评审"',
          ]) {
            final results = await db.searchWorkspace(tricky);
            expect(results, isA<List<SearchHit>>());
          }
        },
      );

      test(
        'CalendarSyncService unescapes ICS text and rejects non-HTTP schemes',
        () async {
          final cal = CalendarSyncService();
          const ics = '''
BEGIN:VCALENDAR
BEGIN:VEVENT
UID:evt-1
SUMMARY:Q4 Planning\\, Sync \\; Review
DESCRIPTION:Line 1\\nLine 2\\nhttps://meet.google.com/abc-defg-hij
DTSTART:20260420T090000Z
DTEND:20260420T100000Z
END:VEVENT
END:VCALENDAR
''';
          final events = cal.parseIcsEvents(
            ics,
            accountId: 'acc_1',
            providerLabel: 'ics',
          );
          expect(events, hasLength(1));
          expect(events.first.title, equals('Q4 Planning, Sync ; Review'));
          expect(events.first.notes, contains('Line 1\nLine 2'));
          expect(
            events.first.meetingUrl,
            equals('https://meet.google.com/abc-defg-hij'),
          );

          final badAccount = CalendarAccountRecord(
            id: 'acc_bad',
            provider: CalendarSyncProvider.icsUrl,
            displayName: 'Bad ICS',
            serverUrl: 'file:///etc/passwd',
            createdAt: DateTime.now(),
          );
          await expectLater(
            () => cal.syncAccount(
              account: badAccount,
              settings: const WorkspaceSettings(privateAiMode: false),
            ),
            throwsA(isA<ArgumentError>()),
          );
        },
      );

      test(
        'AudioTranscodeService normalizes PCM16 and produces valid WAV headers',
        () {
          final pcm = _sinePcm16(amplitude: 0.15, durationMs: 250);
          final normalized = AudioTranscodeService.normalizePcm16(
            pcm,
            targetPeak: 0.85,
          );
          expect(normalized.length, equals(pcm.length));

          final wav = AudioTranscodeService.buildWavBytes(
            normalized,
            sampleRate: 16000,
          );
          expect(ascii.decode(wav.sublist(0, 4)), equals('RIFF'));
          expect(ascii.decode(wav.sublist(8, 12)), equals('WAVE'));
          expect(wav.length, equals(44 + normalized.length));

          final peaks = AudioTranscodeService.extractWaveformPeaks(
            normalized,
            bars: 16,
          );
          expect(peaks, hasLength(16));
          expect(peaks.every((v) => v >= 0.0 && v <= 1.0), isTrue);
          expect(peaks.any((v) => v > 0.5), isTrue);
        },
      );

      test('AiRouterService Private AI Mode keeps answers on device', () async {
        var calls = 0;
        final router = AiRouterService(
          httpClient: MockClient((_) async {
            calls++;
            return http.Response('{}', 500);
          }),
        );
        const remoteProvider = AiProviderProfile(
          id: 'prov_openai_test',
          name: 'OpenAI Cloud',
          type: AiProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-4o-mini',
          apiKey: 'sk-test-1234',
          isLocal: false,
        );

        final answer = await router.answerGroundedQuestion(
          question: 'Summarize my roadmap',
          settings: const WorkspaceSettings(privateAiMode: true),
          providers: const [remoteProvider],
          overrideProviderId: 'prov_openai_test',
          sessions: const [],
          turnsBySession: const {},
          documents: const [],
          notes: const [],
          cards: const [],
        );
        expect(answer.usedRemoteEndpoint, isFalse);
        expect(calls, 0);
      });
    },
  );

  group('Sprint 10 #99: NativePlatformBridge & Localization Hardening', () {
    test('NativePlatformBridge.sanitizeExtensions filters punctuation and deduplicates', () {
      final sanitized = NativePlatformBridge.sanitizeExtensions([
        '.WAV',
        'mp3',
        'wav',
        '../bad;rm',
        'm4a',
        '',
        '   ',
      ]);
      expect(sanitized, equals(['wav', 'mp3', 'm4a']));
    });

    test('NativePlatformBridge Linux keystore atomic save/read/delete and key validation', () async {
      if (!Platform.isLinux) return;
      final tmpDir = await Directory.systemTemp.createTemp('voxbar_keystore_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final bridge = NativePlatformBridge();
      final saved = await bridge.saveSecureSecret(
        'vault_master_key',
        'super-secret-value-中文',
        linuxKeystoreDirOverride: tmpDir.path,
      );
      expect(saved, isTrue);

      final loaded = await bridge.readSecureSecret(
        'vault_master_key',
        linuxKeystoreDirOverride: tmpDir.path,
      );
      expect(loaded, equals('super-secret-value-中文'));

      // Invalid / traversal keys must be rejected cleanly.
      expect(
        await bridge.saveSecureSecret(
          '..',
          'x',
          linuxKeystoreDirOverride: tmpDir.path,
        ),
        isFalse,
      );
      expect(
        await bridge.saveSecureSecret(
          '   ',
          'x',
          linuxKeystoreDirOverride: tmpDir.path,
        ),
        isFalse,
      );

      expect(
        await bridge.deleteSecureSecret(
          'vault_master_key',
          linuxKeystoreDirOverride: tmpDir.path,
        ),
        isTrue,
      );
      expect(
        await bridge.readSecureSecret(
          'vault_master_key',
          linuxKeystoreDirOverride: tmpDir.path,
        ),
        isNull,
      );
    });

    test('NativePlatformBridge.scanSharedInbox ignores dotfiles and partial downloads', () async {
      final tmpDir = await Directory.systemTemp.createTemp('voxbar_inbox_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      await File(p.join(tmpDir.path, '.DS_Store')).writeAsString('ignore');
      await File(p.join(tmpDir.path, 'recording.wav.part'))
          .writeAsString('partial');
      await File(p.join(tmpDir.path, 'download.crdownload'))
          .writeAsString('partial');
      await File(p.join(tmpDir.path, 'temp.tmp')).writeAsString('partial');
      await File(p.join(tmpDir.path, 'meeting.wav')).writeAsBytes([1, 2, 3, 4]);

      final bridge = NativePlatformBridge();
      final items = await bridge.scanSharedInbox(
        inboxDirectoryOverride: tmpDir.path,
      );
      expect(items, hasLength(1));
      expect(items.first.fileName, equals('meeting.wav'));

      // dispose() is idempotent and suppresses subsequent hotkey dispatches.
      final received = <String>[];
      final sub = bridge.hotkeyActions.listen(received.add);
      bridge.dispatchHotkeyAction('toggle_recording');
      await Future<void>.delayed(Duration.zero);
      expect(received, equals(['toggle_recording']));
      bridge.dispose();
      bridge.dispose();
      bridge.dispatchHotkeyAction('toggle_recording');
      await Future<void>.delayed(Duration.zero);
      expect(received, equals(['toggle_recording']));
      await sub.cancel();
    });

    test(
      'VoxStrings provides non-empty translations across en, zh-CN, and zh-TW',
      () {
        for (final locale in const ['en', 'zh-CN', 'zh-TW']) {
          final s = VoxStrings.of(locale);
          expect(s.newNote, isNotEmpty);
          expect(s.settingsTitle, isNotEmpty);
          expect(s.cancel, isNotEmpty);
          expect(s.save, isNotEmpty);
          expect(s.close, isNotEmpty);
          expect(s.deleteForever, isNotEmpty);
        }
      },
    );
  });

  group('Sprint 10 #100: AppState & Responsive UI Widget Regressions', () {
    testWidgets('VoxBarApp renders cleanly on mobile and desktop viewports', (
      tester,
    ) async {
      late Directory tmpDir;
      late LocalDatabase db;
      late AppState state;

      await tester.runAsync(() async {
        tmpDir = await Directory.systemTemp.createTemp('voxbar_ui_reg_');
        db = await LocalDatabase.open(
          customPath: p.join(tmpDir.path, 'ui.db'),
          seedIfEmpty: true,
        );
        state = AppState(
          db: db,
          aiRouter: AiRouterService(),
          audioCapture: AudioCaptureService(),
          modelDownloader: ModelDownloadService(
            customModelsDir: p.join(tmpDir.path, 'models'),
          ),
        );
        await state.initialize();
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          state.dispose();
          await db.close();
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        });
      });

      // Mobile portrait viewport
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);

      // Switch to Simplified Chinese and verify reactive UI update
      await tester.runAsync(
        () => state.settingsController.updateSettings(
          state.settings.copyWith(uiLocale: 'zh-CN'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);

      // Desktop viewport
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
    });
  });
}
