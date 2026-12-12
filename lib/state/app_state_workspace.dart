part of 'app_state.dart';

/// Complete TalkBar 0.3.7 feature-parity extension on [AppState].
///
/// Covers all 12 parity areas:
/// 1. Multi-workspace management, topics, project CRUD & trash
/// 2. Identity profiles (self-identity for speaker attribution & drafts)
/// 3. Speaker rename/merge, transcript split/merge/delete, revisions & undo,
///    session trash/restore, live layout presets
/// 4. Custom session/note templates & custom Note AI commands
/// 5. Knowledge relations graph, memory lifecycle/scope/visibility/disputed
///    citations, custom memory categories
/// 6. Saved briefs, custom brief presets, calendar occurrence status &
///    task carry-over from sessions/events
/// 7. Chat trash/restore, context token budget, regenerate/retry, save to note,
///    global floating chat drawer
/// 8. Dictation custom polish prompt, language lock, floating HUD overlay
/// 9. Export destinations, export rules, auto-export on session end, export
///    history, share branding, revocable branded share links, notification
///    channels & delivery
/// 10. Auto-retention purge, full ZIP archive backup/restore, hardware
///     benchmark model advisor, 15 UI locales, onboarding tour
/// 11. Local MCP server lifecycle & Claude Desktop / Cursor config snippets
extension AppStateWorkspace on AppState {
  // =========================================================================
  // 1. WORKSPACES, TOPICS & PROJECT TRASH / CRUD
  // =========================================================================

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
      .where((p) =>
          !p.isTrashed &&
          (p.workspaceId == activeWorkspaceId ||
              activeWorkspaceId == 'ws_default'))
      .toList();

  List<Project> get trashedProjects =>
      projects.where((p) => p.isTrashed).toList();

  List<SessionRecord> get activeSessions => sessions
      .where((s) =>
          !s.isTrashed &&
          (selectedTopicFilter == null ||
              selectedTopicFilter!.isEmpty ||
              s.topics.contains(selectedTopicFilter)))
      .toList();

  List<SessionRecord> get trashedSessions =>
      sessions.where((s) => s.isTrashed).toList();

  List<ChatThread> get activeChatThreads =>
      chatThreads.where((t) => !t.isTrashed).toList();

  List<ChatThread> get trashedChatThreads =>
      chatThreads.where((t) => t.isTrashed).toList();

  Future<WorkspaceRecord> createWorkspace({
    required String name,
    String profile = 'work',
    String icon = 'work_outline',
    String defaultTemplateId = 'tpl_general',
    String defaultLanguage = 'auto',
  }) async {
    final record = WorkspaceRecord(
      id: 'ws_${_uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Workspace' : name.trim(),
      profile: profile,
      icon: icon,
      defaultTemplateId: defaultTemplateId,
      defaultLanguage: defaultLanguage,
      createdAt: DateTime.now(),
    );
    await db.upsertWorkspace(record);
    workspaces = [...workspaces, record];
    _setBanner('Created workspace "${record.name}".');
    return record;
  }

  Future<void> switchWorkspace(String workspaceId) async {
    if (!workspaces.any((w) => w.id == workspaceId && !w.isTrashed)) return;
    activeWorkspaceId = workspaceId;
    selectedTopicFilter = null;
    settings = settings.copyWith(activeWorkspaceId: workspaceId);
    await db.saveSettings(settings);
    final ws = activeWorkspace;
    _setBanner('Switched workspace to ${ws?.name ?? workspaceId}.');
  }

  Future<void> updateWorkspace(WorkspaceRecord updated) async {
    await db.upsertWorkspace(updated);
    workspaces = [
      for (final w in workspaces) w.id == updated.id ? updated : w,
    ];
    _notify();
  }

  Future<void> trashWorkspace(String workspaceId) async {
    if (workspaceId == 'ws_default') {
      _setBanner('Default workspace cannot be moved to Trash.');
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
      _setBanner('Moved workspace "${target.name}" to Trash.');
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
    _setBanner('Restored workspace "${target.name}".');
  }

  // ---- Topics ----

  Future<TopicRecord> createTopic({
    required String name,
    String description = '',
    String colorHex = '#D98A1C',
  }) async {
    final topic = TopicRecord(
      id: 'topic_${_uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'General Topic' : name.trim(),
      workspaceId: activeWorkspaceId,
      description: description.trim(),
      colorHex: colorHex,
      createdAt: DateTime.now(),
    );
    await db.upsertTopic(topic);
    topics = [topic, ...topics];
    _setBanner('Created topic "${topic.name}".');
    return topic;
  }

  Future<void> deleteTopic(String topicId) async {
    await db.deleteTopic(topicId);
    topics = topics.where((t) => t.id != topicId).toList();
    if (selectedTopicFilter == topicId) {
      selectedTopicFilter = null;
    }
    _setBanner('Deleted topic.');
  }

  void setTopicFilter(String? topicId) {
    selectedTopicFilter =
        (topicId == null || topicId.isEmpty) ? null : topicId;
    _notify();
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
    await _replaceSession(session.copyWith(topics: set.toList()));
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
      topics = [
        for (final t in topics) t.id == topicId ? updatedTopic : t,
      ];
    }
    _notify();
  }

  // ---- Projects CRUD & Trash ----

  Future<Project> createProject({
    required String name,
    String description = '',
    String colorHex = '#D98A1C',
  }) async {
    final project = Project(
      id: 'proj_${_uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Untitled Project' : name.trim(),
      description: description.trim(),
      colorHex: colorHex,
      workspaceId: activeWorkspaceId,
      createdAt: DateTime.now(),
    );
    await db.upsertProject(project);
    projects = [project, ...projects];
    _setBanner('Created project "${project.name}".');
    return project;
  }

  Future<void> trashProject(String projectId) async {
    final target = projects.where((p) => p.id == projectId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: true);
    await db.upsertProject(updated);
    projects = [
      for (final p in projects) p.id == projectId ? updated : p,
    ];
    _setBanner('Moved project "${target.name}" to Trash.');
  }

  Future<void> restoreProject(String projectId) async {
    final target = projects.where((p) => p.id == projectId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: false);
    await db.upsertProject(updated);
    projects = [
      for (final p in projects) p.id == projectId ? updated : p,
    ];
    _setBanner('Restored project "${target.name}".');
  }

