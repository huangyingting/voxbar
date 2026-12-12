import 'dart:async';

import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';

class ChatController extends WorkspaceDomain {
  ChatController(super.app);

  @override
  Future<void> load() async {
    chatThreads = await db.listChatThreads();
    messagesByThread = {for (final t in chatThreads) t.id: <ChatMessage>[]};
    for (final m in await db.listAllChatMessages()) {
      messagesByThread.putIfAbsent(m.threadId, () => []).add(m);
    }
    final visible = activeChatThreads;
    selectedChatThreadId = visible.isNotEmpty ? visible.first.id : null;
  }

  @override
  void dispose() {
    _throttledNotifyTimer?.cancel();
    _activeChatCancelToken?.cancel();
    super.dispose();
  }

  static const Duration _streamNotifyInterval = Duration(milliseconds: 80);

  DateTime _lastThrottledNotify = DateTime.fromMillisecondsSinceEpoch(0);

  Timer? _throttledNotifyTimer;

  /// Coalesces bursts of updates (e.g. streamed AI tokens arriving dozens of
  /// times per second) into at most one app rebuild per [_streamNotifyInterval]
  /// while guaranteeing the final state is delivered.
  void _notifyThrottled() {
    if (_throttledNotifyTimer != null) return;
    final since = DateTime.now().difference(_lastThrottledNotify);
    if (since >= _streamNotifyInterval) {
      _lastThrottledNotify = DateTime.now();
      notifyListeners();
      return;
    }
    _throttledNotifyTimer = Timer(_streamNotifyInterval - since, () {
      _throttledNotifyTimer = null;
      _lastThrottledNotify = DateTime.now();
      notifyListeners();
    });
  }

  String? selectedChatThreadId;

  bool showChatTrash = false;

  List<ChatThread> chatThreads = [];

  Map<String, List<ChatMessage>> messagesByThread = {};

  String? streamingChatThreadId;

  String? streamingChatMessageId;

  AiStreamCancelToken? _activeChatCancelToken;

