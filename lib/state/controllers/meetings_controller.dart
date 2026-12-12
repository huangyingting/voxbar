import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/app_catalogs.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/export_service.dart';
import '../../services/glossary_service.dart';
import '../../services/meeting_analytics_service.dart';
import '../app_state.dart';
import 'workspace_domain.dart';
import '../../l10n/ui_text.dart';

class MeetingsController extends WorkspaceDomain {
  MeetingsController(super.app);

  @override
  Future<void> load() async {
    workspaces = await db.listWorkspaces();
    topics = await db.listTopics();
    identityProfiles = await db.listIdentityProfiles();
    customTemplates = await db.listCustomTemplates();
    revisionsBySession = {};
    for (final r in await db.listTranscriptRevisions()) {
      revisionsBySession.putIfAbsent(r.sessionId, () => []).add(r);
    }
    liveLayouts = await db.listLiveLayouts();
    activeWorkspaceId = settings.activeWorkspaceId.isNotEmpty
        ? settings.activeWorkspaceId
        : (workspaces.isNotEmpty ? workspaces.first.id : 'ws_default');
    activeLiveLayoutId ??=
        liveLayouts.where((l) => l.isBuiltIn).firstOrNull?.id ??
        (liveLayouts.isNotEmpty ? liveLayouts.first.id : null);
    projects = await db.listProjects();
    sessions = await db.listSessions();
    turnsBySession = await db.listAllTurnsGrouped();
    // One query per table (not per session) keeps startup fast on large
    // workspaces.
    summaryVariantsBySession = {};
    for (final v in await db.listSessionSummaryVariants()) {
      summaryVariantsBySession.putIfAbsent(v.sessionId, () => []).add(v);
    }
    keywordsBySession = {};
    for (final k in await db.listSessionKeywords()) {
      keywordsBySession.putIfAbsent(k.sessionId, () => []).add(k);
    }
  }

  WorkspaceAnalytics? cachedWorkspaceAnalytics;

  int _searchSeq = 0;

  String? selectedSessionId;

  String? activePrepSessionId;

  String? selectedProjectFilter;

  bool showSessionTrash = false;

  bool showProjectTrash = false;

  String? selectedTopicFilter;

  String activeWorkspaceId = 'ws_default';

  String? activeLiveLayoutId;

  int lastAutoPurgedCount = 0;

  List<WorkspaceRecord> workspaces = [];

  List<TopicRecord> topics = [];

  List<IdentityProfile> identityProfiles = [];

  List<CustomTemplate> customTemplates = [];

  Map<String, List<TranscriptRevision>> revisionsBySession = {};

  List<LiveLayoutPreset> liveLayouts = [];

  List<Project> projects = [];

  List<SessionRecord> sessions = [];

  Map<String, List<TranscriptTurn>> turnsBySession = {};

  Map<String, List<SessionSummaryVariant>> summaryVariantsBySession = {};

  Map<String, List<SessionKeyword>> keywordsBySession = {};

  String searchQuery = '';

  List<SearchHit> searchHits = [];

  SessionRecord? getSessionById(String? id) {
    if (id == null) return null;
    for (final s in sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  List<TranscriptTurn> turnsForSession(String sessionId) =>
      turnsBySession[sessionId] ?? const [];

  List<SessionRecord> get upcomingSessions => sessions
      .where((s) => !s.isTrashed && s.status == SessionStatus.scheduled)
      .toList();

  List<SessionRecord> get completedSessions => sessions
      .where((s) => !s.isTrashed && s.status == SessionStatus.completed)
      .toList();

  SessionTemplate templateById(String id) =>
      AppCatalogs.sessionTemplates.firstWhere(
        (t) => t.id == id,
        orElse: () => AppCatalogs.sessionTemplates.first,
      );

  Project? projectById(String? id) {
    if (id == null) return null;
    for (final p in projects) {
      if (p.id == id) return p;
    }
    return null;
  }

  AiProviderProfile get primarySummaryProvider {
    final id =
        settings.operationProviderMap[AiOperation.summary.name] ??
        'builtin-local';
    return providers.firstWhere(
      (p) => p.id == id,
      orElse: () => providers.isNotEmpty
          ? providers.first
          : AppCatalogs.defaultProviders.first,
    );
  }

  Future<void> updateSearch(String query) async {
    final seq = ++_searchSeq;
    searchQuery = query;
    if (query.trim().isEmpty) {
      searchHits = [];
      notifyListeners();
      return;
    }
    final hits = await db.searchWorkspace(query);
    if (isDisposed || seq != _searchSeq) return;
    searchHits = hits;
    notifyListeners();
  }

  Future<void> editTranscriptTurn(
    String sessionId,
    String turnId, {
    String? text,
    String? speakerName,
    bool? isExcluded,
  }) async {
    final list = turnsForSession(sessionId);
    final idx = list.indexWhere((t) => t.id == turnId);
    if (idx < 0) return;
    final updated = list[idx].copyWith(
      text: text?.trim() ?? list[idx].text,
      speakerName: speakerName?.trim() ?? list[idx].speakerName,
      isExcluded: isExcluded ?? list[idx].isExcluded,
    );
    await db.upsertTurn(updated);
    turnsBySession[sessionId] = [
      for (final t in list) t.id == updated.id ? updated : t,
    ];
    notifyListeners();
  }

  /// Generates a TalkBar-style post-session transcript enhancement candidate
  /// (diarization + grammar cleanup) for user review before applying.
  Future<void> enhanceSessionTranscript(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final turns = turnsForSession(sessionId);
    if (turns.isEmpty) {
      message(tx('No transcript turns to enhance yet.'));
      return;
    }
    final candidate = liveTranscription.generateEnhancementCandidate(
      turns,
      engineLabel: 'Local Whisper + 3D-Speaker Enhancement',
    );
    if (candidate == null) {
      message(tx('Transcript is already clean — no enhancement needed.'));
      return;
    }
    await replaceSession(session.copyWith(enhancementCandidate: candidate));
    message(tx('Transcript enhancement candidate ready for review.'));
  }

  Future<void> acceptEnhancementCandidate(String sessionId) async {
    final session = getSessionById(sessionId);
    final candidate = session?.enhancementCandidate;
    if (session == null || candidate == null) return;
    for (final t in candidate.proposedTurns) {
      await db.upsertTurn(t);
    }
    turnsBySession[sessionId] = candidate.proposedTurns;
    await replaceSession(session.copyWith(clearEnhancementCandidate: true));
    message(tx('Applied enhanced transcript.'));
  }

  Future<void> dismissEnhancementCandidate(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    await replaceSession(session.copyWith(clearEnhancementCandidate: true));
    notifyListeners();
  }

  Future<void> updateSessionPrepNotes(
    String sessionId,
    String prepNotes,
  ) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await replaceSession(s.copyWith(prepNotes: prepNotes));
  }

  Future<void> updateSessionLiveNotes(
    String sessionId,
    String liveNotes,
  ) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await replaceSession(s.copyWith(liveNotes: liveNotes));
  }

