import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../data/app_catalogs.dart';
import '../data/local_database.dart';
import '../models/domain_models.dart';
import '../services/ai_router_service.dart';
import '../services/audio_capture_service.dart';
import '../services/audio_playback_service.dart';
import '../services/audio_transcode_service.dart';
import '../services/branded_share_service.dart';
import '../services/calendar_sync_service.dart';
import '../services/device_benchmark_service.dart';
import '../services/diagnostics_service.dart';
import '../services/document_ingest_service.dart';
import '../services/encrypted_sync_service.dart';
import '../services/export_service.dart';
import '../services/external_connectors_service.dart';
import '../services/glossary_service.dart';
import '../services/hardware_advisor_service.dart';
import '../services/live_transcription_service.dart';
import '../services/local_runtime_service.dart';
import '../services/mcp_server_service.dart';
import '../services/meeting_analytics_service.dart';
import '../services/meeting_detector_service.dart';
import '../services/meeting_prep_service.dart';
import '../services/native_ffi_engine_service.dart';
import '../services/model_download_service.dart';
import '../services/native_platform_bridge.dart';
import '../services/notification_delivery_service.dart';
import '../services/vault_security_service.dart';
import '../services/wav_waveform_service.dart';
import '../services/zip_backup_service.dart';

part 'app_state_workspace.dart';
part 'app_state_integrations.dart';
part 'app_state_sync_recovery.dart';
part 'app_state_live_coach.dart';
part 'app_state_model_readiness.dart';
part 'app_state_notepad.dart';

enum AppSection {
  home,
  sessions,
  dictation,
  tasks,
  calendar,
  knowledge,
  chats,
  notes,
  workflows,
  settings,
}

class AppState extends ChangeNotifier {
  AppState({
    required this.db,
    DiagnosticsService? diagnostics,
    AiRouterService? aiRouter,
    AudioCaptureService? audioCapture,
    ModelDownloadService? modelDownloader,
    LocalRuntimeService? localRuntime,
    LiveTranscriptionService? liveTranscription,
    HardwareAdvisorService? hardwareAdvisor,
    BrandedShareService? brandedShare,
    NotificationDeliveryService? notificationDelivery,
    ZipBackupService? zipBackup,
    McpServerService? mcpServer,
    MeetingPrepService? meetingPrep,
    DocumentIngestService? documentIngest,
    AudioPlaybackService? audioPlayback,
    AudioTranscodeService? audioTranscode,
    VaultSecurityService? vaultSecurity,
    NativePlatformBridge? nativePlatform,
    NativeFfiEngineService? nativeFfi,
    DeviceBenchmarkService? deviceBenchmarkService,
    CalendarSyncService? calendarSync,
    ExternalConnectorsService? externalConnectors,
    EncryptedSyncService? encryptedSync,
    MeetingDetectorService? meetingDetector,
  })  : diagnostics = diagnostics ?? DiagnosticsService(),
        modelDownloader = modelDownloader ?? ModelDownloadService(),
        localRuntime = localRuntime ?? LocalRuntimeService(),
        hardwareAdvisor = hardwareAdvisor ?? HardwareAdvisorService(),
        brandedShare = brandedShare ?? BrandedShareService(),
        notificationDelivery =
            notificationDelivery ?? NotificationDeliveryService(),
        zipBackup = zipBackup ?? ZipBackupService(),
        meetingPrep = meetingPrep ?? MeetingPrepService(),
        meetingDetector = meetingDetector ?? MeetingDetectorService(),
        documentIngest = documentIngest ?? const DocumentIngestService(),
        audioPlayback = audioPlayback ?? AudioPlaybackService(),
        audioTranscode = audioTranscode ?? const AudioTranscodeService(),
        vaultSecurity = vaultSecurity ?? const VaultSecurityService(),
        nativePlatform = nativePlatform ?? NativePlatformBridge(),
        deviceBenchmarkService =
            deviceBenchmarkService ?? DeviceBenchmarkService(),
        calendarSync = calendarSync ?? CalendarSyncService(),
        externalConnectors = externalConnectors ?? ExternalConnectorsService(),
        encryptedSync = encryptedSync ??
            EncryptedSyncService(
              vaultSecurity: vaultSecurity ?? const VaultSecurityService(),
            ) {
    this.audioCapture =
        audioCapture ?? AudioCaptureService(diagnostics: this.diagnostics);
    this.nativeFfi =
        nativeFfi ?? NativeFfiEngineService(diagnostics: this.diagnostics);
    this.aiRouter = aiRouter ??
        AiRouterService(
          ffiEngine: this.nativeFfi,
          activeLlmModelPathResolver: _resolveInstalledLocalModelPath,
        );
    this.liveTranscription = liveTranscription ??
        LiveTranscriptionService(
          audioCapture: this.audioCapture,
          ffiEngine: this.nativeFfi,
          activeAsrModelPathResolver: _resolveInstalledLocalModelPath,
          diagnostics: this.diagnostics,
        );
    this.mcpServer = mcpServer ??
        McpServerService(
          db,
          onMutated: () async {
            if (!_disposed) {
              await _reloadWorkspaceFromDb();
              if (!_disposed) notifyListeners();
            }
          },
        );
  }

