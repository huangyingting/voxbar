part of 'app_state.dart';

/// VoxBar v7 feature controllers integrated onto [AppState]:
/// 1. Live Bilingual Subtitle Streaming, Instant Catch-up & Real-Time Meeting Coach
/// 2. AI Streaming Generation Cancellation & Live Bubble State
/// 3. Smart Glossary & Terminology Auto-Correction
/// 4. Real WAV Waveform Peak Envelope & Byte-Accurate Highlight Audio Clip Export
/// 5. Per-Session Speaker Analytics, Weekly Insights, Mermaid Mindmap & CSV Export
/// 6. Multi-File Batch Audio Transcription Queue & Desktop Meeting App Auto-Detector
extension AppStateLiveCoach on AppState {
  bool get _isZh => settings.uiLocale.toLowerCase().startsWith('zh');

  // =========================================================================
  // 1. LIVE BILINGUAL SUBTITLES, INSTANT CATCH-UP & REAL-TIME COACH
  // =========================================================================

  Future<void> setLiveTranslationEnabled(bool enabled) async {
    await updateSettings(settings.copyWith(liveTranslationEnabled: enabled));
    if (enabled && activeLiveSessionId != null) {
      unawaited(translateRecentUntranslatedLiveTurns(activeLiveSessionId!));
    }
  }

  Future<void> setLiveTranslationTarget(String targetLanguage) async {
    final cleaned = targetLanguage.trim();
    if (cleaned.isEmpty) return;
    await updateSettings(settings.copyWith(liveTranslationTarget: cleaned));
  }

  /// Translates one live transcript turn asynchronously and updates the turn
  /// in SQLite and reactive memory.
  Future<void> translateLiveTurnInBackground(
    String sessionId,
    String turnId,
  ) async {
    if (!settings.liveTranslationEnabled) return;
    final target = settings.liveTranslationTarget.trim();
    if (target.isEmpty) return;
    final list = turnsForSession(sessionId);
    final idx = list.indexWhere((t) => t.id == turnId);
    if (idx < 0) return;
    final turn = list[idx];
    if (turn.text.trim().isEmpty || turn.translatedText.trim().isNotEmpty) {
      return;
    }

    try {
      final translated = await aiRouter.translateText(
        text: turn.text,
        targetLanguage: target,
        settings: settings,
        providers: providers,
      );
      if (_disposed || translated == null) return;
      final trimmed = translated.trim();
      if (trimmed.isEmpty) return;
      final latestList = List<TranscriptTurn>.from(turnsForSession(sessionId));
      final latestIdx = latestList.indexWhere((t) => t.id == turnId);
      if (latestIdx < 0) return;
      final updated = latestList[latestIdx].copyWith(translatedText: trimmed);
      await db.upsertTurn(updated);
      latestList[latestIdx] = updated;
      turnsBySession[sessionId] = latestList;
      _notify();
    } catch (_) {
      // Best-effort live translation; never disrupt recording.
    }
  }

  Future<void> translateRecentUntranslatedLiveTurns(
    String sessionId, {
    int maxTurns = 6,
  }) async {
    final list = turnsForSession(sessionId);
    final candidates = list
        .where((t) => t.translatedText.trim().isEmpty && t.text.trim().isNotEmpty)
        .toList();
    final slice = candidates.length > maxTurns
        ? candidates.sublist(candidates.length - maxTurns)
        : candidates;
    for (final turn in slice) {
      if (_disposed || !settings.liveTranslationEnabled) break;
      await translateLiveTurnInBackground(sessionId, turn.id);
    }
  }

  /// Generates a 3-bullet "Catch-up" recap of the most recent live turns.
  Future<LiveCatchUpResult?> requestLiveCatchUp({int recentTurnCount = 8}) async {
    final live = activeLiveSession;
    if (live == null) return null;
    isGeneratingLiveCatchUp = true;
    _notify();
    try {
      final result = await aiRouter.generateLiveCatchUp(
        recentTurns: turnsForSession(live.id),
        settings: settings,
        providers: providers,
        maxTurns: recentTurnCount,
      );
      if (!_disposed) {
        liveCatchUpResult = result;
      }
      return result;
    } finally {
      if (!_disposed) {
        isGeneratingLiveCatchUp = false;
        _notify();
      }
    }
  }

  /// Refreshes real-time coaching cues (questions, objections, memory references)
  /// for the active live meeting.
  Future<List<LiveCoachCue>> refreshLiveCoachCues() async {
    final live = activeLiveSession;
    if (live == null) return const [];
    isGeneratingLiveCoach = true;
    _notify();
    try {
      final cues = await aiRouter.generateLiveCoachCues(
        recentTurns: turnsForSession(live.id),
        cards: knowledgeCards,
        documents: documents,
        settings: settings,
        providers: providers,
      );
      if (!_disposed) {
        liveCoachCues = cues;
      }
      return cues;
    } finally {
      if (!_disposed) {
        isGeneratingLiveCoach = false;
        _notify();
      }
    }
  }