  Future<void> toggleSessionPin(String sessionId) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await replaceSession(s.copyWith(isPinned: !s.isPinned));
  }

  Future<void> toggleTurnBookmark(TranscriptTurn turn) async {
    final updated = turn.copyWith(isBookmarked: !turn.isBookmarked);
    await db.upsertTurn(updated);
    final list = turnsForSession(turn.sessionId);
    turnsBySession[turn.sessionId] = [
      for (final t in list) t.id == updated.id ? updated : t,
    ];
    notifyListeners();
  }

  Future<void> regenerateSessionSummary(
    String sessionId, {
    String? templateId,
    String? summaryLength,
    String? summaryLanguage,
  }) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    isBusy = true;
    notifyListeners();
    try {
      final effectiveTemplateId = templateId ?? session.templateId;
      final effectiveLength = summaryLength ?? session.summaryLength;
      final effectiveLanguage = summaryLanguage ?? session.summaryLanguage;
      final customTpl = customTemplates
          .where((t) => t.id == effectiveTemplateId)
          .firstOrNull;
      final template = customTpl != null
          ? SessionTemplate(
              id: customTpl.id,
              name: customTpl.name,
              description: customTpl.description,
              defaultAudioMode: session.audioMode,
              sections: customTpl.sections.isEmpty
                  ? const ['Overview', 'Key Points', 'Next Steps']
                  : customTpl.sections,
              iconName: 'tune',
            )
          : templateById(effectiveTemplateId);
      final turns = aiIncludedTurnsForSession(sessionId);
      final result = await aiRouter.summarizeSession(
        session: session.copyWith(
          summaryLength: effectiveLength,
          summaryLanguage: effectiveLanguage,
        ),
        turns: turns,
        template: template,
        settings: settings,
        providers: providers,
        customPromptGuidance: customTpl?.promptHint ?? '',
      );

      final enrichedSummary = result.summary.copyWith(
        summaryLength: effectiveLength,
        summaryLanguage: effectiveLanguage,
      );
      final updated = session.copyWith(
        templateId: effectiveTemplateId,
        summaryLength: effectiveLength,
        summaryLanguage: effectiveLanguage,
        summary: enrichedSummary,
        topics: enrichedSummary.topics,
      );
      await replaceSession(updated);

      // Persist cached variant keyed by (templateId, length, language).
      await _cacheSummaryVariant(
        sessionId: sessionId,
        templateId: effectiveTemplateId,
        summaryLength: effectiveLength,
        summaryLanguage: effectiveLanguage,
        summary: enrichedSummary,
      );

      // Persist extracted action items if not already present for this session.
      final existingTitles = tasks
          .actionItemsForSession(sessionId)
          .map((a) => a.title.toLowerCase())
          .toSet();
      for (final item in result.extractedItems) {
        if (!existingTitles.contains(item.title.toLowerCase())) {
          await db.upsertActionItem(item);
          tasks.actionItems = [item, ...tasks.actionItems];
        }
      }
      message(
        txf('Summary updated via {0} ({1} / {2}).', [
          enrichedSummary.generatedBy,
          effectiveLength,
          effectiveLanguage,
        ]),
      );
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  void updateSessionInMemory(SessionRecord updated) {
    sessions = [for (final s in sessions) s.id == updated.id ? updated : s];
  }

  Future<void> replaceSession(SessionRecord updated) async {
    await db.upsertSession(updated);
    updateSessionInMemory(updated);
    notifyListeners();
  }

  Future<void> upsertGlossaryReplacement(String source, String target) async {
    final src = source.trim();
    final dst = target.trim();
    if (src.isEmpty || dst.isEmpty) return;
    final updated = Map<String, String>.from(settings.glossaryReplacements);
    updated[src] = dst;
    await settingsController.updateSettings(
      settings.copyWith(glossaryReplacements: updated),
    );
  }

  Future<void> removeGlossaryReplacement(String source) async {
    final updated = Map<String, String>.from(settings.glossaryReplacements);
    updated.remove(source);
    await settingsController.updateSettings(
      settings.copyWith(glossaryReplacements: updated),
    );
  }

  Future<int> importGlossaryBulk(
    String rawText, {
    bool replaceAll = false,
  }) async {
    final parsed = GlossaryService.parseBulkText(rawText);
    if (parsed.isEmpty && !replaceAll) return 0;
    final merged = replaceAll
        ? parsed
        : {...settings.glossaryReplacements, ...parsed};
    await settingsController.updateSettings(
      settings.copyWith(glossaryReplacements: merged),
    );
    return parsed.length;
  }

  String exportGlossaryBulk() =>
      GlossaryService.formatBulkText(settings.glossaryReplacements);

  /// Applies the current glossary replacement rules to all turns of a session
  /// and returns the number of turns modified.
  Future<int> applyGlossaryToSession(String sessionId) async {
    if (settings.glossaryReplacements.isEmpty) return 0;
    final turns = turnsForSession(sessionId);
    if (turns.isEmpty) return 0;
    var changedCount = 0;
    final updatedTurns = <TranscriptTurn>[];
    for (final turn in turns) {
      final replaced = GlossaryService.applyReplacements(
        turn.text,
        settings.glossaryReplacements,
      );
      if (replaced != turn.text) {
        final next = turn.copyWith(text: replaced);
        await db.upsertTurn(next);
        updatedTurns.add(next);
        changedCount++;
      } else {
        updatedTurns.add(turn);
      }
    }
    if (changedCount > 0) {
      turnsBySession[sessionId] = updatedTurns;
      message(
        isZh
            ? '术语库已修正 $changedCount 条转写记录'
            : 'Glossary corrected $changedCount transcript turns.',
      );
      notifyListeners();
    }
    return changedCount;
  }

  SessionAnalytics analyticsForSession(String sessionId) {
    final session = getSessionById(sessionId);
    if (session == null) {
      return const SessionAnalytics(
        sessionId: '',
        totalDurationSeconds: 0,
        activeSpeechSeconds: 0,
        totalTurns: 0,
        totalUnits: 0,
        overallUnitsPerMinute: 0,
        speakers: [],
        balanceScore: 0,
        actionItemCount: 0,
        completedActionItems: 0,
        questionCount: 0,
        decisionCount: 0,
      );
    }
    return MeetingAnalyticsService.analyzeSession(
      session: session,
      turns: turnsForSession(sessionId),
      actionItems: tasks.actionItems
          .where((a) => a.sessionId == sessionId)
          .toList(),
    );
  }

  WorkspaceAnalytics computeWorkspaceAnalytics({DateTime? now}) {
    if (now == null && cachedWorkspaceAnalytics != null) {
      return cachedWorkspaceAnalytics!;
    }
    final computed = MeetingAnalyticsService.analyzeWorkspace(
      sessions: activeSessions,
      actionItems: tasks.actionItems,
      now: now,
    );
    if (now == null) {
      cachedWorkspaceAnalytics = computed;
    }
    return computed;
  }

  String exportSessionAsMermaid(String sessionId) {
    final session = getSessionById(sessionId);
    if (session == null) return '';
    return ExportService.exportSession(
      session: session,
      turns: turnsForSession(sessionId),
      actionItems: tasks.actionItems
          .where((a) => a.sessionId == sessionId)
          .toList(),
      format: ExportFormat.mermaidMindmap,
    );
  }

  Future<String?> saveSessionExportFile({
    required String sessionId,
    required ExportFormat format,
    bool anonymize = false,
    String? customDirectory,
  }) async {
    final session = getSessionById(sessionId);
    if (session == null) return null;
    final content = ExportService.exportSession(
      session: session,
      turns: turnsForSession(sessionId),
      actionItems: tasks.actionItems
          .where((a) => a.sessionId == sessionId)
          .toList(),
      format: format,
      anonymize: anonymize,
    );
    final savedPath = await ExportService.saveExportToFile(
      content: content,
      baseFileName: session.title,
      extension: ExportService.extensionFor(format),
      directory: customDirectory != null ? Directory(customDirectory) : null,
    );
    message(
      isZh
          ? '已保存导出文件：${p.basename(savedPath)}'
          : 'Saved export file: ${p.basename(savedPath)}',
    );
    notifyListeners();
    return savedPath;
  }

  /// Meeting notes filtered by optional [folderId], [topicId], [onlyTrashed],
  /// and [query] (matching title, rough notes, summary overview, or transcript).
  List<SessionRecord> workspaceNotes({
    String? folderId,
    String? topicId,
    bool onlyTrashed = false,
    String query = '',
  }) {
    final q = query.trim().toLowerCase();
    final topic = (topicId != null && topicId.isNotEmpty)
        ? topics.where((t) => t.id == topicId).firstOrNull
        : null;
    final items = sessions.where((s) {
      if (onlyTrashed ? !s.isTrashed : s.isTrashed) return false;
      if (folderId != null && folderId.isNotEmpty && s.projectId != folderId) {
        return false;
      }
      if (topic != null &&
          !topic.sessionIds.contains(s.id) &&
          !s.topics.any(
            (name) => name.toLowerCase() == topic.name.toLowerCase(),
          )) {
        return false;
      }
      if (q.isEmpty) return true;
      if (s.title.toLowerCase().contains(q)) return true;
      if (s.liveNotes.toLowerCase().contains(q)) return true;
      if (s.prepNotes.toLowerCase().contains(q)) return true;
      if ((s.summary?.overview ?? '').toLowerCase().contains(q)) return true;
      if (s.speakers.any((sp) => sp.name.toLowerCase().contains(q))) {
        return true;
      }
      final turns = turnsBySession[s.id] ?? const [];
      return turns.any((t) => t.text.toLowerCase().contains(q));
    }).toList();

    items.sort((a, b) {
      final aLive = a.id == recording.activeLiveSessionId;
      final bLive = b.id == recording.activeLiveSessionId;
      if (aLive != bLive) return aLive ? -1 : 1;
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.createdAt.compareTo(a.createdAt);
    });
    return items;
  }

  /// Updates the per-session memory privacy mode and persists to SQLite.
  Future<void> updateSessionMemoryMode(
    String sessionId,
    SessionMemoryMode mode,
  ) async {
    final s = getSessionById(sessionId);
    if (s == null || s.memoryMode == mode) return;
    final updated = s.copyWith(
      memoryMode: mode,
      privateAiOnly: mode == SessionMemoryMode.sensitive || s.privateAiOnly,
    );
    await db.upsertSession(updated);
    sessions = [
      for (final item in sessions) item.id == sessionId ? updated : item,
    ];
    final isZh = settings.uiLocale.startsWith('zh');
    message(
      isZh
          ? '记忆隐私模式已切换为「${mode.label(isChinese: true)}」'
          : 'Memory mode set to ${mode.label(isChinese: false)}.',
    );
  }

  /// Renames a meeting note inline from the borderless notepad header.
  Future<void> updateSessionTitle(String sessionId, String title) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    final clean = title.trim();
    if (clean.isEmpty || clean == s.title) return;
    await replaceSession(s.copyWith(title: clean));
  }

  /// Moves a meeting note into a folder (or `null` for All Notes / unfiled).
  Future<void> updateSessionFolder(String sessionId, String? folderId) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await replaceSession(
      s.copyWith(
        projectId: folderId,
        clearProject: folderId == null || folderId.isEmpty,
      ),
    );
  }

  /// Changes the meeting note template and optionally re-enhances the summary.
  Future<void> updateSessionTemplate(
    String sessionId,
    String templateId, {
    bool reEnhance = false,
  }) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await replaceSession(s.copyWith(templateId: templateId));
    if (reEnhance) {
      await regenerateSessionSummary(sessionId, templateId: templateId);
    }
  }

  /// Toggles whether a specific meeting note is restricted to on-device AI only.
  Future<void> toggleSessionPrivateOnly(String sessionId) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await replaceSession(s.copyWith(privateAiOnly: !s.privateAiOnly));
  }

  /// Moves a meeting note to trash and clears selection if it was open.
  Future<void> deleteSessionToTrash(String sessionId) async {
    if (recording.activeLiveSessionId == sessionId) {
      await recording.stopLiveSession();
    }
    await trashSession(sessionId);
    if (selectedSessionId == sessionId) {
      selectedSessionId = null;
      notifyListeners();
    }
  }

  /// "Enhance notes": weaves human rough `liveNotes` +
  /// transcript turns into structured overview, takeaways, decisions & tasks.
  Future<void> enhanceMeetingNotes(
    String sessionId, {
    String? templateId,
  }) async {
    await regenerateSessionSummary(sessionId, templateId: templateId);
  }

  /// Builds clean, share-ready Markdown combining enhanced notes, action items,
  /// and human rough notes for one-tap clipboard copy or system share.
  String buildShareMarkdown(String sessionId) {
    final s = getSessionById(sessionId);
    if (s == null) return '';
    final buf = StringBuffer()
      ..writeln('# ${s.title}')
      ..writeln()
      ..writeln(
        '_Recorded ${DateFormat('EEE, MMM d · HH:mm').format(s.createdAt)}_',
      )
      ..writeln();

    final summary = s.summary;
    if (summary != null) {
      if (summary.overview.trim().isNotEmpty) {
        buf
          ..writeln('## Overview')
          ..writeln(summary.overview.trim())
          ..writeln();
      }
      if (summary.takeaways.isNotEmpty) {
        buf.writeln('## Key Takeaways');
        for (final t in summary.takeaways) {
          buf.writeln('- $t');
        }
        buf.writeln();
      }
      if (summary.decisions.isNotEmpty) {
        buf.writeln('## Decisions');
        for (final d in summary.decisions) {
          buf.writeln('- $d');
        }
        buf.writeln();
      }
    }

    final items = tasks.actionItemsForSession(sessionId);
    if (items.isNotEmpty) {
      buf.writeln('## Action Items');
      for (final a in items) {
        final mark = a.status == ActionItemStatus.done ? 'x' : ' ';
        final owner = a.owner.isNotEmpty ? ' (@${a.owner})' : '';
        buf.writeln('- [$mark] ${a.title}$owner');
      }
      buf.writeln();
    }

    if (s.liveNotes.trim().isNotEmpty) {
      buf
        ..writeln('## My Notes')
        ..writeln(s.liveNotes.trim())
        ..writeln();
    }
    return buf.toString().trimRight();
  }

  Future<bool> shareSessionMarkdown(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return false;
    final turns = turnsForSession(sessionId);
    final items = tasks.actionItems
        .where((a) => a.sessionId == sessionId)
        .toList();
    final md = ExportService.exportSession(
      session: session,
      turns: turns,
      actionItems: items,
      format: ExportFormat.markdown,
      anonymize: false,
    );
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      var safeName = session.title
          .replaceAll(RegExp(r'[^a-zA-Z0-9\u4e00-\u9fff_-]+'), '_')
          .replaceAll(RegExp(r'_+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      if (safeName.length > 64) {
        safeName = safeName.substring(0, 64);
      }
      final outPath = p.join(
        docsDir.path,
        'voxbar_shares',
        '${safeName.isEmpty ? session.id : safeName}.md',
      );
      await Directory(p.dirname(outPath)).create(recursive: true);
      final tmpFile = File('$outPath.tmp');
      await tmpFile.writeAsString(md);
      await tmpFile.rename(outPath);
      final ok = await nativePlatform.shareFileOrText(
        filePath: outPath,
        text: md,
        subject: session.title,
      );
      message(
        ok
            ? 'Shared "${session.title}" via OS share sheet.'
            : 'Saved Markdown export to $outPath',
      );
      return ok;
    } catch (e) {
      message(txf('Markdown share failed: {0}', [e]));
      return false;
    }
  }

  List<WorkspaceRecord> get activeWorkspaces =>
      workspaces.where((w) => !w.isTrashed).toList();

  List<WorkspaceRecord> get trashedWorkspaces =>
      workspaces.where((w) => w.isTrashed).toList();

  WorkspaceRecord? get activeWorkspace {
    for (final w in workspaces) {
      if (w.id == activeWorkspaceId) return w;
    }
    return activeWorkspaces.firstOrNull;
  }

  List<Project> get activeProjects => projects
      .where(
        (p) =>
            !p.isTrashed &&
            (p.workspaceId == activeWorkspaceId ||
                activeWorkspaceId == 'ws_default'),
      )
      .toList();

  List<Project> get trashedProjects =>
      projects.where((p) => p.isTrashed).toList();

  List<SessionRecord> get activeSessions => sessions
      .where(
        (s) =>
            !s.isTrashed &&
            (selectedTopicFilter == null ||
                selectedTopicFilter!.isEmpty ||
                s.topics.contains(selectedTopicFilter)),
      )
      .toList();

  List<SessionRecord> get trashedSessions =>
      sessions.where((s) => s.isTrashed).toList();

  Future<WorkspaceRecord> createWorkspace({
    required String name,
    String profile = 'work',
    String icon = 'work_outline',
    String defaultTemplateId = 'tpl_general',
    String defaultLanguage = 'auto',
  }) async {
    final record = WorkspaceRecord(
      id: 'ws_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Workspace' : name.trim(),
      profile: profile,
      icon: icon,
      defaultTemplateId: defaultTemplateId,
      defaultLanguage: defaultLanguage,
      createdAt: DateTime.now(),
    );
    await db.upsertWorkspace(record);
    workspaces = [...workspaces, record];
    message(txf('Created workspace "{0}".', [record.name]));
    return record;
  }

  Future<void> switchWorkspace(String workspaceId) async {
    if (!workspaces.any((w) => w.id == workspaceId && !w.isTrashed)) return;
    activeWorkspaceId = workspaceId;
    selectedTopicFilter = null;
    settings = settings.copyWith(activeWorkspaceId: workspaceId);
    await db.saveSettings(settings);
    final ws = activeWorkspace;
    message(txf('Switched workspace to {0}.', [ws?.name ?? workspaceId]));
  }

  Future<void> updateWorkspace(WorkspaceRecord updated) async {
    await db.upsertWorkspace(updated);
    workspaces = [for (final w in workspaces) w.id == updated.id ? updated : w];
    notifyListeners();
  }

  Future<void> trashWorkspace(String workspaceId) async {
    if (workspaceId == 'ws_default') {
      message(tx('Default workspace cannot be moved to Trash.'));
      return;
    }
    final target = workspaces.where((w) => w.id == workspaceId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: true);
    await db.upsertWorkspace(updated);
    workspaces = [
      for (final w in workspaces) w.id == workspaceId ? updated : w,
    ];
    if (activeWorkspaceId == workspaceId) {
      await switchWorkspace('ws_default');
    } else {
      message(txf('Moved workspace "{0}" to Trash.', [target.name]));
    }
  }

  Future<void> restoreWorkspace(String workspaceId) async {
    final target = workspaces.where((w) => w.id == workspaceId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: false);
    await db.upsertWorkspace(updated);
    workspaces = [
      for (final w in workspaces) w.id == workspaceId ? updated : w,
    ];
    message(txf('Restored workspace "{0}".', [target.name]));
  }

  Future<TopicRecord> createTopic({
    required String name,
    String description = '',
    String colorHex = '#D98A1C',
  }) async {
    final topic = TopicRecord(
      id: 'topic_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'General Topic' : name.trim(),
      workspaceId: activeWorkspaceId,
      description: description.trim(),
      colorHex: colorHex,
      createdAt: DateTime.now(),
    );
    await db.upsertTopic(topic);
    topics = [topic, ...topics];
    message(txf('Created topic "{0}".', [topic.name]));
    return topic;
  }

  Future<void> deleteTopic(String topicId) async {
    await db.deleteTopic(topicId);
    topics = topics.where((t) => t.id != topicId).toList();
    if (selectedTopicFilter == topicId) {
      selectedTopicFilter = null;
    }
    message(tx('Deleted topic.'));
  }

  void setTopicFilter(String? topicId) {
    selectedTopicFilter = (topicId == null || topicId.isEmpty) ? null : topicId;
    notifyListeners();
  }

  Future<void> toggleSessionTopic(String sessionId, String topicId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final set = Set<String>.from(session.topics);
    if (set.contains(topicId)) {
      set.remove(topicId);
    } else {
      set.add(topicId);
    }
    await replaceSession(session.copyWith(topics: set.toList()));
    final topic = topics.where((t) => t.id == topicId).firstOrNull;
    if (topic != null) {
      final sids = Set<String>.from(topic.sessionIds);
      if (set.contains(topicId)) {
        sids.add(sessionId);
      } else {
        sids.remove(sessionId);
      }
      final updatedTopic = topic.copyWith(sessionIds: sids.toList());
      await db.upsertTopic(updatedTopic);
      topics = [for (final t in topics) t.id == topicId ? updatedTopic : t];
    }
    notifyListeners();
  }

  Future<Project> createProject({
    required String name,
    String description = '',
    String colorHex = '#D98A1C',
  }) async {
    final project = Project(
      id: 'proj_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Untitled Project' : name.trim(),
      description: description.trim(),
      colorHex: colorHex,
      workspaceId: activeWorkspaceId,
      createdAt: DateTime.now(),
    );
    await db.upsertProject(project);
    projects = [project, ...projects];
    message(txf('Created project "{0}".', [project.name]));
    return project;
  }

  Future<void> trashProject(String projectId) async {
    final target = projects.where((p) => p.id == projectId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: true);
    await db.upsertProject(updated);
    projects = [for (final p in projects) p.id == projectId ? updated : p];
    message(txf('Moved project "{0}" to Trash.', [target.name]));
  }

  Future<void> restoreProject(String projectId) async {
    final target = projects.where((p) => p.id == projectId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: false);
    await db.upsertProject(updated);
    projects = [for (final p in projects) p.id == projectId ? updated : p];
    message(txf('Restored project "{0}".', [target.name]));
  }

  Future<void> emptyProjectTrash() async {
    for (final p in trashedProjects.toList()) {
      await db.deleteProject(p.id);
    }
    projects = projects.where((p) => !p.isTrashed).toList();
    message(tx('Emptied project Trash.'));
  }

  IdentityProfile? get activeIdentityProfile =>
      identityProfiles.where((p) => p.isDefault).firstOrNull ??
      identityProfiles.firstOrNull;

  Future<IdentityProfile> saveIdentityProfile({
    String? id,
    required String name,
    String role = '',
    String email = '',
    String organization = '',
    String bio = '',
    bool makeDefault = false,
  }) async {
    final profile = IdentityProfile(
      id: id ?? 'id_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? settings.userName : name.trim(),
      role: role.trim(),
      email: email.trim(),
      organization: organization.trim(),
      bio: bio.trim(),
      isDefault: makeDefault,
      createdAt: DateTime.now(),
    );
    if (makeDefault) {
      for (final existing in identityProfiles) {
        if (existing.isDefault && existing.id != profile.id) {
          await db.upsertIdentityProfile(existing.copyWith(isDefault: false));
        }
      }
      identityProfiles = [
        for (final existing in identityProfiles)
          existing.id == profile.id
              ? profile
              : existing.copyWith(isDefault: false),
        if (!identityProfiles.any((e) => e.id == profile.id)) profile,
      ];
      settings = settings.copyWith(userName: profile.name);
      await db.saveSettings(settings);
    } else {
      final exists = identityProfiles.any((e) => e.id == profile.id);
      identityProfiles = exists
          ? [for (final e in identityProfiles) e.id == profile.id ? profile : e]
          : [...identityProfiles, profile];
    }
    await db.upsertIdentityProfile(profile);
    message(txf('Saved identity profile "{0}".', [profile.name]));
    return profile;
  }

  Future<void> selectIdentityProfile(String profileId) async {
    final target = identityProfiles.where((p) => p.id == profileId).firstOrNull;
    if (target == null) return;
    for (final p in identityProfiles) {
      final shouldBeDefault = p.id == target.id;
      if (p.isDefault != shouldBeDefault) {
        await db.upsertIdentityProfile(p.copyWith(isDefault: shouldBeDefault));
      }
    }
    identityProfiles = [
      for (final p in identityProfiles)
        p.copyWith(isDefault: p.id == target.id),
    ];
    settings = settings.copyWith(userName: target.name);
    await db.saveSettings(settings);
    message(txf('Active identity set to {0}.', [target.name]));
  }

  Future<void> deleteIdentityProfile(String profileId) async {
    await db.deleteIdentityProfile(profileId);
    identityProfiles = identityProfiles
        .where((p) => p.id != profileId)
        .toList();
    message(tx('Deleted identity profile.'));
  }

  List<TranscriptRevision> revisionsForSession(String sessionId) =>
      revisionsBySession[sessionId] ?? const [];

  Future<TranscriptRevision?> saveTranscriptRevision(
    String sessionId, {
    String label = 'Snapshot',
  }) async {
    final turns = turnsForSession(sessionId);
    final rev = TranscriptRevision(
      id: 'rev_${uuid.v4().substring(0, 8)}',
      sessionId: sessionId,
      label: label,
      turnsJson: jsonEncode([for (final t in turns) t.toMap()]),
      turnCount: turns.length,
      createdAt: DateTime.now(),
    );
    await db.upsertTranscriptRevision(rev);
    revisionsBySession = {
      ...revisionsBySession,
      sessionId: [rev, ...revisionsForSession(sessionId)],
    };
    notifyListeners();
    return rev;
  }

  Future<void> restoreTranscriptRevision(
    String sessionId,
    String revisionId,
  ) async {
    final rev = revisionsForSession(sessionId)
        .where((r) => r.id == revisionId)
        .firstOrNull;
    if (rev == null) return;
    final List<TranscriptTurn> decoded;
    try {
      final raw = jsonDecode(rev.turnsJson);
      if (raw is! List<dynamic>) {
        message(
          txf('Transcript revision "{0}" is corrupt (not a list).', [
            rev.label,
          ]),
        );
        return;
      }
      decoded = raw
          .map(
            (e) => TranscriptTurn.fromMap(Map<String, Object?>.from(e as Map)),
          )
          .toList();
    } catch (e) {
      message(
        txf('Failed to parse transcript revision "{0}": {1}', [rev.label, e]),
      );
      return;
    }
    // Save current state as a safety snapshot before restoring.
    await saveTranscriptRevision(
      sessionId,
      label: 'Auto-backup before restore',
    );
    await db.replaceSessionTurns(sessionId, decoded);
    turnsBySession[sessionId] = decoded;
    message(
      txf('Restored transcript revision "{0}" ({1} turns).', [
        rev.label,
        decoded.length,
      ]),
    );
  }

  Future<void> renameSpeakerInSession({
    required String sessionId,
    required String speakerId,
    required String newName,
    String? newRole,
  }) async {
    final session = getSessionById(sessionId);
    final trimmed = newName.trim();
    if (session == null || trimmed.isEmpty) return;
    await saveTranscriptRevision(
      sessionId,
      label: 'Before renaming speaker to $trimmed',
    );
    final updatedSpeakers = [
      for (final sp in session.speakers)
        sp.id == speakerId
            ? sp.copyWith(name: trimmed, role: newRole ?? sp.role)
            : sp,
    ];
    await replaceSession(session.copyWith(speakers: updatedSpeakers));
    final turns = [
      for (final t in turnsForSession(sessionId))
        t.speakerId == speakerId ? t.copyWith(speakerName: trimmed) : t,
    ];
    await db.replaceSessionTurns(sessionId, turns);
    turnsBySession[sessionId] = turns;
    message(txf('Renamed speaker to "{0}".', [trimmed]));
  }

  Future<void> mergeSpeakersInSession({
    required String sessionId,
    required String sourceSpeakerId,
    required String targetSpeakerId,
  }) async {
    if (sourceSpeakerId == targetSpeakerId) return;
    final session = getSessionById(sessionId);
    if (session == null) return;
    final source = session.speakers
        .where((s) => s.id == sourceSpeakerId)
        .firstOrNull;
    final target = session.speakers
        .where((s) => s.id == targetSpeakerId)
        .firstOrNull;
    if (source == null || target == null) return;

    await saveTranscriptRevision(
      sessionId,
      label: 'Before merging ${source.name} into ${target.name}',
    );
    final mergedSpeakers = <SessionSpeaker>[
      for (final sp in session.speakers)
        if (sp.id == targetSpeakerId)
          sp.copyWith(talkSeconds: sp.talkSeconds + source.talkSeconds)
        else if (sp.id != sourceSpeakerId)
          sp,
    ];
    await replaceSession(session.copyWith(speakers: mergedSpeakers));

    final turns = [
      for (final t in turnsForSession(sessionId))
        t.speakerId == sourceSpeakerId
            ? t.copyWith(speakerId: target.id, speakerName: target.name)
            : t,
    ];
    await db.replaceSessionTurns(sessionId, turns);
    turnsBySession[sessionId] = turns;
    message(
      txf('Merged speaker "{0}" into "{1}".', [source.name, target.name]),
    );
  }

  Future<void> editTranscriptTurnText({
    required String sessionId,
    required String turnId,
    required String newText,
  }) async {
    final list = List<TranscriptTurn>.from(turnsForSession(sessionId));
    final idx = list.indexWhere((t) => t.id == turnId);
    if (idx < 0) return;
    await saveTranscriptRevision(sessionId, label: 'Before turn text edit');
    final updated = list[idx].copyWith(text: newText.trim());
    list[idx] = updated;
    await db.upsertTurn(updated);
    turnsBySession[sessionId] = list;
    message(tx('Updated transcript chunk.'));
  }

  Future<void> splitTranscriptTurn({
    required String sessionId,
    required String turnId,
    int? splitCharIndex,
  }) async {
    final list = List<TranscriptTurn>.from(turnsForSession(sessionId));
    final idx = list.indexWhere((t) => t.id == turnId);
    if (idx < 0) return;
    final orig = list[idx];
    final text = orig.text.trim();
    if (text.length < 4) return;
    final cut =
        (splitCharIndex != null &&
            splitCharIndex > 0 &&
            splitCharIndex < text.length)
        ? splitCharIndex
        : text.indexOf(' ', text.length ~/ 2);
    final effectiveCut = (cut > 0 && cut < text.length)
        ? cut
        : (text.length ~/ 2);
    final leftText = text.substring(0, effectiveCut).trim();
    final rightText = text.substring(effectiveCut).trim();
    if (leftText.isEmpty || rightText.isEmpty) return;

    await saveTranscriptRevision(sessionId, label: 'Before splitting chunk');
    final midSec =
        orig.startSeconds + ((orig.endSeconds - orig.startSeconds) ~/ 2);
    final first = orig.copyWith(
      text: leftText,
      endSeconds: max(orig.startSeconds + 1, midSec),
    );
    final second = TranscriptTurn(
      id: 'turn_${uuid.v4().substring(0, 8)}',
      sessionId: sessionId,
      speakerId: orig.speakerId,
      speakerName: orig.speakerName,
      channel: orig.channel,
      startSeconds: max(orig.startSeconds + 1, midSec),
      endSeconds: max(orig.endSeconds, midSec + 1),
      text: rightText,
      isExcluded: orig.isExcluded,
      isBookmarked: orig.isBookmarked,
      confidence: orig.confidence,
    );
    list
      ..[idx] = first
      ..insert(idx + 1, second);
    await db.replaceSessionTurns(sessionId, list);
    turnsBySession[sessionId] = list;
    message(tx('Split transcript chunk into two turns.'));
  }

  Future<void> mergeTranscriptTurnWithNext({
    required String sessionId,
    required String turnId,
  }) async {
    final list = List<TranscriptTurn>.from(turnsForSession(sessionId));
    final idx = list.indexWhere((t) => t.id == turnId);
    if (idx < 0 || idx + 1 >= list.length) return;
    await saveTranscriptRevision(sessionId, label: 'Before merging chunks');
    final a = list[idx];
    final b = list[idx + 1];
    final merged = a.copyWith(
      text: '${a.text.trim()} ${b.text.trim()}',
      endSeconds: max(a.endSeconds, b.endSeconds),
      isBookmarked: a.isBookmarked || b.isBookmarked,
    );
    list
      ..[idx] = merged
      ..removeAt(idx + 1);
    await db.replaceSessionTurns(sessionId, list);
    turnsBySession[sessionId] = list;
    message(tx('Merged adjacent transcript chunks.'));
  }

  Future<void> deleteTranscriptTurn({
    required String sessionId,
    required String turnId,
  }) async {
    final list = List<TranscriptTurn>.from(turnsForSession(sessionId));
    if (!list.any((t) => t.id == turnId)) return;
    await saveTranscriptRevision(sessionId, label: 'Before deleting chunk');
    list.removeWhere((t) => t.id == turnId);
    await db.replaceSessionTurns(sessionId, list);
    turnsBySession[sessionId] = list;
    message(tx('Deleted transcript chunk (undo available in Revisions).'));
  }

  Future<void> toggleTurnStarred(String sessionId, String turnId) async {
    final list = List<TranscriptTurn>.from(turnsForSession(sessionId));
    final idx = list.indexWhere((t) => t.id == turnId);
    if (idx < 0) return;
    final updated = list[idx].copyWith(isBookmarked: !list[idx].isBookmarked);
    list[idx] = updated;
    await db.upsertTurn(updated);
    turnsBySession[sessionId] = list;
    notifyListeners();
  }

  Future<void> trashSession(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final updated = session.copyWith(isTrashed: true);
    await replaceSession(updated);
    message(txf('Moved "{0}" to Session Trash.', [session.title]));
  }

  Future<void> restoreSession(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final updated = session.copyWith(isTrashed: false);
    await replaceSession(updated);
    message(txf('Restored "{0}" from Trash.', [session.title]));
  }

  Future<void> emptySessionTrash() async {
    final trashed = trashedSessions.toList();
    for (final s in trashed) {
      await db.deleteSession(s.id);
      turnsBySession.remove(s.id);
      revisionsBySession.remove(s.id);
    }
    sessions = sessions.where((s) => !s.isTrashed).toList();
    message(
      txf('Permanently deleted {0} trashed session(s).', [trashed.length]),
    );
  }

  void toggleSessionTrashView(bool show) {
    showSessionTrash = show;
    notifyListeners();
  }

  LiveLayoutPreset? get activeLiveLayout {
    if (activeLiveLayoutId != null) {
      final hit = liveLayouts
          .where((l) => l.id == activeLiveLayoutId)
          .firstOrNull;
      if (hit != null) return hit;
    }
    return liveLayouts.firstOrNull;
  }

  void selectLiveLayout(String layoutId) {
    activeLiveLayoutId = layoutId;
    notifyListeners();
  }

  Future<LiveLayoutPreset> saveCustomLiveLayout({
    required String name,
    required bool showTranscript,
    required bool showTimeline,
    required bool showNotes,
    required bool showKnowledgeCues,
    required bool compactHeader,
  }) async {
    final layout = LiveLayoutPreset(
      id: 'layout_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Custom Layout' : name.trim(),
      showTranscript: showTranscript,
      showTimeline: showTimeline,
      showNotes: showNotes,
      showKnowledgeCues: showKnowledgeCues,
      compactHeader: compactHeader,
      isBuiltIn: false,
    );
    await db.upsertLiveLayout(layout);
    liveLayouts = [...liveLayouts, layout];
    activeLiveLayoutId = layout.id;
    message(txf('Saved live layout preset "{0}".', [layout.name]));
    return layout;
  }

  Future<void> deleteLiveLayout(String layoutId) async {
    final target = liveLayouts.where((l) => l.id == layoutId).firstOrNull;
    if (target == null || target.isBuiltIn) return;
    await db.deleteLiveLayout(layoutId);
    liveLayouts = liveLayouts.where((l) => l.id != layoutId).toList();
    if (activeLiveLayoutId == layoutId) {
      activeLiveLayoutId = liveLayouts.firstOrNull?.id;
    }
    message(txf('Deleted live layout "{0}".', [target.name]));
  }

  List<CustomTemplate> get customSessionTemplates =>
      customTemplates.where((t) => t.kind == 'session').toList();

  List<CustomTemplate> get customNoteTemplates =>
      customTemplates.where((t) => t.kind == 'note').toList();

  Future<CustomTemplate> saveCustomTemplate({
    String? id,
    required String kind, // 'session' | 'note'
    required String name,
    String description = '',
    List<String> sections = const ['Overview', 'Key Points', 'Next Steps'],
    String bodyTemplate = '',
    String promptHint = '',
    bool isPinned = false,
  }) async {
    final tpl = CustomTemplate(
      id: id ?? 'ctpl_${uuid.v4().substring(0, 8)}',
      kind: kind,
      name: name.trim().isEmpty ? 'Custom Template' : name.trim(),
      description: description.trim(),
      sections: sections,
      bodyTemplate: bodyTemplate,
      promptHint: promptHint.trim(),
      isPinned: isPinned,
      createdAt: DateTime.now(),
    );
    await db.upsertCustomTemplate(tpl);
    final exists = customTemplates.any((t) => t.id == tpl.id);
    customTemplates = exists
        ? [for (final t in customTemplates) t.id == tpl.id ? tpl : t]
        : [tpl, ...customTemplates];
    message(txf('Saved custom {0} template "{1}".', [kind, tpl.name]));
    return tpl;
  }

  Future<void> deleteCustomTemplate(String templateId) async {
    await db.deleteCustomTemplate(templateId);
    customTemplates = customTemplates.where((t) => t.id != templateId).toList();
    message(tx('Deleted custom template.'));
  }

  Future<int> applyRetentionPolicies({bool silent = false}) async {
    final now = DateTime.now();
    var purged = 0;

    // 1. Purge Trash older than trashRetentionDays
    if (settings.trashRetentionDays > 0) {
      final cutoff = now.subtract(Duration(days: settings.trashRetentionDays));
      for (final s in trashedSessions.toList()) {
        if (s.createdAt.isBefore(cutoff)) {
          await db.deleteSession(s.id);
          turnsBySession.remove(s.id);
          purged++;
        }
      }
      for (final n in docs.trashedNotes.toList()) {
        final refTime = n.deletedAt ?? n.updatedAt;
        if (refTime.isBefore(cutoff)) {
          await db.deleteNote(n.id);
          purged++;
        }
      }
      for (final c in chat.trashedChatThreads.toList()) {
        if (c.updatedAt.isBefore(cutoff)) {
          await db.deleteChatThread(c.id);
          chat.messagesByThread.remove(c.id);
          purged++;
        }
      }
    }

    // 2. Purge audio files older than audioRetentionDays
    if (settings.audioRetentionDays > 0) {
      final cutoff = now.subtract(Duration(days: settings.audioRetentionDays));
      for (final s in sessions.toList()) {
        if (s.audioFilePath != null &&
            s.audioFilePath!.isNotEmpty &&
            s.createdAt.isBefore(cutoff)) {
          try {
            final f = File(s.audioFilePath!);
            if (await f.exists()) {
              await f.delete();
            }
            await replaceSession(s.copyWith(audioFilePath: ''));
            purged++;
          } catch (_) {
            // Skip locked or inaccessible files so other expired items still purge.
          }
        }
      }
    }

    lastAutoPurgedCount = purged;
    if (purged > 0) {
      await app.reloadWorkspaceFromDb();
      if (!silent) {
        message(txf('Retention policy cleaned {0} expired item(s).', [purged]));
      } else {
        notifyListeners();
      }
    } else if (!silent) {
      message(tx('Retention check complete — no expired items.'));
    }
    return purged;
  }

  /// Returns only transcript turns eligible for AI summarization / chat
  /// grounding, excluding individually excluded turns AND turns whose speaker
  /// is marked `isExcluded`.
  List<TranscriptTurn> aiIncludedTurnsForSession(String sessionId) {
    final session = getSessionById(sessionId);
    final excludedSpeakerIds = {
      for (final sp in session?.speakers ?? const <SessionSpeaker>[])
        if (sp.isExcluded) sp.id,
    };
    final excludedSpeakerNames = {
      for (final sp in session?.speakers ?? const <SessionSpeaker>[])
        if (sp.isExcluded) sp.name.toLowerCase(),
    };
    return turnsForSession(sessionId).where((t) {
      if (t.isExcluded) return false;
      if (excludedSpeakerIds.contains(t.speakerId)) return false;
      if (excludedSpeakerNames.contains(t.speakerName.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();
  }

  List<SessionSummaryVariant> summaryVariantsForSession(String sessionId) =>
      summaryVariantsBySession[sessionId] ?? const [];

  Future<SessionSummaryVariant> _cacheSummaryVariant({
    required String sessionId,
    required String templateId,
    required String summaryLength,
    required String summaryLanguage,
    required SessionSummary summary,
  }) async {
    final existing = summaryVariantsForSession(sessionId)
        .where(
          (v) =>
              v.templateId == templateId &&
              v.summaryLength == summaryLength &&
              v.summaryLanguage == summaryLanguage,
        )
        .firstOrNull;
    final now = DateTime.now();
    final variant = SessionSummaryVariant(
      id: existing?.id ?? 'sv_${uuid.v4().substring(0, 8)}',
      sessionId: sessionId,
      templateId: templateId,
      summaryLength: summaryLength,
      summaryLanguage: summaryLanguage,
      summaryJson: summary.toJson(),
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
    await db.upsertSessionSummaryVariant(variant);
    final current = summaryVariantsForSession(sessionId)
        .where((v) => v.id != variant.id)
        .toList();
    summaryVariantsBySession[sessionId] = [variant, ...current];
    return variant;
  }

  /// Switches to an already-cached summary variant if available (instant,
  /// zero AI calls), or generates and caches it when missing or forced.
  Future<void> selectOrGenerateSummaryVariant(
    String sessionId, {
    String? templateId,
    String? summaryLength,
    String? summaryLanguage,
    bool forceRegenerate = false,
  }) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final tplId = templateId ?? session.templateId;
    final len = summaryLength ?? session.summaryLength;
    final lang = summaryLanguage ?? session.summaryLanguage;

    if (!forceRegenerate) {
      final cached = summaryVariantsForSession(sessionId)
          .where(
            (v) =>
                v.templateId == tplId &&
                v.summaryLength == len &&
                v.summaryLanguage == lang,
          )
          .firstOrNull;
      if (cached != null) {
        final summary = SessionSummary.fromJson(cached.summaryJson);
        await replaceSession(
          session.copyWith(
            templateId: tplId,
            summaryLength: len,
            summaryLanguage: lang,
            summary: summary,
          ),
        );
        message(txf('Switched to cached {0} summary ({1}).', [len, lang]));
        return;
      }
    }
    await regenerateSessionSummary(
      sessionId,
      templateId: tplId,
      summaryLength: len,
      summaryLanguage: lang,
    );
  }

  /// Inline manual edit of overview, takeaways, or decisions on the active
  /// session summary, keeping the cached summary variant in sync.
  Future<void> updateSessionSummarySection(
    String sessionId, {
    String? overview,
    List<String>? takeaways,
    List<String>? decisions,
  }) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final current =
        session.summary ??
        SessionSummary(
          overview: '',
          takeaways: const [],
          decisions: const [],
          topics: session.topics,
          templateName: templateById(session.templateId).name,
          generatedBy: 'Manual edit',
          updatedAt: DateTime.now(),
          summaryLength: session.summaryLength,
          summaryLanguage: session.summaryLanguage,
        );
    final updatedSummary = current.copyWith(
      overview: overview ?? current.overview,
      takeaways: takeaways ?? current.takeaways,
      decisions: decisions ?? current.decisions,
      updatedAt: DateTime.now(),
    );
    await replaceSession(session.copyWith(summary: updatedSummary));
    await _cacheSummaryVariant(
      sessionId: sessionId,
      templateId: session.templateId,
      summaryLength: session.summaryLength,
      summaryLanguage: session.summaryLanguage,
      summary: updatedSummary,
    );
    message(tx('Updated summary section.'));
  }

  /// AI-regenerates a single summary section (`overview` | `takeaways` |
  /// `decisions`) without overwriting the rest of the summary.
  Future<void> regenerateSessionSummarySection(
    String sessionId,
    String section,
  ) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    isBusy = true;
    notifyListeners();
    try {
      final turns = aiIncludedTurnsForSession(sessionId);
      final updatedSummary = await aiRouter.regenerateSummarySection(
        session: session,
        turns: turns,
        section: section,
        settings: settings,
        providers: providers,
      );
      await replaceSession(session.copyWith(summary: updatedSummary));
      await _cacheSummaryVariant(
        sessionId: sessionId,
        templateId: session.templateId,
        summaryLength: session.summaryLength,
        summaryLanguage: session.summaryLanguage,
        summary: updatedSummary,
      );
      message(txf('Regenerated {0} section.', [section]));
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
    } catch (e) {
      message(txf('Failed to regenerate {0} section: {1}', [section, e]));
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<int> translateSessionTranscript(
    String sessionId,
    String targetLanguage,
  ) async {
    final turns = turnsForSession(sessionId);
    if (turns.isEmpty) {
      message(tx('No transcript turns to translate.'));
      return 0;
    }
    isBusy = true;
    notifyListeners();
    try {
      final updatedList = <TranscriptTurn>[];
      var translatedCount = 0;
      for (final turn in turns) {
        final translated = await aiRouter.translateText(
          text: turn.text,
          targetLanguage: targetLanguage,
          settings: settings,
          providers: providers,
        );
        final next = turn.copyWith(translatedText: translated);
        await db.upsertTurn(next);
        updatedList.add(next);
        translatedCount++;
      }
      turnsBySession[sessionId] = updatedList;
      final session = getSessionById(sessionId);
      if (session != null) {
        await replaceSession(
          session.copyWith(translationTarget: targetLanguage),
        );
      }
      message(
        txf('Translated {0} turns to {1}.', [translatedCount, targetLanguage]),
      );
      return translatedCount;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return 0;
    } catch (e) {
      message(txf('Transcript translation failed: {0}', [e]));
      return 0;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> clearSessionTranslations(String sessionId) async {
    final turns = turnsForSession(sessionId);
    if (turns.isEmpty) return;
    final cleared = <TranscriptTurn>[];
    for (final turn in turns) {
      final next = turn.copyWith(translatedText: '');
      await db.upsertTurn(next);
      cleared.add(next);
    }
    turnsBySession[sessionId] = cleared;
    final session = getSessionById(sessionId);
    if (session != null) {
      await replaceSession(session.copyWith(translationTarget: ''));
    }
    message(tx('Cleared transcript translations.'));
  }

  Future<void> setSpeakerExcludedFromAi(
    String sessionId,
    String speakerId,
    bool excluded,
  ) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final updatedSpeakers = [
      for (final sp in session.speakers)
        sp.id == speakerId ? sp.copyWith(isExcluded: excluded) : sp,
    ];
    await replaceSession(session.copyWith(speakers: updatedSpeakers));
    final speaker = updatedSpeakers.where((s) => s.id == speakerId).firstOrNull;
    message(
      excluded
          ? 'Excluded "${speaker?.name ?? speakerId}" from AI summaries & chat.'
          : 'Included "${speaker?.name ?? speakerId}" in AI summaries & chat.',
    );
  }

  List<SessionKeyword> keywordsForSession(
    String sessionId, {
    bool includeDismissed = false,
  }) {
    final list = keywordsBySession[sessionId] ?? const [];
    if (includeDismissed) return list;
    return list.where((k) => !k.dismissed).toList();
  }

  Future<List<SessionKeyword>> extractSessionKeywords(
    String sessionId, {
    bool silent = false,
  }) async {
    final session = getSessionById(sessionId);
    if (session == null) return const [];
    final turns = aiIncludedTurnsForSession(sessionId);
    final extracted = aiRouter.extractKeywordsLocally(session, turns);
    final existingByWord = {
      for (final k in keywordsBySession[sessionId] ?? const <SessionKeyword>[])
        k.keyword.toLowerCase(): k,
    };
    final now = DateTime.now();
    final saved = <SessionKeyword>[];
    for (final entry in extracted) {
      final word = entry.$1;
      final score = entry.$2;
      final prev = existingByWord[word.toLowerCase()];
      final kw = SessionKeyword(
        id: prev?.id ?? 'kw_${uuid.v4().substring(0, 8)}',
        sessionId: sessionId,
        keyword: word,
        score: score,
        dismissed: prev?.dismissed ?? false,
        topicId: prev?.topicId,
        createdAt: prev?.createdAt ?? now,
      );
      await db.upsertSessionKeyword(kw);
      saved.add(kw);
    }
    // Retain any previously linked/dismissed keywords that aren't in the new top set.
    final savedWords = {for (final k in saved) k.keyword.toLowerCase()};
    for (final prev in existingByWord.values) {
      if (!savedWords.contains(prev.keyword.toLowerCase()) &&
          (prev.dismissed || prev.topicId != null)) {
        saved.add(prev);
      }
    }
    keywordsBySession[sessionId] = saved;
    if (!silent) {
      message(
        txf('Extracted {0} keywords.', [
          saved.where((k) => !k.dismissed).length,
        ]),
      );
    } else {
      notifyListeners();
    }
    return saved;
  }

  Future<void> dismissSessionKeyword(String sessionId, String keywordId) async {
    final list = keywordsBySession[sessionId] ?? const [];
    final target = list.where((k) => k.id == keywordId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(dismissed: true);
    await db.upsertSessionKeyword(updated);
    keywordsBySession[sessionId] = [
      for (final k in list) k.id == keywordId ? updated : k,
    ];
    notifyListeners();
  }

  /// Promotes an extracted keyword to a workspace TopicRecord (reusing an
  /// existing topic of the same name if present) and links it to the session.
  Future<TopicRecord?> convertSessionKeywordToTopic(
    String sessionId,
    String keywordId,
  ) async {
    final list = keywordsBySession[sessionId] ?? const [];
    final target = list.where((k) => k.id == keywordId).firstOrNull;
    if (target == null) return null;

    var topic = topics
        .where((t) => t.name.toLowerCase() == target.keyword.toLowerCase())
        .firstOrNull;
    topic ??= await createTopic(
      name: target.keyword,
      description: 'Promoted from session keyword.',
    );

    final session = getSessionById(sessionId);
    if (session != null && !session.topics.contains(topic.id)) {
      await toggleSessionTopic(sessionId, topic.id);
    }

    final updated = target.copyWith(topicId: topic.id, dismissed: false);
    await db.upsertSessionKeyword(updated);
    keywordsBySession[sessionId] = [
      for (final k in list) k.id == keywordId ? updated : k,
    ];
    message(txf('Promoted "{0}" to topic.', [target.keyword]));
    return topic;
  }

  /// Returns previous/next sessions in the same series (ordered oldest -> newest).
  ({SessionRecord? previous, SessionRecord? next, int index, int total})?
  seriesNavigationFor(String sessionId) {
    final session = getSessionById(sessionId);
    if (session == null) return null;
    final hasSeriesId =
        session.seriesId != null && session.seriesId!.trim().isNotEmpty;
    final hasSeriesName = session.seriesName.trim().isNotEmpty;
    if (!hasSeriesId && !hasSeriesName) return null;
    final peers =
        activeSessions
            .where(
              (s) => hasSeriesId
                  ? s.seriesId == session.seriesId
                  : s.seriesName.trim().toLowerCase() ==
                        session.seriesName.trim().toLowerCase(),
            )
            .toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final idx = peers.indexWhere((s) => s.id == sessionId);
    if (idx < 0 || peers.length <= 1) return null;
    return (
      previous: idx > 0 ? peers[idx - 1] : null,
      next: idx + 1 < peers.length ? peers[idx + 1] : null,
      index: idx,
      total: peers.length,
    );
  }

  Future<void> toggleSessionAttachedNote(
    String sessionId,
    String noteId,
  ) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final next = session.attachedNoteIds.contains(noteId)
        ? session.attachedNoteIds.where((id) => id != noteId).toList()
        : [...session.attachedNoteIds, noteId];
    await replaceSession(session.copyWith(attachedNoteIds: next));
  }

  Future<void> toggleSessionAttachedMemory(
    String sessionId,
    String cardId,
  ) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final next = session.attachedMemoryIds.contains(cardId)
        ? session.attachedMemoryIds.where((id) => id != cardId).toList()
        : [...session.attachedMemoryIds, cardId];
    await replaceSession(session.copyWith(attachedMemoryIds: next));
  }

  String? exportCustomTemplateJson(String templateId) {
    final tpl = customTemplates.where((t) => t.id == templateId).firstOrNull;
    if (tpl == null) return null;
    final payload = {
      'schema': 'voxbar.template.v1',
      'exported_at': DateTime.now().toIso8601String(),
      'template': tpl.toExportJson(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<CustomTemplate?> importCustomTemplateJson(String rawJson) async {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final map = decoded['template'] is Map<String, dynamic>
          ? decoded['template'] as Map<String, dynamic>
          : decoded;
      final name = (map['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) return null;
      final kind = (map['kind'] as String?) == 'note' ? 'note' : 'session';
      final rawSections = map['sections'];
      final sections = rawSections is List
          ? rawSections
                .map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList()
          : const <String>[];
      final tpl = CustomTemplate(
        id: 'tpl_${uuid.v4().substring(0, 8)}',
        kind: kind,
        name: name,
        description: (map['description'] as String?)?.trim() ?? '',
        sections: sections,
        bodyTemplate:
            (map['bodyTemplate'] as String? ??
                    map['body_template'] as String? ??
                    '')
                .trim(),
        promptHint:
            (map['promptHint'] as String? ??
                    map['prompt_hint'] as String? ??
                    '')
                .trim(),
        isPinned: (map['isPinned'] as bool?) ?? false,
        createdAt: DateTime.now(),
      );
      await db.upsertCustomTemplate(tpl);
      customTemplates = [tpl, ...customTemplates];
      message(txf('Imported template "{0}".', [tpl.name]));
      return tpl;
    } catch (_) {
      message(tx('Invalid template JSON.'));
      return null;
    }
  }
}
