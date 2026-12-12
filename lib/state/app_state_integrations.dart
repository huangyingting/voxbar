part of 'app_state.dart';

/// VoxBar v5 feature controllers integrated onto [AppState]:
/// 1. Contacts & Meeting History timelines + auto-discovery
/// 2. Automated Pre-Meeting Prep Briefs (manual & auto-lead)
/// 3. Real Document Ingestion (PDF / DOCX / MD / TXT / CSV / JSON) & chunk RAG
/// 4. Real Audio Playback + Synced Transcript Scrubber + Multi-format import + Mic Self-Test
/// 5. Encrypted Vault & App Lock + `.voxvault` backup/restore
/// 6. Native OS Audio Loopback & Background Recording status
/// 7. System Tray, Global Hotkeys & Floating Dictation Overlay integration
/// 8. Native In-Process FFI Local AI Engine Diagnostics
/// 9. Live Calendar Sync (Google / Outlook / CalDAV / ICS) & External Connectors
extension AppStateIntegrations on AppState {
  void _initIntegrationServices() {
    nativePlatformCaps = nativePlatform.getCapabilities();
    if (nativeFfi.lastSnapshot != null) {
      ffiStatusSnapshot = nativeFfi.lastSnapshot;
      ffiEngineStatuses = ffiStatusSnapshot!.all;
    }

    _playbackSub?.cancel();
    _playbackSub = audioPlayback.stateStream.listen((st) {
      playbackState = st;
      _notify();
    });

    nativePlatform.attachEventListeners();
    _hotkeyEventSub?.cancel();
    _hotkeyEventSub = nativePlatform.hotkeyActions.listen(_handleNativeAction);
    _trayEventSub?.cancel();
    _trayEventSub = nativePlatform.trayActions.listen(_handleNativeAction);

    _autoPrepTimer?.cancel();
    _autoPrepTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (_disposed || _autoPrepInFlight) return;
      _autoPrepInFlight = true;
      unawaited(
        runDueAutoMeetingPreps()
            .catchError((_) => const <MeetingPrepRecord>[])
            .whenComplete(() => _autoPrepInFlight = false),
      );
    });

    _autoLockTimer?.cancel();
    _autoLockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (vaultConfig.appLockEnabled &&
          !isVaultLocked &&
          vaultConfig.autoLockMinutes > 0) {
        final idle = DateTime.now().difference(_lastUserActivity).inMinutes;
        if (idle >= vaultConfig.autoLockMinutes) {
          isVaultLocked = true;
          _notify();
        }
      }
    });
  }

  void _handleNativeAction(String action) {
    if (action == 'toggle_recording') {
      if (activeLiveSessionId != null) {
        unawaited(stopLiveSession());
      } else {
        unawaited(createSession(
          title: 'Quick Capture ${DateFormat('HH:mm').format(DateTime.now())}',
          templateId: 'general',
          audioMode: AudioSourceMode.micAndSystem,
          speakers: [
            SessionSpeaker(id: 'sp1', name: settings.userName, colorHex: '#D98A1C'),
            const SessionSpeaker(id: 'sp2', name: 'Remote', colorHex: '#2563EB'),
          ],
          privateAiOnly: settings.privateAiMode,
        ));
      }
    } else if (action == 'toggle_dictation') {
      toggleDictationOverlay();
    } else if (action == 'open_global_chat') {
      toggleGlobalChatDrawer();
    }
  }

  // =========================================================================
  // 1. CONTACTS & MEETING HISTORY
  // =========================================================================

  ContactTimelineSummary timelineForContact(ContactRecord contact) {
    final turnsMap = {
      for (final s in activeSessions) s.id: turnsForSession(s.id),
    };
    return meetingPrep.buildContactTimeline(
      contact: contact,
      sessions: activeSessions,
      turnsBySession: turnsMap,
      actionItems: actionItems,
      knowledgeCards: knowledgeCards,
      calendarEvents: calendarEvents,
    );
  }

  Future<int> discoverContactsFromHistory() async {
    final allTurns = <TranscriptTurn>[
      for (final s in activeSessions) ...turnsForSession(s.id),
    ];
    final discovered = meetingPrep.discoverNewContacts(
      existingContacts: contacts,
      turns: allTurns,
      calendarEvents: calendarEvents,
    );
    for (final c in discovered) {
      await db.upsertContact(c);
    }
    if (discovered.isNotEmpty) {
      contacts = [...contacts, ...discovered];
      _setBanner('Discovered ${discovered.length} contact(s) from meetings & calendar.');
    } else {
      _setBanner('All meeting speakers and attendees are already in Contacts.');
    }
    return discovered.length;
  }

  Future<void> updateContact(ContactRecord updated) async {
    await db.upsertContact(updated);
    contacts = [
      for (final c in contacts) c.id == updated.id ? updated : c,
    ];
    _notify();
  }

  // =========================================================================
  // 2. AUTOMATED PRE-MEETING PREP BRIEFS
  // =========================================================================

  MeetingPrepRecord? prepBriefForEvent(String eventId) {
    for (final b in meetingPreps) {
      if (b.calendarEventId == eventId) return b;
    }
    return null;
  }

  Future<MeetingPrepRecord> generateMeetingPrepForEvent(
    CalendarEventRecord event,
  ) async {
    final turnsMap = {
      for (final s in activeSessions) s.id: turnsForSession(s.id),
    };
    final brief = await meetingPrep.generatePrepBrief(
      event: event,
      contacts: contacts,
      sessions: activeSessions,
      turnsBySession: turnsMap,
      actionItems: actionItems,
      knowledgeCards: knowledgeCards,
      documents: documents,
      providers: providers,
      settings: settings,
      id: 'prep_${event.id}',
    );
    await db.upsertMeetingPrep(brief);
    meetingPreps = [
      brief,
      ...meetingPreps.where((b) => b.id != brief.id),
    ];
    _setBanner('Pre-meeting prep brief generated for "${event.title}".');
    return brief;
  }

  Future<List<MeetingPrepRecord>> runDueAutoMeetingPreps({
    int leadMinutes = 15,
  }) async {
    final due = calendarSync.findEventsDueForAutoPrep(
      events: calendarEvents,
      existingPreps: meetingPreps,
      defaultWindowMinutes: leadMinutes,
    );
    final created = <MeetingPrepRecord>[];
    for (final event in due) {
      final brief = await generateMeetingPrepForEvent(event);
      created.add(brief);
    }
    return created;
  }

  // =========================================================================
  // 3. REAL DOCUMENT INGESTION & CHUNK RAG
  // =========================================================================

  Future<DocumentRecord?> ingestDocumentFromPath({
    required String filePath,
    String? sessionId,
    String? projectId,
  }) async {
    isBusy = true;
    _notify();
    try {
      final result = await documentIngest.ingestFile(
        filePath: filePath,
        projectId: projectId,
      );
      final doc = result.document;
      await db.upsertDocument(doc);
      await db.replaceDocumentChunks(doc.id, result.chunks);
      documents = [doc, ...documents.where((d) => d.id != doc.id)];
      documentChunks = [
        ...documentChunks.where((c) => c.documentId != doc.id),
        ...result.chunks,
      ];
      _setBanner(
        'Ingested "${doc.title}" (${result.chunks.length} RAG chunk(s), ${result.extractedCharCount} chars).',
      );
      return doc;
    } catch (e) {
      _setBanner('Document ingestion failed: $e');
      return null;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  Future<DocumentRecord> ingestDocumentText({
    required String fileName,
    required String text,
    String fileType = 'md',
    String? sessionId,
    String? projectId,
  }) async {
    final result = await documentIngest.ingestBytes(
      bytes: utf8.encode(text),
      fileName: fileName,
      title: fileName,
      fileType: fileType,
      projectId: projectId,
    );
    final doc = result.document;
    await db.upsertDocument(doc);
    await db.replaceDocumentChunks(doc.id, result.chunks);
    documents = [doc, ...documents.where((d) => d.id != doc.id)];
    documentChunks = [
      ...documentChunks.where((c) => c.documentId != doc.id),
      ...result.chunks,
    ];
    _setBanner('Indexed "$fileName" into ${result.chunks.length} searchable chunk(s).');
    return doc;
  }

  List<DocumentChunkRecord> searchDocumentChunks(String query, {int limit = 6}) {
    return documentIngest.searchChunks(
      query: query,
      chunks: documentChunks,
      limit: limit,
    );
  }

  int chunkCountForDocument(String documentId) =>
      documentChunks.where((c) => c.documentId == documentId).length;

  // =========================================================================
  // 4. REAL AUDIO PLAYBACK, MULTI-FORMAT AUDIO IMPORT & MIC SELF-TEST
  // =========================================================================

  Future<void> loadSessionAudioForPlayback(SessionRecord session) async {
    final path = session.audioFilePath;
    final fallbackMs = max(1000, session.durationSeconds * 1000);
    if (path != null && path.isNotEmpty) {
      await audioPlayback.load(path, durationMs: fallbackMs);
    } else {
      await audioPlayback.load('', durationMs: fallbackMs);
    }
  }

  Future<void> toggleAudioPlayback(SessionRecord session) async {
    final currentPath = playbackState.audioPath ?? '';
    final targetPath = session.audioFilePath ?? '';
    if (playbackState.durationMs == 0 ||
        (targetPath.isNotEmpty && currentPath != targetPath)) {
      await loadSessionAudioForPlayback(session);
    }
    if (playbackState.isPlaying) {
      await audioPlayback.pause();
    } else {
      await audioPlayback.play(
        audioPath: targetPath.isNotEmpty ? targetPath : null,
        durationMs: max(1000, session.durationSeconds * 1000),
      );
    }
  }

  Future<void> seekAudioPlaybackSeconds(int seconds) async {
    await audioPlayback.seekTo(max(0, seconds) * 1000);
  }

  Future<void> setAudioPlaybackSpeed(double speed) async {
    await audioPlayback.setSpeed(speed);
  }

  TranscriptTurn? activePlaybackTurnForSession(String sessionId) {
    final turns = turnsForSession(sessionId);
    if (turns.isEmpty) return null;
    if (!playbackState.isPlaying && playbackState.positionMs == 0) {
      return null;
    }
    final idx = AudioPlaybackService.activeTurnIndexForPosition(
      turns,
      playbackState.positionMs,
    );
    if (idx < 0 || idx >= turns.length) return null;
    return turns[idx];
  }

  Future<SessionRecord?> importMultiFormatAudioFile({
    required String inputPath,
    String? title,
  }) async {
    isBusy = true;
    _notify();
    try {
      if (!await File(inputPath).exists()) {
        _setBanner('Audio file not found: $inputPath');
        return null;
      }
      final docsDir = await getApplicationDocumentsDirectory();
      final outDir = Directory(p.join(docsDir.path, 'voxbar_audio'));
      await outDir.create(recursive: true);

      final res = await audioTranscode.importAudioToWav(
        sourcePath: inputPath,
        outputDirectoryPath: outDir.path,
      );
      final bytes = await File(res.wavPath).readAsBytes();
      if (bytes.isEmpty) {
        _setBanner('Transcoded audio file is empty: ${p.basename(inputPath)}');
        return null;
      }
      final session = await importAudioWavBytes(
        wavBytes: Uint8List.fromList(bytes),
        fileName: p.basename(inputPath),
        title: title,
      );
      if (session != null) {
        await _replaceSession(session.copyWith(audioFilePath: res.wavPath));
      }
      return getSessionById(session?.id);
    } catch (e) {
      _setBanner('Audio import/transcode failed: $e');
      return null;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  Future<MicSelfTestResult> runMicrophoneSelfTest() async {
    isBusy = true;
    _notify();
    try {
      final samples = <double>[];
      for (var i = 0; i < 6; i++) {
        final level = await audioCapture.readAudioLevel();
        samples.add(level);
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      final res = audioTranscode.evaluateMicSamples(rmsSamples: samples);
      lastMicSelfTest = res;
      _setBanner('Mic self-test: ${res.message}');
      return res;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  // =========================================================================
  // 5. ENCRYPTED VAULT & APP LOCK
  // =========================================================================

  void recordUserActivity() {
    _lastUserActivity = DateTime.now();
  }

  Future<void> enableVaultPassphrase({
    required String passphrase,
    bool biometricEnabled = false,
    int autoLockMinutes = 15,
  }) async {
    if (passphrase.trim().isEmpty) {
      _setBanner('Vault passphrase cannot be empty.');
      return;
    }
    final safeMinutes = autoLockMinutes < 0 ? 0 : autoLockMinutes;
    final config = await vaultSecurity.configurePasscodeAsync(
      current: vaultConfig.copyWith(
        biometricEnabled: biometricEnabled,
        autoLockMinutes: safeMinutes,
      ),
      pinOrPassphrase: passphrase,
      enableLock: true,
    );
    await db.saveVaultSecurity(config);
    vaultConfig = config;
    isVaultLocked = false;
    _lastUserActivity = DateTime.now();
    _setBanner('Vault passphrase enabled (auto-lock: ${safeMinutes}m).');
  }

  Future<void> disableVaultPassphrase() async {
    const disabled = VaultSecurityConfig(appLockEnabled: false);
    await db.saveVaultSecurity(disabled);
    vaultConfig = disabled;
    isVaultLocked = false;
    _setBanner('Vault app lock disabled.');
  }

  void lockVaultNow() {
    if (!vaultConfig.appLockEnabled) {
      _setBanner('Set a vault passphrase in Settings before locking.');
      return;
    }
    isVaultLocked = true;
    _notify();
  }

  bool unlockVaultWithPassphrase(String passphrase) {
    final ok = vaultSecurity.verifyPasscode(
      config: vaultConfig,
      candidate: passphrase,
    );
    if (ok) {
      isVaultLocked = false;
      _lastUserActivity = DateTime.now();
      _notify();
    }
    return ok;
  }

  /// Non-blocking Isolate-backed unlock for UI lock screen.
  Future<bool> unlockVaultWithPassphraseAsync(String passphrase) async {
    final ok = await vaultSecurity.verifyPasscodeAsync(
      config: vaultConfig,
      candidate: passphrase,
    );
    if (ok) {
      isVaultLocked = false;
      _lastUserActivity = DateTime.now();
      _notify();
    }
    return ok;
  }

  Future<bool> unlockVaultWithBiometric() async {
    final res = await nativePlatform.authenticateWithBiometrics(
      reason: 'Unlock your local VoxBar meeting vault',
    );
    if (res.authenticated) {
      isVaultLocked = false;
      _lastUserActivity = DateTime.now();
      _notify();
    } else {
      _setBanner(res.message);
    }
    return res.authenticated;
  }

  Future<ZipBackupSummary> exportEncryptedVaultBackupFile({
    required String destinationVaultPath,
    required String passphrase,
  }) async {
    if (passphrase.trim().isEmpty) {
      _setBanner('Enter a non-empty passphrase to encrypt the vault backup.');
      throw ArgumentError('Vault passphrase cannot be empty.');
    }
    isBusy = true;
    _notify();
    try {
      final summary = await zipBackup.exportEncryptedVaultBackup(
        db: db,
        destinationVaultPath: destinationVaultPath,
        passphrase: passphrase,
        vault: vaultSecurity,
      );
      _setBanner('Exported encrypted vault: ${summary.archivePath}');
      return summary;
    } catch (e) {
      _setBanner('Encrypted vault export failed: $e');
      rethrow;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  Future<ZipRestoreSummary> importEncryptedVaultBackupFile({
    required String vaultPath,
    required String passphrase,
  }) async {
    if (passphrase.trim().isEmpty) {
      _setBanner('Enter a passphrase to decrypt the vault backup.');
      throw ArgumentError('Vault passphrase cannot be empty.');
    }
    isBusy = true;
    _notify();
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final mediaDir = p.join(docsDir.path, 'voxbar_restored_media');
      final res = await zipBackup.importEncryptedVaultBackup(
        db: db,
        vaultPath: vaultPath,
        passphrase: passphrase,
        mediaRestoreDirPath: mediaDir,
        vault: vaultSecurity,
      );
      await _reloadWorkspaceFromDb();
      _setBanner('Decrypted & restored .voxvault (schema v${res.schemaVersion}).');
      return res;
    } catch (e) {
      _setBanner('Encrypted vault restore failed: $e');
      rethrow;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  // =========================================================================
  // 7. SYSTEM TRAY, GLOBAL HOTKEYS & AUTOSTART
  // =========================================================================

  Future<bool> configureSystemTray({required bool enabled}) async {
    final ok = await nativePlatform.configureSystemTray(
      enabled: enabled,
      tooltip: activeLiveSessionId != null
          ? 'VoxBar — Recording'
          : 'VoxBar — Local Meeting Assistant',
      isRecording: activeLiveSessionId != null,
    );
    trayConfigured = enabled && ok;
    _setBanner(
      enabled
          ? (ok
              ? 'System tray icon enabled.'
              : 'System tray unavailable on this platform.')
          : 'System tray disabled.',
    );
    return ok;
  }

  Future<HotkeyRegistrationStatus> registerGlobalHotkey({
    required String actionId,
    required String shortcut,
  }) async {
    final list = await nativePlatform.registerGlobalHotkeys({
      actionId: shortcut,
    });
    final res = list.firstWhere(
      (h) => h.actionId == actionId,
      orElse: () => HotkeyRegistrationStatus(
        actionId: actionId,
        shortcut: shortcut,
        registered: false,
        errorMessage: 'Registration unavailable.',
      ),
    );
    hotkeyStatuses = {...hotkeyStatuses, actionId: res};
    _setBanner(
      'Hotkey [$actionId -> $shortcut]: ${res.registered ? 'Registered' : (res.errorMessage.isNotEmpty ? res.errorMessage : 'Unavailable')}',
    );
    return res;
  }

  Future<bool> setDesktopAutoStart(bool enabled) async {
    final ok = await nativePlatform.setAutoStartEnabled(enabled);
    autoStartEnabled = enabled && ok;
    _setBanner(
      ok
          ? (enabled ? 'Launch at login enabled.' : 'Launch at login disabled.')
          : 'Launch at login is supported on Windows and Linux desktop.',
    );
    return ok;
  }

  Future<String> pasteDictationIntoActiveWindow({String? text}) async {
    final payload = text ??
        (dictations.isNotEmpty ? dictations.first.polishedText : '');
    final msg = await nativePlatform.commitDictationText(
      text: payload,
      autoPaste: true,
    );
    _setBanner(msg);
    return msg;
  }

  // =========================================================================
  // 8. NATIVE IN-PROCESS FFI ENGINE DIAGNOSTICS
  // =========================================================================

  List<FfiEngineAvailability> refreshNativeFfiEngines() {
    ffiStatusSnapshot = nativeFfi.probeAllEngines();
    ffiEngineStatuses = ffiStatusSnapshot!.all;
    _notify();
    return ffiEngineStatuses;
  }

  Future<List<FfiEngineAvailability>> refreshNativeFfiEnginesAsync() async {
    ffiStatusSnapshot = await nativeFfi.probeAllEnginesAsync();
    ffiEngineStatuses = ffiStatusSnapshot!.all;
    _notify();
    return ffiEngineStatuses;
  }

  // =========================================================================
  // 9. LIVE CALENDAR SYNC & EXTERNAL EXPORT CONNECTORS
  // =========================================================================

  Future<CalendarAccountRecord> saveCalendarAccount(
    CalendarAccountRecord account,
  ) async {
    await db.upsertCalendarAccount(account);
    final exists = calendarAccounts.any((a) => a.id == account.id);
    calendarAccounts = exists
        ? [for (final a in calendarAccounts) a.id == account.id ? account : a]
        : [...calendarAccounts, account];
    _setBanner('Saved calendar account "${account.displayName}".');
    return account;
  }

  Future<void> deleteCalendarAccount(String id) async {
    await db.deleteCalendarAccount(id);
    calendarAccounts = calendarAccounts.where((a) => a.id != id).toList();
    _setBanner('Removed calendar account.');
  }

  Future<CalendarSyncOutcome> syncCalendarAccount(
    CalendarAccountRecord account,
  ) async {
    isBusy = true;
    _notify();
    try {
      final result = await calendarSync.syncAccount(
        account: account,
        settings: settings,
      );
      for (final evt in result.events) {
        await db.upsertCalendarEvent(evt);
      }
      final updatedAccount = result.account.copyWith(
        lastSyncedAt: DateTime.now(),
        lastSyncStatus: result.message,
      );
      await db.upsertCalendarAccount(updatedAccount);
      calendarAccounts = [
        for (final a in calendarAccounts)
          a.id == updatedAccount.id ? updatedAccount : a,
      ];
      calendarEvents = await db.listCalendarEvents();
      _setBanner(
        'Synced ${result.events.length} event(s) from ${account.displayName}.',
      );
      return result;
    } catch (e) {
      final failed = account.copyWith(lastSyncStatus: 'Error: $e');
      await db.upsertCalendarAccount(failed);
      calendarAccounts = [
        for (final a in calendarAccounts) a.id == failed.id ? failed : a,
      ];
      _setBanner('Calendar sync failed: $e');
      rethrow;
    } finally {
      isBusy = false;
      _notify();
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
    _setBanner('Saved connector "${connector.name}".');
    return connector;
  }

  Future<void> deleteExternalConnector(String id) async {
    await db.deleteExternalConnector(id);
    externalConnectorsList =
        externalConnectorsList.where((c) => c.id != id).toList();
    _setBanner('Removed connector.');
  }

  Future<ConnectorPublishResult> publishSessionToConnector({
    required ExternalConnectorRecord connector,
    required SessionRecord session,
  }) async {
    isBusy = true;
    _notify();
    try {
      final result = await externalConnectors.publishSession(
        connector: connector,
        session: session,
        turns: turnsForSession(session.id),
        actionItems: actionItemsForSession(session.id),
        contacts: contacts,
        settings: settings,
      );
      final entry = ExportHistoryEntry(
        id: 'exph_${_uuid.v4().substring(0, 8)}',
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
      _setBanner(result.message);
      return result;
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
      return ConnectorPublishResult(
        connectorId: connector.id,
        kind: connector.kind,
        success: false,
        destinationRef: connector.endpointOrPath,
        message: e.toString(),
      );
    } catch (e) {
      _setBanner('Connector publish failed: $e');
      return ConnectorPublishResult(
        connectorId: connector.id,
        kind: connector.kind,
        success: false,
        destinationRef: connector.endpointOrPath,
        message: 'Connector publish failed: $e',
      );
    } finally {
      isBusy = false;
      _notify();
    }
  }
}
