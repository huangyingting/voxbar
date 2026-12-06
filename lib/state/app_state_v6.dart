part of 'app_state.dart';

/// VoxBar v6 feature controllers integrated onto [AppState]:
/// 1. Live Recording Crash Recovery Checkpoints
/// 2. Rich Note File & Image Attachments
/// 3. Native File Picker, OS Share Sheet, Quick Action & Shared Inbox Ingestion
/// 4. Telegram Bot Probe / Chat Auto-Detection & Installed AI Tool Detection
/// 5. OS Hardware Keystore Vault Master-Key Sealing & At-Rest DB Sealing
/// 6. Zero-Knowledge Encrypted Phone <-> PC Sync (WebDAV + LAN Wi-Fi Peer)
extension AppStateV6 on AppState {
  // =========================================================================
  // 1. CRASH RECOVERY CHECKPOINTS
  // =========================================================================

  Future<void> _saveRecoveryCheckpointForSession(SessionRecord session) async {
    try {
      final turns = turnsForSession(session.id);
      final cp = RecoverableSessionCheckpoint(
        sessionId: session.id,
        title: session.title,
        audioPath: session.audioFilePath ?? '',
        durationSeconds: session.durationSeconds,
        turnCount: turns.length,
        audioMode: session.audioMode.name,
        savedAt: DateTime.now(),
      );
      await db.upsertRecoverableSession(cp);
      recoverableSessions = [
        cp,
        ...recoverableSessions.where((e) => e.sessionId != cp.sessionId),
      ];
    } catch (_) {
      // Best-effort crash checkpoint; never interrupt active recording.
    }
  }

  Future<void> clearRecoveryCheckpoint(String sessionId) async {
    await db.deleteRecoverableSession(sessionId);
    recoverableSessions =
        recoverableSessions.where((e) => e.sessionId != sessionId).toList();
    _notify();
  }

  /// Recovers an interrupted live session from its saved checkpoint,
  /// marking it completed and optionally regenerating its summary.
  Future<SessionRecord?> recoverInterruptedSession(
    String sessionId, {
    bool resumeRecording = false,
  }) async {
    final cp = recoverableSessions
        .where((e) => e.sessionId == sessionId)
        .firstOrNull;
    var session = getSessionById(sessionId);
    if (session == null && cp != null) {
      final parsedMode = AudioSourceMode.values.firstWhere(
        (m) => m.name == cp.audioMode,
        orElse: () => AudioSourceMode.microphone,
      );
      session = SessionRecord(
        id: cp.sessionId,
        title: cp.title,
        createdAt: cp.savedAt,
        durationSeconds: cp.durationSeconds,
        status: SessionStatus.completed,
        audioMode: parsedMode,
        templateId: 'general',
        speakers: [
          SessionSpeaker(
            id: 'sp1',
            name: settings.userName,
            colorHex: '#D98A1C',
          ),
        ],
        audioFilePath:
            (cp.audioPath == null || cp.audioPath!.isEmpty) ? null : cp.audioPath,
      );
      await db.upsertSession(session);
      sessions = [session, ...sessions];
    }
    if (session == null) {
      await clearRecoveryCheckpoint(sessionId);
      return null;
    }

    if (resumeRecording) {
      await clearRecoveryCheckpoint(sessionId);
      await continueSessionRecording(session.id);
      _setBanner('Resumed interrupted session "${session.title}".');
      return getSessionById(session.id);
    }

    final recovered = session.copyWith(
      status: SessionStatus.completed,
      durationSeconds: max(session.durationSeconds, cp?.durationSeconds ?? 0),
    );
    await _replaceSession(recovered);
    await clearRecoveryCheckpoint(sessionId);
    selectedSessionId = recovered.id;
    currentSection = AppSection.sessions;
    _setBanner('Recovered session "${recovered.title}".');
    return recovered;
  }

  Future<void> discardRecoverableSession(String sessionId) async {
    await clearRecoveryCheckpoint(sessionId);
    _setBanner('Dismissed crash recovery notice.');
  }

  // =========================================================================
  // 2. NOTE FILE & IMAGE ATTACHMENTS
  // =========================================================================