  String? _resolveInstalledLocalModelPath(String modelId) {
    final target = modelId.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final m in localModels) {
      if (!m.isInstalled || (m.localPath ?? '').isEmpty) continue;
      if (m.id.toLowerCase() == target ||
          m.fileName.toLowerCase() == target ||
          m.name.toLowerCase() == target) {
        return m.localPath;
      }
    }
    return null;
  }

  WorkspaceAnalytics? _cachedWorkspaceAnalytics;

  void _notify() {
    notifyListeners();
  }

  @override
  void notifyListeners() {
    _cachedWorkspaceAnalytics = null;
    if (_disposed) return;
    super.notifyListeners();
  }

  final LocalDatabase db;
  final DiagnosticsService diagnostics;
  late final AiRouterService aiRouter;
  late final AudioCaptureService audioCapture;
  final ModelDownloadService modelDownloader;
  final LocalRuntimeService localRuntime;
  late final LiveTranscriptionService liveTranscription;
  final HardwareAdvisorService hardwareAdvisor;
  final BrandedShareService brandedShare;
  final NotificationDeliveryService notificationDelivery;
  final ZipBackupService zipBackup;
  late final McpServerService mcpServer;
  final MeetingPrepService meetingPrep;
  final DocumentIngestService documentIngest;
  final AudioPlaybackService audioPlayback;
  final AudioTranscodeService audioTranscode;
  final VaultSecurityService vaultSecurity;
  final NativePlatformBridge nativePlatform;
  late final NativeFfiEngineService nativeFfi;
  final DeviceBenchmarkService deviceBenchmarkService;
  final CalendarSyncService calendarSync;
  final ExternalConnectorsService externalConnectors;
  final EncryptedSyncService encryptedSync;
  final Uuid _uuid = const Uuid();

  bool isInitialized = false;
  Future<void>? _initFuture;
  int _busyCount = 0;
  bool get isBusy => _busyCount > 0;
  set isBusy(bool value) {
    if (value) {
      _busyCount++;
    } else if (_busyCount > 0) {
      _busyCount--;
    }
  }
  int _searchSeq = 0;
  bool _liveTickInFlight = false;
  bool _stoppingLiveSession = false;
  bool _autoPrepInFlight = false;
  String? statusBanner;

  // Navigation & selection
  AppSection currentSection = AppSection.home;
  String? selectedSessionId;
  String? activeLiveSessionId;
  String? activePrepSessionId;
  String? selectedChatThreadId;
  String? selectedNoteId;
  String? selectedProjectFilter;
  bool sidebarCollapsed = false;
  bool compactBarVisible = false;
  bool globalChatDrawerOpen = false;
  bool dictationOverlayVisible = false;
  bool onboardingDialogVisible = false;
  bool showSessionTrash = false;
  bool showChatTrash = false;
  bool showProjectTrash = false;
  String? selectedTopicFilter;
  String activeWorkspaceId = 'ws_default';
  String? activeLiveLayoutId;
  int lastAutoPurgedCount = 0;

  // v5 collections & state
  List<MeetingPrepRecord> meetingPreps = [];
  List<DocumentChunkRecord> documentChunks = [];
  List<CalendarAccountRecord> calendarAccounts = [];
  List<ExternalConnectorRecord> externalConnectorsList = [];
  VaultSecurityConfig vaultConfig = const VaultSecurityConfig();
  bool isVaultLocked = false;
  DateTime _lastUserActivity = DateTime.now();
  PlaybackStateSnapshot playbackState = const PlaybackStateSnapshot();
  MicSelfTestResult? lastMicSelfTest;
  NativeFfiStatusSnapshot? ffiStatusSnapshot;
  List<FfiEngineAvailability> ffiEngineStatuses = [];
  DeviceBenchmarkReport? deviceBenchmark;
  bool benchmarkRunning = false;
  bool warmingUpLocalModel = false;
  String? warmingUpModelId;
  String? lastLocalModelActivationNote;
  NativePlatformCapabilities? nativePlatformCaps;
  Map<String, HotkeyRegistrationStatus> hotkeyStatuses = {};
  bool trayConfigured = false;
  bool autoStartEnabled = false;
  StreamSubscription<PlaybackStateSnapshot>? _playbackSub;
  StreamSubscription<String>? _hotkeyEventSub;
  StreamSubscription<String>? _trayEventSub;
  Timer? _autoPrepTimer;
  Timer? _autoLockTimer;

  // v6 collections & state (Crash Recovery, AI Tools, Telegram, Encrypted Sync)
  List<RecoverableSessionCheckpoint> recoverableSessions = [];
  List<InstalledAiTool> installedAiTools = [];
  List<TelegramChatCandidate> detectedTelegramChats = [];
  SyncPeerConfig syncPeerConfig = const SyncPeerConfig();
  SyncTransferResult? lastSyncResult;
  bool lanSyncServerRunning = false;
  String? lanSyncPairingCode;
  List<String> lanSyncAddresses = [];
  int lanSyncPort = 43120;
  DateTime? _lastRecoveryCheckpointAt;

  // Parity collections (SQLite v3)
  List<WorkspaceRecord> workspaces = [];
  List<TopicRecord> topics = [];
  List<IdentityProfile> identityProfiles = [];
  List<CustomTemplate> customTemplates = [];
  List<NoteAiCommand> noteAiCommands = [];
  List<MemoryCategoryRecord> memoryCategories = [];
  List<KnowledgeRelation> knowledgeRelations = [];
  Map<String, List<TranscriptRevision>> revisionsBySession = {};
  List<SavedBrief> savedBriefs = [];
  List<CustomBriefPreset> customBriefPresets = [];
  List<LiveLayoutPreset> liveLayouts = [];
  List<ExportDestination> exportDestinations = [];
  List<ExportRule> exportRules = [];
  List<ExportHistoryEntry> exportHistory = [];
  List<ShareLinkRecord> shareLinks = [];
  List<NotificationChannel> notificationChannels = [];
  HardwareBenchmarkResult? lastHardwareBenchmark;
  bool get mcpServerRunning => mcpServer.isRunning;
  int get mcpServerPort => mcpServer.port;

  // Workspace data
  WorkspaceSettings settings = const WorkspaceSettings();
  List<AiProviderProfile> providers = [];
  List<LocalModelSpec> localModels = [];
  Map<String, ProviderProbeResult> providerProbes = {};
  Map<String, LocalRuntimeStatus> runtimeStatuses = {};
  List<OllamaRunningModel> ollamaRunningModels = [];
  int totalInstalledModelBytes = 0;
  HardwareProfile hardwareProfile = const HardwareProfile(
    platform: 'unknown',
    cpuCores: 4,
    estimatedRamGb: 8,
    tierLabel: 'Detecting...',
  );
  ModelRecommendation modelRecommendation = const ModelRecommendation(
    llmModelId: 'qwen3.5-4b',
    asrModelId: 'whisperTurbo',
    vadModelId: 'silero-vad',
    diarizerModelId: 'sortformer-4spk',
    rationale: '',
  );

  List<Project> projects = [];
  List<SessionRecord> sessions = [];
  Map<String, List<TranscriptTurn>> turnsBySession = {};
  Map<String, List<SessionSummaryVariant>> summaryVariantsBySession = {};
  Map<String, List<SessionKeyword>> keywordsBySession = {};
  List<ActionItem> actionItems = [];
  List<TaskLabel> taskLabels = [];
  List<NoteRecord> notes = [];
  List<DocumentRecord> documents = [];
  List<KnowledgeCard> knowledgeCards = [];
  List<ContactRecord> contacts = [];
  List<OrganizationRecord> organizations = [];
  List<KnowledgeSuggestion> suggestions = [];
  List<ChatThread> chatThreads = [];
  Map<String, List<ChatMessage>> messagesByThread = {};
  List<DictationEntry> dictations = [];
  List<CalendarSeries> calendarSeries = [];
  List<CalendarEventRecord> calendarEvents = [];
  List<SkillDefinition> skills = [];
  List<WorkflowRule> workflows = [];

  // Dictation live state
  bool isDictating = false;
  String activeDictationRaw = '';
  DictationStyle activeDictationStyle = DictationStyle.clean;
  DateTime? _dictationStartedAt;

  // Workflows & Briefs outputs
  String? lastBriefMarkdown;
  String? lastSkillOutput;
  String? lastSkillName;

  // Search
  String searchQuery = '';
  List<SearchHit> searchHits = [];

  // Live capture & transcription state
  Timer? _liveTimer;
  StreamSubscription<TranscriptTurn>? _turnSub;
  StreamSubscription<LivePartialTranscript>? _partialSub;
  StreamSubscription<InactivityAlert>? _inactivitySub;
  StreamSubscription<AudioChannelLevels>? _levelSub;
  double liveAudioLevel = 0.0;
  double liveMicLevel = 0.0;
  double liveSystemLevel = 0.0;
  String liveAudioEngine = 'idle';
  String livePartialText = '';
  String livePartialSpeaker = '';
  bool livePartialIsInterim = false;
  /// Scoped [ValueNotifier] for high-frequency (5 Hz) audio meters so
  /// waveforms animate smoothly without rebuilding the root app or text inputs.
  final ValueNotifier<AudioLevelsSnapshot> liveAudioLevelsNotifier =
      ValueNotifier<AudioLevelsSnapshot>(
    const AudioLevelsSnapshot(mic: 0.04, system: 0.04),
  );
  /// Scoped [ValueNotifier] for rolling live captions while the user speaks.
  final ValueNotifier<LivePartialTranscript?> livePartialNotifier =
      ValueNotifier<LivePartialTranscript?>(null);
  bool _meetingPollInFlight = false;
  bool isMicMuted = false;
  bool micStreamEnabled = true;
  bool systemStreamEnabled = true;
  List<AudioDeviceInfo> audioDevices = [];
  InactivityAlert? lastInactivityAlert;
  List<KnowledgeCard> liveMentionedCards = [];

  // ---- v7 Feature State ----
  final MeetingDetectorService meetingDetector;
  String? streamingChatThreadId;
  String? streamingChatMessageId;
  AiStreamCancelToken? _activeChatCancelToken;

  LiveCatchUpResult? liveCatchUpResult;
  bool isGeneratingLiveCatchUp = false;
  List<LiveCoachCue> liveCoachCues = [];
  bool isGeneratingLiveCoach = false;

  final Map<String, WavWaveformData> _waveformCache = {};

  List<BatchImportItem> batchImportQueue = [];
  bool isBatchImporting = false;
  bool _cancelBatchImportRequested = false;

  DetectedMeetingApp? detectedMeetingApp;
  final Set<String> _dismissedMeetingAppIds = {};
  Timer? _meetingDetectorTimer;

  static const _demoLiveScript = <(String, String)>[
    (
      'Maya Chen',
      'WASAPI loopback capture is now writing 16-bit WAV files cleanly alongside the microphone channel on Windows.'
    ),
    (
      'Alex',
      'Let us confirm that Private AI Mode blocks any non-loopback endpoint by default before we ship the beta.'
    ),
    (
      'Daniel Brooks',
      'Agreed — we decided every session defaults to Private AI Mode and stays on local Qwen3.5 4B or Ollama unless explicitly switched.'
    ),
    (
      'Maya Chen',
      'Action item for me: I will benchmark memory usage on 8 GB Android and iOS devices with Qwen3.5 2B by Friday.'
    ),
    (
      'Daniel Brooks',
      'Open question: should we also support automatic speaker rename propagation across recurring weekly series?'
    ),
  ];
  int _demoScriptCursor = 0;

  // ---- Lifecycle ----

  bool _startupTasksLaunched = false;

  Future<void> initialize() {
    if (_initFuture != null) return _initFuture!;
    final future = _performInitialize();
    _initFuture = future;
    return future.whenComplete(() {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    });
  }

  Future<void> _performInitialize() async {
    unawaited(diagnostics.initialize());
    await _reloadWorkspaceFromDb();

    hardwareProfile = aiRouter.detectHardwareProfile();
    modelRecommendation = aiRouter.recommendModels(
      hardwareProfile,
      preferredLocale: settings.uiLocale,
    );
    localModels = await modelDownloader.refreshCatalog(AppCatalogs.localModels);
    totalInstalledModelBytes =
        await modelDownloader.totalInstalledBytes(localModels);
    if (audioDevices.isEmpty) {
      audioDevices = const [
        AudioDeviceInfo(
          id: 'default_mic',
          name: 'Default Microphone',
          kind: 'mic',
          isDefault: true,
        ),
        AudioDeviceInfo(
          id: 'default_system',
          name: 'System Audio Loopback',
          kind: 'system',
          isDefault: true,
        ),
      ];
    }

    _bindLiveTranscriptionStreams();
    _initIntegrationServices();
    isInitialized = true;
    notifyListeners();

    if (!_startupTasksLaunched) {
      _startupTasksLaunched = true;
      _runStartupTask(refreshNativeFfiEnginesAsync);
      _runStartupTask(refreshAudioDevices);
      _runStartupTask(refreshRuntimeStatuses);
      _runStartupTask(() => runDeviceBenchmark(silent: true));
      _runStartupTask(pruneExpiredSessionAudio);
      if (settings.autoStartLocalRuntime) {
        _runStartupTask(autoStartInstalledRuntimes);
      }
      if (settings.mcpServerEnabled) {
        _runStartupTask(() => startMcpServer(port: settings.mcpServerPort));
      }
      _runStartupTask(() => applyRetentionPolicies(silent: true));
      _runStartupTask(refreshInstalledAiTools);
      _runStartupTask(handlePendingQuickAction);
      _runStartupTask(() => ingestSharedInboxFiles(silent: true));
      _initMeetingDetectorLoop();
    }
  }

  void _runStartupTask(Future<Object?> Function() task) {
    unawaited(Future<void>(() async {
      if (_disposed) return;
      try {
        await task();
      } catch (_) {
        // Isolate non-critical background startup work.
      }
    }));
  }

  Future<void> _reloadWorkspaceFromDb() async {
    settings = await db.loadSettings();
    providers = await db.loadProviders();
    workspaces = await db.listWorkspaces();
    topics = await db.listTopics();
    identityProfiles = await db.listIdentityProfiles();
    customTemplates = await db.listCustomTemplates();
    noteAiCommands = await db.listNoteAiCommands();
    memoryCategories = await db.listMemoryCategories();
    knowledgeRelations = await db.listKnowledgeRelations();
    final allRevs = await db.listTranscriptRevisions();
    revisionsBySession = {};
    for (final r in allRevs) {
      revisionsBySession.putIfAbsent(r.sessionId, () => []).add(r);
    }
    savedBriefs = await db.listSavedBriefs();
    customBriefPresets = await db.listCustomBriefPresets();
    liveLayouts = await db.listLiveLayouts();
    exportDestinations = await db.listExportDestinations();
    exportRules = await db.listExportRules();
    exportHistory = await db.listExportHistory();
    shareLinks = await db.listShareLinks();
    notificationChannels = await db.listNotificationChannels();
    activeWorkspaceId = settings.activeWorkspaceId.isNotEmpty
        ? settings.activeWorkspaceId
        : (workspaces.isNotEmpty ? workspaces.first.id : 'ws_default');
    activeLiveLayoutId ??=
        liveLayouts.where((l) => l.isBuiltIn).firstOrNull?.id ??
            (liveLayouts.isNotEmpty ? liveLayouts.first.id : null);

    projects = await db.listProjects();
    sessions = await db.listSessions();
    turnsBySession = await db.listAllTurnsGrouped();
    summaryVariantsBySession = {};
    keywordsBySession = {};
    for (final s in sessions) {
      final variants = await db.listSessionSummaryVariants(sessionId: s.id);
      if (variants.isNotEmpty) summaryVariantsBySession[s.id] = variants;
      final kws = await db.listSessionKeywords(sessionId: s.id);
      if (kws.isNotEmpty) keywordsBySession[s.id] = kws;
    }
    actionItems = await db.listActionItems();
    taskLabels = await db.listTaskLabels();
    notes = await db.listNotes();
    documents = await db.listDocuments();
    knowledgeCards = await db.listKnowledgeCards();
    contacts = await db.listContacts();
    organizations = await db.listOrganizations();
    suggestions = await db.listSuggestions();
    chatThreads = await db.listChatThreads();
    messagesByThread = {};
    for (final t in chatThreads) {
      messagesByThread[t.id] = await db.listChatMessages(t.id);
    }
    dictations = await db.listDictations();
    calendarSeries = await db.listCalendarSeries();
    calendarEvents = await db.listCalendarEvents();
    skills = await db.listSkills();
    workflows = await db.listWorkflows();

    // v5 tables
    meetingPreps = await db.listMeetingPreps();
    documentChunks = await db.listDocumentChunks();
    calendarAccounts = await db.listCalendarAccounts();
    externalConnectorsList = await db.listExternalConnectors();
    vaultConfig = await db.loadVaultSecurity();
    recoverableSessions = await db.listRecoverableSessions();
    final loadedSync = await db.loadSyncPeerConfig();
    final savedWebDavPass =
        await nativePlatform.readSecureSecret('voxbar_webdav_password') ?? '';
    syncPeerConfig = loadedSync.copyWith(webdavPassword: savedWebDavPass);
    if (vaultConfig.appLockEnabled && !isInitialized) {
      isVaultLocked = true;
    }

    activeDictationStyle = settings.dictationStyle;
    final visibleChats = activeChatThreads;
    if (visibleChats.isNotEmpty) {
      selectedChatThreadId = visibleChats.first.id;
    } else {
      selectedChatThreadId = null;
    }
    final active = activeNotes;
    selectedNoteId = active.isNotEmpty ? active.first.id : null;
  }

  void _bindLiveTranscriptionStreams() {
    _turnSub?.cancel();
    _partialSub?.cancel();
    _inactivitySub?.cancel();
    _levelSub?.cancel();

    _levelSub = audioCapture.channelLevels.listen((lvl) {
      liveMicLevel = lvl.micRms;
      liveSystemLevel = lvl.systemRms;
      liveAudioLevel = max(lvl.micRms, lvl.systemRms);
      if (!_disposed) {
        liveAudioLevelsNotifier.value = lvl;
      }
    });

    _partialSub = liveTranscription.partialTranscripts.listen((partial) {
      livePartialText = partial.isActive ? partial.text : '';
      livePartialSpeaker = partial.isActive ? partial.speakerLabel : '';
      livePartialIsInterim = partial.isActive && partial.isInterimResult;
      if (!_disposed) {
        livePartialNotifier.value = partial.isActive ? partial : null;
      }
    });

    _turnSub = liveTranscription.finalTurns.listen((turn) async {
      await _ingestLivePipelineTurn(turn);
    });

    _inactivitySub = liveTranscription.inactivityAlerts.listen((alert) {
      lastInactivityAlert = alert;
      if (alert.shouldAutoStop && activeLiveSessionId != null) {
        _setBanner(
          'Session auto-stopped after ${alert.silentSeconds}s of silence.',
        );
        stopLiveSession();
      } else if (alert.shouldAutoPause &&
          activeLiveSession?.status == SessionStatus.recording) {
        _setBanner(
          'Silence detected (${alert.silentSeconds}s) — session auto-paused.',
        );
        pauseOrResumeLiveSession();
      } else {
        notifyListeners();
      }
    });
  }

  Future<void> _ingestLivePipelineTurn(TranscriptTurn turn) async {
    final session = getSessionById(turn.sessionId);
    if (session == null) return;
    await db.upsertTurn(turn);
    final list = List<TranscriptTurn>.from(turnsForSession(session.id));
    list.add(turn);
    turnsBySession[session.id] = list;

    // Ensure speaker exists & update talk time
    final dur = max(1, turn.endSeconds - turn.startSeconds);
    var speakers = List<SessionSpeaker>.from(session.speakers);
    final idx = speakers.indexWhere(
      (s) => s.id == turn.speakerId || s.name == turn.speakerName,
    );
    if (idx >= 0) {
      speakers[idx] =
          speakers[idx].copyWith(talkSeconds: speakers[idx].talkSeconds + dur);
    } else {
      speakers.add(SessionSpeaker(
        id: turn.speakerId,
        name: turn.speakerName,
        colorHex: turn.channel == 'mic' ? '#D98A1C' : '#2563EB',
        talkSeconds: dur,
      ));
    }
    final beat = aiRouter.generateTimelineBeat(
      recentTurns: list,
      offsetSeconds: turn.startSeconds,
    );
    await _replaceSession(session.copyWith(
      durationSeconds: max(session.durationSeconds, turn.endSeconds),
      speakers: speakers,
      timeline: [...session.timeline, beat],
    ));

    for (final card in knowledgeCards.where((c) => c.matchesText(turn.text))) {
      if (!liveMentionedCards.any((e) => e.id == card.id)) {
        liveMentionedCards = [card, ...liveMentionedCards];
      }
    }
    unawaited(_saveRecoveryCheckpointForSession(
      getSessionById(session.id) ?? session,
    ));
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _liveTimer?.cancel();
    _autoPrepTimer?.cancel();
    _autoLockTimer?.cancel();
    _meetingDetectorTimer?.cancel();
    _activeChatCancelToken?.cancel();
    _playbackSub?.cancel();
    _hotkeyEventSub?.cancel();
    _trayEventSub?.cancel();
    _turnSub?.cancel();
    _partialSub?.cancel();
    _inactivitySub?.cancel();
    _levelSub?.cancel();
    liveAudioLevelsNotifier.dispose();
    livePartialNotifier.dispose();
    audioPlayback.dispose();
    calendarSync.dispose();
    externalConnectors.dispose();
    unawaited(encryptedSync.dispose());
    liveTranscription.dispose();
    localRuntime.dispose();
    aiRouter.dispose();
    unawaited(diagnostics.flush());
    diagnostics.dispose();
    unawaited(mcpServer.stop());
    super.dispose();
  }

  // ---- Convenience Getters ----

  String get databasePath => db.dbPath;
  PlatformAudioCapabilities get audioCapability =>
      audioCapture.capabilitiesForCurrentPlatform();

  List<NoteRecord> get activeNotes =>
      notes.where((n) => !n.isDeleted).toList();

  List<NoteRecord> get trashedNotes =>
      notes.where((n) => n.isDeleted).toList();

  List<CalendarEventRecord> get upcomingCalendarEvents {
    final cutoff = DateTime.now().subtract(const Duration(hours: 1));
    return calendarEvents.where((e) => e.endsAt.isAfter(cutoff)).toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  }

  String get liveTranscriptionBackend => liveTranscription.activeBackendLabel;

  int get openTasksCount => actionItems.where((a) => !a.isDone).length;

  void selectNote(String noteId) {
    selectedNoteId = noteId;
    notifyListeners();
  }

  ThemeMode get themeMode => switch (settings.themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  SessionRecord? getSessionById(String? id) {
    if (id == null) return null;
    for (final s in sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  SessionRecord? get activeLiveSession => getSessionById(activeLiveSessionId);

  List<TranscriptTurn> turnsForSession(String sessionId) =>
      turnsBySession[sessionId] ?? const [];

  List<ActionItem> actionItemsForSession(String sessionId) =>
      actionItems.where((a) => a.sessionId == sessionId).toList();

  List<DocumentRecord> documentsForSession(String sessionId) =>
      documents.where((d) => d.sessionId == sessionId).toList();

  List<KnowledgeSuggestion> get pendingSuggestions {
    final now = DateTime.now();
    return suggestions.where((s) {
      if (s.status == SuggestionStatus.pending) return true;
      if (s.status == SuggestionStatus.snoozed &&
          s.snoozedUntil != null &&
          s.snoozedUntil!.isBefore(now)) {
        return true;
      }
      return false;
    }).toList();
  }

  List<SessionRecord> get upcomingSessions =>
      sessions.where((s) => !s.isTrashed && s.status == SessionStatus.scheduled).toList();

  List<SessionRecord> get completedSessions =>
      sessions.where((s) => !s.isTrashed && s.status == SessionStatus.completed).toList();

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
    final id = settings.operationProviderMap[AiOperation.summary.name] ??
        'builtin-local';
    return providers.firstWhere(
      (p) => p.id == id,
      orElse: () => providers.isNotEmpty
          ? providers.first
          : AppCatalogs.defaultProviders.first,
    );
  }

  // ---- Navigation ----

  void navigateTo(AppSection section) {
    currentSection = section;
    selectedSessionId = null;
    activePrepSessionId = null;
    notifyListeners();
  }

  void openSessionDetail(String sessionId) {
    final session = getSessionById(sessionId);
    if (session == null) return;
    if (session.status == SessionStatus.recording ||
        session.status == SessionStatus.paused) {
      activeLiveSessionId = sessionId;
      selectedSessionId = null;
      activePrepSessionId = null;
    } else if (session.status == SessionStatus.scheduled) {
      activePrepSessionId = sessionId;
      selectedSessionId = null;
    } else {
      selectedSessionId = sessionId;
      activePrepSessionId = null;
    }
    currentSection = AppSection.sessions;
    notifyListeners();
  }

  void openLiveSessionView() {
    if (activeLiveSessionId == null) return;
    selectedSessionId = null;
    activePrepSessionId = null;
    currentSection = AppSection.sessions;
    notifyListeners();
  }

  void closeSessionSubView() {
    selectedSessionId = null;
    activePrepSessionId = null;
    notifyListeners();
  }

  void toggleSidebar() {
    sidebarCollapsed = !sidebarCollapsed;
    notifyListeners();
  }

  void setProjectFilter(String? projectId) {
    selectedProjectFilter = projectId;
    notifyListeners();
  }

  void clearBanner() {
    statusBanner = null;
    notifyListeners();
  }

  void _setBanner(String message) {
    statusBanner = message;
    notifyListeners();
  }

  // ---- Search (SQLite FTS5) ----

  Future<void> updateSearch(String query) async {
    final seq = ++_searchSeq;
    searchQuery = query;
    if (query.trim().isEmpty) {
      searchHits = [];
      notifyListeners();
      return;
    }
    final hits = await db.searchWorkspace(query);
    if (_disposed || seq != _searchSeq) return;
    searchHits = hits;
    notifyListeners();
  }

  void openSearchHit(SearchHit hit) {
    searchQuery = '';
    searchHits = [];
    switch (hit.entityType) {
      case 'session':
        openSessionDetail(hit.entityId);
      case 'note':
        selectedNoteId = hit.entityId;
        navigateTo(AppSection.notes);
      case 'dictation':
        navigateTo(AppSection.dictation);
      case 'calendar_event':
        navigateTo(AppSection.calendar);
      case 'action_item':
        navigateTo(AppSection.tasks);
      case 'knowledge_card':
      case 'document':
      case 'contact':
      case 'organization':
        navigateTo(AppSection.knowledge);
      default:
        navigateTo(AppSection.home);
    }
  }

  // ---- Settings, Accent, Privacy, Trusted Hosts & Backup ----

  Future<void> setThemeMode(String mode) async {
    settings = settings.copyWith(themeMode: mode);
    await db.saveSettings(settings);
    notifyListeners();
  }

  Future<void> setAccentPreset(AccentPreset preset) async {
    settings = settings.copyWith(accentPreset: preset);
    await db.saveSettings(settings);
    notifyListeners();
  }

  Future<void> addTrustedLocalHost(String host) async {
    final clean = host.trim().toLowerCase();
    if (clean.isEmpty) return;
    if (settings.trustedLocalHosts.contains(clean)) return;
    settings = settings.copyWith(
      trustedLocalHosts: [...settings.trustedLocalHosts, clean],
    );
    await db.saveSettings(settings);
    _setBanner('Added "$clean" to Trusted Local Hosts.');
  }

  Future<void> removeTrustedLocalHost(String host) async {
    settings = settings.copyWith(
      trustedLocalHosts:
          settings.trustedLocalHosts.where((h) => h != host).toList(),
    );
    await db.saveSettings(settings);
    notifyListeners();
  }

  Future<String> exportWorkspaceBackupJson() async {
    final map = await db.exportWorkspaceJson();
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  Future<void> importWorkspaceBackupJson(String rawJson) async {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        _setBanner('Invalid workspace backup JSON: expected a root object.');
        return;
      }
      await db.importWorkspaceJson(decoded);
      await _reloadWorkspaceFromDb();
      _setBanner('Workspace backup restored successfully.');
    } catch (e) {
      _setBanner('Workspace backup restore failed: $e');
    }
  }

  Future<void> refreshAudioDevices() async {
    audioDevices = await audioCapture.listDevices();
    notifyListeners();
  }

  void setCompactBarVisible(bool visible) {
    compactBarVisible = visible;
    notifyListeners();
  }

  void dismissInactivityAlert() {
    lastInactivityAlert = null;
    notifyListeners();
  }

  Future<void> cycleThemeMode() async {
    final next = switch (settings.themeMode) {
      'light' => 'dark',
      'dark' => 'light',
      _ => 'dark',
    };
    await setThemeMode(next);
  }

  Future<void> setPrivateAiMode(bool enabled) async {
    settings = settings.copyWith(privateAiMode: enabled);
    await db.saveSettings(settings);
    _setBanner(
      enabled
          ? 'Private AI Mode enabled — cloud endpoints are now blocked.'
          : 'Private AI Mode off — configured BYOK cloud providers can be selected.',
    );
  }

  Future<void> updateSettings(WorkspaceSettings updated) async {
    settings = updated;
    await db.saveSettings(settings);
    notifyListeners();
  }

  Future<void> updateOperationProvider(AiOperation op, String providerId) async {
    final map = Map<String, String>.from(settings.operationProviderMap);
    map[op.name] = providerId;
    settings = settings.copyWith(operationProviderMap: map);
    await db.saveSettings(settings);
    notifyListeners();
  }

  Future<void> updateProvider(AiProviderProfile updated) async {
    providers = [
      for (final p in providers) p.id == updated.id ? updated : p,
    ];
    await db.saveProviders(providers);
    notifyListeners();
  }

  Future<void> upsertProvider(AiProviderProfile provider) async {
    final exists = providers.any((p) => p.id == provider.id);
    if (exists) {
      providers = [
        for (final p in providers) p.id == provider.id ? provider : p,
      ];
    } else {
      providers = [...providers, provider];
    }
    await db.saveProviders(providers);
    _setBanner(
      exists
          ? 'Updated provider ${provider.name}.'
          : 'Added provider ${provider.name}.',
    );
  }

  Future<void> deleteProvider(String providerId) async {
    if (providerId == 'builtin-local') {
      _setBanner('Built-in local provider cannot be removed.');
      return;
    }
    providers = providers.where((p) => p.id != providerId).toList();
    providerProbes.remove(providerId);
    final updatedMap = Map<String, String>.from(settings.operationProviderMap);
    var mapChanged = false;
    for (final entry in updatedMap.entries.toList()) {
      if (entry.value == providerId) {
        updatedMap[entry.key] = 'builtin-local';
        mapChanged = true;
      }
    }
    if (mapChanged) {
      settings = settings.copyWith(operationProviderMap: updatedMap);
      await db.saveSettings(settings);
    }
    await db.saveProviders(providers);
    _setBanner('Removed provider $providerId.');
  }

  Future<ProviderProbeResult> probeProvider(AiProviderProfile provider) async {
    final res = await aiRouter.probeProvider(provider);
    providerProbes[provider.id] = res;
    if (provider.type == AiProviderType.ollama && res.reachable) {
      ollamaRunningModels = await aiRouter.listOllamaRunningModels(provider);
    }
    notifyListeners();
    return res;
  }

  Future<void> refreshOllamaRunningModels() async {
    final ollama = providers.where((p) => p.type == AiProviderType.ollama);
    if (ollama.isEmpty) {
      ollamaRunningModels = const [];
      notifyListeners();
      return;
    }
    ollamaRunningModels = await aiRouter.listOllamaRunningModels(ollama.first);
    notifyListeners();
  }

  Future<void> unloadOllamaModel(String modelName) async {
    final ollama = providers.where((p) => p.type == AiProviderType.ollama);
    if (ollama.isEmpty) return;
    final ok = await aiRouter.unloadOllamaModel(ollama.first, modelName);
    await refreshOllamaRunningModels();
    _setBanner(
      ok
          ? 'Unloaded Ollama model $modelName from memory.'
          : 'Failed to unload Ollama model $modelName.',
    );
  }

  // ---- Local Models & Local Inference Runtime ----

  bool isModelActive(LocalModelSpec model) => switch (model.kind) {
        LocalModelKind.llm => settings.activeLocalModelId == model.id,
        LocalModelKind.embedding => settings.activeEmbeddingModelId == model.id,
        LocalModelKind.asr => settings.activeAsrModelId == model.id,
        LocalModelKind.vad => settings.activeVadModelId == model.id,
        LocalModelKind.diarizer => settings.activeDiarizerModelId == model.id,
      };

  Future<void> downloadLocalModel(LocalModelSpec model) async {
    localModels = [
      for (final m in localModels)
        m.id == model.id
            ? m.copyWith(downloadProgress: 0.0, clearError: true)
            : m,
    ];
    notifyListeners();
    try {
      await modelDownloader.downloadModel(
        spec: model,
        huggingFaceMirror: settings.huggingFaceMirror,
        onProgress: (p) {
          localModels = [
            for (final m in localModels)
              m.id == model.id
                  ? m.copyWith(downloadProgress: p.fraction, clearError: true)
                  : m,
          ];
          notifyListeners();
        },
      );
      localModels = await modelDownloader.refreshCatalog(AppCatalogs.localModels);
      totalInstalledModelBytes =
          await modelDownloader.totalInstalledBytes(localModels);
      _setBanner('Downloaded & SHA-256 verified ${model.name}.');
    } catch (e) {
      localModels = [
        for (final m in localModels)
          m.id == model.id
              ? m.copyWith(clearProgress: true, downloadError: e.toString())
              : m,
      ];
      _setBanner('Download failed for ${model.name}: $e');
    }
  }

  void cancelModelDownload(String modelId) {
    modelDownloader.cancelDownload(modelId);
    localModels = [
      for (final m in localModels)
        m.id == modelId
            ? m.copyWith(clearProgress: true, downloadError: 'Cancelled by user')
            : m,
    ];
    notifyListeners();
  }

  Future<bool> verifyLocalModel(LocalModelSpec model) async {
    final result = await modelDownloader.verifyModel(model);
    localModels = await modelDownloader.refreshCatalog(AppCatalogs.localModels);
    totalInstalledModelBytes =
        await modelDownloader.totalInstalledBytes(localModels);
    _setBanner(
      result.verified
          ? 'SHA-256 verification passed for ${model.name}.'
          : 'Verification failed for ${model.name}: ${result.message}',
    );
    return result.verified;
  }

  Future<void> deleteLocalModel(LocalModelSpec model) async {
    try {
      await nativeFfi
          .releaseCachedModels()
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // Best-effort release so Windows releases file handles before unlink.
    }
    await modelDownloader.deleteModel(model);
    localModels = await modelDownloader.refreshCatalog(AppCatalogs.localModels);
    totalInstalledModelBytes =
        await modelDownloader.totalInstalledBytes(localModels);
    _setBanner('Removed local model ${model.name}.');
  }

  Future<void> selectActiveLocalModel(String modelId) =>
      activateLocalModel(modelId);

  Future<void> refreshRuntimeStatuses() async {
    runtimeStatuses = await localRuntime.inspectAllStatuses(settings);
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<LocalRuntimeStatus> startLocalRuntime(String role) async {
    late LocalRuntimeStatus status;
    switch (role) {
      case 'llm':
        final spec = localModels.firstWhere(
          (m) => m.id == settings.activeLocalModelId,
          orElse: () => AppCatalogs.modelById(settings.activeLocalModelId) ??
              AppCatalogs.localModels.first,
        );
        final path = await modelDownloader.resolveRuntimePath(spec);
        if (path == null) {
          _setBanner('Download ${spec.name} before starting llama-server.');
          return localRuntime.inspectRoleStatus('llm', settings);
        }
        status = await localRuntime.startLlmServer(
          settings: settings,
          model: spec,
          modelPath: path,
        );
      case 'embedding':
        final spec = localModels.firstWhere(
          (m) => m.id == settings.activeEmbeddingModelId,
          orElse: () =>
              AppCatalogs.modelById(settings.activeEmbeddingModelId) ??
              AppCatalogs.localModels
                  .firstWhere((m) => m.kind == LocalModelKind.embedding),
        );
        final path = await modelDownloader.resolveRuntimePath(spec);
        if (path == null) {
          _setBanner(
              'Download ${spec.name} before starting the BGE-M3 embedding server.');
          return localRuntime.inspectRoleStatus('embedding', settings);
        }
        status = await localRuntime.startEmbeddingServer(
          settings: settings,
          model: spec,
          modelPath: path,
        );
      case 'whisper':
        final spec = localModels.firstWhere(
          (m) => m.id == settings.activeAsrModelId,
          orElse: () =>
              AppCatalogs.modelById(settings.activeAsrModelId) ??
              AppCatalogs.localModels
                  .firstWhere((m) => m.runtimeEngine == 'whisper.cpp'),
        );
        final isLocalHttpAsr = spec.runtimeEngine == 'whisper.cpp' ||
            spec.runtimeEngine == 'crispasr';
        if (!isLocalHttpAsr) {
          _setBanner(
              '${spec.name} uses the ONNX Speech Worker — start the ONNX runtime instead.');
          return localRuntime.inspectRoleStatus('whisper', settings);
        }
        final path = await modelDownloader.resolveRuntimePath(spec);
        if (path == null) {
          final runner =
              spec.runtimeEngine == 'crispasr' ? 'crispasr' : 'whisper-server';
          _setBanner('Download ${spec.name} before starting $runner.');
          return localRuntime.inspectRoleStatus('whisper', settings);
        }
        status = await localRuntime.startWhisperServer(
          settings: settings,
          model: spec,
          modelPath: path,
        );
      case 'onnx':
        final modelsRoot = (await modelDownloader.modelsDirectory()).path;
        final asrSpec = AppCatalogs.modelById(settings.activeAsrModelId);
        final vadSpec = AppCatalogs.modelById(settings.activeVadModelId);
        final diarSpec = AppCatalogs.modelById(settings.activeDiarizerModelId);
        final asrPath = asrSpec?.runtimeEngine == 'onnx-asr'
            ? await modelDownloader.resolveRuntimePath(asrSpec!)
            : null;
        final vadPath = vadSpec != null
            ? await modelDownloader.resolveRuntimePath(vadSpec)
            : null;
        final diarPath = diarSpec != null
            ? await modelDownloader.resolveRuntimePath(diarSpec)
            : null;
        status = await localRuntime.startOnnxWorker(
          settings: settings,
          modelsDir: modelsRoot,
          asrModelPath: asrPath,
          vadModelPath: vadPath,
          diarizerModelPath: diarPath,
        );
      default:
        status = await localRuntime.inspectRoleStatus(role, settings);
    }
    runtimeStatuses = {
      ...runtimeStatuses,
      role: status,
    };
    _setBanner('Runtime [$role]: ${status.message}');
    return status;
  }

  Future<void> stopLocalRuntime(String role) async {
    await localRuntime.stopRole(role);
    await refreshRuntimeStatuses();
    _setBanner('Stopped local runtime [$role].');
  }

  Future<void> stopAllLocalRuntimes() async {
    await localRuntime.stopAll();
    await refreshRuntimeStatuses();
    _setBanner('Stopped all managed local runtimes.');
  }

  Future<void> autoStartInstalledRuntimes() async {
    if (!localRuntime.supportsProcessManagement) return;
    final llmSpec = AppCatalogs.modelById(settings.activeLocalModelId);
    if (llmSpec != null &&
        await modelDownloader.resolveRuntimePath(llmSpec) != null) {
      await startLocalRuntime('llm');
    }
    final asrSpec = AppCatalogs.modelById(settings.activeAsrModelId);
    if (asrSpec != null &&
        await modelDownloader.resolveRuntimePath(asrSpec) != null) {
      await startLocalRuntime(
        (asrSpec.runtimeEngine == 'whisper.cpp' ||
                asrSpec.runtimeEngine == 'crispasr')
            ? 'whisper'
            : 'onnx',
      );
    }
    final embSpec = AppCatalogs.modelById(settings.activeEmbeddingModelId);
    if (embSpec != null &&
        await modelDownloader.resolveRuntimePath(embSpec) != null) {
      await startLocalRuntime('embedding');
    }
  }

  // ---- Sessions Lifecycle (Prep -> Live -> Completed) ----

  Future<SessionRecord> createSession({
    required String title,
    required String templateId,
    required AudioSourceMode audioMode,
    required List<SessionSpeaker> speakers,
    String? projectId,
    String seriesName = '',
    bool privateAiOnly = true,
    bool startImmediately = true,
    String prepNotes = '',
    DateTime? scheduledFor,
  }) async {
    final now = DateTime.now();
    final session = SessionRecord(
      id: 'sess_${_uuid.v4().substring(0, 8)}',
      title: title.trim().isEmpty ? 'Untitled Session' : title.trim(),
      templateId: templateId,
      status: startImmediately ? SessionStatus.recording : SessionStatus.scheduled,
      audioMode: audioMode,
      createdAt: now,
      scheduledFor: startImmediately
          ? null
          : (scheduledFor ?? now.add(const Duration(hours: 2))),
      projectId: projectId,
      seriesName: seriesName,
      privateAiOnly: privateAiOnly,
      speakers: speakers.isEmpty
          ? [
              SessionSpeaker(
                id: 'sp1',
                name: settings.userName,
                colorHex: '#D98A1C',
                role: 'Host',
              ),
              const SessionSpeaker(
                id: 'sp2',
                name: 'Guest',
                colorHex: '#2563EB',
                role: 'Participant',
              ),
            ]
          : speakers,
      prepNotes: prepNotes,
      timeline: startImmediately
          ? [
              TimelineBeat(
                id: 'tb_0',
                offsetSeconds: 0,
                text: 'Session started (${audioMode.label}).',
              ),
            ]
          : const [],
    );

    await db.upsertSession(session);
    sessions = [session, ...sessions];
    turnsBySession[session.id] = [];

    if (startImmediately) {
      await _beginLiveCapture(session);
    } else {
      activePrepSessionId = session.id;
      selectedSessionId = null;
      currentSection = AppSection.sessions;
      notifyListeners();
    }
    return session;
  }

  Future<void> startRecordingFromPrep(String sessionId) async {
    final existing = getSessionById(sessionId);
    if (existing == null) return;
    final updated = existing.copyWith(
      status: SessionStatus.recording,
      timeline: [
        ...existing.timeline,
        TimelineBeat(
          id: 'tb_start_${existing.durationSeconds}',
          offsetSeconds: existing.durationSeconds,
          text: 'Recording started from session prep.',
        ),
      ],
    );
    await _replaceSession(updated);
    await _beginLiveCapture(updated);
  }

  Future<void> _beginLiveCapture(SessionRecord session) async {
    if (activeLiveSessionId != null && activeLiveSessionId != session.id) {
      await stopLiveSession();
    }

    isMicMuted = false;
    micStreamEnabled = session.audioMode != AudioSourceMode.systemAudio;
    systemStreamEnabled = session.audioMode != AudioSourceMode.microphone;
    lastInactivityAlert = null;
    livePartialText = '';
    livePartialSpeaker = '';
    livePartialIsInterim = false;
    livePartialNotifier.value = null;
    liveAudioLevelsNotifier.value =
        const AudioLevelsSnapshot(mic: 0.04, system: 0.04);

    diagnostics.resetSessionTelemetry(
      keepAudioLocally: settings.keepAudioLocally,
      vadSpeechThreshold: settings.vadSpeechThreshold,
      activeAsrModelId: settings.activeAsrModelId,
      sttBackendMode: settings.sttBackendMode,
    );
    diagnostics.info(
      'session',
      'Starting live capture',
      data: {
        'sessionId': session.id,
        'audioMode': session.audioMode.name,
        'micEnabled': micStreamEnabled,
        'systemEnabled': systemStreamEnabled,
        'keepAudioLocally': settings.keepAudioLocally,
        'activeAsrModelId': settings.activeAsrModelId,
        'sttBackendMode': settings.sttBackendMode,
      },
    );

    final handle = await audioCapture.startCapture(
      sessionId: session.id,
      mode: session.audioMode,
      micEnabled: micStreamEnabled,
      systemEnabled: systemStreamEnabled,
      micDeviceId: settings.selectedMicDeviceId,
      keepAudioLocally: settings.keepAudioLocally,
    );
    liveAudioEngine = handle.engine;
    activeLiveSessionId = session.id;
    activePrepSessionId = null;
    selectedSessionId = null;
    currentSection = AppSection.sessions;
    compactBarVisible = settings.compactBarAutoShow;
    liveMentionedCards = [];

    liveTranscription.start(
      sessionId: session.id,
      settings: settings,
      providers: providers,
      language: session.language.isNotEmpty
          ? session.language
          : settings.transcriptionLanguage,
      sessionPrivateOnly: session.privateAiOnly,
      translator: settings.liveTranslationEnabled &&
              settings.translationTargetLanguage.isNotEmpty
          ? (text, lang) => aiRouter.translateText(
                text: text,
                targetLanguage: lang,
                settings: settings,
                providers: providers,
              )
          : null,
    );

    final withAudio = session.copyWith(audioFilePath: handle.filePath);
    await _replaceSession(withAudio);
    unawaited(_saveRecoveryCheckpointForSession(withAudio));
    unawaited(nativePlatform.setKeepAwake(true));
    unawaited(nativePlatform.startBackgroundRecordingService(
      sessionTitle: session.title,
      includeSystemAudio: systemStreamEnabled,
    ));
    if (trayConfigured) {
      unawaited(nativePlatform.configureSystemTray(
        enabled: true,
        tooltip: 'VoxBar — Recording ${session.title}',
        isRecording: true,
      ));
    }

    _liveTimer?.cancel();
    _liveTickInFlight = false;
    _liveTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_disposed || _liveTickInFlight || _stoppingLiveSession) return;
      final live = activeLiveSession;
      if (live == null || live.status != SessionStatus.recording) return;
      _liveTickInFlight = true;
      try {
        final level = await audioCapture.readAudioLevel();
        if (_disposed || _stoppingLiveSession) return;
        final current = activeLiveSession;
        if (current == null || current.status != SessionStatus.recording) return;
        liveAudioLevel = max(level, max(liveMicLevel, liveSystemLevel));
        final nextWaveform = [...current.waveform, liveAudioLevel];
        final trimmedWave = nextWaveform.length > 64
            ? nextWaveform.sublist(nextWaveform.length - 64)
            : nextWaveform;
        final updated = current.copyWith(
          durationSeconds: current.durationSeconds + 1,
          waveform: trimmedWave,
        );
        _updateSessionInMemory(updated);
        final now = DateTime.now();
        if (_lastRecoveryCheckpointAt == null ||
            now.difference(_lastRecoveryCheckpointAt!).inSeconds >= 15) {
          _lastRecoveryCheckpointAt = now;
          unawaited(_saveRecoveryCheckpointForSession(updated));
        }
        notifyListeners();
      } catch (_) {
        // Keep timer resilient if an audio meter probe transiently fails.
      } finally {
        _liveTickInFlight = false;
      }
    });
    notifyListeners();
  }

  Future<void> toggleMicMute() async {
    isMicMuted = !isMicMuted;
    await audioCapture.setMicMuted(isMicMuted);
    notifyListeners();
  }

  Future<void> setCaptureStreamEnabled({bool? mic, bool? system}) async {
    if (mic != null) {
      micStreamEnabled = mic;
      await audioCapture.setCaptureStreamEnabled('mic', mic);
    }
    if (system != null) {
      systemStreamEnabled = system;
      await audioCapture.setCaptureStreamEnabled('system', system);
    }
    notifyListeners();
  }

  Future<void> pauseOrResumeLiveSession() async {
    final live = activeLiveSession;
    if (live == null) return;
    if (live.status == SessionStatus.recording) {
      await audioCapture.pauseCapture();
      await liveTranscription.pause();
      liveAudioLevel = 0.0;
      liveMicLevel = 0.0;
      liveSystemLevel = 0.0;
      livePartialText = '';
      livePartialSpeaker = '';
      livePartialIsInterim = false;
      livePartialNotifier.value = null;
      liveAudioLevelsNotifier.value =
          const AudioLevelsSnapshot(mic: 0.04, system: 0.04);
      await _replaceSession(live.copyWith(status: SessionStatus.paused));
    } else if (live.status == SessionStatus.paused) {
      await audioCapture.resumeCapture();
      liveTranscription.resume();
      await _replaceSession(live.copyWith(status: SessionStatus.recording));
    }
  }

  Future<void> addSessionMarker(
    String sessionId, {
    required String label,
    String kind = 'highlight',
  }) async {
    final s = getSessionById(sessionId);
    if (s == null || label.trim().isEmpty) return;
    final marker = SessionMarker(
      id: 'mk_${_uuid.v4().substring(0, 8)}',
      offsetSeconds: s.durationSeconds,
      label: label.trim(),
      kind: kind,
    );
    await _replaceSession(s.copyWith(markers: [...s.markers, marker]));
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

  /// Imports a WAV file (path or raw bytes) into a new or existing session via
  /// the TalkBar-style VAD + STT pipeline.
  Future<SessionRecord?> importAudioWavBytes({
    required Uint8List wavBytes,
    required String fileName,
    String? existingSessionId,
    String? title,
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      SessionRecord target;
      if (existingSessionId != null && getSessionById(existingSessionId) != null) {
        target = getSessionById(existingSessionId)!;
      } else {
        target = SessionRecord(
          id: 'sess_${_uuid.v4().substring(0, 8)}',
          title: (title?.trim().isNotEmpty == true)
              ? title!.trim()
              : fileName.replaceAll(RegExp(r'\.wav$', caseSensitive: false), ''),
          templateId: 'general',
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.uploadedFile,
          createdAt: DateTime.now(),
          privateAiOnly: settings.privateAiMode,
          speakers: [
            SessionSpeaker(
              id: 'sp_imported',
              name: 'Speaker 1',
              colorHex: '#2563EB',
            ),
          ],
        );
        await db.upsertSession(target);
        sessions = [target, ...sessions];
        turnsBySession[target.id] = [];
      }

      final importedTurns = await liveTranscription.importWavBytes(
        wavBytes: wavBytes,
        sessionId: target.id,
        settings: settings,
        providers: providers,
        sessionPrivateOnly: target.privateAiOnly,
      );
      final merged = [...turnsForSession(target.id), ...importedTurns];
      for (final t in importedTurns) {
        await db.upsertTurn(t);
      }
      turnsBySession[target.id] = merged;

      final totalDuration = importedTurns.isEmpty
          ? target.durationSeconds
          : importedTurns.map((t) => t.endSeconds).reduce(max);
      await _replaceSession(target.copyWith(
        durationSeconds: max(target.durationSeconds, totalDuration),
        status: SessionStatus.completed,
      ));
      await regenerateSessionSummary(target.id);
      selectedSessionId = target.id;
      currentSection = AppSection.sessions;
      _setBanner(
        'Imported ${importedTurns.length} speech segment(s) from $fileName.',
      );
      return getSessionById(target.id);
    } catch (e) {
      _setBanner('WAV import failed: $e');
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  /// Generates a TalkBar-style post-session transcript enhancement candidate
  /// (diarization + grammar cleanup) for user review before applying.
  Future<void> enhanceSessionTranscript(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    final turns = turnsForSession(sessionId);
    if (turns.isEmpty) {
      _setBanner('No transcript turns to enhance yet.');
      return;
    }
    final candidate = liveTranscription.generateEnhancementCandidate(
      turns,
      engineLabel: 'Local Whisper + 3D-Speaker Enhancement',
    );
    if (candidate == null) {
      _setBanner('Transcript is already clean — no enhancement needed.');
      return;
    }
    await _replaceSession(session.copyWith(enhancementCandidate: candidate));
    _setBanner('Transcript enhancement candidate ready for review.');
  }

  Future<void> acceptEnhancementCandidate(String sessionId) async {
    final session = getSessionById(sessionId);
    final candidate = session?.enhancementCandidate;
    if (session == null || candidate == null) return;
    for (final t in candidate.proposedTurns) {
      await db.upsertTurn(t);
    }
    turnsBySession[sessionId] = candidate.proposedTurns;
    await _replaceSession(session.copyWith(clearEnhancementCandidate: true));
    _setBanner('Applied enhanced transcript.');
  }

  Future<void> dismissEnhancementCandidate(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return;
    await _replaceSession(session.copyWith(clearEnhancementCandidate: true));
    notifyListeners();
  }

  Future<void> appendLiveTurn({
    required String speakerId,
    required String text,
  }) async {
    final live = activeLiveSession;
    if (live == null || text.trim().isEmpty) return;

    final speaker = live.speakers.firstWhere(
      (s) => s.id == speakerId,
      orElse: () => live.speakers.first,
    );
    final existingTurns = List<TranscriptTurn>.from(turnsForSession(live.id));
    final start = live.durationSeconds;
    final correctedText = GlossaryService.applyReplacements(
      text.trim(),
      settings.glossaryReplacements,
    );
    final turnDuration =
        max(4, min(25, correctedText.split(' ').length ~/ 2 + 2));
    final turn = TranscriptTurn(
      id: 'turn_${_uuid.v4().substring(0, 8)}',
      sessionId: live.id,
      speakerId: speaker.id,
      speakerName: speaker.name,
      startSeconds: start,
      endSeconds: start + turnDuration,
      text: correctedText,
    );
    await db.upsertTurn(turn);
    existingTurns.add(turn);
    turnsBySession[live.id] = existingTurns;

    // Trigger asynchronous live bilingual subtitle translation when enabled.
    if (settings.liveTranslationEnabled &&
        settings.liveTranslationTarget.trim().isNotEmpty) {
      unawaited(translateLiveTurnInBackground(live.id, turn.id));
    }

    // Update speaker talk time & rolling timeline beat.
    final updatedSpeakers = [
      for (final sp in live.speakers)
        sp.id == speaker.id
            ? sp.copyWith(talkSeconds: sp.talkSeconds + turnDuration)
            : sp,
    ];
    final beat = aiRouter.generateTimelineBeat(
      recentTurns: existingTurns,
      offsetSeconds: start,
    );
    final updatedSession = live.copyWith(
      durationSeconds: max(live.durationSeconds, start + turnDuration),
      speakers: updatedSpeakers,
      timeline: [...live.timeline, beat],
    );
    await _replaceSession(updatedSession);

    // Surface matching knowledge cards in real time.
    final matched = knowledgeCards.where((c) => c.matchesText(turn.text));
    for (final card in matched) {
      if (!liveMentionedCards.any((e) => e.id == card.id)) {
        liveMentionedCards = [card, ...liveMentionedCards];
      }
    }
    notifyListeners();
  }

  Future<void> simulateNextDemoTurn() async {
    final live = activeLiveSession;
    if (live == null) return;
    final entry = _demoLiveScript[_demoScriptCursor % _demoLiveScript.length];
    _demoScriptCursor++;
    final speaker = live.speakers.firstWhere(
      (s) => s.name.toLowerCase() == entry.$1.toLowerCase(),
      orElse: () => live.speakers[_demoScriptCursor % live.speakers.length],
    );
    await appendLiveTurn(speakerId: speaker.id, text: entry.$2);
  }

  Future<void> stopLiveSession() async {
    if (_stoppingLiveSession) return;
    final live = activeLiveSession;
    if (live == null) return;
    _stoppingLiveSession = true;
    final stopStartedAt = DateTime.now();
    final totalSw = Stopwatch()..start();
    final stepDurations = <String, int>{};
    var uiUnlockMs = 0;
    try {
      diagnostics.info(
        'stop',
        'Stop live session requested',
        data: {
          'sessionId': live.id,
          'keepAudioLocally': settings.keepAudioLocally,
          'turnsSoFar': turnsForSession(live.id).length,
        },
      );

      // 1. Unlock UI immediately so the Stop button never feels frozen.
      _liveTimer?.cancel();
      _liveTimer = null;
      liveAudioLevel = 0.0;
      liveMicLevel = 0.0;
      liveSystemLevel = 0.0;
      livePartialText = '';
      livePartialSpeaker = '';
      livePartialIsInterim = false;
      livePartialNotifier.value = null;
      liveAudioLevelsNotifier.value =
          const AudioLevelsSnapshot(mic: 0.04, system: 0.04);
      compactBarVisible = false;
      activeLiveSessionId = null;
      selectedSessionId = live.id;
      currentSection = AppSection.sessions;
      uiUnlockMs = totalSw.elapsedMilliseconds;
      stepDurations['uiUnlock'] = uiUnlockMs;
      notifyListeners();

      // 2. Stop audio capture FIRST so no new PCM frames enter the queue and
      //    the WAV file finishes writing promptly (bounded by 3.5s safety cap).
      String? savedPath;
      final audioSw = Stopwatch()..start();
      try {
        savedPath = await audioCapture
            .stopCapture()
            .timeout(const Duration(milliseconds: 3500));
      } catch (e) {
        diagnostics.warn(
          'stop',
          'audioCapture.stopCapture timed out or failed: $e',
        );
      }
      audioSw.stop();
      stepDurations['audioStop'] = audioSw.elapsedMilliseconds;

      // 3. Flush trailing VAD audio and stop STT without blocking on FFI model
      //    teardown (bounded by 3.5s outer cap).
      final sttSw = Stopwatch()..start();
      try {
        await liveTranscription
            .stop(flush: true, releaseModelsAsync: true)
            .timeout(const Duration(milliseconds: 3500));
      } catch (e) {
        diagnostics.warn(
          'stop',
          'liveTranscription.stop timed out or failed: $e',
        );
      }
      sttSw.stop();
      stepDurations['sttFlushStop'] = sttSw.elapsedMilliseconds;

      unawaited(nativePlatform.setKeepAwake(false));
      unawaited(nativePlatform.stopBackgroundRecordingService());
      if (trayConfigured) {
        unawaited(nativePlatform.configureSystemTray(
          enabled: true,
          tooltip: 'VoxBar — Ready',
          isRecording: false,
        ));
      }

      // 4. Enforce local audio retention preference and inspect retained WAV.
      final candidatePath = (savedPath ?? live.audioFilePath ?? '').trim();
      var audioRetained = false;
      String? retainedPath;
      if (candidatePath.isNotEmpty) {
        if (settings.keepAudioLocally) {
          final inspection =
              await DiagnosticsService.inspectWavFile(candidatePath);
          if (inspection.exists) {
            audioRetained = true;
            retainedPath = candidatePath;
            diagnostics.info(
              'audio',
              'Retained session WAV recording',
              data: {
                'path': candidatePath,
                'bytes': inspection.byteSize,
                'durationSec': inspection.durationSeconds.toStringAsFixed(2),
                'avgRms': inspection.avgRms.toStringAsFixed(4),
                'peakRms': inspection.peakRms.toStringAsFixed(4),
              },
            );
            diagnostics.updateTelemetry(
              (cur) => cur.copyWith(
                recordingWavPath: candidatePath,
                recordingWavBytes: inspection.byteSize,
                keepAudioLocally: true,
              ),
              immediate: true,
            );
          } else {
            diagnostics.warn(
              'audio',
              'Expected session WAV file not found after stop',
              data: {'path': candidatePath, 'error': inspection.error},
            );
          }
        } else {
          try {
            final f = File(candidatePath);
            if (await f.exists()) {
              await f.delete();
              diagnostics.info(
                'audio',
                'Deleted session WAV per keepAudioLocally=false',
                data: {'path': candidatePath},
              );
            }
          } catch (e) {
            diagnostics.warn(
              'audio',
              'Failed deleting temporary WAV file: $e',
              data: {'path': candidatePath},
            );
          }
        }
      }

      final latestSession = getSessionById(live.id) ?? live;
      final completed = latestSession.copyWith(
        status: SessionStatus.completed,
        audioFilePath: audioRetained ? retainedPath : null,
        clearAudioFilePath: !audioRetained,
        durationSeconds: max(latestSession.durationSeconds, 12),
      );
      await _replaceSession(completed);
      await clearRecoveryCheckpoint(completed.id);

      // Automatically generate summary, action items, extract keywords, run
      // knowledge scan, execute enabled session_stopped workflows, and dispatch
      // auto-exports — isolating each post-stop step so completion succeeds.
      Future<void> runStep(
        String label,
        Future<Object?> Function() step,
      ) async {
        final sw = Stopwatch()..start();
        try {
          await step();
        } catch (e) {
          diagnostics.warn('stop', 'Post-stop step "$label" failed: $e');
        }
        sw.stop();
        stepDurations[label] = sw.elapsedMilliseconds;
      }

      await runStep('summary', () => regenerateSessionSummary(completed.id));
      await runStep(
        'keywords',
        () => extractSessionKeywords(completed.id, silent: true),
      );
      await runStep('knowledgeScan', () => runKnowledgeScan(completed.id));
      await runStep(
        'workflows',
        () => runMatchingWorkflows(
          WorkflowTrigger.sessionStopped,
          session: getSessionById(completed.id),
        ),
      );
      await runStep(
        'autoExport',
        () => runAutoExportRulesForSession(completed.id),
      );

      totalSw.stop();
      final trace = StopSessionTrace(
        sessionId: completed.id,
        startedAt: stopStartedAt,
        totalMs: totalSw.elapsedMilliseconds,
        uiUnlockMs: uiUnlockMs,
        stepDurationsMs: stepDurations,
        savedAudioPath: retainedPath,
        audioRetained: audioRetained,
      );
      diagnostics.updateTelemetry(
        (cur) => cur.copyWith(lastStopTrace: trace),
        immediate: true,
      );
      diagnostics.info(
        'stop',
        'Stop live session completed',
        data: {
          'sessionId': completed.id,
          'uiUnlockMs': uiUnlockMs,
          'totalMs': totalSw.elapsedMilliseconds,
          'audioRetained': audioRetained,
          'stepsMs': stepDurations,
        },
      );

      selectedSessionId = completed.id;
      currentSection = AppSection.sessions;
      notifyListeners();
    } finally {
      _stoppingLiveSession = false;
    }
  }

  /// Inspects a session's retained WAV file on disk for troubleshooting
  /// (duration, byte size, sample rate, average and peak RMS).
  Future<WavFileInspection> inspectSessionAudio(String sessionId) async {
    final s = getSessionById(sessionId);
    final path = s?.audioFilePath;
    if (path == null || path.isEmpty) {
      return const WavFileInspection(path: '', exists: false);
    }
    return DiagnosticsService.inspectWavFile(path);
  }

  /// Re-transcribes a session's retained WAV audio using the currently selected
  /// ASR model / backend so users can compare live transcription against an
  /// offline re-run on the exact recorded audio.
  Future<int> retranscribeSessionAudio(
    String sessionId, {
    bool replaceExisting = false,
  }) async {
    final s = getSessionById(sessionId);
    if (s == null) return 0;
    final audioPath = s.audioFilePath;
    if (audioPath == null || audioPath.trim().isEmpty) {
      _setBanner('No saved WAV recording found for this session.');
      return 0;
    }
    final file = File(audioPath);
    if (!await file.exists()) {
      _setBanner('Saved WAV recording no longer exists on disk.');
      return 0;
    }

    diagnostics.info(
      'stt',
      'Re-transcribing saved session WAV',
      data: {
        'sessionId': sessionId,
        'path': audioPath,
        'replaceExisting': replaceExisting,
        'activeAsrModelId': settings.activeAsrModelId,
        'sttBackendMode': settings.sttBackendMode,
      },
    );

    final bytes = await file.readAsBytes();
    final recoveredTurns = await liveTranscription.importWavBytes(
      wavBytes: bytes,
      sessionId: sessionId,
      settings: settings,
      providers: providers,
      sessionPrivateOnly: s.privateAiOnly,
      channel: s.audioMode == AudioSourceMode.systemAudio
          ? AudioChannel.system
          : AudioChannel.mic,
    );

    final mergedTurns = replaceExisting
        ? recoveredTurns
        : <TranscriptTurn>[...turnsForSession(sessionId), ...recoveredTurns];
    if (replaceExisting) {
      await db.replaceSessionTurns(sessionId, mergedTurns);
    } else {
      for (final t in recoveredTurns) {
        await db.upsertTurn(t);
      }
    }
    turnsBySession[sessionId] = mergedTurns;
    notifyListeners();

    diagnostics.info(
      'stt',
      'Re-transcription finished',
      data: {
        'sessionId': sessionId,
        'recoveredTurns': recoveredTurns.length,
        'totalTurns': mergedTurns.length,
      },
    );
    _setBanner(
      recoveredTurns.isEmpty
          ? 'Re-transcription returned 0 speech segments — open Diagnostics to inspect RMS & STT logs.'
          : 'Re-transcribed ${recoveredTurns.length} segment(s) from saved WAV.',
    );
    return recoveredTurns.length;
  }

  /// Returns the local directory where session WAV recordings are saved.
  Future<String> getRecordingsDirectoryPath() async {
    final dir = await getApplicationSupportDirectory();
    final recDir = Directory(p.join(dir.path, 'recordings'));
    if (!await recDir.exists()) {
      await recDir.create(recursive: true);
    }
    return recDir.path;
  }

  /// Opens the recordings folder (or highlights one session's WAV file) in the
  /// OS file explorer.
  Future<bool> openRecordingsFolder({String? sessionId}) async {
    if (sessionId != null) {
      final s = getSessionById(sessionId);
      final path = s?.audioFilePath;
      if (path != null && path.isNotEmpty && await File(path).exists()) {
        return DiagnosticsService.openInFileExplorer(path);
      }
    }
    final dirPath = await getRecordingsDirectoryPath();
    return DiagnosticsService.openInFileExplorer(dirPath);
  }

  /// Opens the local rolling log directory (or highlights today's log file).
  Future<bool> openDiagnosticsLogsFolder() async {
    await diagnostics.initialize();
    final target =
        diagnostics.currentLogFilePath ?? diagnostics.logDirectoryPath;
    if (target == null || target.isEmpty) return false;
    return DiagnosticsService.openInFileExplorer(target);
  }

  /// Writes a sanitized diagnostic report to `<appSupport>/logs` and returns
  /// the saved file path.
  Future<String?> exportDiagnosticReportToFile() async {
    await diagnostics.initialize();
    final dirPath = diagnostics.logDirectoryPath;
    if (dirPath == null || dirPath.isEmpty) return null;
    try {
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final outPath = p.join(dirPath, 'voxbar-diagnostic-report-$stamp.txt');
      await File(outPath).writeAsString(
        diagnostics.buildDiagnosticReport(maxRecentLogs: 300),
      );
      diagnostics.info('diagnostics', 'Exported diagnostic report', data: {
        'path': outPath,
      });
      _setBanner('Diagnostic report saved: $outPath');
      return outPath;
    } catch (e) {
      diagnostics.warn('diagnostics', 'Failed exporting diagnostic report: $e');
      return null;
    }
  }

  /// Removes local WAV recordings older than [WorkspaceSettings.audioRetentionDays]
  /// (when retention > 0) while preserving transcripts and summaries.
  Future<int> pruneExpiredSessionAudio() async {
    final days = settings.audioRetentionDays;
    if (days <= 0) return 0;
    final cutoff = DateTime.now().subtract(Duration(days: days));
    var pruned = 0;
    for (final s in List<SessionRecord>.from(sessions)) {
      if (s.status == SessionStatus.recording) continue;
      final audioPath = s.audioFilePath;
      if (audioPath == null || audioPath.isEmpty) continue;
      if (s.createdAt.isBefore(cutoff)) {
        try {
          final f = File(audioPath);
          if (await f.exists()) {
            await f.delete();
          }
          await _replaceSession(s.copyWith(clearAudioFilePath: true));
          pruned++;
        } catch (_) {}
      }
    }
    if (pruned > 0) {
      diagnostics.info(
        'audio',
        'Pruned $pruned expired local WAV recording(s)',
        data: {'retentionDays': days},
      );
    }
    return pruned;
  }

  Future<void> updateSessionPrepNotes(String sessionId, String prepNotes) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await _replaceSession(s.copyWith(prepNotes: prepNotes));
  }

  Future<void> updateSessionLiveNotes(String sessionId, String liveNotes) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await _replaceSession(s.copyWith(liveNotes: liveNotes));
  }

  Future<void> toggleSessionPin(String sessionId) async {
    final s = getSessionById(sessionId);
    if (s == null) return;
    await _replaceSession(s.copyWith(isPinned: !s.isPinned));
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
      await _replaceSession(updated);

      // Persist cached variant keyed by (templateId, length, language).
      await _cacheSummaryVariant(
        sessionId: sessionId,
        templateId: effectiveTemplateId,
        summaryLength: effectiveLength,
        summaryLanguage: effectiveLanguage,
        summary: enrichedSummary,
      );

      // Persist extracted action items if not already present for this session.
      final existingTitles = actionItemsForSession(sessionId)
          .map((a) => a.title.toLowerCase())
          .toSet();
      for (final item in result.extractedItems) {
        if (!existingTitles.contains(item.title.toLowerCase())) {
          await db.upsertActionItem(item);
          actionItems = [item, ...actionItems];
        }
      }
      _setBanner(
        'Summary updated via ${enrichedSummary.generatedBy} ($effectiveLength / $effectiveLanguage).',
      );
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  // ---- Action Items, Kanban Board & Labels ----

  Future<void> addActionItem({
    String? sessionId,
    String? projectId,
    required ActionItemKind kind,
    required String title,
    String owner = '',
    String detail = '',
    TaskPriority priority = TaskPriority.medium,
    TaskBoardColumn boardColumn = TaskBoardColumn.todo,
    List<String> labelIds = const [],
    DateTime? dueDate,
  }) async {
    if (title.trim().isEmpty) return;
    final item = ActionItem(
      id: 'ai_${_uuid.v4().substring(0, 8)}',
      sessionId: sessionId,
      projectId: projectId,
      kind: kind,
      title: title.trim(),
      detail: detail.trim(),
      owner: owner.trim(),
      priority: priority,
      boardColumn: boardColumn,
      labelIds: labelIds,
      dueDate: dueDate,
      createdAt: DateTime.now(),
    );
    await db.upsertActionItem(item);
    actionItems = [item, ...actionItems];
    notifyListeners();
  }

  Future<void> toggleActionItemDone(ActionItem item) async {
    final nowDone = !item.isDone;
    final updated = item.copyWith(
      status: nowDone ? ActionItemStatus.done : ActionItemStatus.open,
      boardColumn: nowDone ? TaskBoardColumn.done : TaskBoardColumn.todo,
    );
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> moveActionItemColumn(
    ActionItem item,
    TaskBoardColumn column,
  ) async {
    final updated = item.copyWith(
      boardColumn: column,
      status: column == TaskBoardColumn.done
          ? ActionItemStatus.done
          : ActionItemStatus.open,
    );
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> setActionItemPriority(
    ActionItem item,
    TaskPriority priority,
  ) async {
    final updated = item.copyWith(priority: priority);
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> toggleActionItemLabel(ActionItem item, String labelId) async {
    final next = List<String>.from(item.labelIds);
    if (next.contains(labelId)) {
      next.remove(labelId);
    } else {
      next.add(labelId);
    }
    final updated = item.copyWith(labelIds: next);
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> addTaskLabel({
    required String name,
    String colorHex = '#2563EB',
  }) async {
    if (name.trim().isEmpty) return;
    final label = TaskLabel(
      id: 'lbl_${_uuid.v4().substring(0, 8)}',
      name: name.trim(),
      colorHex: colorHex,
    );
    await db.upsertTaskLabel(label);
    taskLabels = [...taskLabels, label];
    notifyListeners();
  }

  Future<void> deleteTaskLabel(String id) async {
    await db.deleteTaskLabel(id);
    taskLabels = taskLabels.where((l) => l.id != id).toList();
    notifyListeners();
  }

  Future<void> answerQuestionItem(ActionItem item, String answer) async {
    final updated = item.copyWith(
      answer: answer.trim(),
      status: answer.trim().isNotEmpty ? ActionItemStatus.done : item.status,
    );
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> deleteActionItem(String id) async {
    await db.deleteActionItem(id);
    actionItems = actionItems.where((a) => a.id != id).toList();
    notifyListeners();
  }

  // ---- Knowledge Scan & Review Inbox ----

  Future<int> runKnowledgeScan(String sessionId) async {
    final session = getSessionById(sessionId);
    if (session == null) return 0;

    final unicodeSlugRe = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
    String normalizeKey(String value) => value
        .trim()
        .toLowerCase()
        .replaceAll(unicodeSlugRe, '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');

    final existingKeys = <String>{
      ...suggestions.map((s) => s.dedupeKey),
      ...knowledgeCards.map((c) => 'memory:${normalizeKey(c.title)}'),
      ...contacts.map((c) => 'person:${normalizeKey(c.name)}'),
    };

    final candidates = aiRouter.scanForKnowledge(
      session: session,
      turns: turnsForSession(sessionId),
      existingDedupeKeys: existingKeys,
    );

    final now = DateTime.now();
    for (final c in candidates) {
      final suggestion = KnowledgeSuggestion(
        id: 'sug_${_uuid.v4().substring(0, 8)}',
        entityType: c.entityType,
        category: c.category,
        title: c.title,
        detail: c.detail,
        rationale: c.rationale,
        sourceTitle: c.sourceTitle,
        sourceSessionId: c.sourceSessionId,
        sourceQuote: c.sourceQuote,
        projectId: session.projectId,
        dedupeKey: c.dedupeKey,
        createdAt: now,
      );
      await db.upsertSuggestion(suggestion);
      suggestions = [suggestion, ...suggestions];
    }

    if (candidates.isNotEmpty) {
      _setBanner(
        'Knowledge Scan staged ${candidates.length} suggestion(s) in Review Inbox.',
      );
    } else {
      _setBanner('Knowledge Scan complete — no new duplicate-free items found.');
    }
    return candidates.length;
  }

  Future<void> approveSuggestion(
    KnowledgeSuggestion suggestion, {
    String? editedTitle,
    String? editedDetail,
  }) async {
    final title = (editedTitle ?? suggestion.title).trim();
    final detail = (editedDetail ?? suggestion.detail).trim();
    final now = DateTime.now();

    if (suggestion.entityType == SuggestionEntityType.person) {
      final contact = ContactRecord(
        id: 'ct_${_uuid.v4().substring(0, 8)}',
        name: title,
        notes: detail,
        createdAt: now,
      );
      await db.upsertContact(contact);
      contacts = [...contacts, contact]
        ..sort((a, b) => a.name.compareTo(b.name));
    } else if (suggestion.entityType == SuggestionEntityType.company) {
      final org = OrganizationRecord(
        id: 'org_${_uuid.v4().substring(0, 8)}',
        name: title,
        notes: detail,
        createdAt: now,
      );
      await db.upsertOrganization(org);
      organizations = [...organizations, org]
        ..sort((a, b) => a.name.compareTo(b.name));
    } else {
      final cjkRe = RegExp(r'[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]');
      final keywords = title
          .toLowerCase()
          .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
          .where((w) => cjkRe.hasMatch(w) ? w.length >= 2 : w.length >= 4)
          .take(5)
          .toList();
      final card = KnowledgeCard(
        id: 'kc_${_uuid.v4().substring(0, 8)}',
        title: title,
        body: detail,
        category: suggestion.category,
        keywords: keywords,
        projectId: suggestion.projectId,
        sourceSessionId: suggestion.sourceSessionId,
        sourceQuote: suggestion.sourceQuote,
        createdAt: now,
      );
      await db.upsertKnowledgeCard(card);
      knowledgeCards = [card, ...knowledgeCards];
    }

    final updated = suggestion.copyWith(
      title: title,
      detail: detail,
      status: SuggestionStatus.approved,
    );
    await db.upsertSuggestion(updated);
    suggestions = [
      for (final s in suggestions) s.id == updated.id ? updated : s,
    ];
    _setBanner('Approved "$title" into your local Knowledge base.');
  }

  Future<void> dismissSuggestion(KnowledgeSuggestion suggestion) async {
    final updated = suggestion.copyWith(status: SuggestionStatus.dismissed);
    await db.upsertSuggestion(updated);
    suggestions = [
      for (final s in suggestions) s.id == updated.id ? updated : s,
    ];
    notifyListeners();
  }

  Future<void> snoozeSuggestion(
    KnowledgeSuggestion suggestion, {
    Duration duration = const Duration(hours: 24),
  }) async {
    final updated = suggestion.copyWith(
      status: SuggestionStatus.snoozed,
      snoozedUntil: DateTime.now().add(duration),
    );
    await db.upsertSuggestion(updated);
    suggestions = [
      for (final s in suggestions) s.id == updated.id ? updated : s,
    ];
    notifyListeners();
  }

  Future<void> addKnowledgeCard({
    required String title,
    required String body,
    required KnowledgeCategory category,
    List<String> keywords = const [],
    String? projectId,
  }) async {
    final card = KnowledgeCard(
      id: 'kc_${_uuid.v4().substring(0, 8)}',
      title: title.trim(),
      body: body.trim(),
      category: category,
      keywords: keywords,
      projectId: projectId,
      createdAt: DateTime.now(),
    );
    await db.upsertKnowledgeCard(card);
    knowledgeCards = [card, ...knowledgeCards];
    notifyListeners();
  }

  Future<void> addDocument({
    required String title,
    required String content,
    String fileType = 'md',
    String? projectId,
    String? sessionId,
  }) async {
    final doc = DocumentRecord(
      id: 'doc_${_uuid.v4().substring(0, 8)}',
      title: title.trim(),
      fileType: fileType,
      content: content.trim(),
      projectId: projectId,
      sessionId: sessionId,
      createdAt: DateTime.now(),
    );
    await db.upsertDocument(doc);
    documents = [doc, ...documents];
    notifyListeners();
  }

  Future<void> addContact({
    required String name,
    String role = '',
    String company = '',
    String email = '',
    String notes = '',
  }) async {
    final contact = ContactRecord(
      id: 'ct_${_uuid.v4().substring(0, 8)}',
      name: name.trim(),
      role: role.trim(),
      company: company.trim(),
      email: email.trim(),
      notes: notes.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertContact(contact);
    contacts = [...contacts, contact]..sort((a, b) => a.name.compareTo(b.name));
    notifyListeners();
  }

  Future<void> addOrganization({
    required String name,
    String industry = '',
    String website = '',
    String notes = '',
  }) async {
    final org = OrganizationRecord(
      id: 'org_${_uuid.v4().substring(0, 8)}',
      name: name.trim(),
      industry: industry.trim(),
      website: website.trim(),
      notes: notes.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertOrganization(org);
    organizations = [...organizations, org]
      ..sort((a, b) => a.name.compareTo(b.name));
    notifyListeners();
  }

  // ---- Grounded Chat ----

  Future<ChatThread> createChatThread({
    String title = 'New Grounded Chat',
    List<String> attachedSessionIds = const [],
    List<String> attachedDocumentIds = const [],
    bool includeAllKnowledge = true,
  }) async {
    final now = DateTime.now();
    final thread = ChatThread(
      id: 'chat_${_uuid.v4().substring(0, 8)}',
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
    currentSection = AppSection.chats;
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
      id: 'msg_${_uuid.v4().substring(0, 8)}',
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
          ? sessions
              .where((s) => thread.attachedSessionIds.contains(s.id))
              .toList()
          : (isSourcesOnly || isAssistant
              ? <SessionRecord>[]
              : (thread.includeAllKnowledge ? activeSessions : <SessionRecord>[]));
      final scopedDocs = thread.attachedDocumentIds.isNotEmpty
          ? documents
              .where((d) => thread.attachedDocumentIds.contains(d.id))
              .toList()
          : (isSourcesOnly || isAssistant
              ? <DocumentRecord>[]
              : (thread.includeAllKnowledge ? documents : <DocumentRecord>[]));
      final scopedNotes = thread.attachedNoteIds.isNotEmpty
          ? activeNotes
              .where((n) => thread.attachedNoteIds.contains(n.id))
              .toList()
          : (isSourcesOnly || isAssistant
              ? <NoteRecord>[]
              : (thread.includeAllKnowledge ? activeNotes : <NoteRecord>[]));
      final scopedCards =
          (!isSourcesOnly && !isAssistant && thread.includeAllKnowledge)
              ? knowledgeCards
                  .where((c) => c.lifecycleStatus == MemoryLifecycleStatus.active)
                  .toList()
              : <KnowledgeCard>[];

      final filteredTurns = <String, List<TranscriptTurn>>{
        for (final s in scopedSessions) s.id: aiIncludedTurnsForSession(s.id),
      };

      final activeSkill = thread.activeSkillId != null
          ? skills.cast<SkillDefinition?>().firstWhere(
                (s) => s?.id == thread.activeSkillId,
                orElse: () => null,
              )
          : null;

      // Stream tokens into a live assistant bubble with cooperative cancellation.
      _activeChatCancelToken?.cancel();
      final cancelToken = AiStreamCancelToken();
      _activeChatCancelToken = cancelToken;
      final aiMsgId = 'msg_${_uuid.v4().substring(0, 8)}';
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
          if (_disposed) return;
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
            notifyListeners();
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

      final updatedTitle = (thread.title == 'New Grounded Chat' ||
              thread.title == '新建知识库对话')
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
        id: 'msg_${_uuid.v4().substring(0, 8)}',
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
        id: 'msg_${_uuid.v4().substring(0, 8)}',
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
      _setBanner('Chat reply failed: $e');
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
      await addActionItem(
        kind: ActionItemKind.task,
        title: prop.title,
        detail: prop.detail,
        owner: prop.owner,
      );
    } else if (prop.kind == 'create_note') {
      await createNote(
        title: prop.title,
        templateName: 'Blank note',
        content: prop.detail,
      );
    } else if (prop.kind == 'create_memory') {
      await addKnowledgeCard(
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
    _setBanner('Applied chat action proposal: "${prop.title}".');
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

  // ---- Voice Dictation (TalkBar Dictation parity) ----

  void setActiveDictationStyle(DictationStyle style) {
    activeDictationStyle = style;
    settings = settings.copyWith(dictationStyle: style);
    db.saveSettings(settings);
    notifyListeners();
  }

  Future<void> startDictation() async {
    if (isDictating) return;
    activeDictationRaw = '';
    _dictationStartedAt = DateTime.now();
    try {
      await audioCapture.startCapture(
        sessionId: 'dict_${_uuid.v4().substring(0, 6)}',
        mode: AudioSourceMode.microphone,
        micEnabled: true,
        systemEnabled: false,
        micDeviceId: settings.selectedMicDeviceId,
      );
      isDictating = true;
      notifyListeners();
    } catch (e) {
      isDictating = false;
      _dictationStartedAt = null;
      _setBanner('Failed to start dictation microphone: $e');
    }
  }

  void appendDictationText(String snippet) {
    if (snippet.trim().isEmpty) return;
    activeDictationRaw = activeDictationRaw.isEmpty
        ? snippet.trim()
        : '$activeDictationRaw ${snippet.trim()}';
    notifyListeners();
  }

  Future<DictationEntry?> stopAndSaveDictation({
    DictationStyle? style,
    String? rawOverride,
    String targetApp = 'VoxBar',
  }) async {
    if (isDictating) {
      await audioCapture.stopCapture();
      isDictating = false;
    }
    final raw = (rawOverride ?? activeDictationRaw).trim();
    if (raw.isEmpty) {
      notifyListeners();
      return null;
    }
    final effectiveStyle = style ?? activeDictationStyle;
    isBusy = true;
    notifyListeners();
    try {
      final polished = await aiRouter.polishDictation(
        rawText: raw,
        style: effectiveStyle,
        settings: settings,
        providers: providers,
      );
      final dur = _dictationStartedAt != null
          ? max(1, DateTime.now().difference(_dictationStartedAt!).inSeconds)
          : max(2, raw.split(RegExp(r'\s+')).length ~/ 2);
      final entry = DictationEntry(
        id: 'dict_${_uuid.v4().substring(0, 8)}',
        rawText: raw,
        polishedText: polished,
        style: effectiveStyle,
        language: settings.transcriptionLanguage,
        durationMs: dur * 1000,
        targetApp: targetApp,
        createdAt: DateTime.now(),
      );
      await db.upsertDictation(entry);
      dictations = [entry, ...dictations];
      activeDictationRaw = '';
      _dictationStartedAt = null;
      _setBanner('Dictation saved (${effectiveStyle.label}).');
      return entry;
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> repolishDictation(String id, DictationStyle style) async {
    final idx = dictations.indexWhere((d) => d.id == id);
    if (idx < 0) return;
    final entry = dictations[idx];
    isBusy = true;
    notifyListeners();
    try {
      final polished = await aiRouter.polishDictation(
        rawText: entry.rawText,
        style: style,
        settings: settings,
        providers: providers,
      );
      final updated = entry.copyWith(polishedText: polished, style: style);
      await db.upsertDictation(updated);
      dictations = [
        for (final d in dictations) d.id == updated.id ? updated : d,
      ];
      _setBanner('Re-polished dictation as ${style.label}.');
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> toggleDictationStar(String id) async {
    final idx = dictations.indexWhere((d) => d.id == id);
    if (idx < 0) return;
    final updated = dictations[idx].copyWith(isStarred: !dictations[idx].isStarred);
    await db.upsertDictation(updated);
    dictations = [
      for (final d in dictations) d.id == updated.id ? updated : d,
    ];
    notifyListeners();
  }

  Future<void> deleteDictation(String id) async {
    await db.deleteDictation(id);
    dictations = dictations.where((d) => d.id != id).toList();
    notifyListeners();
  }

  Future<NoteRecord?> sendDictationToNote(String id) async {
    final entry = dictations.cast<DictationEntry?>().firstWhere(
          (d) => d?.id == id,
          orElse: () => null,
        );
    if (entry == null) return null;
    return createNote(
      title: 'Dictation · ${entry.style.label}',
      templateName: 'Blank note',
      content: entry.displayText,
    );
  }

  // ---- Calendar, Series & ICS Import/Export ----

  Future<CalendarEventRecord> addCalendarEvent({
    required String title,
    required DateTime startsAt,
    required DateTime endsAt,
    String? seriesId,
    String? projectId,
    String location = '',
    String meetingUrl = '',
    List<String> attendees = const [],
    String notes = '',
  }) async {
    final ev = CalendarEventRecord(
      id: 'cal_${_uuid.v4().substring(0, 8)}',
      seriesId: seriesId,
      projectId: projectId,
      title: title.trim(),
      startsAt: startsAt,
      endsAt: endsAt.isAfter(startsAt)
          ? endsAt
          : startsAt.add(const Duration(minutes: 45)),
      location: location.trim(),
      meetingUrl: meetingUrl.trim(),
      attendees: attendees,
      notes: notes.trim(),
      createdAt: DateTime.now(),
    );
    await db.upsertCalendarEvent(ev);
    calendarEvents = [...calendarEvents, ev]
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
    notifyListeners();
    return ev;
  }

  Future<void> deleteCalendarEvent(String id) async {
    await db.deleteCalendarEvent(id);
    calendarEvents = calendarEvents.where((e) => e.id != id).toList();
    notifyListeners();
  }

  Future<CalendarSeries> addCalendarSeries({
    required String name,
    String cadence = 'Weekly',
    String defaultTemplateId = 'weekly_sync',
    String? projectId,
    List<String> defaultAttendees = const [],
  }) async {
    final series = CalendarSeries(
      id: 'ser_${_uuid.v4().substring(0, 8)}',
      name: name.trim(),
      cadence: cadence,
      defaultTemplateId: defaultTemplateId,
      projectId: projectId,
      defaultAttendees: defaultAttendees,
      createdAt: DateTime.now(),
    );
    await db.upsertCalendarSeries(series);
    calendarSeries = [...calendarSeries, series];
    notifyListeners();
    return series;
  }

  Future<int> importIcsContent(String icsText) async {
    final parsed = ExportService.parseIcsEvents(icsText);
    for (final ev in parsed) {
      await db.upsertCalendarEvent(ev);
    }
    calendarEvents = await db.listCalendarEvents();
    _setBanner('Imported ${parsed.length} calendar event(s) from ICS.');
    return parsed.length;
  }

  String exportCalendarIcs() =>
      ExportService.exportCalendarToIcs(calendarEvents);

  Future<SessionRecord?> startSessionFromCalendarEvent(
    String eventId, {
    bool startImmediately = true,
  }) async {
    final ev = calendarEvents.cast<CalendarEventRecord?>().firstWhere(
          (e) => e?.id == eventId,
          orElse: () => null,
        );
    if (ev == null) return null;
    final series = ev.seriesId != null
        ? calendarSeries.cast<CalendarSeries?>().firstWhere(
              (s) => s?.id == ev.seriesId,
              orElse: () => null,
            )
        : null;
    final speakers = <SessionSpeaker>[
      SessionSpeaker(
        id: 'sp_me',
        name: settings.userName,
        colorHex: '#D98A1C',
        role: 'Host',
      ),
      for (var i = 0; i < ev.attendees.length; i++)
        SessionSpeaker(
          id: 'sp_att_$i',
          name: ev.attendees[i],
          colorHex: i.isEven ? '#2563EB' : '#16A34A',
          role: 'Attendee',
        ),
    ];
    final session = await createSession(
      title: ev.title,
      templateId: series?.defaultTemplateId ?? 'general',
      audioMode: AudioSourceMode.micAndSystem,
      speakers: speakers,
      projectId: ev.projectId ?? series?.projectId,
      seriesName: series?.name ?? '',
      privateAiOnly: settings.privateAiMode,
      startImmediately: startImmediately,
      prepNotes: ev.notes,
      scheduledFor: ev.startsAt,
    );
    final linked = ev.copyWith(linkedSessionId: session.id);
    await db.upsertCalendarEvent(linked);
    calendarEvents = [
      for (final e in calendarEvents) e.id == linked.id ? linked : e,
    ];
    notifyListeners();
    return session;
  }

  // ---- Skills, Workflows & Briefs ----

  Future<SkillDefinition> saveSkill({
    String? id,
    required String name,
    required String description,
    required String promptTemplate,
    String category = 'Custom',
  }) async {
    final skill = SkillDefinition(
      id: id ?? 'skill_${_uuid.v4().substring(0, 8)}',
      name: name.trim(),
      description: description.trim(),
      promptTemplate: promptTemplate.trim(),
      category: category,
      isBuiltIn: false,
      createdAt: DateTime.now(),
    );
    await db.upsertSkill(skill);
    skills = [
      skill,
      ...skills.where((s) => s.id != skill.id),
    ];
    notifyListeners();
    return skill;
  }

  Future<void> deleteSkill(String id) async {
    await db.deleteSkill(id);
    skills = skills.where((s) => s.id != id).toList();
    notifyListeners();
  }

  Future<String> runSkillOnSession(String skillId, String sessionId) async {
    final skill =
        skills.where((s) => s.id == skillId).firstOrNull ?? skills.firstOrNull;
    if (skill == null) {
      _setBanner('No skills configured.');
      return '';
    }
    final session = getSessionById(sessionId);
    final turns = session != null ? turnsForSession(session.id) : <TranscriptTurn>[];
    final contextText = [
      if (session != null) 'Session: ${session.title}',
      if (session?.summary != null) 'Summary: ${session!.summary!.overview}',
      ...turns.map((t) => '${t.speakerName}: ${t.text}'),
    ].join('\n');
    return runSkillOnText(skill.id, contextText);
  }

  Future<String> runSkillOnText(String skillId, String text) async {
    final skill =
        skills.where((s) => s.id == skillId).firstOrNull ?? skills.firstOrNull;
    if (skill == null) {
      _setBanner('No skills configured.');
      return '';
    }
    isBusy = true;
    notifyListeners();
    try {
      final out = await aiRouter.runSkill(
        skill: skill,
        contextText: text,
        settings: settings,
        providers: providers,
      );
      lastSkillOutput = out;
      lastSkillName = skill.name;
      _setBanner('Ran skill "${skill.name}".');
      return out;
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
      return e.toString();
    } catch (e) {
      _setBanner('Skill "${skill.name}" failed: $e');
      return 'Skill failed: $e';
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<WorkflowRule> saveWorkflow({
    String? id,
    required String name,
    required WorkflowTrigger trigger,
    String? skillId,
    bool enabled = true,
    bool autoSaveNote = false,
    bool autoScanKnowledge = true,
  }) async {
    final rule = WorkflowRule(
      id: id ?? 'wf_${_uuid.v4().substring(0, 8)}',
      name: name.trim(),
      trigger: trigger,
      skillId: skillId,
      enabled: enabled,
      autoSaveNote: autoSaveNote,
      autoScanKnowledge: autoScanKnowledge,
      createdAt: DateTime.now(),
    );
    await db.upsertWorkflow(rule);
    workflows = [
      rule,
      ...workflows.where((w) => w.id != rule.id),
    ];
    notifyListeners();
    return rule;
  }

  Future<void> toggleWorkflowEnabled(String id) async {
    final idx = workflows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    final updated = workflows[idx].copyWith(enabled: !workflows[idx].enabled);
    await db.upsertWorkflow(updated);
    workflows = [
      for (final w in workflows) w.id == updated.id ? updated : w,
    ];
    notifyListeners();
  }

  Future<void> deleteWorkflow(String id) async {
    await db.deleteWorkflow(id);
    workflows = workflows.where((w) => w.id != id).toList();
    notifyListeners();
  }

  Future<int> runMatchingWorkflows(
    WorkflowTrigger trigger, {
    SessionRecord? session,
  }) async {
    final matching =
        workflows.where((w) => w.enabled && w.trigger == trigger).toList();
    var executed = 0;
    for (final wf in matching) {
      String? output;
      if (wf.skillId != null && session != null) {
        output = await runSkillOnSession(wf.skillId!, session.id);
      }
      if (wf.autoSaveNote && output != null && output.isNotEmpty) {
        await createNote(
          title: '${wf.name}: ${session?.title ?? "Workspace"}',
          templateName: 'Blank note',
          content: output,
          projectId: session?.projectId,
        );
      }
      final updated = wf.copyWith(
        runCount: wf.runCount + 1,
        lastRunAt: DateTime.now(),
      );
      await db.upsertWorkflow(updated);
      workflows = [
        for (final w in workflows) w.id == updated.id ? updated : w,
      ];
      executed++;
    }
    notifyListeners();
    return executed;
  }

  Future<String> generateWorkspaceBrief(
    String presetId, {
    bool saveAsNote = false,
  }) async {
    final preset = AppCatalogs.briefPresets.firstWhere(
      (b) => b.id == presetId,
      orElse: () => AppCatalogs.briefPresets.first,
    );
    isBusy = true;
    notifyListeners();
    try {
      final brief = await aiRouter.generateBrief(
        preset: preset,
        sessions: sessions,
        actionItems: actionItems,
        calendarEvents: upcomingCalendarEvents,
        knowledgeCards: knowledgeCards,
        settings: settings,
        providers: providers,
      );
      lastBriefMarkdown = brief;
      if (saveAsNote) {
        await createNote(
          title: preset.name,
          templateName: 'Blank note',
          content: brief,
        );
      } else {
        _setBanner('Generated "${preset.name}".');
      }
      return brief;
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
      return e.toString();
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  // ---- Notes ----

  Future<NoteRecord> createNote({
    String title = 'Untitled Note',
    String templateName = 'Blank note',
    String content = '',
    String? projectId,
  }) async {
    final now = DateTime.now();
    final initialBody = content.isNotEmpty
        ? content
        : _noteTemplateStarter(templateName);
    final note = NoteRecord(
      id: 'note_${_uuid.v4().substring(0, 8)}',
      title: title,
      content: initialBody,
      projectId: projectId,
      templateName: templateName,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertNote(note);
    notes = [note, ...notes];
    selectedNoteId = note.id;
    currentSection = AppSection.notes;
    notifyListeners();
    return note;
  }

  Future<void> saveNote(NoteRecord updated) async {
    final stamped = updated.copyWith(updatedAt: DateTime.now());
    await db.upsertNote(stamped);
    notes = [
      stamped,
      ...notes.where((n) => n.id != stamped.id),
    ];
    notifyListeners();
  }

  Future<void> deleteNote(String id, {bool permanent = false}) async {
    final idx = notes.indexWhere((n) => n.id == id);
    if (idx < 0) return;
    if (permanent || notes[idx].isDeleted) {
      await db.deleteNote(id);
      notes = notes.where((n) => n.id != id).toList();
    } else {
      final trashed = notes[idx].copyWith(
        isDeleted: true,
        deletedAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await db.upsertNote(trashed);
      notes = [
        for (final n in notes) n.id == trashed.id ? trashed : n,
      ];
    }
    if (selectedNoteId == id) {
      final active = activeNotes;
      selectedNoteId = active.isNotEmpty ? active.first.id : null;
    }
    notifyListeners();
  }

  Future<void> restoreNote(String id) async {
    final idx = notes.indexWhere((n) => n.id == id);
    if (idx < 0) return;
    final restored = notes[idx].copyWith(
      isDeleted: false,
      clearDeletedAt: true,
      updatedAt: DateTime.now(),
    );
    await db.upsertNote(restored);
    notes = [
      for (final n in notes) n.id == restored.id ? restored : n,
    ];
    selectedNoteId = restored.id;
    _setBanner('Restored "${restored.title}" from Trash.');
  }

  Future<void> emptyNotesTrash() async {
    for (final n in trashedNotes) {
      await db.deleteNote(n.id);
    }
    notes = notes.where((n) => !n.isDeleted).toList();
    _setBanner('Emptied Notes trash.');
  }

  Future<void> toggleNotePin(String id) async {
    final idx = notes.indexWhere((n) => n.id == id);
    if (idx < 0) return;
    final updated = notes[idx].copyWith(
      isPinned: !notes[idx].isPinned,
      updatedAt: DateTime.now(),
    );
    await db.upsertNote(updated);
    notes = [
      for (final n in notes) n.id == updated.id ? updated : n,
    ];
    notifyListeners();
  }

  Future<NoteRecord> addVoiceMemoNote({
    required String title,
    required String transcript,
    int durationSeconds = 15,
    String audioPath = '',
  }) async {
    final now = DateTime.now();
    final note = NoteRecord(
      id: 'note_${_uuid.v4().substring(0, 8)}',
      title: title.trim().isEmpty ? 'Voice Memo' : title.trim(),
      content: transcript.trim(),
      templateName: 'Voice memo',
      isVoiceMemo: true,
      audioPath: audioPath,
      audioDurationSeconds: durationSeconds,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertNote(note);
    notes = [note, ...notes];
    selectedNoteId = note.id;
    currentSection = AppSection.notes;
    notifyListeners();
    return note;
  }

  Future<String?> runNotesAi(
    String noteId,
    NotesAiAction action, {
    String targetLanguage = 'Spanish',
    bool replaceContent = true,
  }) async {
    final idx = notes.indexWhere((n) => n.id == noteId);
    if (idx < 0) return null;
    final note = notes[idx];
    isBusy = true;
    notifyListeners();
    try {
      final result = await aiRouter.runNotesAiAction(
        action: action,
        noteTitle: note.title,
        noteContent: note.content,
        settings: settings,
        providers: providers,
        targetLanguage: targetLanguage,
      );
      if (replaceContent) {
        final updated = note.copyWith(
          content: result,
          updatedAt: DateTime.now(),
        );
        await db.upsertNote(updated);
        notes = [
          for (final n in notes) n.id == updated.id ? updated : n,
        ];
      }
      _setBanner('Notes AI (${action.label}) completed.');
      return result;
    } on PrivateAiBlockedException catch (e) {
      _setBanner(e.toString());
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  String _noteTemplateStarter(String template) => switch (template) {
        'Discovery call' =>
          '## Context\n-\n\n## Pain Points\n-\n\n## Next Steps\n- [ ] ',
        'Decision record' =>
          '## Decision\n\n## Options Considered\n1.\n2.\n\n## Trade-offs\n-',
        'Retrospective' =>
          '## What went well\n-\n\n## What to improve\n-\n\n## Commitments\n- [ ] ',
        'Weekly review' =>
          '## Wins\n-\n\n## Priorities next week\n- [ ] ',
        'Architecture brief' =>
          '## Goals\n-\n\n## Constraints\n-\n\n## Components\n-',
        _ => '',
      };

  // ---- Internal helpers ----

  void _updateSessionInMemory(SessionRecord updated) {
    sessions = [
      for (final s in sessions) s.id == updated.id ? updated : s,
    ];
  }

  Future<void> _replaceSession(SessionRecord updated) async {
    await db.upsertSession(updated);
    _updateSessionInMemory(updated);
    notifyListeners();
  }
}