  Future<ChatThread> createChatThread({
    String title = 'New Grounded Chat',
    List<String> attachedSessionIds = const [],
    List<String> attachedDocumentIds = const [],
    bool includeAllKnowledge = true,
  }) async {
    final now = DateTime.now();
    final thread = ChatThread(
      id: 'chat_${uuid.v4().substring(0, 8)}',
      title: title,
      attachedSessionIds: attachedSessionIds,
      attachedDocumentIds: attachedDocumentIds,
      includeAllKnowledge: includeAllKnowledge,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertChatThread(thread);
    chatThreads = [thread, ...chatThreads];
    messagesByThread[thread.id] = [];
    selectedChatThreadId = thread.id;
    app.currentSection = AppSection.chats;
    notifyListeners();
    return thread;
  }

  void selectChatThread(String threadId) {
    selectedChatThreadId = threadId;
    notifyListeners();
  }

  Future<void> updateChatAttachments(ChatThread updated) async {
    await db.upsertChatThread(updated);
    chatThreads = [
      for (final t in chatThreads) t.id == updated.id ? updated : t,
    ];
    notifyListeners();
  }

  Future<void> sendChatMessage(String threadId, String question) async {
    if (question.trim().isEmpty) return;
    final thread =
        chatThreads.where((t) => t.id == threadId).firstOrNull ??
        chatThreads.firstOrNull;
    if (thread == null) return;
    final now = DateTime.now();
    final userMsg = ChatMessage(
      id: 'msg_${uuid.v4().substring(0, 8)}',
      threadId: thread.id,
      role: 'user',
      content: question.trim(),
      createdAt: now,
    );
    await db.upsertChatMessage(userMsg);
    messagesByThread[thread.id] = [
      ...(messagesByThread[thread.id] ?? const []),
      userMsg,
    ];
    isBusy = true;
    notifyListeners();

    try {
      final mode = thread.groundingMode;
      final isSourcesOnly = mode == 'sources';
      final isAssistant = mode == 'assistant';

      final scopedSessions = thread.attachedSessionIds.isNotEmpty
          ? meetings.sessions
                .where((s) => thread.attachedSessionIds.contains(s.id))
                .toList()
          : (isSourcesOnly || isAssistant
                ? <SessionRecord>[]
                : (thread.includeAllKnowledge
                      ? meetings.activeSessions
                      : <SessionRecord>[]));
      final scopedDocs = thread.attachedDocumentIds.isNotEmpty
          ? knowledge.documents
                .where((d) => thread.attachedDocumentIds.contains(d.id))
                .toList()
          : (isSourcesOnly || isAssistant
                ? <DocumentRecord>[]
                : (thread.includeAllKnowledge
                      ? knowledge.documents
                      : <DocumentRecord>[]));
      final scopedNotes = thread.attachedNoteIds.isNotEmpty
          ? docs.activeNotes
                .where((n) => thread.attachedNoteIds.contains(n.id))
                .toList()
          : (isSourcesOnly || isAssistant
                ? <NoteRecord>[]
                : (thread.includeAllKnowledge
                      ? docs.activeNotes
                      : <NoteRecord>[]));
      final scopedCards =
          (!isSourcesOnly && !isAssistant && thread.includeAllKnowledge)
          ? knowledge.knowledgeCards
                .where((c) => c.lifecycleStatus == MemoryLifecycleStatus.active)
                .toList()
          : <KnowledgeCard>[];

      final filteredTurns = <String, List<TranscriptTurn>>{
        for (final s in scopedSessions)
          s.id: meetings.aiIncludedTurnsForSession(s.id),
      };

      final activeSkill = thread.activeSkillId != null
          ? automation.skills.cast<SkillDefinition?>().firstWhere(
              (s) => s?.id == thread.activeSkillId,
              orElse: () => null,
            )
          : null;

      // Stream tokens into a live assistant bubble with cooperative cancellation.
      _activeChatCancelToken?.cancel();
      final cancelToken = AiStreamCancelToken();
      _activeChatCancelToken = cancelToken;
      final aiMsgId = 'msg_${uuid.v4().substring(0, 8)}';
      streamingChatThreadId = thread.id;
      streamingChatMessageId = aiMsgId;

      final placeholder = ChatMessage(
        id: aiMsgId,
        threadId: thread.id,
        role: 'assistant',
        content: '',
        modelLabel: 'Streaming…',
        createdAt: DateTime.now(),
      );
      messagesByThread[thread.id] = [
        ...(messagesByThread[thread.id] ?? const []),
        placeholder,
      ];
      notifyListeners();

      final buffer = StringBuffer();
      var streamedCitations = <Citation>[];
      final answer = await aiRouter.streamGroundedQuestion(
        question: question.trim(),
        sessions: scopedSessions,
        turnsBySession: filteredTurns,
        documents: scopedDocs,
        notes: scopedNotes,
        cards: scopedCards,
        settings: settings,
        providers: providers,
        overrideProviderId: thread.modelOverrideId,
        activeSkill: activeSkill,
        groundingMode: mode,
        cancelToken: cancelToken,
        onCitationsReady: (cits) {
          streamedCitations = cits;
        },
        onToken: (delta) {
          if (isDisposed) return;
          buffer.write(delta);
          final list = List<ChatMessage>.from(
            messagesByThread[thread.id] ?? const [],
          );
          final idx = list.indexWhere((m) => m.id == aiMsgId);
          if (idx >= 0) {
            list[idx] = ChatMessage(
              id: aiMsgId,
              threadId: thread.id,
              role: 'assistant',
              content: buffer.toString(),
              citations: streamedCitations,
              modelLabel: 'Streaming…',
              createdAt: placeholder.createdAt,
            );
            messagesByThread[thread.id] = list;
            _notifyThrottled();
          }
        },
      );

      final settledContent = answer.content.isNotEmpty
          ? answer.content
          : (buffer.toString().trim().isNotEmpty
                ? buffer.toString()
                : (cancelToken.isCancelled
                      ? '(Generation stopped)'
                      : 'No response generated.'));
      final aiMsg = ChatMessage(
        id: aiMsgId,
        threadId: thread.id,
        role: 'assistant',
        content: settledContent,
        citations: answer.citations.isNotEmpty
            ? answer.citations
            : streamedCitations,
        modelLabel: answer.modelLabel.isNotEmpty
            ? answer.modelLabel
            : (cancelToken.isCancelled ? 'Stopped' : 'Local AI'),
        actionProposals: answer.actionProposals,
        createdAt: placeholder.createdAt,
      );
      await db.upsertChatMessage(aiMsg);
      final settledList = List<ChatMessage>.from(
        messagesByThread[thread.id] ?? const [],
      );
      final idx = settledList.indexWhere((m) => m.id == aiMsgId);
      if (idx >= 0) {
        settledList[idx] = aiMsg;
      } else {
        settledList.add(aiMsg);
      }
      messagesByThread[thread.id] = settledList;
      streamingChatThreadId = null;
      streamingChatMessageId = null;
      if (identical(_activeChatCancelToken, cancelToken)) {
        _activeChatCancelToken = null;
      }

      final updatedTitle =
          (thread.title == 'New Grounded Chat' || thread.title == '新建知识库对话')
          ? (question.trim().length > 42
                ? '${question.trim().substring(0, 42)}...'
                : question.trim())
          : thread.title;
      final updatedThread = thread.copyWith(
        title: updatedTitle,
        updatedAt: DateTime.now(),
      );
      await db.upsertChatThread(updatedThread);
      chatThreads = [
        updatedThread,
        ...chatThreads.where((t) => t.id != updatedThread.id),
      ];
    } on PrivateAiBlockedException catch (e) {
      _removeStreamingPlaceholder(thread.id);
      final errMsg = ChatMessage(
        id: 'msg_${uuid.v4().substring(0, 8)}',
        threadId: thread.id,
        role: 'assistant',
        content: e.toString(),
        modelLabel: 'Private AI Guard',
        createdAt: DateTime.now(),
      );
      await db.upsertChatMessage(errMsg);
      messagesByThread[thread.id] = [
        ...(messagesByThread[thread.id] ?? const []),
        errMsg,
      ];
    } catch (e) {
      _removeStreamingPlaceholder(thread.id);
      final errMsg = ChatMessage(
        id: 'msg_${uuid.v4().substring(0, 8)}',
        threadId: thread.id,
        role: 'assistant',
        content: 'Unable to generate reply: $e',
        modelLabel: 'Error',
        createdAt: DateTime.now(),
      );
      await db.upsertChatMessage(errMsg);
      messagesByThread[thread.id] = [
        ...(messagesByThread[thread.id] ?? const []),
        errMsg,
      ];
      message(txf('Chat reply failed: {0}', [e]));
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> setChatThreadOverrides(
    String threadId, {
    String? modelOverrideId,
    bool clearModelOverride = false,
    String? activeSkillId,
    bool clearActiveSkill = false,
  }) async {
    final idx = chatThreads.indexWhere((t) => t.id == threadId);
    if (idx < 0) return;
    final updated = chatThreads[idx].copyWith(
      modelOverrideId: modelOverrideId,
      clearModelOverride: clearModelOverride,
      activeSkillId: activeSkillId,
      clearActiveSkill: clearActiveSkill,
      updatedAt: DateTime.now(),
    );
    await db.upsertChatThread(updated);
    chatThreads = [
      for (final t in chatThreads) t.id == updated.id ? updated : t,
    ];
    notifyListeners();
  }

  Future<void> approveChatProposal(
    String threadId,
    String messageId,
    String proposalId,
  ) async {
    final msgs = List<ChatMessage>.from(messagesByThread[threadId] ?? const []);
    final mIdx = msgs.indexWhere((m) => m.id == messageId);
    if (mIdx < 0) return;
    final msg = msgs[mIdx];
    final pIdx = msg.actionProposals.indexWhere((p) => p.id == proposalId);
    if (pIdx < 0) return;
    final prop = msg.actionProposals[pIdx];

    if (prop.kind == 'create_task') {
      await tasks.addActionItem(
        kind: ActionItemKind.task,
        title: prop.title,
        detail: prop.detail,
        owner: prop.owner,
      );
    } else if (prop.kind == 'create_note') {
      await docs.createNote(
        title: prop.title,
        templateName: 'Blank note',
        content: prop.detail,
      );
    } else if (prop.kind == 'create_memory') {
      await knowledge.addKnowledgeCard(
        title: prop.title,
        body: prop.detail,
        category: KnowledgeCategory.decision,
      );
    }

    final updatedProposals = [
      for (final p in msg.actionProposals)
        p.id == proposalId ? p.copyWith(status: ProposalStatus.confirmed) : p,
    ];
    final updatedMsg = msg.copyWith(actionProposals: updatedProposals);
    await db.upsertChatMessage(updatedMsg);
    msgs[mIdx] = updatedMsg;
    messagesByThread[threadId] = msgs;
    message(txf('Applied chat action proposal: "{0}".', [prop.title]));
  }

  Future<void> dismissChatProposal(
    String threadId,
    String messageId,
    String proposalId,
  ) async {
    final msgs = List<ChatMessage>.from(messagesByThread[threadId] ?? const []);
    final mIdx = msgs.indexWhere((m) => m.id == messageId);
    if (mIdx < 0) return;
    final msg = msgs[mIdx];
    final updatedProposals = [
      for (final p in msg.actionProposals)
        p.id == proposalId ? p.copyWith(status: ProposalStatus.dismissed) : p,
    ];
    final updatedMsg = msg.copyWith(actionProposals: updatedProposals);
    await db.upsertChatMessage(updatedMsg);
    msgs[mIdx] = updatedMsg;
    messagesByThread[threadId] = msgs;
    notifyListeners();
  }

  bool get isStreamingChat => streamingChatMessageId != null;

  void stopChatGeneration() {
    _activeChatCancelToken?.cancel();
    notifyListeners();
  }

  void _removeStreamingPlaceholder(String threadId) {
    final targetId = streamingChatMessageId;
    streamingChatThreadId = null;
    streamingChatMessageId = null;
    _activeChatCancelToken = null;
    if (targetId == null) return;
    final list = messagesByThread[threadId];
    if (list == null) return;
    messagesByThread[threadId] = list
        .where((m) => m.id != targetId || m.content.isNotEmpty)
        .toList();
  }

  /// Opens or reuses a grounded Ask AI chat thread scoped to either one
  /// meeting, a folder of meetings, or all meetings, and sends [question].
  Future<ChatThread> askMeetingChat({
    required String question,
    String? sessionId,
    String? folderId,
    String? existingThreadId,
  }) async {
    ChatThread? thread;
    if (existingThreadId != null) {
      thread = chatThreads.where((t) => t.id == existingThreadId).firstOrNull;
    }

    if (thread == null) {
      if (sessionId != null) {
        final s = meetings.getSessionById(sessionId);
        thread = await createChatThread(
          title: s?.title ?? 'Meeting Ask',
          attachedSessionIds: [sessionId],
          includeAllKnowledge: false,
        );
      } else if (folderId != null && folderId.isNotEmpty) {
        final folder = meetings.projects
            .where((p) => p.id == folderId)
            .firstOrNull;
        final folderSessionIds = meetings.sessions
            .where((s) => !s.isTrashed && s.projectId == folderId)
            .map((s) => s.id)
            .toList();
        thread = await createChatThread(
          title: folder?.name ?? 'Folder Ask',
          attachedSessionIds: folderSessionIds,
          includeAllKnowledge: false,
        );
      } else {
        thread = await createChatThread(
          title: 'Ask All Notes',
          attachedSessionIds: const [],
          includeAllKnowledge: true,
        );
      }
    }

    if (question.trim().isNotEmpty) {
      await sendChatMessage(thread.id, question.trim());
    }
    return thread;
  }

  List<ChatThread> get activeChatThreads =>
      chatThreads.where((t) => !t.isTrashed).toList();

  List<ChatThread> get trashedChatThreads =>
      chatThreads.where((t) => t.isTrashed).toList();

  void toggleChatTrashView(bool show) {
    showChatTrash = show;
    notifyListeners();
  }

  Future<void> trashChatThread(String threadId) async {
    final target = chatThreads.where((t) => t.id == threadId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: true);
    await db.upsertChatThread(updated);
    chatThreads = [for (final t in chatThreads) t.id == threadId ? updated : t];
    if (selectedChatThreadId == threadId) {
      selectedChatThreadId = activeChatThreads.firstOrNull?.id;
    }
    message(txf('Moved chat "{0}" to Trash.', [target.title]));
  }

  Future<void> restoreChatThread(String threadId) async {
    final target = chatThreads.where((t) => t.id == threadId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: false);
    await db.upsertChatThread(updated);
    chatThreads = [for (final t in chatThreads) t.id == threadId ? updated : t];
    selectedChatThreadId ??= threadId;
    message(txf('Restored chat "{0}".', [target.title]));
  }

  Future<void> emptyChatTrash() async {
    final trashed = trashedChatThreads.toList();
    for (final t in trashed) {
      await db.deleteChatThread(t.id);
      messagesByThread.remove(t.id);
    }
    chatThreads = chatThreads.where((t) => !t.isTrashed).toList();
    message(txf('Emptied chat Trash ({0} removed).', [trashed.length]));
  }

  /// Token budget estimate for a thread (CJK ≈ 1.5 tokens/char, Latin ≈ 0.25
  /// tokens/char) against the active model's context window (default 32k).
  ({int usedTokens, int maxTokens, double ratio}) estimateThreadTokenBudget(
    String threadId,
  ) {
    final msgs = messagesByThread[threadId] ?? const [];
    var cjkChars = 0;
    var otherChars = 0;
    for (final m in msgs) {
      for (final rune in m.content.runes) {
        final isCjk =
            (rune >= 0x4E00 && rune <= 0x9FFF) ||
            (rune >= 0x3400 && rune <= 0x4DBF) ||
            (rune >= 0x3040 && rune <= 0x30FF) ||
            (rune >= 0xAC00 && rune <= 0xD7AF);
        if (isCjk) {
          cjkChars++;
        } else {
          otherChars++;
        }
      }
    }
    // Include workspace RAG context overhead (~1,200 tokens).
    final used = ((cjkChars * 3) ~/ 2) + (otherChars ~/ 4) + 1200;
    const maxTokens = 32768;
    return (
      usedTokens: used,
      maxTokens: maxTokens,
      ratio: (used / maxTokens).clamp(0.0, 1.0),
    );
  }

  Future<void> retryLastChatMessage(String threadId) async {
    final msgs = messagesByThread[threadId] ?? const [];
    final lastUser = msgs.reversed.where((m) => m.role == 'user').firstOrNull;
    if (lastUser == null) return;
    await sendChatMessage(threadId, lastUser.content);
  }

  Future<NoteRecord> saveChatMessageAsNote({
    required String content,
    String title = 'Saved Chat Insight',
  }) async {
    return docs.createNote(title: title, content: content);
  }

  Future<void> setChatGroundingMode(String threadId, String mode) async {
    final thread = chatThreads.where((t) => t.id == threadId).firstOrNull;
    if (thread == null) return;
    final normalized = switch (mode) {
      'sources' => 'sources',
      'assistant' => 'assistant',
      _ => 'workspace',
    };
    await updateChatAttachments(
      thread.copyWith(
        groundingMode: normalized,
        includeAllKnowledge: normalized == 'workspace',
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<void> toggleChatAttachedNote(String threadId, String noteId) async {
    final thread = chatThreads.where((t) => t.id == threadId).firstOrNull;
    if (thread == null) return;
    final next = thread.attachedNoteIds.contains(noteId)
        ? thread.attachedNoteIds.where((id) => id != noteId).toList()
        : [...thread.attachedNoteIds, noteId];
    await updateChatAttachments(
      thread.copyWith(attachedNoteIds: next, updatedAt: DateTime.now()),
    );
  }

  Future<void> toggleChatAttachedDocument(String threadId, String docId) async {
    final thread = chatThreads.where((t) => t.id == threadId).firstOrNull;
    if (thread == null) return;
    final next = thread.attachedDocumentIds.contains(docId)
        ? thread.attachedDocumentIds.where((id) => id != docId).toList()
        : [...thread.attachedDocumentIds, docId];
    await updateChatAttachments(
      thread.copyWith(attachedDocumentIds: next, updatedAt: DateTime.now()),
    );
  }

  /// Generates 3 contextual follow-up prompt suggestions based on the thread's
  /// latest assistant reply and attached sessions.
  List<String> followUpSuggestionsForThread(String threadId) {
    final msgs = messagesByThread[threadId] ?? const <ChatMessage>[];
    final thread = chatThreads.where((t) => t.id == threadId).firstOrNull;
    if (msgs.isEmpty) {
      return const [
        'Summarize the key decisions from my latest sessions',
        'List all open action items and owners',
        'What risks or blockers came up recently?',
      ];
    }
    final lastAssistant = msgs.reversed
        .where((m) => m.role == 'assistant')
        .firstOrNull;
    if (lastAssistant == null) return const [];
    final text = lastAssistant.content.toLowerCase();
    final suggestions = <String>[];
    if (text.contains('action') ||
        text.contains('next step') ||
        text.contains('task')) {
      suggestions.add(
        'Turn those action items into a prioritized checklist with owners',
      );
    } else {
      suggestions.add('What concrete action items follow from this?');
    }
    if (lastAssistant.citations.isNotEmpty) {
      suggestions.add(
        'Quote the exact transcript evidence behind the top point',
      );
    } else if (thread != null && thread.attachedSessionIds.isNotEmpty) {
      suggestions.add('Compare this with the attached session takeaways');
    } else {
      suggestions.add('Draft a concise follow-up email based on this answer');
    }
    suggestions.add('What open questions or risks remain unresolved?');
    return suggestions;
  }
}
