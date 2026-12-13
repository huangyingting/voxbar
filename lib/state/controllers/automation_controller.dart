import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import '../../data/app_catalogs.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/branded_share_service.dart';
import '../../services/external_connectors_service.dart';
import '../../services/notification_delivery_service.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';

class AutomationController extends WorkspaceDomain {
  AutomationController(super.app);

  @override
  Future<void> load() async {
    savedBriefs = await db.listSavedBriefs();
    customBriefPresets = await db.listCustomBriefPresets();
    exportDestinations = await db.listExportDestinations();
    exportRules = await db.listExportRules();
    exportHistory = await db.listExportHistory();
    shareLinks = await db.listShareLinks();
    notificationChannels = await db.listNotificationChannels();
    skills = await db.listSkills();
    workflows = await db.listWorkflows();
    externalConnectorsList = await db.listExternalConnectors();
  }

  List<ExternalConnectorRecord> externalConnectorsList = [];

  List<InstalledAiTool> installedAiTools = [];

  List<TelegramChatCandidate> detectedTelegramChats = [];

  List<SavedBrief> savedBriefs = [];

  List<CustomBriefPreset> customBriefPresets = [];

  List<ExportDestination> exportDestinations = [];

  List<ExportRule> exportRules = [];

  List<ExportHistoryEntry> exportHistory = [];

  List<ShareLinkRecord> shareLinks = [];

  List<NotificationChannel> notificationChannels = [];

  List<SkillDefinition> skills = [];

  List<WorkflowRule> workflows = [];

  String? lastBriefMarkdown;

  String? lastSkillOutput;

  String? lastSkillName;

  Future<SkillDefinition> saveSkill({
    String? id,
    required String name,
    required String description,
    required String promptTemplate,
    String category = 'Custom',
  }) async {
    final skill = SkillDefinition(
      id: id ?? 'skill_${uuid.v4().substring(0, 8)}',
      name: name.trim(),
      description: description.trim(),
      promptTemplate: promptTemplate.trim(),
      category: category,
      isBuiltIn: false,
      createdAt: DateTime.now(),
    );
    await db.upsertSkill(skill);
    skills = [skill, ...skills.where((s) => s.id != skill.id)];
    notifyListeners();
    return skill;
  }

  Future<void> deleteSkill(String id) async {
    await db.deleteSkill(id);
    skills = skills.where((s) => s.id != id).toList();
    notifyListeners();
  }

  Future<String> runSkillOnSession(String skillId, String sessionId) async {
    await meetings.ensureTurnsLoaded([sessionId]);
    final skill =
        skills.where((s) => s.id == skillId).firstOrNull ?? skills.firstOrNull;
    if (skill == null) {
      message(tx('No skills configured.'));
      return '';
    }
    final session = meetings.getSessionById(sessionId);
    final turns = session != null
        ? meetings.turnsForSession(session.id)
        : <TranscriptTurn>[];
    final contextText = [
      if (session != null) 'Session: ${session.title}',
      if (session?.summary != null) 'Summary: ${session!.summary!.overview}',
      ...turns.map((t) => '${t.speakerName}: ${t.text}'),
    ].join('\n');
    return runSkillOnText(skill.id, contextText);
  }