  Future<void> emptyProjectTrash() async {
    for (final p in trashedProjects.toList()) {
      await db.deleteProject(p.id);
    }
    projects = projects.where((p) => !p.isTrashed).toList();
    _setBanner('Emptied project Trash.');
  }

  // =========================================================================
  // 2. IDENTITY PROFILES
  // =========================================================================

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
      id: id ?? 'id_${_uuid.v4().substring(0, 8)}',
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
          ? [
              for (final e in identityProfiles)
                e.id == profile.id ? profile : e,
            ]
          : [...identityProfiles, profile];
    }
    await db.upsertIdentityProfile(profile);
    _setBanner('Saved identity profile "${profile.name}".');
    return profile;
  }

  Future<void> selectIdentityProfile(String profileId) async {
    final target =
        identityProfiles.where((p) => p.id == profileId).firstOrNull;
    if (target == null) return;
    for (final p in identityProfiles) {
      final shouldBeDefault = p.id == target.id;
      if (p.isDefault != shouldBeDefault) {
        await db.upsertIdentityProfile(p.copyWith(isDefault: shouldBeDefault));
      }
    }
    identityProfiles = [
      for (final p in identityProfiles) p.copyWith(isDefault: p.id == target.id),
    ];
    settings = settings.copyWith(userName: target.name);
    await db.saveSettings(settings);
    _setBanner('Active identity set to ${target.name}.');
  }

  Future<void> deleteIdentityProfile(String profileId) async {
    await db.deleteIdentityProfile(profileId);
    identityProfiles =
        identityProfiles.where((p) => p.id != profileId).toList();
    _setBanner('Deleted identity profile.');
  }

  // =========================================================================
  // 3. SPEAKERS, TRANSCRIPT CHUNK EDITING, REVISIONS, SESSION TRASH & LAYOUTS
  // =========================================================================

  List<TranscriptRevision> revisionsForSession(String sessionId) =>
      revisionsBySession[sessionId] ?? const [];

  Future<TranscriptRevision?> saveTranscriptRevision(
    String sessionId, {
    String label = 'Snapshot',
  }) async {
    final turns = turnsForSession(sessionId);
    final rev = TranscriptRevision(
      id: 'rev_${_uuid.v4().substring(0, 8)}',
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
    _notify();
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
        _setBanner('Transcript revision "${rev.label}" is corrupt (not a list).');
        return;
      }
      decoded = raw
          .map((e) => TranscriptTurn.fromMap(Map<String, Object?>.from(e as Map)))
          .toList();
    } catch (e) {
      _setBanner('Failed to parse transcript revision "${rev.label}": $e');
      return;
    }
    // Save current state as a safety snapshot before restoring.
    await saveTranscriptRevision(sessionId, label: 'Auto-backup before restore');
    await db.replaceSessionTurns(sessionId, decoded);
    turnsBySession[sessionId] = decoded;
    _setBanner('Restored transcript revision "${rev.label}" (${decoded.length} turns).');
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
    await _replaceSession(session.copyWith(speakers: updatedSpeakers));
    final turns = [
      for (final t in turnsForSession(sessionId))
        t.speakerId == speakerId ? t.copyWith(speakerName: trimmed) : t,
    ];
    await db.replaceSessionTurns(sessionId, turns);
    turnsBySession[sessionId] = turns;
    _setBanner('Renamed speaker to "$trimmed".');
  }

  Future<void> mergeSpeakersInSession({
    required String sessionId,
    required String sourceSpeakerId,
    required String targetSpeakerId,
  }) async {
    if (sourceSpeakerId == targetSpeakerId) return;
    final session = getSessionById(sessionId);
    if (session == null) return;
    final source =
        session.speakers.where((s) => s.id == sourceSpeakerId).firstOrNull;
    final target =
        session.speakers.where((s) => s.id == targetSpeakerId).firstOrNull;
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
    await _replaceSession(session.copyWith(speakers: mergedSpeakers));

    final turns = [
      for (final t in turnsForSession(sessionId))
        t.speakerId == sourceSpeakerId
            ? t.copyWith(speakerId: target.id, speakerName: target.name)
            : t,
    ];
    await db.replaceSessionTurns(sessionId, turns);
    turnsBySession[sessionId] = turns;
    _setBanner('Merged speaker "${source.name}" into "${target.name}".');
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
    _setBanner('Updated transcript chunk.');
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
    final cut = (splitCharIndex != null &&
            splitCharIndex > 0 &&
            splitCharIndex < text.length)
        ? splitCharIndex
        : text.indexOf(' ', text.length ~/ 2);
    final effectiveCut =
        (cut > 0 && cut < text.length) ? cut : (text.length ~/ 2);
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
      id: 'turn_${_uuid.v4().substring(0, 8)}',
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
    _setBanner('Split transcript chunk into two turns.');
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
    _setBanner('Merged adjacent transcript chunks.');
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
    _setBanner('Deleted transcript chunk (undo available in Revisions).');
  }

  Future<void> toggleTurnStarred(String sessionId, String turnId) async {
    final list = List<TranscriptTurn>.from(turnsForSession(sessionId));
    final idx = list.indexWhere((t) => t.id == turnId);
    if (idx < 0) return;
    final updated = list[idx].copyWith(isBookmarked: !list[idx].isBookmarked);
    list[idx] = updated;
    await db.upsertTurn(updated);
    turnsBySession[sessionId] = list;
    _notify();
  }

  // ---- Session Trash / Restore / Empty ----

  Future<void> trashSession(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final updated = session.copyWith(isTrashed: true);
    await _replaceSession(updated);
    _setBanner('Moved "${session.title}" to Session Trash.');
  }

  Future<void> restoreSession(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final updated = session.copyWith(isTrashed: false);
    await _replaceSession(updated);
    _setBanner('Restored "${session.title}" from Trash.');
  }

  Future<void> emptySessionTrash() async {
    final trashed = trashedSessions.toList();
    for (final s in trashed) {
      await db.deleteSession(s.id);
      turnsBySession.remove(s.id);
      revisionsBySession.remove(s.id);
    }
    sessions = sessions.where((s) => !s.isTrashed).toList();
    _setBanner('Permanently deleted ${trashed.length} trashed session(s).');
  }

  void toggleSessionTrashView(bool show) {
    showSessionTrash = show;
    _notify();
  }

  // ---- Live Layout Presets ----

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
    _notify();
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
      id: 'layout_${_uuid.v4().substring(0, 8)}',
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
    _setBanner('Saved live layout preset "${layout.name}".');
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
    _setBanner('Deleted live layout "${target.name}".');
  }

  // =========================================================================
  // 4. CUSTOM TEMPLATES & CUSTOM NOTE AI COMMANDS
  // =========================================================================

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
      id: id ?? 'ctpl_${_uuid.v4().substring(0, 8)}',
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
    _setBanner('Saved custom $kind template "${tpl.name}".');
    return tpl;
  }

  Future<void> deleteCustomTemplate(String templateId) async {
    await db.deleteCustomTemplate(templateId);
    customTemplates =
        customTemplates.where((t) => t.id != templateId).toList();
    _setBanner('Deleted custom template.');
  }

  Future<NoteAiCommand> saveNoteAiCommand({
    String? id,
    required String name,
    required String instruction,
    bool isPinned = true,
  }) async {
    final cmd = NoteAiCommand(
      id: id ?? 'ncmd_${_uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Custom AI Command' : name.trim(),
      instruction: instruction.trim(),
      isPinned: isPinned,
      createdAt: DateTime.now(),
    );
    await db.upsertNoteAiCommand(cmd);
    final exists = noteAiCommands.any((c) => c.id == cmd.id);
    noteAiCommands = exists
        ? [for (final c in noteAiCommands) c.id == cmd.id ? cmd : c]
        : [cmd, ...noteAiCommands];
    _setBanner('Saved Note AI command "${cmd.name}".');
    return cmd;
  }

  Future<void> deleteNoteAiCommand(String commandId) async {
    await db.deleteNoteAiCommand(commandId);
    noteAiCommands = noteAiCommands.where((c) => c.id != commandId).toList();
    _setBanner('Deleted Note AI command.');
  }

  Future<void> runCustomNoteAiCommand({
    required String noteId,
    required NoteAiCommand command,
  }) async {
    final note = notes.where((n) => n.id == noteId).firstOrNull;
    if (note == null) return;
    isBusy = true;
    _notify();
    try {
      final result = await aiRouter.answerGroundedQuestion(
        question:
            'Apply this editing instruction to the note below and return only the updated markdown:\n'
            'Instruction: ${command.instruction}\n\n'
            'Note title: ${note.title}\n'
            'Note content:\n${note.content}',
        sessions: const [],
        turnsBySession: const {},
        documents: const [],
        notes: [note],
        cards: knowledgeCards,
        settings: settings,
        providers: providers,
      );
      final updated = note.copyWith(
        content: result.content.trim(),
        updatedAt: DateTime.now(),
      );
      await db.upsertNote(updated);
      notes = [for (final n in notes) n.id == noteId ? updated : n];
      _setBanner('Applied "${command.name}" (${result.modelLabel}).');
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
    } catch (e) {
      _setBanner('Failed to apply "${command.name}": $e');
    } finally {
      isBusy = false;
      _notify();
    }
  }

  // =========================================================================
  // 5. KNOWLEDGE RELATIONS, MEMORY LIFECYCLE & CUSTOM CATEGORIES
  // =========================================================================

  Future<KnowledgeRelation> createKnowledgeRelation({
    required String sourceType,
    required String sourceId,
    required String sourceLabel,
    required String relationType,
    required String targetType,
    required String targetId,
    required String targetLabel,
    String note = '',
  }) async {
    final rel = KnowledgeRelation(
      id: 'rel_${_uuid.v4().substring(0, 8)}',
      sourceType: sourceType,
      sourceId: sourceId,
      sourceLabel: sourceLabel,
      relationType: relationType,
      targetType: targetType,
      targetId: targetId,
      targetLabel: targetLabel,
      note: note.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertKnowledgeRelation(rel);
    knowledgeRelations = [rel, ...knowledgeRelations];
    _setBanner('Linked "$sourceLabel" —[$relationType]→ "$targetLabel".');
    return rel;
  }

  Future<void> deleteKnowledgeRelation(String relationId) async {
    await db.deleteKnowledgeRelation(relationId);
    knowledgeRelations =
        knowledgeRelations.where((r) => r.id != relationId).toList();
    _setBanner('Removed knowledge relation.');
  }

  Future<void> updateKnowledgeCardLifecycle({
    required String cardId,
    MemoryLifecycleStatus? lifecycleStatus,
    MemoryScope? scope,
    String? customCategoryId,
    double? confidence,
    bool? isPinned,
  }) async {
    final target = knowledgeCards.where((c) => c.id == cardId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(
      lifecycleStatus: lifecycleStatus ?? target.lifecycleStatus,
      scope: scope ?? target.scope,
      customCategoryId: customCategoryId ?? target.customCategoryId,
      confidence: confidence ?? target.confidence,
      isPinned: isPinned ?? target.isPinned,
    );
    await db.upsertKnowledgeCard(updated);
    knowledgeCards = [
      for (final c in knowledgeCards) c.id == cardId ? updated : c,
    ];
    _setBanner('Updated memory "${target.title}".');
  }

  Future<MemoryCategoryRecord> createMemoryCategory({
    required String name,
    String colorHex = '#7C3AED',
    String description = '',
  }) async {
    final cat = MemoryCategoryRecord(
      id: 'mcat_${_uuid.v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'Category' : name.trim(),
      colorHex: colorHex,
      description: description.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertMemoryCategory(cat);
    memoryCategories = [cat, ...memoryCategories];
    _setBanner('Created memory category "${cat.name}".');
    return cat;
  }

  Future<void> deleteMemoryCategory(String categoryId) async {
    await db.deleteMemoryCategory(categoryId);
    memoryCategories =
        memoryCategories.where((c) => c.id != categoryId).toList();
    _setBanner('Deleted memory category.');
  }

  // =========================================================================
  // 6. SAVED BRIEFS, CUSTOM BRIEF PRESETS & CALENDAR CARRY-OVER
  // =========================================================================

  Future<CustomBriefPreset> saveCustomBriefPreset({
    String? id,
    required String name,
    String description = '',
    String scope = 'workspace',
    required String promptTemplate,
    List<String> sections = const ['Executive Summary', 'Key Changes', 'Actions'],
  }) async {
    final preset = CustomBriefPreset(
      id: id ?? 'bpre_${_uuid.v4().substring(0, 8)}',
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
    _setBanner('Saved brief preset "${preset.name}".');
    return preset;
  }

  Future<void> deleteCustomBriefPreset(String presetId) async {
    await db.deleteCustomBriefPreset(presetId);
    customBriefPresets =
        customBriefPresets.where((p) => p.id != presetId).toList();
    _setBanner('Deleted brief preset.');
  }

  Future<SavedBrief> generateAndSaveBrief({
    required String presetId,
    required String title,
    String scope = 'workspace',
    String? promptOverride,
    String? projectId,
  }) async {
    isBusy = true;
    _notify();
    try {
      final preset =
          customBriefPresets.where((p) => p.id == presetId).firstOrNull;
      final prompt = promptOverride ??
          preset?.promptTemplate ??
          'Generate an executive brief titled "$title" covering recent sessions, open action items, decisions, and follow-up risks.';
      final scopedSessions = projectId != null
          ? activeSessions.where((s) => s.projectId == projectId).toList()
          : activeSessions;
      final result = await aiRouter.answerGroundedQuestion(
        question: prompt,
        sessions: scopedSessions,
        turnsBySession: turnsBySession,
        documents: documents,
        notes: activeNotes,
        cards: knowledgeCards,
        settings: settings,
        providers: providers,
      );
      final brief = SavedBrief(
        id: 'brief_${_uuid.v4().substring(0, 8)}',
        presetId: presetId,
        title: title,
        scope: scope,
        content: result.content,
        workspaceId: activeWorkspaceId,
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
      _setBanner('Generated & saved brief "$title".');
      return brief;
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
      rethrow;
    } catch (e) {
      _setBanner('Brief generation failed: $e');
      rethrow;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  Future<void> deleteSavedBrief(String briefId) async {
    await db.deleteSavedBrief(briefId);
    savedBriefs = savedBriefs.where((b) => b.id != briefId).toList();
    _setBanner('Deleted saved brief.');
  }

  Future<void> updateCalendarOccurrenceStatus({
    required String eventId,
    required String status, // scheduled | completed | cancelled
  }) async {
    final target = calendarEvents.where((e) => e.id == eventId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(occurrenceStatus: status);
    await db.upsertCalendarEvent(updated);
    calendarEvents = [
      for (final e in calendarEvents) e.id == eventId ? updated : e,
    ];
    _setBanner('Marked "${target.title}" as $status.');
  }

  Future<List<ActionItem>> carryOverPendingTasks({
    required String fromSessionId,
    required String toSessionId,
  }) async {
    final pending = actionItems
        .where((a) => a.sessionId == fromSessionId && !a.isDone)
        .toList();
    if (pending.isEmpty) {
      _setBanner('No pending tasks to carry over.');
      return const [];
    }
    final created = <ActionItem>[];
    for (final item in pending) {
      final copy = ActionItem(
        id: 'act_${_uuid.v4().substring(0, 8)}',
        kind: item.kind,
        sessionId: toSessionId,
        title: item.title,
        owner: item.owner,
        dueDate: item.dueDate,
        status: ActionItemStatus.open,
        priority: item.priority,
        labelIds: item.labelIds,
        projectId: item.projectId,
        carriedOverFromSessionId: fromSessionId,
        detail: item.detail.isEmpty
            ? 'Carried over from session $fromSessionId'
            : '${item.detail}\n(Carried over from $fromSessionId)',
        createdAt: DateTime.now(),
      );
      await db.upsertActionItem(copy);
      created.add(copy);
    }
    actionItems = [...created, ...actionItems];
    _setBanner('Carried over ${created.length} pending task(s).');
    return created;
  }

  // =========================================================================
  // 7. CHAT TRASH, TOKEN BUDGET, RETRY, SAVE TO NOTE & FLOATING DRAWER
  // =========================================================================

  void toggleGlobalChatDrawer([bool? open]) {
    globalChatDrawerOpen = open ?? !globalChatDrawerOpen;
    _notify();
  }

  void toggleChatTrashView(bool show) {
    showChatTrash = show;
    _notify();
  }

  Future<void> trashChatThread(String threadId) async {
    final target = chatThreads.where((t) => t.id == threadId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: true);
    await db.upsertChatThread(updated);
    chatThreads = [
      for (final t in chatThreads) t.id == threadId ? updated : t,
    ];
    if (selectedChatThreadId == threadId) {
      selectedChatThreadId = activeChatThreads.firstOrNull?.id;
    }
    _setBanner('Moved chat "${target.title}" to Trash.');
  }

  Future<void> restoreChatThread(String threadId) async {
    final target = chatThreads.where((t) => t.id == threadId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(isTrashed: false);
    await db.upsertChatThread(updated);
    chatThreads = [
      for (final t in chatThreads) t.id == threadId ? updated : t,
    ];
    selectedChatThreadId ??= threadId;
    _setBanner('Restored chat "${target.title}".');
  }

  Future<void> emptyChatTrash() async {
    final trashed = trashedChatThreads.toList();
    for (final t in trashed) {
      await db.deleteChatThread(t.id);
      messagesByThread.remove(t.id);
    }
    chatThreads = chatThreads.where((t) => !t.isTrashed).toList();
    _setBanner('Emptied chat Trash (${trashed.length} removed).');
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
        final isCjk = (rune >= 0x4E00 && rune <= 0x9FFF) ||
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
    final lastUser =
        msgs.reversed.where((m) => m.role == 'user').firstOrNull;
    if (lastUser == null) return;
    await sendChatMessage(threadId, lastUser.content);
  }

  Future<NoteRecord> saveChatMessageAsNote({
    required String content,
    String title = 'Saved Chat Insight',
  }) async {
    return createNote(title: title, content: content);
  }

  // =========================================================================
  // 8. DICTATION OVERLAY & CUSTOM POLISH PROMPT
  // =========================================================================

  void toggleDictationOverlay([bool? visible]) {
    dictationOverlayVisible = visible ?? !dictationOverlayVisible;
    _notify();
  }

  Future<void> updateDictationPreferences({
    DictationStyle? style,
    bool? autoPolish,
    bool? polishOnInsert,
    String? customPolishPrompt,
    String? languageLock,
  }) async {
    settings = settings.copyWith(
      dictationStyle: style ?? settings.dictationStyle,
      dictationAutoPolish: autoPolish ?? settings.dictationAutoPolish,
      dictationPolishOnInsert:
          polishOnInsert ?? settings.dictationPolishOnInsert,
      dictationCustomPolishPrompt:
          customPolishPrompt ?? settings.dictationCustomPolishPrompt,
      dictationLanguageLock: languageLock ?? settings.dictationLanguageLock,
    );
    await db.saveSettings(settings);
    _setBanner('Updated dictation polish & language settings.');
  }

  // =========================================================================
  // 9. EXPORT DESTINATIONS, RULES, HISTORY, BRANDED SHARE & NOTIFICATIONS
  // =========================================================================

  Future<ExportDestination> saveExportDestination({
    String? id,
    required String name,
    required ExportDestinationKind kind,
    required String targetPathOrUrl,
    String authHeader = '',
    bool enabled = true,
  }) async {
    final dest = ExportDestination(
      id: id ?? 'edest_${_uuid.v4().substring(0, 8)}',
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
    _setBanner('Saved export destination "${dest.name}".');
    return dest;
  }

  Future<void> deleteExportDestination(String destinationId) async {
    await db.deleteExportDestination(destinationId);
    exportDestinations =
        exportDestinations.where((d) => d.id != destinationId).toList();
    _setBanner('Deleted export destination.');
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
      id: id ?? 'erule_${_uuid.v4().substring(0, 8)}',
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
    _setBanner('Saved export rule "${rule.name}".');
    return rule;
  }

  Future<void> deleteExportRule(String ruleId) async {
    await db.deleteExportRule(ruleId);
    exportRules = exportRules.where((r) => r.id != ruleId).toList();
    _setBanner('Deleted export rule.');
  }

  Future<ExportHistoryEntry?> runExportRuleForSession({
    required ExportRule rule,
    required String sessionId,
  }) async {
    final session = getSessionById(sessionId);
    final dest = exportDestinations
        .where((d) => d.id == rule.destinationId)
        .firstOrNull;
    if (session == null || dest == null) return null;

    final result = await brandedShare.dispatchExport(
      destination: dest,
      session: session,
      turns: turnsForSession(sessionId),
      actionItems: actionItemsForSession(sessionId),
      format: rule.format,
      anonymize: rule.anonymize,
      privateAiMode: settings.privateAiMode,
      branding: settings.shareBranding,
      extraPeopleNames: contacts.map((c) => c.name).toList(),
      extraOrgNames: organizations.map((o) => o.name).toList(),
    );
    final entry = ExportHistoryEntry(
      id: 'ehist_${_uuid.v4().substring(0, 8)}',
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
    _setBanner('Export [${dest.name}]: ${result.status} — ${result.detail}');
    return entry;
  }

  Future<void> runAutoExportRulesForSession(String sessionId) async {
    final autoRules = exportRules
        .where((r) => r.enabled && r.autoOnSessionEnd)
        .toList();
    for (final rule in autoRules) {
      await runExportRuleForSession(rule: rule, sessionId: sessionId);
    }
    final session = getSessionById(sessionId);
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
    _setBanner('Cleared export history.');
  }

  // ---- Share Branding & Revocable Branded Share Links ----

  Future<void> updateShareBranding(ShareBranding branding) async {
    settings = settings.copyWith(shareBranding: branding);
    await db.saveSettings(settings);
    _setBanner('Updated share branding (${branding.brandName}).');
  }

  BrandedSharePreview? previewBrandedShareForSession({
    required String sessionId,
    String format = 'html',
    bool? anonymizeOverride,
  }) {
    final session = getSessionById(sessionId);
    if (session == null) return null;
    return brandedShare.renderSessionShare(
      session: session,
      turns: turnsForSession(sessionId),
      actionItems: actionItemsForSession(sessionId),
      branding: settings.shareBranding,
      format: format,
      anonymizeOverride: anonymizeOverride,
      extraPeopleNames: contacts.map((c) => c.name).toList(),
      extraOrgNames: organizations.map((o) => o.name).toList(),
    );
  }

  Future<ShareLinkRecord?> publishBrandedShareForSession({
    required String sessionId,
    String format = 'html',
    bool? anonymizeOverride,
    String? shareDirOverride,
  }) async {
    final preview = previewBrandedShareForSession(
      sessionId: sessionId,
      format: format,
      anonymizeOverride: anonymizeOverride,
    );
    if (preview == null) return null;
    final dirPath = shareDirOverride ?? await _defaultSubdir('shares');
    final record = await brandedShare.publishShareBundle(
      shareDirPath: dirPath,
      id: 'share_${_uuid.v4().substring(0, 8)}',
      entityType: 'session',
      entityId: sessionId,
      preview: preview,
    );
    await db.upsertShareLink(record);
    shareLinks = [record, ...shareLinks];
    _setBanner('Published local branded share → ${record.filePath}');
    return record;
  }

  Future<void> revokeShareLink(String shareId) async {
    final target = shareLinks.where((s) => s.id == shareId).firstOrNull;
    if (target == null) return;
    await brandedShare.revokeShareFile(target);
    final updated = target.copyWith(revoked: true);
    await db.upsertShareLink(updated);
    shareLinks = [
      for (final s in shareLinks) s.id == shareId ? updated : s,
    ];
    _setBanner('Revoked share link "${target.title}".');
  }

  // ---- Notification Channels ----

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
      id: id ?? 'nch_${_uuid.v4().substring(0, 8)}',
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
    _setBanner('Saved notification channel "${ch.name}".');
    return ch;
  }

  Future<void> deleteNotificationChannel(String channelId) async {
    await db.deleteNotificationChannel(channelId);
    notificationChannels =
        notificationChannels.where((c) => c.id != channelId).toList();
    _setBanner('Deleted notification channel.');
  }

  Future<NotificationResult> testNotificationChannel(String channelId) async {
    final target =
        notificationChannels.where((c) => c.id == channelId).firstOrNull;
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
    _setBanner('Channel "${target.name}": ${res.statusMessage}');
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

  // =========================================================================
  // 10. AUTO-RETENTION, ZIP BACKUP/RESTORE, HARDWARE ADVISOR, LOCALES, TOUR
  // =========================================================================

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
      for (final n in trashedNotes.toList()) {
        final refTime = n.deletedAt ?? n.updatedAt;
        if (refTime.isBefore(cutoff)) {
          await db.deleteNote(n.id);
          purged++;
        }
      }
      for (final c in trashedChatThreads.toList()) {
        if (c.updatedAt.isBefore(cutoff)) {
          await db.deleteChatThread(c.id);
          messagesByThread.remove(c.id);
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
            await _replaceSession(s.copyWith(audioFilePath: ''));
            purged++;
          } catch (_) {
            // Skip locked or inaccessible files so other expired items still purge.
          }
        }
      }
    }

    lastAutoPurgedCount = purged;
    if (purged > 0) {
      await _reloadWorkspaceFromDb();
      if (!silent) {
        _setBanner('Retention policy cleaned $purged expired item(s).');
      } else {
        _notify();
      }
    } else if (!silent) {
      _setBanner('Retention check complete — no expired items.');
    }
    return purged;
  }

  Future<ZipBackupSummary> exportFullZipBackup({String? destinationPath}) async {
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final outPath = destinationPath ??
        p.join(await _defaultSubdir('backups'), 'voxbar_backup_$stamp.zip');
    final summary = await zipBackup.exportZipBackup(
      db: db,
      destinationZipPath: outPath,
    );
    _setBanner(
      'Exported ZIP backup (${(summary.totalBytes / 1024).toStringAsFixed(1)} KB, '
      '${summary.mediaFilesCount} media) → ${summary.archivePath}',
    );
    return summary;
  }

  Future<ZipRestoreSummary> importFullZipBackup(
    String archivePath, {
    String? mediaRestoreDir,
  }) async {
    final restoreDir =
        mediaRestoreDir ?? await _defaultSubdir('restored_media');
    final summary = await zipBackup.importZipBackup(
      db: db,
      archivePath: archivePath,
      mediaRestoreDirPath: restoreDir,
    );
    await _reloadWorkspaceFromDb();
    _setBanner(
      'Restored ZIP backup (schema v${summary.schemaVersion}, '
      '${summary.restoredMediaCount} media files, checksum verified).',
    );
    return summary;
  }

  Future<HardwareBenchmarkResult> runHardwareBenchmark({
    bool applyRecommendation = false,
  }) async {
    final result = await hardwareAdvisor.runBenchmark(
      preferredLanguage: settings.uiLocale,
    );
    lastHardwareBenchmark = result;
    if (applyRecommendation) {
      settings = settings.copyWith(
        computeMode: result.recommendedComputeMode,
        activeLocalModelId: result.recommendedLlmId,
        activeAsrModelId: result.recommendedAsrId,
        activeEmbeddingModelId: result.recommendedEmbeddingId,
        activeVadModelId: result.recommendedVadId,
        activeDiarizerModelId: result.recommendedDiarizerId,
      );
      await db.saveSettings(settings);
      _setBanner(
        settings.uiLocale.startsWith('zh')
            ? '已应用推荐的「${result.tierLabel}」模型组合。'
            : 'Applied recommended ${result.tierLabel} model stack.',
      );
    } else {
      _setBanner(result.summary);
    }
    return result;
  }

  Future<void> setUiLocale(String localeCode) async {
    settings = settings.copyWith(uiLocale: localeCode);
    await db.saveSettings(settings);
    modelRecommendation = aiRouter.recommendModels(
      hardwareProfile,
      preferredLocale: localeCode,
    );
    _setBanner(
      localeCode.startsWith('zh')
          ? '界面语言已切换为 $localeCode。'
          : 'UI locale updated to $localeCode.',
    );
  }

  /// One-tap configuration for Chinese pocket/mobile usage:
  /// switches UI & ASR to Chinese, selects lightweight SenseVoice Small (228 MB)
  /// + Qwen3 0.6B + WeSpeaker, enables low-power Pocket Mode, Wi-Fi-only downloads,
  /// and keeps the screen awake while recording.
  Future<void> applyChineseMobilePocketPreset({
    String localeCode = 'zh-CN',
  }) async {
    final normalizedLocale = localeCode == 'zh-TW' ? 'zh-TW' : 'zh-CN';
    settings = settings.copyWith(
      uiLocale: normalizedLocale,
      transcriptionLanguage: 'zh',
      activeAsrModelId: 'sensevoice-small-int8',
      activeLocalModelId:
          hardwareProfile.estimatedRamGb >= 12 ? 'qwen3.5-2b' : 'qwen3-0.6b',
      activeVadModelId: 'silero-vad',
      activeDiarizerModelId: 'wespeaker-voxceleb-resnet34-LM',
      computeMode: 'low_power',
      modelBudgetProfile: 'compact',
      pocketMode: true,
      wifiOnlyModelDownloads: true,
      keepScreenAwakeWhileRecording: true,
      compactBarEnabled: true,
    );
    await db.saveSettings(settings);
    modelRecommendation = aiRouter.recommendModels(
      hardwareProfile,
      preferredLocale: normalizedLocale,
    );
    _setBanner(
      normalizedLocale == 'zh-TW'
          ? '已套用中文手機隨身預設（SenseVoice Small 228MB + Qwen3 + 單手隨身模式）。'
          : '已应用中文手机随身预设（SenseVoice Small 228MB + Qwen3 + 单手随身模式）。',
    );
  }

  Future<void> updatePocketPreferences({
    bool? pocketMode,
    bool? wifiOnlyModelDownloads,
    bool? keepScreenAwakeWhileRecording,
  }) async {
    settings = settings.copyWith(
      pocketMode: pocketMode,
      wifiOnlyModelDownloads: wifiOnlyModelDownloads,
      keepScreenAwakeWhileRecording: keepScreenAwakeWhileRecording,
    );
    await db.saveSettings(settings);
    _notify();
  }

  /// One-tap mobile pocket microphone recording: immediately creates a mic-only
  /// session in the user's preferred language and starts live transcription.
  Future<SessionRecord> quickStartPocketRecording({String? title}) async {
    final isZh = settings.uiLocale.startsWith('zh');
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final resolvedTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (isZh ? '随身语音记录 $hh:$mm' : 'Pocket Voice Note $hh:$mm');
    final meName = settings.userName.trim().isNotEmpty
        ? settings.userName.trim()
        : (isZh ? '我' : 'Me');
    return createSession(
      title: resolvedTitle,
      templateId: 'general',
      audioMode: AudioSourceMode.microphone,
      speakers: [
        SessionSpeaker(
          id: 'sp_me',
          name: meName,
          colorHex: '#D98A1C',
          role: isZh ? '本人' : 'Host',
        ),
      ],
      privateAiOnly: settings.privateAiMode,
      startImmediately: true,
    );
  }

  Future<void> completeOnboardingTour() async {
    onboardingDialogVisible = false;
    settings = settings.copyWith(onboardingCompleted: true);
    await db.saveSettings(settings);
    _notify();
  }

  void openOnboardingTour() {
    onboardingDialogVisible = true;
    _notify();
  }

  // =========================================================================
  // 11. LOCAL MCP SERVER (HTTP + STDIO CLI CONFIG)
  // =========================================================================

  Future<int> startMcpServer({int? port}) async {
    final targetPort = port ?? settings.mcpServerPort;
    final bound = await mcpServer.start(port: targetPort);
    if (bound != settings.mcpServerPort && bound > 0) {
      settings = settings.copyWith(mcpServerPort: bound);
      await db.saveSettings(settings);
    }
    _setBanner('Local MCP server listening on http://127.0.0.1:$bound/mcp');
    return bound;
  }

  Future<void> stopMcpServer() async {
    await mcpServer.stop();
    _setBanner('Stopped local MCP server.');
  }

  String get claudeDesktopMcpConfig =>
      mcpServer.buildClaudeDesktopSnippet(dbPath: db.dbPath);

  String get cursorMcpConfig => mcpServer.buildCursorSnippet();

  Future<String> _defaultSubdir(String folderName) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'VoxBar', folderName));
      await dir.create(recursive: true);
      return dir.path;
    } catch (_) {
      final tmp = Directory(p.join(Directory.systemTemp.path, 'voxbar_$folderName'));
      await tmp.create(recursive: true);
      return tmp.path;
    }
  }

  // =========================================================================
  // 12. V4 PARITY: SUMMARY VARIANTS, TRANSLATION, AUDIO LIFECYCLE, KEYWORDS,
  //     SERIES NAV, CHAT GROUNDING, IMPORT/EXPORT JSON, CALENDAR SNOOZE
  // =========================================================================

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

  // 12a. Summary variants (concise/balanced/detailed + language + custom template)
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
      id: existing?.id ?? 'sv_${_uuid.v4().substring(0, 8)}',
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
        await _replaceSession(
          session.copyWith(
            templateId: tplId,
            summaryLength: len,
            summaryLanguage: lang,
            summary: summary,
          ),
        );
        _setBanner('Switched to cached $len summary ($lang).');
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
    final current = session.summary ??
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
    await _replaceSession(session.copyWith(summary: updatedSummary));
    await _cacheSummaryVariant(
      sessionId: sessionId,
      templateId: session.templateId,
      summaryLength: session.summaryLength,
      summaryLanguage: session.summaryLanguage,
      summary: updatedSummary,
    );
    _setBanner('Updated summary section.');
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
    _notify();
    try {
      final turns = aiIncludedTurnsForSession(sessionId);
      final updatedSummary = await aiRouter.regenerateSummarySection(
        session: session,
        turns: turns,
        section: section,
        settings: settings,
        providers: providers,
      );
      await _replaceSession(session.copyWith(summary: updatedSummary));
      await _cacheSummaryVariant(
        sessionId: sessionId,
        templateId: session.templateId,
        summaryLength: session.summaryLength,
        summaryLanguage: session.summaryLanguage,
        summary: updatedSummary,
      );
      _setBanner('Regenerated $section section.');
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
    } catch (e) {
      _setBanner('Failed to regenerate $section section: $e');
    } finally {
      isBusy = false;
      _notify();
    }
  }

  // 12b. Transcript translation, speaker AI exclusion, continue recording,
  //      audio export & delete-audio-keep-transcript
  Future<int> translateSessionTranscript(
    String sessionId,
    String targetLanguage,
  ) async {
    final turns = turnsForSession(sessionId);
    if (turns.isEmpty) {
      _setBanner('No transcript turns to translate.');
      return 0;
    }
    isBusy = true;
    _notify();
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
        await _replaceSession(
          session.copyWith(translationTarget: targetLanguage),
        );
      }
      _setBanner(
        'Translated $translatedCount turns to $targetLanguage.',
      );
      return translatedCount;
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
      return 0;
    } catch (e) {
      _setBanner('Transcript translation failed: $e');
      return 0;
    } finally {
      isBusy = false;
      _notify();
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
      await _replaceSession(session.copyWith(translationTarget: ''));
    }
    _setBanner('Cleared transcript translations.');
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
    await _replaceSession(session.copyWith(speakers: updatedSpeakers));
    final speaker = updatedSpeakers.where((s) => s.id == speakerId).firstOrNull;
    _setBanner(
      excluded
          ? 'Excluded "${speaker?.name ?? speakerId}" from AI summaries & chat.'
          : 'Included "${speaker?.name ?? speakerId}" in AI summaries & chat.',
    );
  }

  /// Reopens a completed/trashed session into live recording mode while
  /// preserving its existing turns, notes, markers, and accumulated duration.
  Future<void> continueSessionRecording(String sessionId) async {
    final existing = getSessionById(sessionId);
    if (existing == null) return;
    if (activeLiveSessionId == sessionId) return;
    final reopened = existing.copyWith(
      status: SessionStatus.recording,
      isTrashed: false,
      timeline: [
        ...existing.timeline,
        TimelineBeat(
          id: 'tb_cont_${DateTime.now().millisecondsSinceEpoch}',
          offsetSeconds: existing.durationSeconds,
          text: 'Continued recording on existing session.',
        ),
      ],
    );
    await _replaceSession(reopened);
    await _beginLiveCapture(reopened);
    _setBanner('Continued recording "${reopened.title}".');
  }

  /// Deletes the local audio file from disk while keeping the session,
  /// transcript, notes, and summary intact.
  Future<bool> deleteSessionAudio(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return false;
    final audioPath = session.audioFilePath;
    if (audioPath != null && audioPath.isNotEmpty) {
      try {
        final f = File(audioPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
    await _replaceSession(session.copyWith(clearAudioFilePath: true));
    _setBanner('Deleted audio file (transcript & summary preserved).');
    return true;
  }

  /// Copies the session's recorded WAV audio to a destination path (or the
  /// default `VoxBar/Exports` directory).
  Future<String?> exportSessionAudioWav(
    String sessionId, {
    String? destinationPath,
  }) async {
    final session = getSessionById(sessionId);
    if (session == null) return null;
    final srcPath = session.audioFilePath;
    if (srcPath == null || srcPath.isEmpty) {
      _setBanner('No recorded audio file available for this session.');
      return null;
    }
    final srcFile = File(srcPath);
    if (!await srcFile.exists()) {
      _setBanner('Audio file no longer exists on disk.');
      return null;
    }
    final safeId = session.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    final targetPath = destinationPath ??
        p.join(
          await _defaultSubdir('Exports'),
          '${safeId}_${DateTime.now().millisecondsSinceEpoch}.wav',
        );
    try {
      final targetFile = File(targetPath);
      await targetFile.parent.create(recursive: true);
      final tmpFile = File('$targetPath.tmp');
      await srcFile.copy(tmpFile.path);
      await tmpFile.rename(targetFile.path);
      _setBanner('Exported WAV audio to ${targetFile.path}');
      return targetFile.path;
    } catch (e) {
      _setBanner('WAV audio export failed: $e');
      return null;
    }
  }

  // 12c. Session keywords (extract, dismiss, promote to topic), series nav,
  //      and session-level attached notes & memory cards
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
        id: prev?.id ?? 'kw_${_uuid.v4().substring(0, 8)}',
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
      _setBanner('Extracted ${saved.where((k) => !k.dismissed).length} keywords.');
    } else {
      _notify();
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
    _notify();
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
    _setBanner('Promoted "${target.keyword}" to topic.');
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
    final peers = activeSessions
        .where((s) => hasSeriesId
            ? s.seriesId == session.seriesId
            : s.seriesName.trim().toLowerCase() ==
                session.seriesName.trim().toLowerCase())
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

  Future<void> toggleSessionAttachedNote(String sessionId, String noteId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final next = session.attachedNoteIds.contains(noteId)
        ? session.attachedNoteIds.where((id) => id != noteId).toList()
        : [...session.attachedNoteIds, noteId];
    await _replaceSession(session.copyWith(attachedNoteIds: next));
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
    await _replaceSession(session.copyWith(attachedMemoryIds: next));
  }

  // 12d. Chat grounding mode, note/document attachments, follow-up suggestions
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
    if (text.contains('action') || text.contains('next step') || text.contains('task')) {
      suggestions.add('Turn those action items into a prioritized checklist with owners');
    } else {
      suggestions.add('What concrete action items follow from this?');
    }
    if (lastAssistant.citations.isNotEmpty) {
      suggestions.add('Quote the exact transcript evidence behind the top point');
    } else if (thread != null && thread.attachedSessionIds.isNotEmpty) {
      suggestions.add('Compare this with the attached session takeaways');
    } else {
      suggestions.add('Draft a concise follow-up email based on this answer');
    }
    suggestions.add('What open questions or risks remain unresolved?');
    return suggestions;
  }

  // 12e. Skill & Custom Template JSON import/export + Calendar snooze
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
      final prompt = (map['prompt_template'] as String? ??
              map['promptTemplate'] as String? ??
              '')
          .trim();
      if (name.isEmpty || prompt.isEmpty) return null;
      final skill = SkillDefinition(
        id: 'skill_${_uuid.v4().substring(0, 8)}',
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
      _setBanner('Imported skill "${skill.name}".');
      return skill;
    } catch (_) {
      _setBanner('Invalid skill JSON.');
      return null;
    }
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
          ? rawSections.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
          : const <String>[];
      final tpl = CustomTemplate(
        id: 'tpl_${_uuid.v4().substring(0, 8)}',
        kind: kind,
        name: name,
        description: (map['description'] as String?)?.trim() ?? '',
        sections: sections,
        bodyTemplate: (map['bodyTemplate'] as String? ??
                map['body_template'] as String? ??
                '')
            .trim(),
        promptHint: (map['promptHint'] as String? ??
                map['prompt_hint'] as String? ??
                '')
            .trim(),
        isPinned: (map['isPinned'] as bool?) ?? false,
        createdAt: DateTime.now(),
      );
      await db.upsertCustomTemplate(tpl);
      customTemplates = [tpl, ...customTemplates];
      _setBanner('Imported template "${tpl.name}".');
      return tpl;
    } catch (_) {
      _setBanner('Invalid template JSON.');
      return null;
    }
  }

  Future<void> snoozeCalendarEvent(String eventId, Duration duration) async {
    final target = calendarEvents.where((e) => e.id == eventId).firstOrNull;
    if (target == null) return;
    final until = DateTime.now().add(duration);
    final updated = target.copyWith(snoozedUntil: until);
    await db.upsertCalendarEvent(updated);
    calendarEvents = [
      for (final e in calendarEvents) e.id == eventId ? updated : e,
    ];
    final mins = duration.inMinutes;
    _setBanner('Snoozed "${target.title}" for ${mins}m.');
  }

  Future<void> clearCalendarEventSnooze(String eventId) async {
    final target = calendarEvents.where((e) => e.id == eventId).firstOrNull;
    if (target == null) return;
    final updated = target.copyWith(clearSnooze: true);
    await db.upsertCalendarEvent(updated);
    calendarEvents = [
      for (final e in calendarEvents) e.id == eventId ? updated : e,
    ];
    _setBanner('Cleared snooze on "${target.title}".');
  }
}
