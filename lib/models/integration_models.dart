import 'dart:convert';

/// Automated Pre-Meeting Prep brief (TalkBar `meeting_prep_*`).
class MeetingPrepRecord {
  const MeetingPrepRecord({
    required this.id,
    required this.calendarEventId,
    this.seriesId,
    this.workspaceId = 'ws_default',
    required this.title,
    this.summaryMarkdown = '',
    this.talkingPoints = const [],
    this.openTasksSummary = const [],
    this.participantContactIds = const [],
    this.sourceSessionIds = const [],
    this.relevantMemoryIds = const [],
    this.editedByUser = false,
    required this.generatedAt,
    required this.updatedAt,
  });

  final String id;
  final String calendarEventId;
  final String? seriesId;
  final String workspaceId;
  final String title;
  final String summaryMarkdown;
  final List<String> talkingPoints;
  final List<String> openTasksSummary;
  final List<String> participantContactIds;
  final List<String> sourceSessionIds;
  final List<String> relevantMemoryIds;
  final bool editedByUser;
  final DateTime generatedAt;
  final DateTime updatedAt;

  MeetingPrepRecord copyWith({
    String? title,
    String? summaryMarkdown,
    List<String>? talkingPoints,
    List<String>? openTasksSummary,
    List<String>? participantContactIds,
    List<String>? sourceSessionIds,
    List<String>? relevantMemoryIds,
    bool? editedByUser,
    DateTime? updatedAt,
  }) =>
      MeetingPrepRecord(
        id: id,
        calendarEventId: calendarEventId,
        seriesId: seriesId,
        workspaceId: workspaceId,
        title: title ?? this.title,
        summaryMarkdown: summaryMarkdown ?? this.summaryMarkdown,
        talkingPoints: talkingPoints ?? this.talkingPoints,
        openTasksSummary: openTasksSummary ?? this.openTasksSummary,
        participantContactIds:
            participantContactIds ?? this.participantContactIds,
        sourceSessionIds: sourceSessionIds ?? this.sourceSessionIds,
        relevantMemoryIds: relevantMemoryIds ?? this.relevantMemoryIds,
        editedByUser: editedByUser ?? this.editedByUser,
        generatedAt: generatedAt,
        updatedAt: updatedAt ?? DateTime.now(),
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'calendar_event_id': calendarEventId,
        'series_id': seriesId,
        'workspace_id': workspaceId,
        'title': title,
        'summary_markdown': summaryMarkdown,
        'talking_points_json': jsonEncode(talkingPoints),
        'open_tasks_json': jsonEncode(openTasksSummary),
        'participant_contact_ids_json': jsonEncode(participantContactIds),
        'source_session_ids_json': jsonEncode(sourceSessionIds),
        'relevant_memory_ids_json': jsonEncode(relevantMemoryIds),
        'edited_by_user': editedByUser ? 1 : 0,
        'generated_at': generatedAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  static MeetingPrepRecord fromMap(Map<String, Object?> map) =>
      MeetingPrepRecord(
        id: map['id']! as String,
        calendarEventId: (map['calendar_event_id'] as String?) ?? '',
        seriesId: map['series_id'] as String?,
        workspaceId: (map['workspace_id'] as String?) ?? 'ws_default',
        title: (map['title'] as String?) ?? 'Meeting Prep',
        summaryMarkdown: (map['summary_markdown'] as String?) ?? '',
        talkingPoints:
            _decodeStringList(map['talking_points_json'] as String?),
        openTasksSummary:
            _decodeStringList(map['open_tasks_json'] as String?),
        participantContactIds:
            _decodeStringList(map['participant_contact_ids_json'] as String?),
        sourceSessionIds:
            _decodeStringList(map['source_session_ids_json'] as String?),
        relevantMemoryIds:
            _decodeStringList(map['relevant_memory_ids_json'] as String?),
        editedByUser: ((map['edited_by_user'] as int?) ?? 0) == 1,
        generatedAt: DateTime.fromMillisecondsSinceEpoch(
          (map['generated_at'] as int?) ?? 0,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (map['updated_at'] as int?) ?? 0,
        ),
      );
}

/// Chunked knowledge document unit stored for RAG + FTS5 citation retrieval.
class DocumentChunkRecord {
  const DocumentChunkRecord({
    required this.id,
    required this.documentId,
    this.workspaceId = 'ws_default',
    required this.chunkIndex,
    required this.content,
    this.heading = '',
    this.tokenEstimate = 0,
    this.embedding = const [],
    required this.createdAt,
  });

