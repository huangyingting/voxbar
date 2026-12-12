part of 'app_state.dart';

/// AI notepad helpers layered cleanly on top of [AppState].
///
/// Centralizes title/folder/template editing, one-tap live note creation,
/// Enhance Notes (merging rough human `liveNotes` + transcript via the chosen
/// template), scoped Ask AI threads, and clean Markdown sharing.
extension AppStateNotepad on AppState {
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
      final aLive = a.id == activeLiveSessionId;
      final bLive = b.id == activeLiveSessionId;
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
    _setBanner(
      isZh
          ? '记忆隐私模式已切换为「${mode.label(isChinese: true)}」'
          : 'Memory mode set to ${mode.label(isChinese: false)}.',
    );
  }

  /// Creates a new meeting note (optionally starting live audio capture
  /// immediately) and selects it as the active notepad document.
  Future<SessionRecord> startNewMeetingNote({
    String? title,
    String? folderId,
    String? templateId,
    bool startRecording = true,
  }) async {
    final now = DateTime.now();
    final isZh = settings.uiLocale.startsWith('zh');
    final fallbackTitle = isZh
        ? '会议笔记 · ${DateFormat('MM/dd HH:mm').format(now)}'
        : 'Meeting · ${DateFormat('MMM d, h:mm a').format(now)}';
    final effectiveTitle =
        (title != null && title.trim().isNotEmpty) ? title.trim() : fallbackTitle;
    final effectiveAudioMode = settings.pocketMode
        ? AudioSourceMode.microphone
        : settings.defaultAudioMode;

    final session = await createSession(
      title: effectiveTitle,
      templateId: templateId ?? settings.defaultTemplateId,
      audioMode: effectiveAudioMode,
      speakers: const [
        SessionSpeaker(
          id: 'sp_you',
          name: 'You',
          colorHex: '#6F8B58',
          talkSeconds: 0,
        ),
      ],
      projectId: folderId ?? selectedProjectFilter,
      privateAiOnly: settings.privateAiMode,
      startImmediately: startRecording,
    );
    selectedSessionId = session.id;
    notifyListeners();
    return session;
  }

  /// Starts a live meeting note directly from an auto-detected
  /// conferencing app (Teams, Zoom, Tencent Meeting, Feishu, DingTalk, Webex)
  /// and dismisses the prompt banner.
  Future<SessionRecord?> startMeetingNoteForDetectedCall() async {
    final app = detectedMeetingApp;
    if (app == null) return null;
    final isZh = settings.uiLocale.startsWith('zh');
    final appTitle = isZh ? app.nameZh : app.nameEn;
    final nowLabel = DateFormat('HH:mm').format(DateTime.now());
    final session = await startNewMeetingNote(
      title: isZh ? '$appTitle · $nowLabel' : '$appTitle · $nowLabel',
      startRecording: true,
    );
    dismissDetectedMeeting();
    return session;
  }

  /// Creates and starts a live meeting note linked to a calendar event,
  /// preserving its attendees and pre-meeting brief.
  Future<SessionRecord?> takeNotesForCalendarEvent(
    CalendarEventRecord event,
  ) async {
    final existing = sessions
        .where((s) => !s.isTrashed && s.calendarEventId == event.id)
        .firstOrNull;
    if (existing != null) {
      selectedSessionId = existing.id;
      notifyListeners();
      return existing;
    }
    final session = await startSessionFromCalendarEvent(event.id);
    if (session != null) {
      selectedSessionId = session.id;
      notifyListeners();
    }
    return session;
  }

  /// Renames a meeting note inline from the borderless notepad header.
  Future<void> updateSessionTitle(String sessionId, String title) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    final clean = title.trim();
    if (clean.isEmpty || clean == s.title) return;
    await _replaceSession(s.copyWith(title: clean));
  }

  /// Moves a meeting note into a folder (or `null` for All Notes / unfiled).
  Future<void> updateSessionFolder(String sessionId, String? folderId) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await _replaceSession(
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
    await _replaceSession(s.copyWith(templateId: templateId));
    if (reEnhance) {
      await regenerateSessionSummary(sessionId, templateId: templateId);
    }
  }

  /// Toggles whether a specific meeting note is restricted to on-device AI only.
  Future<void> toggleSessionPrivateOnly(String sessionId) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await _replaceSession(s.copyWith(privateAiOnly: !s.privateAiOnly));
  }

  /// Moves a meeting note to trash and clears selection if it was open.
  Future<void> deleteSessionToTrash(String sessionId) async {
    if (activeLiveSessionId == sessionId) {
      await stopLiveSession();
    }
    await trashSession(sessionId);
    if (selectedSessionId == sessionId) {
      selectedSessionId = null;
      notifyListeners();
    }
  }

  /// True when neither an on-device ASR model/server nor an active cloud STT
  /// provider is ready, so the live caption strip should show a 1-tap setup CTA.
  bool get liveAsrNeedsSetup =>
      !modelReadiness.sttReady || liveTranscription.usedFallbackInSession;

  String? get liveAsrFallbackReason => liveTranscription.lastFallbackReason;

  /// Starts or resumes live audio capture on an existing note.
  Future<void> startRecordingOnNote(String sessionId) async {
    if (activeLiveSessionId == sessionId) {
      if (activeLiveSession?.status == SessionStatus.paused) {
        await pauseOrResumeLiveSession();
      }
      return;
    }
    await startRecordingFromPrep(sessionId);
    selectedSessionId = sessionId;
    notifyListeners();
  }

  /// "Enhance notes": weaves human rough `liveNotes` +
  /// transcript turns into structured overview, takeaways, decisions & tasks.
  Future<void> enhanceMeetingNotes(
    String sessionId, {
    String? templateId,
  }) async {
    await regenerateSessionSummary(sessionId, templateId: templateId);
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
      thread =
          chatThreads.where((t) => t.id == existingThreadId).firstOrNull;
    }

    if (thread == null) {
      if (sessionId != null) {
        final s = getSessionById(sessionId);
        thread = await createChatThread(
          title: s?.title ?? 'Meeting Ask',
          attachedSessionIds: [sessionId],
          includeAllKnowledge: false,
        );
      } else if (folderId != null && folderId.isNotEmpty) {
        final folder = projects.where((p) => p.id == folderId).firstOrNull;
        final folderSessionIds = sessions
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

    final tasks = actionItemsForSession(sessionId);
    if (tasks.isNotEmpty) {
      buf.writeln('## Action Items');
      for (final a in tasks) {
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
}