  void clearLiveAssistState() {
    liveCatchUpResult = null;
    liveCoachCues = [];
    _notify();
  }

  // =========================================================================
  // 2. STREAMING CHAT CANCELLATION
  // =========================================================================

  bool get isStreamingChat => streamingChatMessageId != null;

  void stopChatGeneration() {
    _activeChatCancelToken?.cancel();
    _notify();
  }

  void _removeStreamingPlaceholder(String threadId) {
    final targetId = streamingChatMessageId;
    streamingChatThreadId = null;
    streamingChatMessageId = null;
    _activeChatCancelToken = null;
    if (targetId == null) return;
    final list = messagesByThread[threadId];
    if (list == null) return;
    messagesByThread[threadId] =
        list.where((m) => m.id != targetId || m.content.isNotEmpty).toList();
  }

  // =========================================================================
  // 3. GLOSSARY & TERMINOLOGY AUTO-CORRECTION
  // =========================================================================

  Future<void> upsertGlossaryReplacement(String source, String target) async {
    final src = source.trim();
    final dst = target.trim();
    if (src.isEmpty || dst.isEmpty) return;
    final updated = Map<String, String>.from(settings.glossaryReplacements);
    updated[src] = dst;
    await updateSettings(settings.copyWith(glossaryReplacements: updated));
  }

  Future<void> removeGlossaryReplacement(String source) async {
    final updated = Map<String, String>.from(settings.glossaryReplacements);
    updated.remove(source);
    await updateSettings(settings.copyWith(glossaryReplacements: updated));
  }