  final String id;
  final String documentId;
  final String workspaceId;
  final int chunkIndex;
  final String content;
  final String heading;
  final int tokenEstimate;
  final List<double> embedding;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'document_id': documentId,
        'workspace_id': workspaceId,
        'chunk_index': chunkIndex,
        'content': content,
        'heading': heading,
        'token_estimate': tokenEstimate,
        'embedding_json': jsonEncode(embedding),
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static DocumentChunkRecord fromMap(Map<String, Object?> map) {
    final rawEmb = map['embedding_json'] as String?;
    var emb = const <double>[];
    if (rawEmb != null && rawEmb.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawEmb);
        if (decoded is List) {
          emb = decoded
              .whereType<num>()
              .map((n) => n.toDouble())
              .toList(growable: false);
        }
      } catch (_) {}
    }
    return DocumentChunkRecord(
      id: map['id']! as String,
      documentId: (map['document_id'] as String?) ?? '',
      workspaceId: (map['workspace_id'] as String?) ?? 'ws_default',
      chunkIndex: (map['chunk_index'] as int?) ?? 0,
      content: (map['content'] as String?) ?? '',
      heading: (map['heading'] as String?) ?? '',
      tokenEstimate: (map['token_estimate'] as int?) ?? 0,
      embedding: emb,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as int?) ?? 0,
      ),
    );
  }
}

enum CalendarSyncProvider { google, outlook, caldav, icsUrl }

extension CalendarSyncProviderX on CalendarSyncProvider {
  String get label => switch (this) {
        CalendarSyncProvider.google => 'Google Calendar',
        CalendarSyncProvider.outlook => 'Microsoft Outlook / Graph',
        CalendarSyncProvider.caldav => 'CalDAV (iCloud / Nextcloud / Fastmail)',
        CalendarSyncProvider.icsUrl => 'ICS Subscription URL',
      };
}

/// Live calendar sync account credentials & sync state.
class CalendarAccountRecord {
  const CalendarAccountRecord({
    required this.id,
    required this.provider,
    required this.displayName,
    this.email = '',
    this.serverUrl = '',
    this.calendarPath = '',
    this.accessToken = '',
    this.refreshToken = '',
    this.clientId = '',
    this.username = '',
    this.appPassword = '',
    this.syncEnabled = true,
    this.reminderMinutesBefore = 5,
    this.autoGeneratePrep = true,
    this.lastSyncedAt,
    this.lastSyncStatus = 'Never synced',
    required this.createdAt,
  });

  final String id;
  final CalendarSyncProvider provider;
  final String displayName;
  final String email;
  final String serverUrl;
  final String calendarPath;
  final String accessToken;
  final String refreshToken;
  final String clientId;
  final String username;
  final String appPassword;
  final bool syncEnabled;
  final int reminderMinutesBefore;
  final bool autoGeneratePrep;
  final DateTime? lastSyncedAt;
  final String lastSyncStatus;
  final DateTime createdAt;

  bool get hasCredentials =>
      accessToken.isNotEmpty ||
      refreshToken.isNotEmpty ||
      appPassword.isNotEmpty;

  /// Returns a safe copy with secret tokens/passwords stripped for logs or UI export.
  CalendarAccountRecord redacted() => copyWith(
        accessToken: accessToken.isEmpty ? '' : '***',
        refreshToken: refreshToken.isEmpty ? '' : '***',
        appPassword: appPassword.isEmpty ? '' : '***',
      );