  Future<NoteAttachment?> attachFileToNote({
    required String noteId,
    required String filePath,
  }) async {
    final idx = notes.indexWhere((n) => n.id == noteId);
    if (idx < 0) return null;
    final file = File(filePath);
    if (!await file.exists()) {
      _setBanner('Attachment file not found: $filePath');
      return null;
    }
    final size = await file.length();
    final name = p.basename(filePath);
    final ext = p.extension(filePath).toLowerCase();
    final mime = switch (ext) {
      '.png' => 'image/png',
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.webp' => 'image/webp',
      '.gif' => 'image/gif',
      '.pdf' => 'application/pdf',
      '.wav' => 'audio/wav',
      '.mp3' => 'audio/mpeg',
      '.m4a' => 'audio/mp4',
      '.md' => 'text/markdown',
      '.txt' => 'text/plain',
      '.json' => 'application/json',
      _ => 'application/octet-stream',
    };

    final att = NoteAttachment(
      id: 'att_${DateTime.now().microsecondsSinceEpoch}',
      fileName: name,
      filePath: filePath,
      mimeType: mime,
      sizeBytes: size,
      createdAt: DateTime.now(),
    );
    final note = notes[idx];
    final updated = note.copyWith(
      attachments: [...note.attachments, att],
      updatedAt: DateTime.now(),
    );
    await db.upsertNote(updated);
    notes = [
      for (final n in notes) n.id == updated.id ? updated : n,
    ];
    _setBanner('Attached "$name" to "${note.title}".');
    return att;
  }

  Future<NoteAttachment?> pickAndAttachFileToNote(String noteId) async {
    final picked = await nativePlatform.pickLocalFile(
      title: 'Attach file or image to note',
      allowedExtensions: const [
        'png',
        'jpg',
        'jpeg',
        'webp',
        'pdf',
        'md',
        'txt',
        'docx',
        'wav',
        'mp3',
        'm4a',
      ],
    );
    if (picked == null || picked.isEmpty) return null;
    return attachFileToNote(noteId: noteId, filePath: picked);
  }

  Future<void> removeAttachmentFromNote({
    required String noteId,
    required String attachmentId,
  }) async {
    final idx = notes.indexWhere((n) => n.id == noteId);
    if (idx < 0) return;
    final note = notes[idx];
    final updated = note.copyWith(
      attachments:
          note.attachments.where((a) => a.id != attachmentId).toList(),
      updatedAt: DateTime.now(),
    );
    await db.upsertNote(updated);
    notes = [
      for (final n in notes) n.id == updated.id ? updated : n,
    ];
    _notify();
  }

  // =========================================================================
  // 3. NATIVE FILE PICKER, SHARE SHEET, QUICK ACTIONS & SHARED INBOX
  // =========================================================================

  Future<SessionRecord?> pickAndImportAudioFile() async {
    final picked = await nativePlatform.pickLocalFile(
      title: 'Import Audio / Video Recording',
      allowedExtensions: const [
        'wav',
        'mp3',
        'm4a',
        'aac',
        'ogg',
        'flac',
        'opus',
        'webm',
        'mp4',
        'mkv',
        'mov',
      ],
    );
    if (picked == null || picked.isEmpty) return null;
    return importMultiFormatAudioFile(inputPath: picked);
  }

