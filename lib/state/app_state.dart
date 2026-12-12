import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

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
import '../services/external_connectors_service.dart';
import '../services/hardware_advisor_service.dart';
import '../services/live_transcription_service.dart';
import '../services/local_runtime_service.dart';
import '../services/mcp_server_service.dart';
import '../services/meeting_detector_service.dart';
import '../services/meeting_prep_service.dart';
import '../services/native_ffi_engine_service.dart';
import '../services/model_download_service.dart';
import '../services/native_platform_bridge.dart';
import '../services/notification_delivery_service.dart';
import '../services/vault_security_service.dart';
import '../services/zip_backup_service.dart';
import 'controllers/live_capture_store.dart';
import 'controllers/model_controller.dart';
import 'controllers/settings_controller.dart';
import 'controllers/shell_controller.dart';

import 'controllers/meetings_controller.dart';
import 'controllers/workspace_domain.dart';
import 'controllers/recording_controller.dart';
import 'controllers/tasks_controller.dart';
import 'controllers/knowledge_controller.dart';
import 'controllers/docs_controller.dart';
import 'controllers/chat_controller.dart';
import 'controllers/calendar_controller.dart';
import 'controllers/dictation_controller.dart';
import 'controllers/automation_controller.dart';
import 'controllers/security_controller.dart';
import 'controllers/system_controller.dart';

