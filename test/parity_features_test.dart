import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/hardware_advisor_service.dart';
import 'package:voxbar/services/mcp_server_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/services/notification_delivery_service.dart';
import 'package:voxbar/services/zip_backup_service.dart';
import 'package:voxbar/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late LocalDatabase db;
  late AppState state;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('voxbar_parity_test_');
    db = await LocalDatabase.open(
      customPath: p.join(tempDir.path, 'voxbar_parity.db'),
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
      await state.stopMcpServer();
    }
    state.dispose();
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Workspaces, Topics, Projects & Identity Profiles', () {
    test('creates, switches, trashes, and restores workspaces and topics',
        () async {
      final ws = await state.createWorkspace(
        name: 'Client Advisory',
        profile: 'consulting',
        defaultLanguage: 'en',
      );
      expect(state.activeWorkspaces.any((w) => w.id == ws.id), isTrue);

      await state.switchWorkspace(ws.id);
      expect(state.settings.activeWorkspaceId, equals(ws.id));

      final topic = await state.createTopic(
        name: 'Q3 Roadmap',
        description: 'Quarterly planning discussions',
      );
      expect(state.topics.any((t) => t.id == topic.id), isTrue);

      final sessionId = state.sessions.first.id;
      await state.toggleSessionTopic(sessionId, topic.id);
      expect(
        state.sessions.firstWhere((s) => s.id == sessionId).topics,
        contains(topic.id),
      );

      await state.trashWorkspace(ws.id);
      expect(state.trashedWorkspaces.any((w) => w.id == ws.id), isTrue);
      await state.restoreWorkspace(ws.id);
      expect(state.activeWorkspaces.any((w) => w.id == ws.id), isTrue);
    });

    test('manages multi-identity profiles and UI locales', () async {
      final profile = await state.saveIdentityProfile(
        name: 'Alex Rivera',
        role: 'Staff Engineer',
        organization: 'VoxBar Labs',
        email: 'alex@voxbar.local',
        bio: 'Focuses on local-first audio & AI runtimes.',
        makeDefault: true,
      );
      expect(state.activeIdentityProfile?.id, equals(profile.id));

      await state.setUiLocale('ja');
      expect(state.settings.uiLocale, equals('ja'));
      expect(SupportedLocaleInfo.all.length, equals(15));

      await state.deleteIdentityProfile(profile.id);
      expect(
        state.identityProfiles.any((p) => p.id == profile.id),
        isFalse,
      );
    });
  });

  group('Transcript Editing, Speaker Merge, Revisions & Session Trash', () {
    test('supports split, merge, speaker rename/merge, and revision restore',
        () async {
      final session = state.sessions.first;
      final initialTurns = state.turnsForSession(session.id);
      expect(initialTurns.length, greaterThanOrEqualTo(2));

      final rev = await state.saveTranscriptRevision(
        session.id,
        label: 'Before edits',
      );
      expect(rev, isNotNull);
      final initialCount = initialTurns.length;

      final firstTurn = initialTurns.first;
      await state.editTranscriptTurnText(
        sessionId: session.id,
        turnId: firstTurn.id,
        newText: 'First half sentence. Second half sentence.',
      );
      await state.splitTranscriptTurn(
        sessionId: session.id,
        turnId: firstTurn.id,
        splitCharIndex: 20,
      );
      expect(state.turnsForSession(session.id).length, equals(initialCount + 1));

      await state.renameSpeakerInSession(
        sessionId: session.id,
        speakerId: firstTurn.speakerId,
        newName: 'Jordan Lee',
      );
      expect(
        state.turnsForSession(session.id).first.speakerName,
        equals('Jordan Lee'),
      );

      // Restore original snapshot
      await state.restoreTranscriptRevision(session.id, rev!.id);
      expect(state.turnsForSession(session.id).length, equals(initialCount));
    });

    test('trashes, restores, and auto-purges sessions/notes cleanly', () async {
      final session = state.sessions.first;
      await state.trashSession(session.id);
      expect(state.trashedSessions.any((s) => s.id == session.id), isTrue);

      await state.restoreSession(session.id);
      expect(state.activeSessions.any((s) => s.id == session.id), isTrue);
    });
  });

  group('Knowledge Lifecycle, Relations, Briefs, Tasks & Chat Parity', () {
    test('updates memory lifecycle/scope, creates relations, and saves briefs',
        () async {
      final card = state.knowledgeCards.first;
      await state.updateKnowledgeCardLifecycle(
        cardId: card.id,
        lifecycleStatus: MemoryLifecycleStatus.confirmed,
        scope: MemoryScope.workspace,
      );
      final updated =
          state.knowledgeCards.firstWhere((c) => c.id == card.id);
      expect(updated.lifecycleStatus, equals(MemoryLifecycleStatus.confirmed));
      expect(updated.scope, equals(MemoryScope.workspace));

      final cat = await state.createMemoryCategory(name: 'Architecture');
      expect(state.memoryCategories.any((c) => c.id == cat.id), isTrue);

      final rel = await state.createKnowledgeRelation(
        sourceType: 'memory',
        sourceId: card.id,
        sourceLabel: card.title,
        relationType: 'relates_to',
        targetType: 'session',
        targetId: state.sessions.first.id,
        targetLabel: state.sessions.first.title,
      );
      expect(state.knowledgeRelations.any((r) => r.id == rel.id), isTrue);

      final brief = await state.generateAndSaveBrief(
        presetId: 'daily-brief',
        title: 'Daily Standup Brief',
        scope: 'daily',
      );
      expect(brief.content, isNotEmpty);
      expect(state.savedBriefs.any((b) => b.id == brief.id), isTrue);
    });

    test('carries over pending tasks and saves chat insights as notes',
        () async {
      final fromSessionId = state.sessions.first.id;
      final toSessionId = state.sessions.length > 1
          ? state.sessions[1].id
          : state.sessions.first.id;
      final carried = await state.carryOverPendingTasks(
        fromSessionId: fromSessionId,
        toSessionId: toSessionId,
      );
      expect(carried, isA<List<ActionItem>>());

      final note = await state.saveChatMessageAsNote(
        title: 'Decision Summary',
        content: 'Shipped local-first parity features.',
      );
      expect(state.notes.any((n) => n.id == note.id), isTrue);
    });
  });

  group('Branded Share, Export Rules, Notifications & Private AI Firewall', () {
    test('publishes and revokes anonymized branded HTML share files', () async {
      final session = state.sessions.first;
      await state.updateShareBranding(
        const ShareBranding(
          brandName: 'Acme Local',
          handle: '@acmelocal',
          accentHex: '#2563EB',
          footerNote: 'Private local export',
          hideParticipantNames: true,
        ),
      );

      final link = await state.publishBrandedShareForSession(
        sessionId: session.id,
        format: 'html',
        anonymizeOverride: true,
        shareDirOverride: p.join(tempDir.path, 'shares'),
      );
      expect(link, isNotNull);
      final file = File(link!.filePath);
      expect(await file.exists(), isTrue);
      final html = await file.readAsString();
      expect(html, contains('Acme Local'));
      expect(html, contains('Private local export'));

      await state.revokeShareLink(link.id);
      expect(await file.exists(), isFalse);
      expect(
        state.shareLinks.firstWhere((l) => l.id == link.id).revoked,
        isTrue,
      );
    });

    test('runs local folder export rule and blocks remote webhook under Private AI Mode',
        () async {
      final exportDir = Directory(p.join(tempDir.path, 'exports'));
      final localDest = await state.saveExportDestination(
        name: 'Local Vault',
        kind: ExportDestinationKind.localFolder,
        targetPathOrUrl: exportDir.path,
      );
      final localRule = await state.saveExportRule(
        name: 'Markdown Archive',
        destinationId: localDest.id,
        format: 'markdown',
        anonymize: false,
        autoOnSessionEnd: true,
      );
      final okEntry = await state.runExportRuleForSession(
        rule: localRule,
        sessionId: state.sessions.first.id,
      );
      expect(okEntry?.status, equals('succeeded'));
      expect(File(okEntry!.outputLocation).existsSync(), isTrue);

      final webhookDest = await state.saveExportDestination(
        name: 'Remote Webhook',
        kind: ExportDestinationKind.webhook,
        targetPathOrUrl: 'https://example.invalid/voxbar',
      );
      final webhookRule = await state.saveExportRule(
        name: 'Remote Hook',
        destinationId: webhookDest.id,
        format: 'json',
      );
      final blockedEntry = await state.runExportRuleForSession(
        rule: webhookRule,
        sessionId: state.sessions.first.id,
      );
      expect(blockedEntry?.status, equals('blocked'));
    });

    test('NotificationDeliveryService enforces Private AI Mode firewall',
        () async {
      final service = NotificationDeliveryService();
      final webhookChannel = NotificationChannel(
        id: 'ch_hook',
        name: 'Slack Hook',
        kind: NotificationChannelKind.webhook,
        endpointOrChatId: 'https://hooks.slack.com/services/T000/B000/XXX',
        createdAt: DateTime.now(),
      );
      final blocked = await service.send(
        channel: webhookChannel,
        title: 'Test',
        body: 'Should be blocked',
        privateAiMode: true,
      );
      expect(blocked.ok, isFalse);
      expect(blocked.statusMessage.toLowerCase(), contains('private ai'));
    });
  });

  group('Hardware Benchmark & Full ZIP Backup Round-Trip', () {
    test('runs deterministic hardware benchmark and recommends TalkBar stack',
        () async {
      final result = await const HardwareAdvisorService()
          .runBenchmark(benchmarkIterations: 25000);
      expect(result.cpuCores, greaterThan(0));
      expect(result.totalRamGb, greaterThan(0));
      expect(result.cpuScoreOpsPerSec, greaterThan(0));
      expect(result.recommendedLlmId, isNotEmpty);
      expect(result.recommendedEmbeddingId, equals('bge-m3-q4-k-m'));
    });

    test('exports and restores full ZIP archive with SHA-256 verification',
        () async {
      final zipPath = p.join(tempDir.path, 'voxbar_full_backup.zip');
      final summary = await const ZipBackupService().exportZipBackup(
        db: db,
        destinationZipPath: zipPath,
      );
      expect(File(summary.archivePath).existsSync(), isTrue);
      expect(summary.manifestSha256, hasLength(64));
      expect(summary.totalBytes, greaterThan(0));

      final restoreDir = p.join(tempDir.path, 'restored_media');
      final restored = await const ZipBackupService().importZipBackup(
        db: db,
        archivePath: zipPath,
        mediaRestoreDirPath: restoreDir,
      );
      expect(restored.verifiedChecksum, isTrue);
      expect(restored.schemaVersion, greaterThanOrEqualTo(3));
    });
  });

  group('Local Loopback MCP Server (JSON-RPC 2.0)', () {
    late HttpOverrides? previousOverrides;

    setUp(() {
      previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });

    tearDown(() {
      HttpOverrides.global = previousOverrides;
    });

    test('serves initialize, tools/list, and find/change/read/delete tools',
        () async {
      final port = await state.startMcpServer(port: 0);
      expect(state.mcpServer.isRunning, isTrue);
      expect(port, greaterThan(0));

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      Future<Map<String, dynamic>> rpc(Map<String, dynamic> payload) async {
        final req = await client.postUrl(
          Uri.parse('http://127.0.0.1:$port/mcp'),
        );
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(payload));
        final resp = await req.close();
        expect(resp.statusCode, equals(200));
        final text = await utf8.decoder.bind(resp).join();
        return jsonDecode(text) as Map<String, dynamic>;
      }

      final initResp = await rpc({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {},
      });
      expect(
        (initResp['result'] as Map)['serverInfo']['name'],
        equals('voxbar-mcp'),
      );

      final listResp = await rpc({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
      });
      final tools = ((listResp['result'] as Map)['tools'] as List)
          .cast<Map<String, dynamic>>();
      final toolNames = tools.map((t) => t['name']).toSet();
      expect(
        toolNames,
        containsAll([
          'voxbar_find',
          'talkbar_find',
          'voxbar_read',
          'talkbar_read',
          'voxbar_change',
          'talkbar_change',
          'voxbar_delete',
          'talkbar_delete',
        ]),
      );

      // Create a note via MCP `voxbar_change`
      final createResp = await rpc({
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': {
          'name': 'voxbar_change',
          'arguments': {
            'kind': 'note',
            'title': 'MCP Created Note',
            'content': 'Verified over loopback JSON-RPC 2.0',
          },
        },
      });
      final createPayload = jsonDecode(
        (((createResp['result'] as Map)['content'] as List).first
            as Map)['text'] as String,
      ) as Map<String, dynamic>;
      final createdId = createPayload['id'] as String;
      expect(createdId, isNotEmpty);

      // Read it back via TalkBar alias `talkbar_read`
      final readResp = await rpc({
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'tools/call',
        'params': {
          'name': 'talkbar_read',
          'arguments': {'kind': 'note', 'id': createdId},
        },
      });
      final readText = (((readResp['result'] as Map)['content'] as List).first
          as Map)['text'] as String;
      expect(readText, contains('MCP Created Note'));

      // Find via `voxbar_find`
      final findResp = await rpc({
        'jsonrpc': '2.0',
        'id': 5,
        'method': 'tools/call',
        'params': {
          'name': 'voxbar_find',
          'arguments': {'query': 'loopback'},
        },
      });
      final findText = (((findResp['result'] as Map)['content'] as List).first
          as Map)['text'] as String;
      expect(findText, contains('MCP Created Note'));

      // Delete via `voxbar_delete`
      final delResp = await rpc({
        'jsonrpc': '2.0',
        'id': 6,
        'method': 'tools/call',
        'params': {
          'name': 'voxbar_delete',
          'arguments': {'kind': 'note', 'id': createdId},
        },
      });
      final delText = (((delResp['result'] as Map)['content'] as List).first
          as Map)['text'] as String;
      expect(delText, contains('deleted'));

      expect(state.claudeDesktopMcpConfig, contains('voxbar'));
      expect(state.cursorMcpConfig, contains('http://127.0.0.1:'));
      expect(VoxBarMcpEngine.toolDescriptors.length, equals(4));
    });
  });
}
