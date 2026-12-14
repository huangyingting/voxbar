import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import '../../data/app_catalogs.dart';
import '../../models/domain_models.dart';
import '../../services/ai_capabilities.dart';
import '../../services/ai_router_service.dart';
import '../../services/branded_share_service.dart';
import '../../services/external_connectors_service.dart';
import '../../services/meeting_docs.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';

/// AI skills, the rules that run after each meeting, the places notes are
/// sent to, share pages, and the local MCP server.
class AutomationController extends WorkspaceDomain {
  AutomationController(super.app);

  @override
  Future<void> load() async {
    customSkills = await db.listSkills();
    rules = await db.listAutomationRules();
    destinations = await db.listDestinations();
    exportHistory = await db.listExportHistory();
    shareLinks = await db.listShareLinks();
    outputUsage = await db.listOutputUsage();
    _dismissedOffers = {
      ...((jsonDecode(await db.readKv(_dismissedOffersKey) ?? '[]') as List)
          .map((e) => '$e')),
    };
  }

  List<SkillDefinition> customSkills = [];

  List<AutomationRule> rules = [];

  List<Destination> destinations = [];

  List<ExportHistoryEntry> exportHistory = [];

  List<ShareLinkRecord> shareLinks = [];

  List<InstalledAiTool> installedAiTools = [];

  List<TelegramChatCandidate> detectedTelegramChats = [];

  /// Outputs the user made, newest first.
  List<OutputUsage> outputUsage = [];

  static const _dismissedOffersKey = 'automation_offers_dismissed';
  Set<String> _dismissedOffers = {};

  // ---- Skills ----

  /// Built-in skills first, then the user's own.
  List<SkillDefinition> get skills => [
    ...AppCatalogs.builtInSkills,
    ...customSkills,
  ];

  List<SkillDefinition> skillsFor(SkillScope scope) =>
      skills.where((s) => s.scope == scope).toList();

  SkillDefinition? skillById(String? id) =>
      id == null ? null : skills.where((s) => s.id == id).firstOrNull;

  Future<SkillDefinition> saveSkill({
    String? id,
    required String name,
    required String description,
    required String promptTemplate,
    SkillScope scope = SkillScope.meeting,
  }) async {
    final existing = customSkills.where((s) => s.id == id).firstOrNull;
    final skill = SkillDefinition(
      id: id ?? 'skill_${uuid.v4().substring(0, 8)}',
      name: name.trim(),
      description: description.trim(),
      promptTemplate: promptTemplate.trim(),
      scope: scope,
      createdAt: existing?.createdAt ?? DateTime.now(),
    );
    await db.upsertSkill(skill);
    customSkills = [skill, ...customSkills.where((s) => s.id != skill.id)];
    notifyListeners();
    return skill;
  }

  Future<void> deleteSkill(String id) async {
    await db.deleteSkill(id);
    customSkills = customSkills.where((s) => s.id != id).toList();
    // Rules that ran it keep running without it.
    for (final rule in rules.where((r) => r.skillId == id).toList()) {
      await saveRule(rule.copyWith(clearSkill: true));
    }
    if (settings.dictationSkillId == id) {
      await dictation.setDictationSkill('rw_clean');
    }
    notifyListeners();
  }