export 'controllers/live_capture_store.dart';
export 'controllers/workspace_domain.dart';
export 'controllers/meetings_controller.dart';
export 'controllers/recording_controller.dart';
export 'controllers/tasks_controller.dart';
export 'controllers/knowledge_controller.dart';
export 'controllers/docs_controller.dart';
export 'controllers/chat_controller.dart';
export 'controllers/calendar_controller.dart';
export 'controllers/dictation_controller.dart';
export 'controllers/automation_controller.dart';
export 'controllers/security_controller.dart';
export 'controllers/system_controller.dart';
export 'controllers/model_controller.dart';
export 'controllers/settings_controller.dart';
export 'controllers/shell_controller.dart';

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
  }) : diagnostics = diagnostics ?? DiagnosticsService(),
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
       encryptedSync =
           encryptedSync ??
           EncryptedSyncService(
             vaultSecurity: vaultSecurity ?? const VaultSecurityService(),
           ) {
    this.audioCapture =
        audioCapture ?? AudioCaptureService(diagnostics: this.diagnostics);
    this.nativeFfi =
        nativeFfi ?? NativeFfiEngineService(diagnostics: this.diagnostics);
    this.aiRouter =
        aiRouter ??
        AiRouterService(
          ffiEngine: this.nativeFfi,
          activeLlmModelPathResolver: _resolveInstalledLocalModelPath,
        );
    this.liveTranscription =
        liveTranscription ??
        LiveTranscriptionService(
          audioCapture: this.audioCapture,
          ffiEngine: this.nativeFfi,
          activeAsrModelPathResolver: _resolveInstalledLocalModelPath,
          diagnostics: this.diagnostics,
        );
    settingsController = SettingsController(
      db: db,
      aiRouter: this.aiRouter,
      onMessage: shell.showMessage,
    );
    models = ModelController(
      db: db,
      settingsController: settingsController,
      aiRouter: this.aiRouter,
      modelDownloader: this.modelDownloader,
      nativeFfi: this.nativeFfi,
      localRuntime: this.localRuntime,
      deviceBenchmarkService: this.deviceBenchmarkService,
      onMessage: shell.showMessage,
    );
    // AppState stays a single Listenable for screens that observe everything;
    // focused screens listen to the controllers (or select) directly.
    shell.addListener(notifyListeners);
    settingsController.addListener(notifyListeners);
    models.addListener(notifyListeners);
    for (final domain in domains) {
      domain.addListener(notifyListeners);
    }
    this.mcpServer =
        mcpServer ??
        McpServerService(
          db,
          onMutated: () async {
            if (!_disposed) {
              await reloadWorkspaceFromDb();
              if (!_disposed) notifyListeners();
            }
          },
        );
  }

  String? _resolveInstalledLocalModelPath(String modelId) =>
      models.resolveInstalledLocalModelPath(modelId);

  // ---- Feature controllers ----

  /// UI/navigation state (destination, overlays, wizard, status messages).
  final ShellController shell = ShellController();

  /// Preferences + AI provider profiles.
  late final SettingsController settingsController;

  /// Workspace preferences and AI provider profiles — read by nearly every
  /// screen and domain, so they stay reachable on the composition root.
  WorkspaceSettings get settings => settingsController.settings;
  set settings(WorkspaceSettings v) => settingsController.settings = v;
  List<AiProviderProfile> get providers => settingsController.providers;
  set providers(List<AiProviderProfile> v) => settingsController.providers = v;

  /// Local models, downloads, readiness, benchmark, engines & runtimes.
  late final ModelController models;

  /// Meeting notes library: sessions, transcripts, summaries, folders, topics.
  late final MeetingsController meetings = MeetingsController(this);

  /// Live capture lifecycle, audio import, playback, recovery, live assist.
  late final RecordingController recording = RecordingController(this);

  /// Action items, decisions, questions and labels.
  late final TasksController tasks = TasksController(this);

  /// Memory cards, review inbox, people, companies, documents.
  late final KnowledgeController knowledge = KnowledgeController(this);

  /// Standalone documents and note AI commands.
  late final DocsController docs = DocsController(this);

  /// Grounded Ask-AI threads and streaming answers.
  late final ChatController chat = ChatController(this);

  /// Events, recurring series, calendar accounts, meeting prep.
  late final CalendarController calendar = CalendarController(this);

  /// Voice dictation capture and polishing.
  late final DictationController dictation = DictationController(this);

  /// Skills, workflows, briefs, exports, sharing, notifications, MCP.
  late final AutomationController automation = AutomationController(this);

  /// Vault lock, encrypted backup, sync.
  late final SecurityController security = SecurityController(this);

  /// OS integration: tray, hotkeys, quick actions, presets, diagnostics.
  late final SystemController system = SystemController(this);

  /// All workspace domain controllers.
  late final List<WorkspaceDomain> domains = [
    meetings,
    recording,
    tasks,
    knowledge,
    docs,
    chat,
    calendar,
    dictation,
    automation,
    security,
    system,
  ];

  /// High-frequency recording state (meters, captions, clock, playback).
  final LiveCaptureStore live = LiveCaptureStore();

  @override
  void notifyListeners() {
    meetings.cachedWorkspaceAnalytics = null;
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
  final MeetingDetectorService meetingDetector;
  final Uuid _uuid = const Uuid();
  Uuid get uuid => _uuid;
  bool get isZh => settings.uiLocale.toLowerCase().startsWith('zh');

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

  /// Legacy section kept in sync by [navigateTo] for older callers.
  AppSection currentSection = AppSection.home;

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
    await reloadWorkspaceFromDb();
    await models.load();
    for (final domain in domains) {
      domain.start();
    }
    isInitialized = true;
    notifyListeners();

    if (!_startupTasksLaunched) {
      _startupTasksLaunched = true;
      runStartupTask(models.refreshNativeFfiEnginesAsync);
      runStartupTask(recording.refreshAudioDevices);
      runStartupTask(models.refreshRuntimeStatuses);
      runStartupTask(() => models.runDeviceBenchmark(silent: true));
      runStartupTask(recording.pruneExpiredSessionAudio);
      if (settings.autoStartLocalRuntime) {
        runStartupTask(models.autoStartInstalledRuntimes);
      }
      if (settings.mcpServerEnabled) {
        runStartupTask(
          () => automation.startMcpServer(port: settings.mcpServerPort),
        );
      }
      runStartupTask(() => meetings.applyRetentionPolicies(silent: true));
      runStartupTask(automation.refreshInstalledAiTools);
      runStartupTask(system.handlePendingQuickAction);
      runStartupTask(() => system.ingestSharedInboxFiles(silent: true));
      recording.initMeetingDetectorLoop();
    }
  }

  void runStartupTask(Future<Object?> Function() task) {
    unawaited(
      Future<void>(() async {
        if (_disposed) return;
        try {
          await task();
        } catch (_) {
          // Isolate non-critical background startup work.
        }
      }),
    );
  }

  /// Reloads every domain from SQLite (startup, backup restore, MCP edits).
  Future<void> reloadWorkspaceFromDb() async {
    await settingsController.load();
    for (final domain in domains) {
      await domain.load();
    }
  }

  bool _disposed = false;
  bool get isDisposed => _disposed;

  @override
  void dispose() {
    _disposed = true;
    shell.removeListener(notifyListeners);
    settingsController.removeListener(notifyListeners);
    models.removeListener(notifyListeners);
    for (final domain in domains) {
      domain.removeListener(notifyListeners);
      domain.dispose();
    }
    live.dispose();
    models.dispose();
    settingsController.dispose();
    shell.dispose();
    nativeFfi.dispose();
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

  // ---- Navigation ----

  void navigateTo(AppSection section) {
    currentSection = section;
    meetings.selectedSessionId = null;
    meetings.activePrepSessionId = null;
    shell.goTo(switch (section) {
      AppSection.home || AppSection.sessions => AppDestination.notes,
      AppSection.dictation => AppDestination.dictation,
      AppSection.tasks => AppDestination.tasks,
      AppSection.calendar => AppDestination.calendar,
      AppSection.knowledge => AppDestination.memory,
      AppSection.chats => AppDestination.ask,
      AppSection.notes => AppDestination.docs,
      AppSection.workflows => AppDestination.workflows,
      AppSection.settings => AppDestination.settings,
    });
    notifyListeners();
  }

  void openSessionDetail(String sessionId) {
    final session = meetings.getSessionById(sessionId);
    if (session == null) return;
    if (session.status == SessionStatus.recording ||
        session.status == SessionStatus.paused) {
      recording.activeLiveSessionId = sessionId;
      meetings.selectedSessionId = null;
      meetings.activePrepSessionId = null;
    } else if (session.status == SessionStatus.scheduled) {
      meetings.activePrepSessionId = sessionId;
      meetings.selectedSessionId = null;
    } else {
      meetings.selectedSessionId = sessionId;
      meetings.activePrepSessionId = null;
    }
    currentSection = AppSection.sessions;
    shell.openNote(sessionId);
    notifyListeners();
  }

  void openLiveSessionView() {
    if (recording.activeLiveSessionId == null) return;
    meetings.selectedSessionId = null;
    meetings.activePrepSessionId = null;
    currentSection = AppSection.sessions;
    shell.openNote(recording.activeLiveSessionId);
    notifyListeners();
  }

  // ---- Search (SQLite FTS5) ----

  void openSearchHit(SearchHit hit) {
    meetings.searchQuery = '';
    meetings.searchHits = [];
    switch (hit.entityType) {
      case 'session':
        openSessionDetail(hit.entityId);
      case 'note':
        docs.selectedNoteId = hit.entityId;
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

  Future<void> completeOnboardingTour() async {
    shell.setSetupWizardVisible(false);
    await settingsController.setOnboardingCompleted(true);
  }

  void openOnboardingTour() => shell.setSetupWizardVisible(true);

  Future<String> defaultSubdir(String folderName) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'VoxBar', folderName));
      await dir.create(recursive: true);
      return dir.path;
    } catch (_) {
      final tmp = Directory(
        p.join(Directory.systemTemp.path, 'voxbar_$folderName'),
      );
      await tmp.create(recursive: true);
      return tmp.path;
    }
  }
}