  Future<int> importGlossaryBulk(String rawText, {bool replaceAll = false}) async {
    final parsed = GlossaryService.parseBulkText(rawText);
    if (parsed.isEmpty && !replaceAll) return 0;
    final merged = replaceAll
        ? parsed
        : {...settings.glossaryReplacements, ...parsed};
    await updateSettings(settings.copyWith(glossaryReplacements: merged));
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
      _setBanner(
        _isZh
            ? '术语库已修正 $changedCount 条转写记录'
            : 'Glossary corrected $changedCount transcript turns.',
      );
      _notify();
    }
    return changedCount;
  }

  // =========================================================================
  // 4. REAL WAV WAVEFORM ENVELOPE & HIGHLIGHT AUDIO CLIP EXPORT
  // =========================================================================

  WavWaveformData? cachedWaveformForSession(String sessionId) =>
      _waveformCache[sessionId];

  void invalidateWaveformCache(String sessionId) {
    _waveformCache.remove(sessionId);
  }

  Future<WavWaveformData> loadWaveformForSession(
    String sessionId, {
    int bucketCount = 88,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _waveformCache.containsKey(sessionId)) {
      return _waveformCache[sessionId]!;
    }
    final session = getSessionById(sessionId);
    final turns = turnsForSession(sessionId);
    WavWaveformData? env;
    final audioPath = session?.audioFilePath;
    if (audioPath != null && audioPath.isNotEmpty) {
      env = await WavWaveformService.extractEnvelope(
        audioPath,
        bucketCount: bucketCount,
      );
    }
    env ??= WavWaveformService.syntheticEnvelopeForTurns(
      turns,
      session?.durationSeconds ?? 0,
      bucketCount: bucketCount,
    );
    _waveformCache[sessionId] = env;
    if (!_disposed) _notify();
    return env;
  }

  /// Exports a byte-accurate WAV highlight clip `[startSeconds, endSeconds]`
  /// for a session into `voxbar_clips` inside application documents.
  Future<WavClipExportResult?> exportSessionAudioClip({
    required String sessionId,
    required double startSeconds,
    required double endSeconds,
    String? clipLabel,
    String? customOutputDirectory,
  }) async {
    final session = getSessionById(sessionId);
    final audioPath = session?.audioFilePath;
    if (session == null || audioPath == null || audioPath.isEmpty) {
      _setBanner(
        _isZh
            ? '该会话没有可导出的本地 WAV 音频文件'
            : 'No local WAV audio file available for clip export.',
      );
      return null;
    }

    final dirPath = customOutputDirectory ??
        p.join((await getApplicationDocumentsDirectory()).path, 'voxbar_clips');
    await Directory(dirPath).create(recursive: true);

    final rawBase = (clipLabel?.trim().isNotEmpty == true)
        ? clipLabel!.trim()
        : '${session.title}_${startSeconds.round()}s_${endSeconds.round()}s';
    var safeName = rawBase
        .replaceAll(RegExp(r'[^a-zA-Z0-9\u4e00-\u9fff_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (safeName.isEmpty) safeName = 'clip_${session.id}';
    if (safeName.length > 64) safeName = safeName.substring(0, 64);

    final outPath = p.join(dirPath, '$safeName.wav');
    final clipSeconds = await WavWaveformService.exportWavClip(
      sourcePath: audioPath,
      outputPath: outPath,
      startSeconds: startSeconds,
      endSeconds: endSeconds,
    );
    if (clipSeconds == null) {
      _setBanner(
        _isZh
            ? '无法剪辑音频：源文件不是有效的 WAV 文件'
            : 'Clip export failed: source audio is not a valid WAV file.',
      );
      return null;
    }
    final result = WavClipExportResult(
      outputPath: outPath,
      durationSeconds: clipSeconds,
    );
    _setBanner(
      _isZh
          ? '已导出精彩音频片段：${p.basename(result.outputPath)} (${result.durationSeconds.toStringAsFixed(1)}s)'
          : 'Exported highlight WAV clip: ${p.basename(result.outputPath)} (${result.durationSeconds.toStringAsFixed(1)}s)',
    );
    _notify();
    return result;
  }

  // =========================================================================
  // 5. MEETING ANALYTICS, WEEKLY INSIGHTS, MERMAID MINDMAP & CSV EXPORT
  // =========================================================================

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
      actionItems: actionItems.where((a) => a.sessionId == sessionId).toList(),
    );
  }

  WorkspaceAnalytics computeWorkspaceAnalytics({DateTime? now}) {
    if (now == null && _cachedWorkspaceAnalytics != null) {
      return _cachedWorkspaceAnalytics!;
    }
    final computed = MeetingAnalyticsService.analyzeWorkspace(
      sessions: activeSessions,
      actionItems: actionItems,
      now: now,
    );
    if (now == null) {
      _cachedWorkspaceAnalytics = computed;
    }
    return computed;
  }

  String exportSessionAsMermaid(String sessionId) {
    final session = getSessionById(sessionId);
    if (session == null) return '';
    return ExportService.exportSession(
      session: session,
      turns: turnsForSession(sessionId),
      actionItems: actionItems.where((a) => a.sessionId == sessionId).toList(),
      format: ExportFormat.mermaidMindmap,
    );
  }

  String exportActionItemsCsv({String? sessionId}) {
    final items = sessionId == null
        ? actionItems
        : actionItems.where((a) => a.sessionId == sessionId).toList();
    return ExportService.exportTasksCsv(items, taskLabels);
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
      actionItems: actionItems.where((a) => a.sessionId == sessionId).toList(),
      format: format,
      anonymize: anonymize,
    );
    final savedPath = await ExportService.saveExportToFile(
      content: content,
      baseFileName: session.title,
      extension: ExportService.extensionFor(format),
      directory: customDirectory != null ? Directory(customDirectory) : null,
    );
    _setBanner(
      _isZh
          ? '已保存导出文件：${p.basename(savedPath)}'
          : 'Saved export file: ${p.basename(savedPath)}',
    );
    _notify();
    return savedPath;
  }

  Future<String> saveTasksCsvFile({
    String? sessionId,
    String? customDirectory,
  }) async {
    final csv = exportActionItemsCsv(sessionId: sessionId);
    final savedPath = await ExportService.saveExportToFile(
      content: csv,
      baseFileName:
          sessionId == null ? 'voxbar_tasks' : 'voxbar_tasks_$sessionId',
      extension: 'csv',
      directory: customDirectory != null ? Directory(customDirectory) : null,
    );
    _setBanner(
      _isZh
          ? '已导出任务 CSV：${p.basename(savedPath)}'
          : 'Exported tasks CSV: ${p.basename(savedPath)}',
    );
    _notify();
    return savedPath;
  }

  // =========================================================================
  // 6. BATCH AUDIO IMPORT QUEUE & DESKTOP MEETING APP AUTO-DETECTOR
  // =========================================================================

  Future<void> enqueueBatchAudioFiles(List<String> filePaths) async {
    final valid = filePaths
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (valid.isEmpty) return;
    final newItems = [
      for (final path in valid)
        BatchImportItem(
          id: 'batch_${_uuid.v4().substring(0, 8)}',
          filePath: path,
          fileName: p.basename(path),
        ),
    ];
    batchImportQueue = [...batchImportQueue, ...newItems];
    _notify();
    if (!isBatchImporting) {
      unawaited(_processBatchImportQueue());
    }
  }

  Future<void> _processBatchImportQueue() async {
    if (isBatchImporting) return;
    isBatchImporting = true;
    _cancelBatchImportRequested = false;
    _notify();

    try {
      while (!_disposed && !_cancelBatchImportRequested) {
        final nextIdx = batchImportQueue.indexWhere(
          (item) => item.status == BatchImportStatus.queued,
        );
        if (nextIdx < 0) break;

        final item = batchImportQueue[nextIdx];
        batchImportQueue = [
          for (var i = 0; i < batchImportQueue.length; i++)
            i == nextIdx
                ? item.copyWith(status: BatchImportStatus.processing)
                : batchImportQueue[i],
        ];
        _notify();

        try {
          final created = await importMultiFormatAudioFile(
            inputPath: item.filePath,
          );
          if (_disposed) break;
          final doneItem = created != null
              ? item.copyWith(
                  status: BatchImportStatus.completed,
                  sessionId: created.id,
                )
              : item.copyWith(
                  status: BatchImportStatus.failed,
                  error: 'Import returned no session',
                );
          batchImportQueue = [
            for (final e in batchImportQueue) e.id == item.id ? doneItem : e,
          ];
        } catch (e) {
          if (_disposed) break;
          final errItem = item.copyWith(
            status: BatchImportStatus.failed,
            error: e.toString(),
          );
          batchImportQueue = [
            for (final e in batchImportQueue) e.id == item.id ? errItem : e,
          ];
        }
        _notify();
      }

      if (_cancelBatchImportRequested && !_disposed) {
        batchImportQueue = [
          for (final e in batchImportQueue)
            e.status == BatchImportStatus.queued
                ? e.copyWith(status: BatchImportStatus.cancelled)
                : e,
        ];
      }
    } finally {
      isBatchImporting = false;
      _cancelBatchImportRequested = false;
      if (!_disposed) _notify();
    }
  }

  void cancelBatchImport() {
    _cancelBatchImportRequested = true;
    _notify();
  }

  void clearFinishedBatchImports() {
    batchImportQueue = batchImportQueue
        .where((e) =>
            e.status == BatchImportStatus.queued ||
            e.status == BatchImportStatus.processing)
        .toList();
    _notify();
  }

  void _initMeetingDetectorLoop() {
    _meetingDetectorTimer?.cancel();
    if (!settings.meetingDetectorEnabled) return;
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
    _runStartupTask(pollMeetingDetectorNow);
    _meetingDetectorTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) {
        if (!_disposed && settings.meetingDetectorEnabled) {
          unawaited(pollMeetingDetectorNow());
        }
      },
    );
  }

  Future<void> setMeetingDetectorEnabled(bool enabled) async {
    await updateSettings(settings.copyWith(meetingDetectorEnabled: enabled));
    if (enabled) {
      _initMeetingDetectorLoop();
    } else {
      _meetingDetectorTimer?.cancel();
      detectedMeetingApp = null;
      _notify();
    }
  }

  Future<DetectedMeetingApp?> pollMeetingDetectorNow() async {
    if (_meetingPollInFlight) return detectedMeetingApp;
    if (!settings.meetingDetectorEnabled || activeLiveSessionId != null) {
      if (detectedMeetingApp != null) {
        detectedMeetingApp = null;
        if (!_disposed) _notify();
      }
      return null;
    }
    _meetingPollInFlight = true;
    try {
      final detectedList = await meetingDetector.detectActiveMeetings();
      if (_disposed) return null;
      DetectedMeetingApp? found;
      for (final candidate in detectedList) {
        if (!_dismissedMeetingAppIds.contains(candidate.appId)) {
          found = candidate;
          break;
        }
      }
      if (found == null) {
        if (detectedMeetingApp != null) {
          detectedMeetingApp = null;
          _notify();
        }
        return null;
      }
      if (detectedMeetingApp?.appId != found.appId) {
        detectedMeetingApp = found;
        _notify();
      }
      return found;
    } finally {
      _meetingPollInFlight = false;
    }
  }

  void dismissDetectedMeeting() {
    final current = detectedMeetingApp;
    if (current != null) {
      _dismissedMeetingAppIds.add(current.appId);
    }
    detectedMeetingApp = null;
    _notify();
  }

  Future<SessionRecord?> startRecordingForDetectedMeeting() async {
    final app = detectedMeetingApp;
    if (app == null) return null;
    detectedMeetingApp = null;
    final label = _isZh ? app.nameZh : app.nameEn;
    final title = _isZh ? '$label 会议记录' : '$label Meeting';
    return createSession(
      title: title,
      templateId: 'general',
      audioMode: AudioSourceMode.micAndSystem,
      speakers: const [],
      startImmediately: true,
    );
  }
}