  CalendarAccountRecord copyWith({
    String? displayName,
    String? email,
    String? serverUrl,
    String? calendarPath,
    String? accessToken,
    String? refreshToken,
    String? clientId,
    String? username,
    String? appPassword,
    bool? syncEnabled,
    int? reminderMinutesBefore,
    bool? autoGeneratePrep,
    DateTime? lastSyncedAt,
    String? lastSyncStatus,
  }) =>
      CalendarAccountRecord(
        id: id,
        provider: provider,
        displayName: displayName ?? this.displayName,
        email: email ?? this.email,
        serverUrl: serverUrl ?? this.serverUrl,
        calendarPath: calendarPath ?? this.calendarPath,
        accessToken: accessToken ?? this.accessToken,
        refreshToken: refreshToken ?? this.refreshToken,
        clientId: clientId ?? this.clientId,
        username: username ?? this.username,
        appPassword: appPassword ?? this.appPassword,
        syncEnabled: syncEnabled ?? this.syncEnabled,
        reminderMinutesBefore:
            reminderMinutesBefore ?? this.reminderMinutesBefore,
        autoGeneratePrep: autoGeneratePrep ?? this.autoGeneratePrep,
        lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
        lastSyncStatus: lastSyncStatus ?? this.lastSyncStatus,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'provider': provider.name,
        'display_name': displayName,
        'email': email,
        'server_url': serverUrl,
        'calendar_path': calendarPath,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'client_id': clientId,
        'username': username,
        'app_password': appPassword,
        'sync_enabled': syncEnabled ? 1 : 0,
        'reminder_minutes_before': reminderMinutesBefore,
        'auto_generate_prep': autoGeneratePrep ? 1 : 0,
        'last_synced_at': lastSyncedAt?.millisecondsSinceEpoch,
        'last_sync_status': lastSyncStatus,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static CalendarAccountRecord fromMap(Map<String, Object?> map) =>
      CalendarAccountRecord(
        id: map['id']! as String,
        provider: CalendarSyncProvider.values.firstWhere(
          (e) => e.name == map['provider'],
          orElse: () => CalendarSyncProvider.caldav,
        ),
        displayName: (map['display_name'] as String?) ?? 'Calendar Account',
        email: (map['email'] as String?) ?? '',
        serverUrl: (map['server_url'] as String?) ?? '',
        calendarPath: (map['calendar_path'] as String?) ?? '',
        accessToken: (map['access_token'] as String?) ?? '',
        refreshToken: (map['refresh_token'] as String?) ?? '',
        clientId: (map['client_id'] as String?) ?? '',
        username: (map['username'] as String?) ?? '',
        appPassword: (map['app_password'] as String?) ?? '',
        syncEnabled: ((map['sync_enabled'] as int?) ?? 1) == 1,
        reminderMinutesBefore: (map['reminder_minutes_before'] as int?) ?? 5,
        autoGeneratePrep: ((map['auto_generate_prep'] as int?) ?? 1) == 1,
        lastSyncedAt: map['last_synced_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                map['last_synced_at']! as int,
              ),
        lastSyncStatus: (map['last_sync_status'] as String?) ?? 'Never synced',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

enum ExternalConnectorKind { notion, obsidian, slack, teams, telegram, webhook }

extension ExternalConnectorKindX on ExternalConnectorKind {
  String get label => switch (this) {
        ExternalConnectorKind.notion => 'Notion API',
        ExternalConnectorKind.obsidian => 'Obsidian Vault Folder',
        ExternalConnectorKind.slack => 'Slack Incoming Webhook',
        ExternalConnectorKind.teams => 'Microsoft Teams Webhook',
        ExternalConnectorKind.telegram => 'Telegram Bot',
        ExternalConnectorKind.webhook => 'Custom JSON Webhook',
      };

  bool get isLocalOnly => this == ExternalConnectorKind.obsidian;
}

/// Live external export connector configuration (Notion, Obsidian, Slack, Teams).
class ExternalConnectorRecord {
  const ExternalConnectorRecord({
    required this.id,
    required this.kind,
    required this.name,
    this.enabled = true,
    this.endpointOrPath = '',
    this.apiToken = '',
    this.databaseOrParentId = '',
    this.channelOrFolder = '',
    this.autoExportOnStop = false,
    this.lastExportAt,
    this.lastStatus = 'Ready',
    required this.createdAt,
  });

  final String id;
  final ExternalConnectorKind kind;
  final String name;
  final bool enabled;
  final String endpointOrPath;
  final String apiToken;
  final String databaseOrParentId;
  final String channelOrFolder;
  final bool autoExportOnStop;
  final DateTime? lastExportAt;
  final String lastStatus;
  final DateTime createdAt;

  bool get hasCredentials => apiToken.isNotEmpty;

  /// Returns a safe copy with API secrets stripped for diagnostics/display.
  ExternalConnectorRecord redacted() => copyWith(
        apiToken: apiToken.isEmpty ? '' : '***',
      );

  ExternalConnectorRecord copyWith({
    String? name,
    bool? enabled,
    String? endpointOrPath,
    String? apiToken,
    String? databaseOrParentId,
    String? channelOrFolder,
    bool? autoExportOnStop,
    DateTime? lastExportAt,
    String? lastStatus,
  }) =>
      ExternalConnectorRecord(
        id: id,
        kind: kind,
        name: name ?? this.name,
        enabled: enabled ?? this.enabled,
        endpointOrPath: endpointOrPath ?? this.endpointOrPath,
        apiToken: apiToken ?? this.apiToken,
        databaseOrParentId: databaseOrParentId ?? this.databaseOrParentId,
        channelOrFolder: channelOrFolder ?? this.channelOrFolder,
        autoExportOnStop: autoExportOnStop ?? this.autoExportOnStop,
        lastExportAt: lastExportAt ?? this.lastExportAt,
        lastStatus: lastStatus ?? this.lastStatus,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'kind': kind.name,
        'name': name,
        'enabled': enabled ? 1 : 0,
        'endpoint_or_path': endpointOrPath,
        'api_token': apiToken,
        'database_or_parent_id': databaseOrParentId,
        'channel_or_folder': channelOrFolder,
        'auto_export_on_stop': autoExportOnStop ? 1 : 0,
        'last_export_at': lastExportAt?.millisecondsSinceEpoch,
        'last_status': lastStatus,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static ExternalConnectorRecord fromMap(Map<String, Object?> map) =>
      ExternalConnectorRecord(
        id: map['id']! as String,
        kind: ExternalConnectorKind.values.firstWhere(
          (e) => e.name == map['kind'],
          orElse: () => ExternalConnectorKind.obsidian,
        ),
        name: (map['name'] as String?) ?? 'Connector',
        enabled: ((map['enabled'] as int?) ?? 1) == 1,
        endpointOrPath: (map['endpoint_or_path'] as String?) ?? '',
        apiToken: (map['api_token'] as String?) ?? '',
        databaseOrParentId: (map['database_or_parent_id'] as String?) ?? '',
        channelOrFolder: (map['channel_or_folder'] as String?) ?? '',
        autoExportOnStop: ((map['auto_export_on_stop'] as int?) ?? 0) == 1,
        lastExportAt: map['last_export_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                map['last_export_at']! as int,
              ),
        lastStatus: (map['last_status'] as String?) ?? 'Ready',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

/// Encrypted vault & app lock configuration (TalkBar `tb_restore_vault` + lock).
class VaultSecurityConfig {
  const VaultSecurityConfig({
    this.appLockEnabled = false,
    this.pinSaltHex = '',
    this.pinHashHex = '',
    this.biometricEnabled = false,
    this.autoLockMinutes = 15,
    this.sqlcipherKeyFingerprint = '',
    this.encryptedVaultEnabled = false,
    this.keystoreSealed = false,
    this.lastSealedAt,
    this.lastUnlockedAt,
  });

  final bool appLockEnabled;
  final String pinSaltHex;
  final String pinHashHex;
  final bool biometricEnabled;
  final int autoLockMinutes;
  final String sqlcipherKeyFingerprint;
  final bool encryptedVaultEnabled;
  final bool keystoreSealed;
  final DateTime? lastSealedAt;
  final DateTime? lastUnlockedAt;

  bool get hasPin => pinSaltHex.isNotEmpty && pinHashHex.isNotEmpty;

  VaultSecurityConfig copyWith({
    bool? appLockEnabled,
    String? pinSaltHex,
    String? pinHashHex,
    bool? biometricEnabled,
    int? autoLockMinutes,
    String? sqlcipherKeyFingerprint,
    bool? encryptedVaultEnabled,
    bool? keystoreSealed,
    DateTime? lastSealedAt,
    DateTime? lastUnlockedAt,
  }) =>
      VaultSecurityConfig(
        appLockEnabled: appLockEnabled ?? this.appLockEnabled,
        pinSaltHex: pinSaltHex ?? this.pinSaltHex,
        pinHashHex: pinHashHex ?? this.pinHashHex,
        biometricEnabled: biometricEnabled ?? this.biometricEnabled,
        autoLockMinutes: autoLockMinutes ?? this.autoLockMinutes,
        sqlcipherKeyFingerprint:
            sqlcipherKeyFingerprint ?? this.sqlcipherKeyFingerprint,
        encryptedVaultEnabled:
            encryptedVaultEnabled ?? this.encryptedVaultEnabled,
        keystoreSealed: keystoreSealed ?? this.keystoreSealed,
        lastSealedAt: lastSealedAt ?? this.lastSealedAt,
        lastUnlockedAt: lastUnlockedAt ?? this.lastUnlockedAt,
      );

  Map<String, dynamic> toJson() => {
        'appLockEnabled': appLockEnabled,
        'pinSaltHex': pinSaltHex,
        'pinHashHex': pinHashHex,
        'biometricEnabled': biometricEnabled,
        'autoLockMinutes': autoLockMinutes,
        'sqlcipherKeyFingerprint': sqlcipherKeyFingerprint,
        'encryptedVaultEnabled': encryptedVaultEnabled,
        'keystoreSealed': keystoreSealed,
        'lastSealedAt': lastSealedAt?.millisecondsSinceEpoch,
        'lastUnlockedAt': lastUnlockedAt?.millisecondsSinceEpoch,
      };

  static VaultSecurityConfig fromJson(Map<String, dynamic> json) =>
      VaultSecurityConfig(
        appLockEnabled: (json['appLockEnabled'] as bool?) ?? false,
        pinSaltHex: (json['pinSaltHex'] as String?) ?? '',
        pinHashHex: (json['pinHashHex'] as String?) ?? '',
        biometricEnabled: (json['biometricEnabled'] as bool?) ?? false,
        autoLockMinutes:
            ((json['autoLockMinutes'] as num?)?.toInt() ?? 15).clamp(1, 1440),
        sqlcipherKeyFingerprint:
            (json['sqlcipherKeyFingerprint'] as String?) ?? '',
        encryptedVaultEnabled:
            (json['encryptedVaultEnabled'] as bool?) ?? false,
        keystoreSealed: (json['keystoreSealed'] as bool?) ?? false,
        lastSealedAt: json['lastSealedAt'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                json['lastSealedAt']! as int,
              ),
        lastUnlockedAt: json['lastUnlockedAt'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                json['lastUnlockedAt']! as int,
              ),
      );
}

/// Persisted recording checkpoint for TalkBar-parity crash recovery
/// (`session_check_recoverable`, `session_recover`, `session_discard_recoverable`).
class RecoverableSessionCheckpoint {
  const RecoverableSessionCheckpoint({
    required this.sessionId,
    required this.title,
    this.audioPath,
    this.durationSeconds = 0,
    this.turnCount = 0,
    this.audioMode = 'micAndSystem',
    required this.savedAt,
  });

  final String sessionId;
  final String title;
  final String? audioPath;
  final int durationSeconds;
  final int turnCount;
  final String audioMode;
  final DateTime savedAt;

  Map<String, Object?> toMap() => {
        'session_id': sessionId,
        'title': title,
        'audio_path': audioPath,
        'duration_seconds': durationSeconds,
        'turn_count': turnCount,
        'audio_mode': audioMode,
        'saved_at': savedAt.millisecondsSinceEpoch,
      };

  static RecoverableSessionCheckpoint fromMap(Map<String, Object?> map) =>
      RecoverableSessionCheckpoint(
        sessionId: map['session_id']! as String,
        title: (map['title'] as String?) ?? 'Interrupted Recording',
        audioPath: map['audio_path'] as String?,
        durationSeconds: (map['duration_seconds'] as int?) ?? 0,
        turnCount: (map['turn_count'] as int?) ?? 0,
        audioMode: (map['audio_mode'] as String?) ?? 'micAndSystem',
        savedAt: DateTime.fromMillisecondsSinceEpoch(
          (map['saved_at'] as int?) ?? 0,
        ),
      );
}

/// Detected desktop AI tool (TalkBar `detect_installed_ai_tools`).
class InstalledAiTool {
  const InstalledAiTool({
    required this.id,
    required this.name,
    required this.category,
    required this.installed,
    this.detectedPath = '',
    this.mcpConfigPath = '',
    this.supportsMcp = false,
  });

  final String id;
  final String name;
  final String category;
  final bool installed;
  final String detectedPath;
  final String mcpConfigPath;
  final bool supportsMcp;
}

/// Telegram chat candidate discovered via Bot API `getUpdates`.
class TelegramChatCandidate {
  const TelegramChatCandidate({
    required this.chatId,
    required this.title,
    required this.chatType,
    this.username = '',
  });

  final String chatId;
  final String title;
  final String chatType;
  final String username;
}

/// Encrypted Phone <-> PC sync configuration (WebDAV + LAN Wi-Fi Peer Sync).
class SyncPeerConfig {
  const SyncPeerConfig({
    this.webdavEnabled = false,
    this.webdavUrl = '',
    this.webdavUsername = '',
    this.webdavPassword = '',
    this.webdavRemotePath = 'voxbar-sync.voxvault',
    this.lanServerPort = 47892,
    this.lanPeerUrl = '',
    this.lanPairingCode = '',
    this.deviceName = 'VoxBar Device',
    this.lastSyncedAt,
    this.lastSyncStatus = 'Not synced yet',
  });

  final bool webdavEnabled;
  final String webdavUrl;
  final String webdavUsername;
  final String webdavPassword;
  final String webdavRemotePath;
  final int lanServerPort;
  final String lanPeerUrl;
  final String lanPairingCode;
  final String deviceName;
  final DateTime? lastSyncedAt;
  final String lastSyncStatus;

  bool get hasCredentials =>
      webdavPassword.isNotEmpty || lanPairingCode.isNotEmpty;

  /// Returns a safe copy with passwords and pairing codes redacted.
  SyncPeerConfig redacted() => copyWith(
        webdavPassword: webdavPassword.isEmpty ? '' : '***',
        lanPairingCode: lanPairingCode.isEmpty ? '' : '***',
      );

  SyncPeerConfig copyWith({
    bool? webdavEnabled,
    String? webdavUrl,
    String? webdavUsername,
    String? webdavPassword,
    String? webdavRemotePath,
    int? lanServerPort,
    String? lanPeerUrl,
    String? lanPairingCode,
    String? deviceName,
    DateTime? lastSyncedAt,
    String? lastSyncStatus,
  }) =>
      SyncPeerConfig(
        webdavEnabled: webdavEnabled ?? this.webdavEnabled,
        webdavUrl: webdavUrl ?? this.webdavUrl,
        webdavUsername: webdavUsername ?? this.webdavUsername,
        webdavPassword: webdavPassword ?? this.webdavPassword,
        webdavRemotePath: webdavRemotePath ?? this.webdavRemotePath,
        lanServerPort: lanServerPort ?? this.lanServerPort,
        lanPeerUrl: lanPeerUrl ?? this.lanPeerUrl,
        lanPairingCode: lanPairingCode ?? this.lanPairingCode,
        deviceName: deviceName ?? this.deviceName,
        lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
        lastSyncStatus: lastSyncStatus ?? this.lastSyncStatus,
      );

  Map<String, dynamic> toJson() => {
        'webdavEnabled': webdavEnabled,
        'webdavUrl': webdavUrl,
        'webdavUsername': webdavUsername,
        'webdavRemotePath': webdavRemotePath,
        'lanServerPort': lanServerPort,
        'lanPeerUrl': lanPeerUrl,
        'lanPairingCode': lanPairingCode,
        'deviceName': deviceName,
        'lastSyncedAt': lastSyncedAt?.millisecondsSinceEpoch,
        'lastSyncStatus': lastSyncStatus,
      };

  static SyncPeerConfig fromJson(Map<String, dynamic> json) => SyncPeerConfig(
        webdavEnabled: (json['webdavEnabled'] as bool?) ?? false,
        webdavUrl: (json['webdavUrl'] as String?) ?? '',
        webdavUsername: (json['webdavUsername'] as String?) ?? '',
        webdavRemotePath:
            (json['webdavRemotePath'] as String?) ?? 'voxbar-sync.voxvault',
        lanServerPort:
            ((json['lanServerPort'] as num?)?.toInt() ?? 47892).clamp(1024, 65535),
        lanPeerUrl: (json['lanPeerUrl'] as String?) ?? '',
        lanPairingCode: (json['lanPairingCode'] as String?) ?? '',
        deviceName: (json['deviceName'] as String?) ?? 'VoxBar Device',
        lastSyncedAt: json['lastSyncedAt'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                json['lastSyncedAt']! as int,
              ),
        lastSyncStatus: (json['lastSyncStatus'] as String?) ?? 'Not synced yet',
      );
}

class SyncTransferResult {
  const SyncTransferResult({
    required this.success,
    required this.transport,
    required this.direction,
    required this.bytesTransferred,
    required this.message,
  });

  final bool success;
  final String transport;
  final String direction;
  final int bytesTransferred;
  final String message;
}

/// Global OS hotkey registration diagnostic (`app_list_hotkey_registration_failures`).
class HotkeyRegistrationStatus {
  const HotkeyRegistrationStatus({
    required this.actionId,
    required this.shortcut,
    required this.registered,
    this.errorMessage = '',
  });

  final String actionId;
  final String shortcut;
  final bool registered;
  final String errorMessage;
}

List<String> _decodeStringList(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded.map((e) => e.toString()).toList(growable: false);
    }
  } catch (_) {}
  return const [];
}