  /// The skill's result, or null when it failed (the message says why).
  Future<String?> runSkillOnText(
    String skillId,
    String text, {
    String title = '',
    String? feature,
  }) async {
    final skill = skillById(skillId);
    if (skill == null) return null;
    isBusy = true;
    notifyListeners();
    try {
      return await aiRouter.runSkill(
        skill: skill,
        text: text,
        title: title,
        settings: settings,
        providers: providers,
        feature: feature,
      );
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return null;
    } catch (e) {
      message(txf('Skill "{0}" failed: {1}', [tx(skill.name), e]));
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  // ---- Outputs ----

  /// Outputs the notes may suggest: the built-in outputs from one meeting,
  /// then the user's own meeting skills.
  List<OutputRefJson> get outputCatalog => [
    for (final s in skills)
      if (s.scope == SkillScope.meeting)
        OutputRefJson(id: s.id, name: s.name, description: s.description),
  ];

  /// Produces an output from a meeting: its notes, items and transcript.
  /// Without an AI model, a simple on-device version.
  Future<String?> runSkillOnSession(String skillId, String sessionId) async {
    final skill = skillById(skillId);
    await meetings.ensureTurnsLoaded([sessionId]);
    final session = meetings.getSessionById(sessionId);
    if (skill == null || session == null) return null;
    isBusy = true;
    notifyListeners();
    try {
      final turns = meetings.turnsForSession(session.id);
      final result = await aiRouter.runOutput(
        request: OutputRequest(
          id: skill.id,
          instructions: skill.isBuiltIn ? '' : _instructions(skill),
          language: MeetingDocs.language(settings, session),
          meetings: [
            MeetingDocs.of(
              session,
              items: tasks.actionItemsForSession(session.id),
              turns: turns,
              withTranscript: true,
            ),
          ],
        ),
        settings: settings,
        providers: providers,
        privateOnly: session.privateAiOnly,
      );
      final text = result.text;
      if (text != null) {
        await _recordUsage(skill.id, session);
        return text;
      }
      // A refusal worth knowing (the plan, the allowance); otherwise quietly
      // the on-device version.
      final error = result.error;
      if (error != null && error.code.isNotEmpty && error.code != 'network') {
        message(error.userMessage);
      }
      return aiRouter.offlineSkill(
        skill,
        [
          if (session.summary != null) session.summary!.overview,
          if (session.liveNotes.trim().isNotEmpty) session.liveNotes,
          for (final t in turns) '${t.speakerName}: ${t.text}',
        ].join('\n'),
        settings,
        title: session.title,
      );
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  String _instructions(SkillDefinition skill) {
    final language = settings.translationLanguage.trim().isEmpty
        ? 'English'
        : settings.translationLanguage.trim();
    return skill.promptTemplate.replaceAll('{language}', language);
  }

  /// Runs a meeting skill and saves the result as a document next to the
  /// meeting. Returns the document.
  Future<NoteRecord?> runMeetingSkillToNote(
    String skillId,
    String sessionId,
  ) async {
    final output = await runSkillOnSession(skillId, sessionId);
    if (output == null || output.trim().isEmpty) return null;
    final session = meetings.getSessionById(sessionId);
    final skill = skillById(skillId);
    return docs.createNote(
      title: '${tx(skill?.name ?? '')} · ${session?.title ?? ''}',
      content: output,
      projectId: session?.projectId,
    );
  }

  /// Workspace skills for a folder: the ones made for its kind of subject,
  /// then the rest.
  List<SkillDefinition> workspaceSkillsFor(Project? folder) {
    final all = skillsFor(SkillScope.workspace);
    if (folder == null) {
      return [
        for (final s in all)
          if (s.subjectKinds.isEmpty) s,
      ];
    }
    return [
      for (final s in all)
        if (s.subjectKinds.contains(folder.kind)) s,
      for (final s in all)
        if (s.subjectKinds.isEmpty) s,
    ];
  }

  /// Runs a workspace skill and saves it as a document. For a folder it
  /// reads that folder's meetings (a customer's history, a course's exam
  /// review…); without one, the recent meetings, tasks and calendar.
  Future<NoteRecord?> runWorkspaceSkill(
    String skillId, {
    String? projectId,
  }) async {
    final skill = skillById(skillId);
    if (skill == null) return null;
    final folder = meetings.projectById(projectId);
    isBusy = true;
    notifyListeners();
    try {
      String? content;
      if (folder != null) {
        final withNotes = subjects
            .sessionsIn(folder.id)
            .where((s) => s.summary != null || s.liveNotes.trim().isNotEmpty)
            .toList();
        final sessions = subjects.shareable(withNotes, AiOperation.skillRun);
        final recent = sessions.length > 40
            ? sessions.sublist(sessions.length - 40)
            : sessions;
        if (recent.isEmpty) {
          message(
            withNotes.isEmpty
                ? tx('This folder has no meeting notes yet.')
                : tx(
                    'Its meetings use Private AI, so they stay on this device.',
                  ),
          );
          return null;
        }
        final result = await aiRouter.runOutput(
          request: OutputRequest(
            id: skill.id,
            instructions: skill.isBuiltIn ? '' : _instructions(skill),
            language: MeetingDocs.language(settings),
            subject: SubjectRefJson(
              name: folder.name,
              kind: folder.isSubject ? folder.kind : 'project',
            ),
            meetings: [
              for (final s in recent)
                MeetingDocs.of(s, items: tasks.actionItemsForSession(s.id)),
            ],
          ),
          settings: settings,
          providers: providers,
        );
        content = result.text;
        if (content == null) {
          message(
            result.error?.userMessage ??
                tx(
                  'Making this needs AI: sign in to VoxBar Cloud or add your own API key.',
                ),
          );
          return null;
        }
        await _recordUsage(skill.id, null, folder: folder);
      } else {
        content = await aiRouter.generateBrief(
          skill: skill,
          sessions: meetings.activeSessions,
          actionItems: tasks.actionItems,
          calendarEvents: calendar.upcomingCalendarEvents,
          knowledgeCards: knowledge.knowledgeCards,
          settings: settings,
          providers: providers,
        );
      }
      final note = await docs.createNote(
        title: folder == null
            ? tx(skill.name)
            : '${tx(skill.name)} · ${folder.name}',
        content: content,
        projectId: projectId,
      );
      message(txf('Saved "{0}" to your notes.', [tx(skill.name)]));
      return note;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  // ---- Learning what the user makes ----

  String _kindOf(SessionRecord? session, {Project? folder}) {
    final f = folder ?? meetings.projectById(session?.projectId);
    if (f != null && f.isSubject) return f.kind;
    return session?.summary?.subject?.kind ?? '';
  }

  Future<void> _recordUsage(
    String skillId,
    SessionRecord? session, {
    Project? folder,
  }) async {
    final usage = OutputUsage(
      skillId: skillId,
      subjectKind: _kindOf(session, folder: folder),
      projectId: folder?.id ?? session?.projectId,
      sessionId: session?.id,
      createdAt: DateTime.now(),
    );
    try {
      await db.addOutputUsage(usage);
    } catch (_) {}
    outputUsage = [usage, ...outputUsage];
    notifyListeners();
  }

  /// The outputs to offer at the top of a meeting's notes, best first: the
  /// notes' own suggestions, weighed by what this user makes for meetings
  /// like it.
  List<SuggestedOutput> nextOutputs(SessionRecord session, {int count = 3}) {
    final kind = _kindOf(session);
    final cutoff = DateTime.now().subtract(const Duration(days: 120));
    final meetingSkills = {
      for (final s in skills)
        if (s.scope == SkillScope.meeting) s.id,
    };
    final score = <String, double>{};
    final reason = <String, String>{};
    final suggested = session.summary?.suggestedOutputs ?? const [];
    for (var i = 0; i < suggested.length; i++) {
      final id = suggested[i].skillId;
      if (!meetingSkills.contains(id)) continue;
      score[id] = (score[id] ?? 0) + 30 - i * 5;
      reason[id] = suggested[i].reason;
    }
    final sameKind = <String, int>{};
    final any = <String, int>{};
    for (final u in outputUsage) {
      if (u.createdAt.isBefore(cutoff) || !meetingSkills.contains(u.skillId)) {
        continue;
      }
      any[u.skillId] = (any[u.skillId] ?? 0) + 1;
      if (kind.isNotEmpty && u.subjectKind == kind) {
        sameKind[u.skillId] = (sameKind[u.skillId] ?? 0) + 1;
      }
    }
    sameKind.forEach((id, n) => score[id] = (score[id] ?? 0) + min(n, 5) * 4);
    any.forEach((id, n) => score[id] = (score[id] ?? 0) + min(n, 5));
    final ids = score.keys.toList()
      ..sort((a, b) => score[b]!.compareTo(score[a]!));
    return [
      for (final id in ids.take(count))
        SuggestedOutput(skillId: id, reason: reason[id] ?? ''),
    ];
  }

  /// After the user made the same output for meetings about the same kind of
  /// subject three times: an offer to make it after every such meeting.
  ({String skillId, String kind})? automationOffer(SessionRecord session) {
    final kind = _kindOf(session);
    if (!SubjectKind.isSubject(kind)) return null;
    final counts = <String, int>{};
    for (final u in outputUsage) {
      if (u.subjectKind == kind && u.sessionId != null) {
        counts[u.skillId] = (counts[u.skillId] ?? 0) + 1;
      }
    }
    for (final entry in counts.entries) {
      final skill = skillById(entry.key);
      if (entry.value < 3 ||
          skill == null ||
          skill.scope != SkillScope.meeting ||
          _dismissedOffers.contains('${entry.key}|$kind') ||
          rules.any((r) => r.skillId == entry.key && r.conditionKind == kind)) {
        continue;
      }
      return (skillId: entry.key, kind: kind);
    }
    return null;
  }

  Future<AutomationRule> acceptAutomationOffer(
    ({String skillId, String kind}) offer,
  ) async {
    final skill = skillById(offer.skillId);
    final rule = await saveRule(
      AutomationRule(
        id: 'rule_${uuid.v4().substring(0, 8)}',
        name: txf('{0} after {1} meetings', [
          tx(skill?.name ?? offer.skillId),
          SubjectKind.label(offer.kind, zh: isZh),
        ]),
        skillId: offer.skillId,
        conditionKind: offer.kind,
        createdAt: DateTime.now(),
      ),
    );
    message(tx('Done: it will be made after each of these meetings.'));
    return rule;
  }

  Future<void> dismissAutomationOffer(
    ({String skillId, String kind}) offer,
  ) async {
    _dismissedOffers = {..._dismissedOffers, '${offer.skillId}|${offer.kind}'};
    await db.writeKv(
      _dismissedOffersKey,
      jsonEncode(_dismissedOffers.toList()),
    );
    notifyListeners();
  }

  String? exportSkillJson(String skillId) {
    final skill = skillById(skillId);
    if (skill == null) return null;
    return const JsonEncoder.withIndent('  ').convert({
      'schema': 'voxbar.skill.v2',
      'skill': {
        'name': skill.name,
        'description': skill.description,
        'scope': skill.scope.name,
        'prompt_template': skill.promptTemplate,
      },
    });
  }

  Future<SkillDefinition?> importSkillJson(String rawJson) async {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final map = decoded['skill'] is Map<String, dynamic>
          ? decoded['skill'] as Map<String, dynamic>
          : decoded;
      final name = (map['name'] as String?)?.trim() ?? '';
      final prompt = ((map['prompt_template'] as String?) ?? '').trim();
      if (name.isEmpty || prompt.isEmpty) return null;
      final skill = await saveSkill(
        name: name,
        description: (map['description'] as String?)?.trim() ?? '',
        promptTemplate: prompt,
        scope:
            SkillScope.values.asNameMap()[map['scope']] ?? SkillScope.meeting,
      );
      message(txf('Imported skill "{0}".', [skill.name]));
      return skill;
    } catch (_) {
      message(tx('Invalid skill JSON.'));
      return null;
    }
  }

  // ---- Automation rules ----

  Future<AutomationRule> saveRule(AutomationRule rule) async {
    await db.upsertAutomationRule(rule);
    rules = rules.any((r) => r.id == rule.id)
        ? [for (final r in rules) r.id == rule.id ? rule : r]
        : [...rules, rule];
    notifyListeners();
    return rule;
  }

  Future<AutomationRule> createRule({
    required String name,
    String? skillId,
    bool saveAsNote = true,
    List<String> destinationIds = const [],
    bool anonymize = false,
    String? conditionKind,
    String? conditionProjectId,
  }) => saveRule(
    AutomationRule(
      id: 'rule_${uuid.v4().substring(0, 8)}',
      name: name.trim(),
      skillId: skillId,
      saveAsNote: saveAsNote,
      destinationIds: destinationIds,
      anonymize: anonymize,
      conditionKind: conditionKind,
      conditionProjectId: conditionProjectId,
      createdAt: DateTime.now(),
    ),
  );

  Future<void> deleteRule(String id) async {
    await db.deleteAutomationRule(id);
    rules = rules.where((r) => r.id != id).toList();
    notifyListeners();
  }

  /// Runs every enabled rule for the meeting that just ended.
  Future<int> runRulesAfterMeeting(String sessionId) async {
    var ran = 0;
    final folder = meetings.projectById(
      meetings.getSessionById(sessionId)?.projectId,
    );
    for (final rule in rules.where((r) => r.enabled).toList()) {
      if (!rule.appliesTo(folder)) continue;
      await runRule(rule, sessionId);
      ran++;
    }
    return ran;
  }

  Future<void> runRule(AutomationRule rule, String sessionId) async {
    final session = meetings.getSessionById(sessionId);
    if (session == null) return;
    final results = <String>[];
    if (rule.skillId != null) {
      final output = await runSkillOnSession(rule.skillId!, sessionId);
      if (output != null && output.trim().isNotEmpty && rule.saveAsNote) {
        final skill = skillById(rule.skillId);
        await docs.createNote(
          title: '${tx(skill?.name ?? rule.name)} · ${session.title}',
          content: output,
          projectId: session.projectId,
        );
        results.add(tx('saved as a note'));
      }
    }
    for (final id in rule.destinationIds) {
      final destination = destinations.where((d) => d.id == id).firstOrNull;
      if (destination == null || !destination.enabled) continue;
      final result = await sendSession(
        destination,
        session,
        anonymize: rule.anonymize,
        quiet: true,
      );
      results.add('${destination.name}: ${result.success ? '✓' : '✗'}');
    }
    await saveRule(
      rule.copyWith(
        runCount: rule.runCount + 1,
        lastRunAt: DateTime.now(),
        lastStatus: results.join(' · '),
      ),
    );
  }

  // ---- Destinations ----

  Future<Destination> saveDestination(Destination destination) async {
    await db.upsertDestination(destination);
    destinations = destinations.any((d) => d.id == destination.id)
        ? [
            for (final d in destinations)
              d.id == destination.id ? destination : d,
          ]
        : [...destinations, destination];
    notifyListeners();
    return destination;
  }

  Future<void> deleteDestination(String id) async {
    await db.deleteDestination(id);
    destinations = destinations.where((d) => d.id != id).toList();
    for (final rule in rules.where((r) => r.destinationIds.contains(id))) {
      await saveRule(
        rule.copyWith(
          destinationIds: rule.destinationIds.where((d) => d != id).toList(),
        ),
      );
    }
    notifyListeners();
  }

  /// Sends a meeting's notes to [destination] and records it in the history.
  Future<ConnectorPublishResult> sendSession(
    Destination destination,
    SessionRecord session, {
    bool anonymize = false,
    bool quiet = false,
  }) async {
    await meetings.ensureTurnsLoaded([session.id]);
    ConnectorPublishResult result;
    try {
      if (settings.privateAiMode && !destination.kind.isLocal) {
        throw PrivateAiBlockedException(destination.name);
      }
      result = await externalConnectors.publishSession(
        connector: destination,
        session: session,
        turns: meetings.turnsForSession(session.id),
        actionItems: tasks.actionItemsForSession(session.id),
        contacts: knowledge.contacts,
        settings: settings,
        anonymize: anonymize,
      );
    } catch (e) {
      result = ConnectorPublishResult(
        connectorId: destination.id,
        kind: destination.kind,
        success: false,
        destinationRef: destination.endpointOrPath,
        message: e is PrivateAiBlockedException
            ? tx('Private AI mode is on: nothing leaves this device.')
            : '$e',
      );
    }
    final entry = ExportHistoryEntry(
      id: 'exph_${uuid.v4().substring(0, 8)}',
      sessionId: session.id,
      sessionTitle: session.title,
      destinationId: destination.id,
      destinationName: destination.name,
      format: destination.kind == DestinationKind.folder
          ? destination.format
          : destination.kind.name,
      status: result.success ? 'succeeded' : 'failed',
      outputLocation: result.destinationRef,
      detail: result.message,
      createdAt: DateTime.now(),
    );
    await db.upsertExportHistory(entry);
    exportHistory = [entry, ...exportHistory];
    await saveDestination(
      destination.copyWith(
        lastExportAt: DateTime.now(),
        lastStatus: result.message,
      ),
    );
    if (!quiet) message('${destination.name}: ${result.message}');
    return result;
  }

  Future<String> testDestination(Destination destination) async {
    try {
      final status = await externalConnectors.testDestination(
        destination: destination,
        settings: settings,
      );
      if (destinations.any((d) => d.id == destination.id)) {
        await saveDestination(destination.copyWith(lastStatus: status));
      }
      message('${destination.name}: $status');
      return status;
    } catch (e) {
      message('${destination.name}: $e');
      return '$e';
    }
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
          ? tx('No Telegram chats found. Send a message to your bot first.')
          : txf('Found {0} Telegram chat(s).', [chats.length]),
    );
    return chats;
  }

  Future<void> clearExportHistory() async {
    await db.clearExportHistory();
    exportHistory = [];
    message(tx('Cleared export history.'));
  }

  // ---- Share pages ----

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

  // ---- Local MCP server & AI tools ----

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
}