  Future<bool> shareSessionMarkdown(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return false;
    final turns = turnsForSession(sessionId);
    final tasks =
        actionItems.where((a) => a.sessionId == sessionId).toList();
    final md = ExportService.exportSession(
      session: session,
      turns: turns,
      actionItems: tasks,
      format: ExportFormat.markdown,
      anonymize: false,
    );
    final docsDir = await getApplicationDocumentsDirectory();
    final safeName = session.title
        .replaceAll(RegExp(r'[^a-zA-Z0-9\u4e00-\u9fff_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    final outPath = p.join(
      docsDir.path,
      'voxbar_shares',
      '${safeName.isEmpty ? session.id : safeName}.md',
    );
    await Directory(p.dirname(outPath)).create(recursive: true);
    await File(outPath).writeAsString(md);
    final ok = await nativePlatform.shareFileOrText(
      filePath: outPath,
      text: md,
      subject: session.title,
    );
    _setBanner(
      ok
          ? 'Shared "${session.title}" via OS share sheet.'
          : 'Saved Markdown export to $outPath',
    );
    return ok;
  }

  Future<bool> requestAndroidSystemAudioCapture() async {
    final granted = await nativePlatform.requestAndroidSystemAudioPermission();
    _setBanner(
      granted
          ? 'Android system audio capture permission granted.'
          : 'Android system audio capture requires MediaProjection approval.',
    );
    return granted;
  }

  Future<void> handlePendingQuickAction() async {
    final payload = await nativePlatform.consumePendingQuickAction();
    final action = payload?['action']?.toString() ?? '';
    if (action.isEmpty) return;
    if (action == 'start_recording' || action == 'toggle_recording') {
      _handleNativeAction('toggle_recording');
    } else if (action == 'toggle_dictation') {
      _handleNativeAction('toggle_dictation');
    } else if (action == 'open_global_chat') {
      _handleNativeAction('open_global_chat');
    }
  }

  Future<int> ingestSharedInboxFiles({bool silent = false}) async {
    final items = await nativePlatform.scanSharedInbox();
    if (items.isEmpty) return 0;
    var imported = 0;
    for (final item in items) {
      if (item.kind == 'audio') {
        final s = await importMultiFormatAudioFile(inputPath: item.filePath);
        if (s != null) imported++;
      } else {
        await ingestDocumentFromPath(filePath: item.filePath);
        imported++;
      }
    }
    if (!silent && imported > 0) {
      _setBanner('Imported $imported shared item(s) into VoxBar.');
    }
    return imported;
  }

  // =========================================================================
  // 4. TELEGRAM BOT & INSTALLED AI TOOL DETECTION
  // =========================================================================

  Future<String> probeTelegramBot(String botToken) async {
    final result = await externalConnectors.probeTelegramBot(
      botToken: botToken,
      settings: settings,
    );
    _setBanner(result);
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
    _setBanner(
      chats.isEmpty
          ? 'No Telegram chats found. Send a message to your bot first.'
          : 'Detected ${chats.length} Telegram chat(s).',
    );
    return chats;
  }

  Future<List<InstalledAiTool>> refreshInstalledAiTools() async {
    installedAiTools = InstalledAiToolsDetector.detect();
    _notify();
    return installedAiTools;
  }

  String mcpConfigSnippetForTool(String toolId) {
    return InstalledAiToolsDetector.buildMcpConfigSnippet(
      port: settings.mcpServerPort,
    );
  }

  // =========================================================================
  // 5. OS KEYSTORE VAULT SEALING
  // =========================================================================

  Future<bool> enableKeystoreVaultSealing() async {
    final masterKey = await vaultSecurity.ensureKeystoreMasterKey(
      nativePlatform,
    );
    if (masterKey.isEmpty) {
      _setBanner(
        'OS Keystore is unavailable on this device. Use passphrase lock instead.',
      );
      return false;
    }
    final sealed = await sealDatabaseNow();
    vaultConfig = vaultConfig.copyWith(
      keystoreSealed: true,
      lastSealedAt: sealed != null ? DateTime.now() : vaultConfig.lastSealedAt,
    );
    await db.saveVaultSecurity(vaultConfig);
    _setBanner(
      sealed != null
          ? 'OS Keystore Vault Sealing enabled & database sealed.'
          : 'OS Keystore master key created.',
    );
    return true;
  }

  Future<void> disableKeystoreVaultSealing() async {
    await vaultSecurity.clearKeystoreMasterKey(nativePlatform);
    vaultConfig = vaultConfig.copyWith(keystoreSealed: false);
    await db.saveVaultSecurity(vaultConfig);
    _setBanner('Disabled OS Keystore Vault Sealing.');
  }

  Future<File?> sealDatabaseNow() async {
    final dbFile = db.dbPath;
    if (dbFile.isEmpty || dbFile == ':memory:' || !await File(dbFile).exists()) {
      return null;
    }
    final summary = await vaultSecurity.sealDatabaseFile(
      databasePath: dbFile,
      bridge: nativePlatform,
      iterations: 60000,
    );
    vaultConfig = vaultConfig.copyWith(
      keystoreSealed: true,
      lastSealedAt: DateTime.now(),
    );
    await db.saveVaultSecurity(vaultConfig);
    _setBanner('Sealed SQLite vault snapshot to ${p.basename(summary.vaultPath)}.');
    return File(summary.vaultPath);
  }

  // =========================================================================
  // 6. ZERO-KNOWLEDGE ENCRYPTED PHONE <-> PC SYNC (WebDAV + LAN Wi-Fi)
  // =========================================================================

  Future<void> saveSyncPeerConfig(SyncPeerConfig config) async {
    syncPeerConfig = config;
    await db.saveSyncPeerConfig(config);
    if (config.webdavPassword.isNotEmpty) {
      await nativePlatform.saveSecureSecret(
        'voxbar_webdav_password',
        config.webdavPassword,
      );
    }
    _notify();
  }

  Future<SyncTransferResult> pushEncryptedSyncToWebDav({
    required String passphrase,
  }) async {
    isBusy = true;
    _notify();
    try {
      final payload = await db.exportWorkspaceJson();
      final result = await encryptedSync.pushToWebDav(
        config: syncPeerConfig,
        workspacePayload: payload,
        passphrase: passphrase,
        settings: settings,
      );
      lastSyncResult = result;
      if (result.success) {
        await saveSyncPeerConfig(syncPeerConfig.copyWith(
          lastSyncedAt: DateTime.now(),
          lastSyncStatus: result.message,
        ));
      }
      _setBanner(result.message);
      return result;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  Future<SyncTransferResult> pullEncryptedSyncFromWebDav({
    required String passphrase,
  }) async {
    isBusy = true;
    _notify();
    try {
      final (result, payload) = await encryptedSync.pullFromWebDav(
        config: syncPeerConfig,
        passphrase: passphrase,
        settings: settings,
      );
      lastSyncResult = result;
      if (result.success && payload != null) {
        await db.importWorkspaceJson(payload);
        await _reloadWorkspaceFromDb();
        await saveSyncPeerConfig(syncPeerConfig.copyWith(
          lastSyncedAt: DateTime.now(),
          lastSyncStatus: result.message,
        ));
      }
      _setBanner(result.message);
      return result;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  Future<String> startLanSyncServer({
    required String passphrase,
    int? port,
  }) async {
    final targetPort = port ?? syncPeerConfig.lanServerPort;
    final info = await encryptedSync.startLanServer(
      port: targetPort,
      exportEncryptedVault: () async {
        final payload = await db.exportWorkspaceJson();
        final plainBytes = utf8.encode(jsonEncode(payload));
        return vaultSecurity.encryptBytes(
          plaintext: plainBytes,
          passphrase: passphrase,
          iterations: 60000,
        );
      },
      importEncryptedVault: (encryptedBytes) async {
        final plain = vaultSecurity.decryptBytes(
          encrypted: encryptedBytes,
          passphrase: passphrase,
        );
        final payload = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
        await db.importWorkspaceJson(payload);
        await _reloadWorkspaceFromDb();
        _notify();
      },
    );
    lanSyncServerRunning = encryptedSync.isLanServerRunning;
    lanSyncPairingCode = info.pairingCode;
    lanSyncPort = info.port;
    lanSyncAddresses = info.addresses;
    await saveSyncPeerConfig(syncPeerConfig.copyWith(
      lanServerPort: lanSyncPort,
      lanPairingCode: info.pairingCode,
    ));
    _setBanner(
      'LAN Sync Server active on port $lanSyncPort (code: ${info.pairingCode}).',
    );
    return info.pairingCode;
  }

  Future<void> stopLanSyncServer() async {
    await encryptedSync.stopLanServer();
    lanSyncServerRunning = false;
    lanSyncPairingCode = null;
    _setBanner('LAN Sync Server stopped.');
  }

  Future<SyncTransferResult> pushEncryptedSyncToLanPeer({
    required String peerHost,
    required int peerPort,
    required String pairingCode,
    required String passphrase,
  }) async {
    isBusy = true;
    _notify();
    try {
      final payload = await db.exportWorkspaceJson();
      final result = await encryptedSync.pushToLanPeer(
        peerHost: peerHost,
        peerPort: peerPort,
        pairingCode: pairingCode,
        workspacePayload: payload,
        passphrase: passphrase,
      );
      lastSyncResult = result;
      if (result.success) {
        await saveSyncPeerConfig(syncPeerConfig.copyWith(
          lanPeerUrl: 'http://$peerHost:$peerPort',
          lanServerPort: peerPort,
          lastSyncedAt: DateTime.now(),
          lastSyncStatus: result.message,
        ));
      }
      _setBanner(result.message);
      return result;
    } finally {
      isBusy = false;
      _notify();
    }
  }

  Future<SyncTransferResult> pullEncryptedSyncFromLanPeer({
    required String peerHost,
    required int peerPort,
    required String pairingCode,
    required String passphrase,
  }) async {
    isBusy = true;
    _notify();
    try {
      final (result, payload) = await encryptedSync.pullFromLanPeer(
        peerHost: peerHost,
        peerPort: peerPort,
        pairingCode: pairingCode,
        passphrase: passphrase,
      );
      lastSyncResult = result;
      if (result.success && payload != null) {
        await db.importWorkspaceJson(payload);
        await _reloadWorkspaceFromDb();
        await saveSyncPeerConfig(syncPeerConfig.copyWith(
          lanPeerUrl: 'http://$peerHost:$peerPort',
          lanServerPort: peerPort,
          lastSyncedAt: DateTime.now(),
          lastSyncStatus: result.message,
        ));
      }
      _setBanner(result.message);
      return result;
    } finally {
      isBusy = false;
      _notify();
    }
  }
}
