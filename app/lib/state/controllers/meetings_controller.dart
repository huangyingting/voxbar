import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../data/app_catalogs.dart';
import '../../models/domain_models.dart';
import '../../services/ai_capabilities.dart';
import '../../services/ai_router_service.dart';
import '../../services/export_service.dart';
import '../../services/glossary_service.dart';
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
    // Revisions hold full transcript snapshots; they load with the
    // transcript (see [ensureTurnsLoaded]).
    revisionsBySession = {};
    liveLayouts = await db.listLiveLayouts();
    activeWorkspaceId = settings.activeWorkspaceId.isNotEmpty
        ? settings.activeWorkspaceId
        : (workspaces.isNotEmpty ? workspaces.first.id : 'ws_default');
    activeLiveLayoutId ??=
        liveLayouts.where((l) => l.isBuiltIn).firstOrNull?.id ??
        (liveLayouts.isNotEmpty ? liveLayouts.first.id : null);
    projects = await db.listProjects();
    sessions = await db.listSessions();
    // Transcripts load per session on demand; warm only the latest few so
    // the first note opens instantly.
    turnsBySession.clear();
    _transcriptAccess.clear();
    await ensureTurnsLoaded(
      sessions
          .where((s) => !s.isTrashed)
          .take(preloadRecentTranscripts)
          .map((s) => s.id),
    );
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

  String? selectedSessionId;

  String? activePrepSessionId;

  String? selectedProjectFilter;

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

  /// Cached transcripts by session. Not every session is present: turns are
  /// loaded on demand ([ensureTurnsLoaded]) and the least recently used are
  /// evicted once more than [maxCachedTurns] are held. The live, open and
  /// selected sessions are never evicted.
  final Map<String, List<TranscriptTurn>> turnsBySession = {};

  /// Sessions whose transcript is warmed at startup.
  static int preloadRecentTranscripts = 8;

  /// Upper bound on cached transcript turns (~1 KB each in memory).
  static int maxCachedTurns = 20000;

  final Map<String, int> _transcriptAccess = {};
  int _transcriptClock = 0;
  final Map<String, Future<void>> _transcriptLoads = {};

  bool isTranscriptLoaded(String sessionId) =>
      turnsBySession.containsKey(sessionId);

  void _touchTranscript(String sessionId) =>
      _transcriptAccess[sessionId] = ++_transcriptClock;

  /// Loads the transcripts (and revisions) of [sessionIds] that are not
  /// cached yet. Call before reading or changing a session's turns.
  Future<void> ensureTurnsLoaded(Iterable<String> sessionIds) async {
    final pending = <Future<void>>[];
    final missing = <String>[];
    for (final id in sessionIds.toSet()) {
      _touchTranscript(id);
      if (turnsBySession.containsKey(id)) continue;
      final inFlight = _transcriptLoads[id];
      if (inFlight != null) {
        pending.add(inFlight);
      } else {
        missing.add(id);
      }
    }
    if (missing.isNotEmpty) {
      final load = _loadTranscripts(missing);
      for (final id in missing) {
        _transcriptLoads[id] = load;
      }
      pending.add(load);
    }
    if (pending.isNotEmpty) await Future.wait(pending);
  }

  Future<void> _loadTranscripts(List<String> ids) async {
    try {
      final turns = await db.listTurnsForSessions(ids);
      final revisions = <String, List<TranscriptRevision>>{};
      for (final id in ids) {
        for (final r in await db.listTranscriptRevisions(id)) {
          revisions.putIfAbsent(id, () => []).add(r);
        }
      }
      for (final id in ids) {
        // A writer may have populated the cache while this was loading.
        turnsBySession.putIfAbsent(id, () => turns[id] ?? []);
        revisionsBySession.putIfAbsent(id, () => revisions[id] ?? []);
      }
      _evictTranscripts();
    } finally {
      for (final id in ids) {
        _transcriptLoads.remove(id);
      }
    }
  }

  void _evictTranscripts() {
    var total = 0;
    for (final list in turnsBySession.values) {
      total += list.length;
    }
    if (total <= maxCachedTurns) return;
    final pinned = {
      ?recording.activeLiveSessionId,
      ?shell.openNoteId,
      ?selectedSessionId,
      ?activePrepSessionId,
    };
    final byAge = turnsBySession.keys.toList()
      ..sort(
        (a, b) =>
            (_transcriptAccess[a] ?? 0).compareTo(_transcriptAccess[b] ?? 0),
      );
    for (final id in byAge) {
      if (total <= maxCachedTurns) break;
      if (pinned.contains(id)) continue;
      total -= turnsBySession.remove(id)!.length;
      revisionsBySession.remove(id);
      _transcriptAccess.remove(id);
    }
  }

  /// Transcripts for [sessionIds] for one-off work spanning many meetings
  /// (AI briefs, grounded chat): cached ones are reused, the rest are read
  /// from the database without being cached.
  Future<Map<String, List<TranscriptTurn>>> transcriptsFor(
    Iterable<String> sessionIds,
  ) async {
    final ids = sessionIds.toSet();
    final result = <String, List<TranscriptTurn>>{
      for (final id in ids)
        if (turnsBySession[id] != null) id: turnsBySession[id]!,
    };
    final missing = ids.where((id) => !result.containsKey(id)).toList();
    if (missing.isNotEmpty) {
      result.addAll(await db.listTurnsForSessions(missing));
    }
    return result;
  }

  /// Like [transcriptsFor] but without turns/speakers excluded from AI.
  Future<Map<String, List<TranscriptTurn>>> aiIncludedTranscriptsFor(
    Iterable<String> sessionIds,
  ) async {
    final all = await transcriptsFor(sessionIds);
    return {
      for (final entry in all.entries)
        entry.key: _aiIncluded(entry.key, entry.value),
    };
  }

  /// The sessions in [candidates] most likely to answer [question] —
  /// full-text matches first, then the most recent — at most [limit], so
  /// grounded AI over a large workspace reads a bounded set of transcripts.
  Future<List<SessionRecord>> relevantSessions(
    List<SessionRecord> candidates,
    String question, {
    int limit = 20,
  }) async {
    if (candidates.length <= limit) return candidates;
    final byId = {for (final s in candidates) s.id: s};
    final picked = <String, SessionRecord>{};
    try {
      final hits = await db.searchWorkspace(
        question,
        limit: limit * 2,
        entityTypes: const {'session'},
      );
      for (final hit in hits) {
        final s = byId[hit.entityId];
        if (s != null) picked[s.id] = s;
        if (picked.length >= limit) break;
      }
    } catch (_) {
      // Fall back to recency only.
    }
    final recent = [...candidates]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    for (final s in recent) {
      if (picked.length >= limit) break;
      picked.putIfAbsent(s.id, () => s);
    }
    return picked.values.toList();
  }

  /// Turns for display: returns what is cached and, on a miss, loads the
  /// transcript in the background and notifies listeners when it arrives.
  List<TranscriptTurn> visibleTurnsForSession(String sessionId) {
    final turns = turnsBySession[sessionId];
    if (turns != null) {
      _transcriptAccess[sessionId] = ++_transcriptClock;
      return turns;
    }
    if (getSessionById(sessionId) != null &&
        !_transcriptLoads.containsKey(sessionId)) {
      unawaited(ensureTurnsLoaded([sessionId]).then((_) => notifyListeners()));
    }
    return const [];
  }

  Map<String, List<SessionSummaryVariant>> summaryVariantsBySession = {};

  Map<String, List<SessionKeyword>> keywordsBySession = {};

  SessionRecord? getSessionById(String? id) {
    if (id == null) return null;
    for (final s in sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Cached turns of [sessionId]. Controller code must call
  /// [ensureTurnsLoaded] first; widgets use [visibleTurnsForSession].
  List<TranscriptTurn> turnsForSession(String sessionId) {
    final turns = turnsBySession[sessionId];
    if (turns != null) return turns;
    assert(
      !strictTranscriptChecks || getSessionById(sessionId) == null,
      'Transcript of $sessionId read before ensureTurnsLoaded()',
    );
    return const [];
  }

  /// Test hook: fail fast when controller code reads an unloaded transcript.
  static bool strictTranscriptChecks = false;

  List<SessionRecord> get completedSessions => sessions
      .where((s) => !s.isTrashed && s.status == SessionStatus.completed)
      .toList();

  /// Built-in meeting-notes templates, then yours.
  List<SessionTemplate> get sessionTemplates => [
    ...AppCatalogs.sessionTemplates,
    for (final t in customSessionTemplates)
      SessionTemplate(
        id: t.id,
        name: t.name,
        description: t.promptHint.isNotEmpty ? t.promptHint : t.description,
        defaultAudioMode: AudioSourceMode.micAndSystem,
        sections: t.sections,
        iconName: 'auto_awesome',
      ),
  ];

  /// The note format [id]; adaptive for '' or a format that no longer
  /// exists.
  SessionTemplate templateById(String id) => sessionTemplates.firstWhere(
    (t) => t.id == id,
    orElse: () => AppCatalogs.adaptiveFormat,
  );

  Project? projectById(String? id) {
    if (id == null) return null;
    for (final p in projects) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> updateSessionLiveNotes(
    String sessionId,
    String liveNotes,
  ) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await replaceSession(s.copyWith(liveNotes: liveNotes));
  }

  /// Writes [sessionId]'s notes. With [background] (catching up after the
  /// network came back, or after a late transcription) nothing shows busy,
  /// and the notes are only replaced when the cloud wrote them (or always,
  /// with [replaceOnFailure]: the old ones are worse than basic notes).
  Future<void> regenerateSessionSummary(
    String sessionId, {
    String? templateId,
    String? summaryLength,
    String? summaryLanguage,
    bool background = false,
    bool replaceOnFailure = false,
  }) async {
    await ensureTurnsLoaded([sessionId]);
    final session = getSessionById(sessionId);
    if (session == null) return;
    // Nothing was said or written: no notes to write (rather than a
    // placeholder summary in the list).
    if (aiIncludedTurnsForSession(sessionId).isEmpty &&
        session.liveNotes.trim().isEmpty &&
        session.prepNotes.trim().isEmpty) {
      if (!background) message(tx('Nothing to write notes from yet.'));
      return;
    }
    if (!background) {
      isBusy = true;
      notifyListeners();
    }
    try {
      final ownFormat = templateId ?? session.templateId;
      // A note without its own format takes its folder's, if pinned.
      final effectiveTemplateId = ownFormat.isNotEmpty
          ? ownFormat
          : (projectById(session.projectId)?.pinnedFormatId ?? '');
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
        outputs: automation.outputCatalog,
        subjects: [
          for (final p in subjects.all)
            SubjectRefJson(name: p.name, kind: p.kind),
        ],
      );

      final error = result.aiError;
      // The cloud couldn't be reached: basic notes now, the AI notes later.
      final waiting = error != null && cloudRetryable(error.code);
      if (background && error != null && !replaceOnFailure) {
        // Still offline: keep the notes there are. Refused for good (quota,
        // signed out): stop waiting.
        if (!waiting && session.summary?.cloudPending == true) {
          await replaceSession(
            session.copyWith(
              summary: session.summary!.copyWith(cloudPending: false),
            ),
          );
        }
        return;
      }
      final enrichedSummary = result.summary.copyWith(
        summaryLength: effectiveLength,
        summaryLanguage: effectiveLanguage,
        cloudPending: waiting,
      );
      // The session's tags stay; the notes' topics are only shown with them.
      final updated = session.copyWith(
        templateId: ownFormat,
        summaryLength: effectiveLength,
        summaryLanguage: effectiveLanguage,
        summary: enrichedSummary,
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
      await _replaceNotesItems(sessionId, result.extractedItems);
      await subjects.afterNotes(sessionId);
      message(
        background
            ? txf('AI notes written for "{0}".', [session.title])
            : waiting
            ? tx(
                'Wrote basic notes for now; the AI notes follow when VoxBar can reach the cloud.',
              )
            : error != null
            ? txf('Wrote basic notes on this device. {0}', [error.userMessage])
            : tx('Notes updated.'),
      );
    } on PrivateAiBlockedException catch (e) {
      if (!background) message(e.toString());
    } finally {
      if (!background) isBusy = false;
      notifyListeners();
    }
  }

  /// Whether a cloud failure is worth trying again later: the network or
  /// a busy service, not a refusal (quota, plan, sign-in).
  static bool cloudRetryable(String code) => !const {
    'quota_exceeded',
    'upgrade_required',
    'app_update_required',
    'signed_out',
    'unauthorized',
  }.contains(code);

  bool _writingWaitingNotes = false;
  final Map<String, int> _cloudTries = {};

  /// Writes the AI notes of recent meetings that got basic notes because
  /// the cloud couldn't be reached (on resume and every few minutes).
  Future<void> writeWaitingCloudNotes() async {
    if (_writingWaitingNotes || settings.privateAiMode) return;
    _writingWaitingNotes = true;
    try {
      final since = DateTime.now().subtract(const Duration(days: 14));
      final waiting =
          sessions
              .where(
                (s) =>
                    s.summary?.cloudPending == true &&
                    !s.privateAiOnly &&
                    s.status != SessionStatus.recording &&
                    s.summary!.updatedAt.isAfter(since),
              )
              .toList()
            ..sort(
              (a, b) => b.summary!.updatedAt.compareTo(a.summary!.updatedAt),
            );
      for (final s in waiting.take(3)) {
        final tries = _cloudTries[s.id] ?? 0;
        if (tries >= 12) continue;
        _cloudTries[s.id] = tries + 1;
        await regenerateSessionSummary(s.id, background: true);
      }
    } finally {
      _writingWaitingNotes = false;
    }
  }

  /// Replaces the items earlier notes made for [sessionId] with [fresh]:
  /// ones the user has worked with (done, moved, tagged, assigned) stay, and
  /// a fresh item with the same title as a kept one is dropped.
  Future<void> _replaceNotesItems(
    String sessionId,
    List<ActionItem> fresh,
  ) async {
    bool untouched(ActionItem a) =>
        a.fromSummary &&
        a.status ==
            (a.kind == ActionItemKind.decision
                ? ActionItemStatus.done
                : ActionItemStatus.open) &&
        a.boardColumn == TaskBoardColumn.todo &&
        a.priority == ActionItemPriority.medium &&
        a.labelIds.isEmpty &&
        a.assigneeContactId == null &&
        a.answer.isEmpty;
    final previous = tasks.actionItemsForSession(sessionId);
    final stale = previous.where(untouched).map((a) => a.id).toSet();
    for (final id in stale) {
      await db.deleteActionItem(id);
    }
    String key(ActionItem a) =>
        '${a.kind.name}:${a.title.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '')}';
    final seen = {
      for (final a in previous)
        if (!stale.contains(a.id)) key(a),
    };
    final added = <ActionItem>[];
    for (final item in fresh) {
      if (!seen.add(key(item))) continue;
      await db.upsertActionItem(item);
      added.add(item);
    }
    tasks.actionItems = [
      ...added,
      ...tasks.actionItems.where((a) => !stale.contains(a.id)),
    ];
    tasks.notifyListeners();
  }

  void updateSessionInMemory(SessionRecord updated) {
    sessions = [for (final s in sessions) s.id == updated.id ? updated : s];
  }

  /// Persists [updated] and refreshes it in memory. With [reindex] false the
  /// full-text index is left for a later full save (live recording updates
  /// would otherwise re-index the whole transcript on every turn).
  Future<void> replaceSession(
    SessionRecord updated, {
    bool reindex = true,
  }) async {
    if (reindex) {
      await db.upsertSession(updated);
    } else {
      await db.updateSessionRow(updated);
    }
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

  Future<String?> saveSessionExportFile({
    required String sessionId,
    required ExportFormat format,
    bool anonymize = false,
    String? customDirectory,
  }) async {
    await ensureTurnsLoaded([sessionId]);
    final session = getSessionById(sessionId);
    if (session == null) return null;
    final bytes = ExportService.exportSessionBytes(
      session: session,
      turns: turnsForSession(sessionId),
      actionItems: tasks.actionItems
          .where((a) => a.sessionId == sessionId)
          .toList(),
      format: format,
      anonymize: anonymize,
    );
    final savedPath = await ExportService.saveExportToFile(
      bytes: bytes,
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

  /// Sessions whose (possibly not loaded) transcript contains
  /// [transcriptSearchQuery], found in SQLite by [searchTranscripts].
  Set<String> transcriptSearchMatches = const {};
  String transcriptSearchQuery = '';
  int _transcriptSearchSeq = 0;

  /// Looks up transcript matches for the notes search box without loading
  /// transcripts into memory; [workspaceNotes] uses the result.
  Future<void> searchTranscripts(String query) async {
    final q = query.trim();
    if (q == transcriptSearchQuery) return;
    final seq = ++_transcriptSearchSeq;
    final ids = q.isEmpty
        ? const <String>{}
        : await db.sessionIdsWithTranscriptMatching(q);
    if (seq != _transcriptSearchSeq || isDisposed) return;
    transcriptSearchQuery = q;
    transcriptSearchMatches = ids;
    notifyListeners();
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
      if (transcriptSearchQuery.toLowerCase() == q &&
          transcriptSearchMatches.contains(s.id)) {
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
      buf
        ..writeln(summary.toMarkdown())
        ..writeln();
    }

    final items = tasks
        .actionItemsForSession(sessionId)
        .where(
          (a) =>
              a.kind == ActionItemKind.task ||
              a.kind == ActionItemKind.followUp,
        )
        .toList();
    if (items.isNotEmpty) {
      buf.writeln('## Action Items');
      for (final a in items) {
        final mark = a.status == ActionItemStatus.done ? 'x' : ' ';
        final owner = a.owner.isNotEmpty ? ' (@${a.owner})' : '';
        final due = a.dueDate != null
            ? ' — ${DateFormat('yyyy-MM-dd').format(a.dueDate!)}'
            : '';
        buf.writeln('- [$mark] ${a.title}$owner$due');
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
    String defaultTemplateId = AppCatalogs.adaptiveFormatId,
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
      name: name.trim().isEmpty ? 'Tag' : name.trim(),
      workspaceId: activeWorkspaceId,
      description: description.trim(),
      colorHex: colorHex,
      createdAt: DateTime.now(),
    );
    await db.upsertTopic(topic);
    topics = [topic, ...topics];
    message(txf('Created tag "{0}".', [topic.name]));
    return topic;
  }

  Future<void> deleteTopic(String topicId) async {
    await db.deleteTopic(topicId);
    await tasks.removeTagEverywhere(topicId);
    topics = topics.where((t) => t.id != topicId).toList();
    if (selectedTopicFilter == topicId) {
      selectedTopicFilter = null;
    }
    message(tx('Deleted tag.'));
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
    String kind = SubjectKind.general,
    String? organizationId,
    bool silent = false,
  }) async {
    final project = Project(
      id: 'proj_${uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Untitled Project' : name.trim(),
      description: description.trim(),
      colorHex: colorHex,
      workspaceId: activeWorkspaceId,
      createdAt: DateTime.now(),
      kind: kind,
      organizationId: organizationId,
    );
    await db.upsertProject(project);
    projects = [project, ...projects];
    if (!silent) message(txf('Created project "{0}".', [project.name]));
    notifyListeners();
    return project;
  }

  /// Saves a changed folder (its kind, company, pinned format or state).
  Future<void> saveProject(Project project) async {
    await db.upsertProject(project);
    projects = [for (final p in projects) p.id == project.id ? project : p];
    notifyListeners();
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
    await ensureTurnsLoaded([sessionId]);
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
    await ensureTurnsLoaded([sessionId]);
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
    await ensureTurnsLoaded([sessionId]);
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
    final renamed = updatedSpeakers.firstWhere((s) => s.id == speakerId);
    if (renamed.voiceprint.isNotEmpty) await _rememberVoice(renamed);
    message(txf('Renamed speaker to "{0}".', [trimmed]));
  }

  /// Saves a named speaker's voice so later recordings recognize them.
  Future<void> _rememberVoice(SessionSpeaker speaker) async {
    final saved = List<Voiceprint>.from(await db.loadVoiceprints());
    final key = speaker.name.trim().toLowerCase();
    final i = saved.indexWhere(
      (v) =>
          !v.isYou &&
          (v.name.trim().toLowerCase() == key ||
              (speaker.contactId != null && v.contactId == speaker.contactId)),
    );
    if (i >= 0) {
      saved[i] = saved[i]
          .merge(speaker.voiceprint)
          .copyWith(name: speaker.name, contactId: speaker.contactId);
    } else {
      saved.add(
        Voiceprint(
          name: speaker.name,
          vector: speaker.voiceprint,
          contactId: speaker.contactId,
        ),
      );
    }
    await db.saveVoiceprints(saved);
  }

  Future<void> mergeSpeakersInSession({
    required String sessionId,
    required String sourceSpeakerId,
    required String targetSpeakerId,
  }) async {
    await ensureTurnsLoaded([sessionId]);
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
  List<TranscriptTurn> aiIncludedTurnsForSession(String sessionId) =>
      _aiIncluded(sessionId, turnsForSession(sessionId));

  List<TranscriptTurn> _aiIncluded(
    String sessionId,
    List<TranscriptTurn> turns,
  ) {
    final session = getSessionById(sessionId);
    final excludedSpeakerIds = {
      for (final sp in session?.speakers ?? const <SessionSpeaker>[])
        if (sp.isExcluded) sp.id,
    };
    final excludedSpeakerNames = {
      for (final sp in session?.speakers ?? const <SessionSpeaker>[])
        if (sp.isExcluded) sp.name.toLowerCase(),
    };
    return turns.where((t) {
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

  /// Saves the user's edits to a meeting's AI notes, keeping the cached
  /// variant in sync.
  Future<void> editSessionNotes(
    String sessionId, {
    String? overview,
    List<SummarySection>? sections,
    List<String>? decisions,
    List<String>? openQuestions,
  }) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final current =
        session.summary ??
        SessionSummary(
          overview: '',
          decisions: const [],
          topics: const [],
          templateName: templateById(session.templateId).name,
          generatedBy: 'Manual edit',
          updatedAt: DateTime.now(),
          summaryLength: session.summaryLength,
          summaryLanguage: session.summaryLanguage,
        );
    final updatedSummary = current.copyWith(
      overview: overview,
      // Edited sections replace on-device takeaways too.
      takeaways: sections == null ? null : const [],
      sections: sections,
      decisions: decisions,
      openQuestions: openQuestions,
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
    message(tx('Notes saved.'));
  }

  // ---- Cloud AI: polish and translate transcripts ----

  /// Progress (0–1) of the running Cloud AI jobs, by `polish:<session>` and
  /// `translate:<session>`.
  final Map<String, double> cloudAiProgress = {};

  double? polishProgress(String sessionId) =>
      cloudAiProgress['polish:$sessionId'];

  double? translationProgress(String sessionId) =>
      cloudAiProgress['translate:$sessionId'];

  void _setProgress(String key, double? value) {
    if (value == null) {
      cloudAiProgress.remove(key);
    } else {
      cloudAiProgress[key] = value;
    }
    notifyListeners();
  }

  /// Proofreads the transcript with the cloud model into a polished version
  /// the user reviews before it replaces the transcript. Returns how many
  /// lines changed. Throws [CloudAiException] when the model fails.
  Future<int> polishTranscript(String sessionId) async {
    await ensureTurnsLoaded([sessionId]);
    final provider = settingsController.cloudAiFor(
      getSessionById(sessionId),
      'polish',
    );
    final turns = turnsForSession(sessionId);
    if (provider == null || turns.isEmpty) return 0;
    final key = 'polish:$sessionId';
    _setProgress(key, 0);
    try {
      final lines = await aiRouter.polishLines(
        provider: provider,
        lines: [for (final t in turns) t.text],
        vocabulary: settings.customVocabulary,
        onProgress: (done) => _setProgress(key, done / turns.length),
      );
      final polished = [
        for (var i = 0; i < turns.length; i++)
          lines[i].trim().isEmpty || lines[i].trim() == turns[i].text.trim()
              ? turns[i]
              : turns[i].copyWith(text: lines[i].trim()),
      ];
      final changed = [
        for (var i = 0; i < turns.length; i++)
          if (!identical(polished[i], turns[i])) i,
      ].length;
      final session = getSessionById(sessionId);
      if (changed == 0 || session == null) return 0;
      await replaceSession(
        session.copyWith(
          enhancementCandidate: TranscriptEnhancementCandidate(
            id: 'enh_${uuid.v4().substring(0, 8)}',
            engineLabel: provider.name,
            turns: polished,
            speakers: session.speakers,
            createdAt: DateTime.now(),
          ),
        ),
        reindex: false,
      );
      return changed;
    } finally {
      _setProgress(key, null);
    }
  }

  /// Replaces the transcript with its polished version. The previous
  /// transcript is kept as a revision: pass the returned id to
  /// [restoreTranscriptRevision] to undo.
  Future<String?> applyPolish(String sessionId) async {
    await ensureTurnsLoaded([sessionId]);
    final session = getSessionById(sessionId);
    final candidate = session?.enhancementCandidate;
    if (session == null || candidate == null) return null;
    final before = await saveTranscriptRevision(
      sessionId,
      label: 'Before polish',
    );
    final polished = {for (final t in candidate.turns) t.id: t.text};
    final next = <TranscriptTurn>[];
    for (final t in turnsForSession(sessionId)) {
      final text = polished[t.id];
      if (text == null || text == t.text) {
        next.add(t);
        continue;
      }
      final updated = t.copyWith(text: text, isEdited: true);
      await db.upsertTurn(updated);
      next.add(updated);
    }
    turnsBySession[sessionId] = next;
    await replaceSession(session.copyWith(clearEnhancementCandidate: true));
    return before?.id;
  }

  Future<void> discardPolish(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session?.enhancementCandidate == null) return;
    await replaceSession(
      session!.copyWith(clearEnhancementCandidate: true),
      reindex: false,
    );
  }

  /// Shows the transcript translated into [language] under each line. A
  /// note being recorded keeps translating its new lines. Throws
  /// [CloudAiException] when the model fails.
  Future<void> translateTranscript(String sessionId, String language) async {
    await ensureTurnsLoaded([sessionId]);
    final session = getSessionById(sessionId);
    if (session == null ||
        settingsController.cloudAiFor(session, 'translate') == null) {
      return;
    }
    if (session.translationTarget != language) {
      await _clearTranslations(sessionId);
      await replaceSession(
        session.copyWith(translationTarget: language),
        reindex: false,
      );
    }
    if (settings.translationLanguage != language) {
      await settingsController.updateSettings(
        settings.copyWith(translationLanguage: language),
      );
    }
    await translatePending(sessionId);
  }

  /// Hides the translation and stops translating new lines.
  Future<void> clearSessionTranslations(String sessionId) async {
    await ensureTurnsLoaded([sessionId]);
    await _clearTranslations(sessionId);
    final session = getSessionById(sessionId);
    if (session != null) {
      await replaceSession(
        session.copyWith(translationTarget: ''),
        reindex: false,
      );
    }
  }

  Future<void> _clearTranslations(String sessionId) async {
    final next = <TranscriptTurn>[];
    for (final t in turnsForSession(sessionId)) {
      if (t.translatedText.isEmpty) {
        next.add(t);
        continue;
      }
      final cleared = t.copyWith(translatedText: '');
      await db.upsertTurn(cleared);
      next.add(cleared);
    }
    turnsBySession[sessionId] = next;
  }

  final Map<String, Future<void>> _translating = {};
  final Set<String> _translateAgain = {};

  /// Translates the lines of [sessionId] that have no translation yet. Lines
  /// that arrive meanwhile (a recording) are picked up when it finishes.
  Future<void> translatePending(String sessionId) {
    final running = _translating[sessionId];
    if (running != null) {
      _translateAgain.add(sessionId);
      return running;
    }
    // A block body: remove() returns this job, which whenComplete would
    // wait for.
    final job = _translatePending(sessionId).whenComplete(() {
      _translating.remove(sessionId);
    });
    _translating[sessionId] = job;
    return job;
  }

  Future<void> _translatePending(String sessionId) async {
    final key = 'translate:$sessionId';
    try {
      do {
        _translateAgain.remove(sessionId);
        await ensureTurnsLoaded([sessionId]);
        final session = getSessionById(sessionId);
        final provider = settingsController.cloudAiFor(session, 'translate');
        final language = session?.translationTarget ?? '';
        if (provider == null || language.isEmpty) return;
        final pending = [
          for (final t in turnsForSession(sessionId))
            if (t.translatedText.trim().isEmpty && t.text.trim().isNotEmpty) t,
        ];
        if (pending.isEmpty) return;
        _setProgress(key, 0);
        final lines = await aiRouter.translateLines(
          provider: provider,
          lines: [for (final t in pending) t.text],
          language: language,
          onProgress: (done) => _setProgress(key, done / pending.length),
        );
        // Hidden or switched to another language meanwhile.
        if (getSessionById(sessionId)?.translationTarget != language) return;
        final translated = {
          for (var i = 0; i < pending.length; i++)
            if (lines[i].trim().isNotEmpty) pending[i].id: lines[i].trim(),
        };
        final next = <TranscriptTurn>[];
        for (final t in turnsForSession(sessionId)) {
          final text = translated[t.id];
          if (text == null) {
            next.add(t);
            continue;
          }
          final updated = t.copyWith(translatedText: text);
          await db.upsertTurn(updated);
          next.add(updated);
        }
        turnsBySession[sessionId] = next;
        notifyListeners();
      } while (_translateAgain.contains(sessionId));
    } finally {
      _setProgress(key, null);
    }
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
          ? txf('Excluded "{0}" from AI summaries & chat.', [
              speaker?.name ?? speakerId,
            ])
          : txf('Included "{0}" in AI summaries & chat.', [
              speaker?.name ?? speakerId,
            ]),
    );
  }

  Future<List<SessionKeyword>> extractSessionKeywords(
    String sessionId, {
    bool silent = false,
  }) async {
    await ensureTurnsLoaded([sessionId]);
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