  Future<String> runSkillOnText(String skillId, String text) async {
    final skill =
        skills.where((s) => s.id == skillId).firstOrNull ?? skills.firstOrNull;
    if (skill == null) {
      message(tx('No skills configured.'));
      return '';
    }
    isBusy = true;
    notifyListeners();
    try {
      final out = await aiRouter.runSkill(
        skill: skill,
        contextText: text,
        settings: settings,
        providers: providers,
      );
      lastSkillOutput = out;
      lastSkillName = skill.name;
      message(txf('Ran skill "{0}".', [skill.name]));
      return out;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return e.toString();
    } catch (e) {
      message(txf('Skill "{0}" failed: {1}', [skill.name, e]));
      return 'Skill failed: $e';
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<WorkflowRule> saveWorkflow({
    String? id,
    required String name,
    required WorkflowTrigger trigger,
    String? skillId,
    bool enabled = true,
    bool autoSaveNote = false,
    bool autoScanKnowledge = true,
  }) async {
    final rule = WorkflowRule(
      id: id ?? 'wf_${uuid.v4().substring(0, 8)}',
      name: name.trim(),
      trigger: trigger,
      skillId: skillId,
      enabled: enabled,
      autoSaveNote: autoSaveNote,
      autoScanKnowledge: autoScanKnowledge,
      createdAt: DateTime.now(),
    );
    await db.upsertWorkflow(rule);
    workflows = [rule, ...workflows.where((w) => w.id != rule.id)];
    notifyListeners();
    return rule;
  }

  Future<void> toggleWorkflowEnabled(String id) async {
    final idx = workflows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    final updated = workflows[idx].copyWith(enabled: !workflows[idx].enabled);
    await db.upsertWorkflow(updated);
    workflows = [for (final w in workflows) w.id == updated.id ? updated : w];
    notifyListeners();
  }

  Future<void> deleteWorkflow(String id) async {
    await db.deleteWorkflow(id);
    workflows = workflows.where((w) => w.id != id).toList();
    notifyListeners();
  }

  Future<int> runMatchingWorkflows(
    WorkflowTrigger trigger, {
    SessionRecord? session,
  }) async {
    final matching = workflows
        .where((w) => w.enabled && w.trigger == trigger)
        .toList();
    var executed = 0;
    for (final wf in matching) {
      String? output;
      if (wf.skillId != null && session != null) {
        output = await runSkillOnSession(wf.skillId!, session.id);
      }
      if (wf.autoSaveNote && output != null && output.isNotEmpty) {
        await docs.createNote(
          title: '${wf.name}: ${session?.title ?? "Workspace"}',
          templateName: 'Blank note',
          content: output,
          projectId: session?.projectId,
        );
      }
      final updated = wf.copyWith(
        runCount: wf.runCount + 1,
        lastRunAt: DateTime.now(),
      );
      await db.upsertWorkflow(updated);
      workflows = [for (final w in workflows) w.id == updated.id ? updated : w];
      executed++;
    }
    notifyListeners();
    return executed;
  }

  Future<String> generateWorkspaceBrief(
    String presetId, {
    bool saveAsNote = false,
  }) async {
    final preset = AppCatalogs.briefPresets.firstWhere(
      (b) => b.id == presetId,
      orElse: () => AppCatalogs.briefPresets.first,
    );
    isBusy = true;
    notifyListeners();
    try {
      final brief = await aiRouter.generateBrief(
        preset: preset,
        sessions: meetings.sessions,
        actionItems: tasks.actionItems,
        calendarEvents: calendar.upcomingCalendarEvents,
        knowledgeCards: knowledge.knowledgeCards,
        settings: settings,
        providers: providers,
      );
      lastBriefMarkdown = brief;
      if (saveAsNote) {
        await docs.createNote(
          title: preset.name,
          templateName: 'Blank note',
          content: brief,
        );
      } else {
        message(txf('Generated "{0}".', [preset.name]));
      }
      return brief;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return e.toString();
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<ExternalConnectorRecord> saveExternalConnector(
    ExternalConnectorRecord connector,
  ) async {
    await db.upsertExternalConnector(connector);
    final exists = externalConnectorsList.any((c) => c.id == connector.id);
    externalConnectorsList = exists
        ? [
            for (final c in externalConnectorsList)
              c.id == connector.id ? connector : c,
          ]
        : [...externalConnectorsList, connector];
    message(txf('Saved connector "{0}".', [connector.name]));
    return connector;
  }

  Future<void> deleteExternalConnector(String id) async {
    await db.deleteExternalConnector(id);
    externalConnectorsList = externalConnectorsList
        .where((c) => c.id != id)
        .toList();
    message(tx('Removed connector.'));
  }

  Future<ConnectorPublishResult> publishSessionToConnector({
    required ExternalConnectorRecord connector,
    required SessionRecord session,
  }) async {
    await meetings.ensureTurnsLoaded([session.id]);
    isBusy = true;
    notifyListeners();
    try {
      final result = await externalConnectors.publishSession(
        connector: connector,
        session: session,
        turns: meetings.turnsForSession(session.id),
        actionItems: tasks.actionItemsForSession(session.id),
        contacts: knowledge.contacts,
        settings: settings,
      );
      final entry = ExportHistoryEntry(
        id: 'exph_${uuid.v4().substring(0, 8)}',
        sessionId: session.id,
        sessionTitle: session.title,
        destinationId: connector.id,
        destinationName: '${connector.name} (${connector.kind.label})',
        format: connector.kind.name,
        status: result.success ? 'success' : 'failed',
        outputLocation: result.destinationRef,
        detail: result.message,
        createdAt: DateTime.now(),
      );
      await db.upsertExportHistory(entry);
      exportHistory = [entry, ...exportHistory];
      message(result.message);
      return result;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return ConnectorPublishResult(
        connectorId: connector.id,
        kind: connector.kind,
        success: false,
        destinationRef: connector.endpointOrPath,
        message: e.toString(),
      );
    } catch (e) {
      message(txf('Connector publish failed: {0}', [e]));
      return ConnectorPublishResult(
        connectorId: connector.id,
        kind: connector.kind,
        success: false,
        destinationRef: connector.endpointOrPath,
        message: 'Connector publish failed: $e',
      );
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<String> probeTelegramBot(String botToken) async {
    final result = await externalConnectors.probeTelegramBot(
      botToken: botToken,
      settings: settings,
    );
    message(result);
    return result;
  }

  Future<List<TelegramChatCandidate>> detectTelegramChats(
    String botToken,
  ) async {
    final chats = await externalConnectors.detectTelegramChats(
      botToken: botToken,
      settings: settings,
    );
    detectedTelegramChats = chats;
    message(
      chats.isEmpty
          ? 'No Telegram chats found. Send a message to your bot first.'
          : 'Detected ${chats.length} Telegram chat(s).',
    );
    return chats;
  }

  Future<List<InstalledAiTool>> refreshInstalledAiTools() async {
    installedAiTools = await Isolate.run(InstalledAiToolsDetector.detect);
    notifyListeners();
    return installedAiTools;
  }

  String mcpConfigSnippetForTool(String toolId) {
    return InstalledAiToolsDetector.buildMcpConfigSnippet(
      port: settings.mcpServerPort,
    );
  }

  Future<CustomBriefPreset> saveCustomBriefPreset({
    String? id,
    required String name,
    String description = '',
    String scope = 'workspace',
    required String promptTemplate,
    List<String> sections = const [
      'Executive Summary',
      'Key Changes',
      'Actions',
    ],
  }) async {
    final preset = CustomBriefPreset(
      id: id ?? 'bpre_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Custom Brief' : name.trim(),
      description: description.trim(),
      scope: scope,
      promptTemplate: promptTemplate.trim(),
      sections: sections,
      createdAt: DateTime.now(),
    );
    await db.upsertCustomBriefPreset(preset);
    final exists = customBriefPresets.any((p) => p.id == preset.id);
    customBriefPresets = exists
        ? [for (final p in customBriefPresets) p.id == preset.id ? preset : p]
        : [preset, ...customBriefPresets];
    message(txf('Saved brief preset "{0}".', [preset.name]));
    return preset;
  }

  Future<void> deleteCustomBriefPreset(String presetId) async {
    await db.deleteCustomBriefPreset(presetId);
    customBriefPresets = customBriefPresets
        .where((p) => p.id != presetId)
        .toList();
    message(tx('Deleted brief preset.'));
  }

  Future<SavedBrief> generateAndSaveBrief({
    required String presetId,
    required String title,
    String scope = 'workspace',
    String? promptOverride,
    String? projectId,
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      final preset = customBriefPresets
          .where((p) => p.id == presetId)
          .firstOrNull;
      final prompt =
          promptOverride ??
          preset?.promptTemplate ??
          'Generate an executive brief titled "$title" covering recent sessions, open action items, decisions, and follow-up risks.';
      final scopedSessions = projectId != null
          ? meetings.activeSessions
                .where((s) => s.projectId == projectId)
                .toList()
          : meetings.activeSessions;
      final result = await aiRouter.answerGroundedQuestion(
        question: prompt,
        sessions: scopedSessions,
        turnsBySession: await meetings.transcriptsFor(
          (await meetings.relevantSessions(
            scopedSessions,
            prompt,
          )).map((s) => s.id),
        ),
        documents: knowledge.documents,
        notes: docs.activeNotes,
        cards: knowledge.knowledgeCards,
        settings: settings,
        providers: providers,
      );
      final brief = SavedBrief(
        id: 'brief_${uuid.v4().substring(0, 8)}',
        presetId: presetId,
        title: title,
        scope: scope,
        content: result.content,
        workspaceId: meetings.activeWorkspaceId,
        projectId: projectId,
        createdAt: DateTime.now(),
      );
      await db.upsertSavedBrief(brief);
      savedBriefs = [brief, ...savedBriefs];
      await notifyEnabledChannels(
        eventKind: 'brief',
        title: 'VoxBar Brief Ready: $title',
        body: result.content.length > 240
            ? '${result.content.substring(0, 240)}...'
            : result.content,
      );
      message(txf('Generated & saved brief "{0}".', [title]));
      return brief;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      rethrow;
    } catch (e) {
      message(txf('Brief generation failed: {0}', [e]));
      rethrow;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> deleteSavedBrief(String briefId) async {
    await db.deleteSavedBrief(briefId);
    savedBriefs = savedBriefs.where((b) => b.id != briefId).toList();
    message(tx('Deleted saved brief.'));
  }

  Future<ExportDestination> saveExportDestination({
    String? id,
    required String name,
    required ExportDestinationKind kind,
    required String targetPathOrUrl,
    String authHeader = '',
    bool enabled = true,
  }) async {
    final dest = ExportDestination(
      id: id ?? 'edest_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? kind.name : name.trim(),
      kind: kind,
      targetPathOrUrl: targetPathOrUrl.trim(),
      authHeader: authHeader.trim(),
      enabled: enabled,
      createdAt: DateTime.now(),
    );
    await db.upsertExportDestination(dest);
    final exists = exportDestinations.any((d) => d.id == dest.id);
    exportDestinations = exists
        ? [for (final d in exportDestinations) d.id == dest.id ? dest : d]
        : [dest, ...exportDestinations];
    message(txf('Saved export destination "{0}".', [dest.name]));
    return dest;
  }

  Future<void> deleteExportDestination(String destinationId) async {
    await db.deleteExportDestination(destinationId);
    exportDestinations = exportDestinations
        .where((d) => d.id != destinationId)
        .toList();
    message(tx('Deleted export destination.'));
  }

  Future<ExportRule> saveExportRule({
    String? id,
    required String name,
    required String destinationId,
    String format = 'markdown',
    bool anonymize = false,
    bool autoOnSessionEnd = false,
    bool enabled = true,
  }) async {
    final rule = ExportRule(
      id: id ?? 'erule_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Export Rule' : name.trim(),
      destinationId: destinationId,
      format: format,
      anonymize: anonymize,
      autoOnSessionEnd: autoOnSessionEnd,
      enabled: enabled,
      createdAt: DateTime.now(),
    );
    await db.upsertExportRule(rule);
    final exists = exportRules.any((r) => r.id == rule.id);
    exportRules = exists
        ? [for (final r in exportRules) r.id == rule.id ? rule : r]
        : [rule, ...exportRules];
    message(txf('Saved export rule "{0}".', [rule.name]));
    return rule;
  }

  Future<void> deleteExportRule(String ruleId) async {
    await db.deleteExportRule(ruleId);
    exportRules = exportRules.where((r) => r.id != ruleId).toList();
    message(tx('Deleted export rule.'));
  }

  Future<ExportHistoryEntry?> runExportRuleForSession({
    required ExportRule rule,
    required String sessionId,
  }) async {
    await meetings.ensureTurnsLoaded([sessionId]);
    final session = meetings.getSessionById(sessionId);
    final dest = exportDestinations
        .where((d) => d.id == rule.destinationId)
        .firstOrNull;
    if (session == null || dest == null) return null;

    final result = await brandedShare.dispatchExport(
      destination: dest,
      session: session,
      turns: meetings.turnsForSession(sessionId),
      actionItems: tasks.actionItemsForSession(sessionId),
      format: rule.format,
      anonymize: rule.anonymize,
      privateAiMode: settings.privateAiMode,
      branding: settings.shareBranding,
      extraPeopleNames: knowledge.contacts.map((c) => c.name).toList(),
      extraOrgNames: knowledge.organizations.map((o) => o.name).toList(),
    );
    final entry = ExportHistoryEntry(
      id: 'ehist_${uuid.v4().substring(0, 8)}',
      sessionId: session.id,
      sessionTitle: session.title,
      destinationId: dest.id,
      destinationName: dest.name,
      format: rule.format,
      status: result.status,
      outputLocation: result.outputLocation,
      detail: result.detail,
      createdAt: DateTime.now(),
    );
    await db.upsertExportHistory(entry);
    exportHistory = [entry, ...exportHistory];
    message(
      txf('Export [{0}]: {1} — {2}', [dest.name, result.status, result.detail]),
    );
    return entry;
  }

  Future<void> runAutoExportRulesForSession(String sessionId) async {
    final autoRules = exportRules
        .where((r) => r.enabled && r.autoOnSessionEnd)
        .toList();
    for (final rule in autoRules) {
      await runExportRuleForSession(rule: rule, sessionId: sessionId);
    }
    final session = meetings.getSessionById(sessionId);
    if (session != null) {
      final overview = session.summary?.overview ?? '';
      await notifyEnabledChannels(
        eventKind: 'summary',
        title: 'Session Completed: ${session.title}',
        body: overview.isNotEmpty
            ? (overview.length > 240
                  ? '${overview.substring(0, 240)}...'
                  : overview)
            : 'Recording finished and transcript saved locally.',
      );
    }
  }

  Future<void> clearExportHistory() async {
    await db.clearExportHistory();
    exportHistory = [];
    message(tx('Cleared export history.'));
  }

  Future<void> updateShareBranding(ShareBranding branding) async {
    settings = settings.copyWith(shareBranding: branding);
    await db.saveSettings(settings);
    message(txf('Updated share branding ({0}).', [branding.brandName]));
  }

  BrandedSharePreview? previewBrandedShareForSession({
    required String sessionId,
    String format = 'html',
    bool? anonymizeOverride,
  }) {
    final session = meetings.getSessionById(sessionId);
    if (session == null) return null;
    return brandedShare.renderSessionShare(
      session: session,
      turns: meetings.turnsForSession(sessionId),
      actionItems: tasks.actionItemsForSession(sessionId),
      branding: settings.shareBranding,
      format: format,
      anonymizeOverride: anonymizeOverride,
      extraPeopleNames: knowledge.contacts.map((c) => c.name).toList(),
      extraOrgNames: knowledge.organizations.map((o) => o.name).toList(),
    );
  }

  Future<ShareLinkRecord?> publishBrandedShareForSession({
    required String sessionId,
    String format = 'html',
    bool? anonymizeOverride,
    String? shareDirOverride,
  }) async {
    await meetings.ensureTurnsLoaded([sessionId]);
    final preview = previewBrandedShareForSession(
      sessionId: sessionId,
      format: format,
      anonymizeOverride: anonymizeOverride,
    );
    if (preview == null) return null;
    final dirPath = shareDirOverride ?? await app.defaultSubdir('shares');
    final record = await brandedShare.publishShareBundle(
      shareDirPath: dirPath,
      id: 'share_${uuid.v4().substring(0, 8)}',
      entityType: 'session',
      entityId: sessionId,
      preview: preview,
    );
    await db.upsertShareLink(record);
    shareLinks = [record, ...shareLinks];
    message(txf('Published local branded share → {0}', [record.filePath]));
    return record;
  }

  Future<void> revokeShareLink(String shareId) async {
    final target = shareLinks.where((s) => s.id == shareId).firstOrNull;
    if (target == null) return;
    await brandedShare.revokeShareFile(target);
    final updated = target.copyWith(revoked: true);
    await db.upsertShareLink(updated);
    shareLinks = [for (final s in shareLinks) s.id == shareId ? updated : s];
    message(txf('Revoked share link "{0}".', [target.title]));
  }

  Future<NotificationChannel> saveNotificationChannel({
    String? id,
    required String name,
    required NotificationChannelKind kind,
    String endpointOrChatId = '',
    String secretToken = '',
    bool enabled = true,
    bool notifyOnSessionSummary = true,
    bool notifyOnBrief = true,
    bool notifyOnCalendarReminder = true,
  }) async {
    final ch = NotificationChannel(
      id: id ?? 'nch_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? kind.name : name.trim(),
      kind: kind,
      endpointOrChatId: endpointOrChatId.trim(),
      secretToken: secretToken.trim(),
      enabled: enabled,
      notifyOnSessionSummary: notifyOnSessionSummary,
      notifyOnBrief: notifyOnBrief,
      notifyOnCalendarReminder: notifyOnCalendarReminder,
      createdAt: DateTime.now(),
    );
    await db.upsertNotificationChannel(ch);
    final exists = notificationChannels.any((c) => c.id == ch.id);
    notificationChannels = exists
        ? [for (final c in notificationChannels) c.id == ch.id ? ch : c]
        : [ch, ...notificationChannels];
    message(txf('Saved notification channel "{0}".', [ch.name]));
    return ch;
  }

  Future<void> deleteNotificationChannel(String channelId) async {
    await db.deleteNotificationChannel(channelId);
    notificationChannels = notificationChannels
        .where((c) => c.id != channelId)
        .toList();
    message(tx('Deleted notification channel.'));
  }

  Future<NotificationResult> testNotificationChannel(String channelId) async {
    final target = notificationChannels
        .where((c) => c.id == channelId)
        .firstOrNull;
    if (target == null) {
      return const NotificationResult(ok: false, statusMessage: 'Not found');
    }
    final res = await notificationDelivery.testChannel(
      channel: target,
      privateAiMode: settings.privateAiMode,
    );
    final updated = target.copyWith(lastStatus: res.statusMessage);
    await db.upsertNotificationChannel(updated);
    notificationChannels = [
      for (final c in notificationChannels) c.id == channelId ? updated : c,
    ];
    message(txf('Channel "{0}": {1}', [target.name, res.statusMessage]));
    return res;
  }

  Future<void> notifyEnabledChannels({
    required String eventKind, // summary | brief | reminder
    required String title,
    required String body,
  }) async {
    for (final ch in notificationChannels) {
      if (!ch.enabled) continue;
      final wantsEvent = switch (eventKind) {
        'summary' => ch.notifyOnSessionSummary,
        'brief' => ch.notifyOnBrief,
        'reminder' => ch.notifyOnCalendarReminder,
        _ => true,
      };
      if (!wantsEvent) continue;
      final res = await notificationDelivery.send(
        channel: ch,
        title: title,
        body: body,
        privateAiMode: settings.privateAiMode,
      );
      final updated = ch.copyWith(lastStatus: res.statusMessage);
      await db.upsertNotificationChannel(updated);
      notificationChannels = [
        for (final c in notificationChannels) c.id == ch.id ? updated : c,
      ];
    }
  }

  Future<int> startMcpServer({int? port}) async {
    final targetPort = port ?? settings.mcpServerPort;
    final bound = await mcpServer.start(port: targetPort);
    if (bound != settings.mcpServerPort && bound > 0) {
      settings = settings.copyWith(mcpServerPort: bound);
      await db.saveSettings(settings);
    }
    message(
      txf('Local MCP server listening on http://127.0.0.1:{0}/mcp', [bound]),
    );
    return bound;
  }

  Future<void> stopMcpServer() async {
    await mcpServer.stop();
    message(tx('Stopped local MCP server.'));
  }

  String get claudeDesktopMcpConfig =>
      mcpServer.buildClaudeDesktopSnippet(dbPath: db.dbPath);

  String get cursorMcpConfig => mcpServer.buildCursorSnippet();

  String? exportSkillJson(String skillId) {
    final skill = skills.where((s) => s.id == skillId).firstOrNull;
    if (skill == null) return null;
    final payload = {
      'schema': 'voxbar.skill.v1',
      'exported_at': DateTime.now().toIso8601String(),
      'skill': {
        'name': skill.name,
        'description': skill.description,
        'category': skill.category,
        'prompt_template': skill.promptTemplate,
        'enabled': skill.enabled,
      },
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<SkillDefinition?> importSkillJson(String rawJson) async {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final map = decoded['skill'] is Map<String, dynamic>
          ? decoded['skill'] as Map<String, dynamic>
          : decoded;
      final name = (map['name'] as String?)?.trim() ?? '';
      final prompt =
          (map['prompt_template'] as String? ??
                  map['promptTemplate'] as String? ??
                  '')
              .trim();
      if (name.isEmpty || prompt.isEmpty) return null;
      final skill = SkillDefinition(
        id: 'skill_${uuid.v4().substring(0, 8)}',
        name: name,
        description: (map['description'] as String?)?.trim() ?? '',
        category: (map['category'] as String?)?.trim() ?? 'custom',
        promptTemplate: prompt,
        isBuiltIn: false,
        enabled: (map['enabled'] as bool?) ?? true,
        createdAt: DateTime.now(),
      );
      await db.upsertSkill(skill);
      skills = [skill, ...skills];
      message(txf('Imported skill "{0}".', [skill.name]));
      return skill;
    } catch (_) {
      message(tx('Invalid skill JSON.'));
      return null;
    }
  }
}
