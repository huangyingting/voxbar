import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart' show Priority, SchedulerBinding;
import 'package:path/path.dart' as p;

import '../l10n/ui_text.dart';

import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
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
import '../services/update_service.dart';
import '../services/document_ingest_service.dart';
import '../services/encrypted_sync_service.dart';
import '../services/external_connectors_service.dart';
import '../services/hardware_advisor_service.dart';
import '../services/live_transcription_service.dart';
import '../services/mcp_server_service.dart';
import '../services/meeting_detector_service.dart';
import '../services/meeting_reminder_service.dart';
import '../services/meeting_prep_service.dart';
import '../services/native_ffi_engine_service.dart';
import '../services/model_download_service.dart';
import '../services/native_platform_bridge.dart';
import '../services/vault_security_service.dart';
import '../services/voxbar_cloud_api.dart';
import '../services/zip_backup_service.dart';
import 'controllers/cloud_controller.dart';
import 'controllers/live_capture_store.dart';
import 'controllers/model_controller.dart';
import 'controllers/update_controller.dart';
import 'controllers/settings_controller.dart';
import 'controllers/subjects_controller.dart';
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
import '../services/crash_reporter.dart';
import '../services/usage_stats.dart';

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
export 'controllers/subjects_controller.dart';
export 'controllers/cloud_controller.dart';
export 'controllers/shell_controller.dart';

class AppState extends ChangeNotifier {
  AppState({
    required this.db,
    DiagnosticsService? diagnostics,
    AiRouterService? aiRouter,
    AudioCaptureService? audioCapture,
    ModelDownloadService? modelDownloader,
    LiveTranscriptionService? liveTranscription,
    HardwareAdvisorService? hardwareAdvisor,
    BrandedShareService? brandedShare,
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
    MeetingReminderService? meetingReminders,
    VoxbarCloudApi? cloudApi,
    CloudSecretStore? cloudSecrets,
    UpdateService? updateService,
  }) : diagnostics = diagnostics ?? DiagnosticsService(),
       modelDownloader = modelDownloader ?? ModelDownloadService(),
       hardwareAdvisor = hardwareAdvisor ?? HardwareAdvisorService(),
       brandedShare = brandedShare ?? BrandedShareService(),
       zipBackup = zipBackup ?? ZipBackupService(),
       meetingPrep = meetingPrep ?? MeetingPrepService(),
       meetingDetector = meetingDetector ?? MeetingDetectorService(),
       meetingReminders = meetingReminders ?? MeetingReminderService(),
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
    this.aiRouter = aiRouter ?? AiRouterService();
    this.liveTranscription =
        liveTranscription ??
        LiveTranscriptionService(
          audioCapture: this.audioCapture,
          ffiEngine: this.nativeFfi,
          modelPathResolver: _resolveInstalledLocalModelPath,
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
      deviceBenchmarkService: this.deviceBenchmarkService,
      onMessage: shell.showMessage,
      isCloudSignedIn: () => cloud.signedIn,
    );
    cloud = CloudController(
      api: cloudApi ?? VoxbarCloudApi(),
      secrets: cloudSecrets ?? _KeystoreSecrets(this.nativePlatform),
      settingsController: settingsController,
      openUrl: (url) => launchUrl(url, mode: LaunchMode.externalApplication),
    );
    settingsController.cloud = cloud;
    updates = UpdateController(
      db: db,
      settingsController: settingsController,
      openUrl: (url) => launchUrl(url, mode: LaunchMode.externalApplication),
      service: updateService,
    );
    this.aiRouter.cloud = cloud;
    // AppState stays a single Listenable for screens that observe everything;
    // focused screens listen to the controllers (or select) directly.
    shell.addListener(notifyListeners);
    settingsController.addListener(notifyListeners);
    models.addListener(notifyListeners);
    cloud.addListener(notifyListeners);
    updates.addListener(notifyListeners);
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

  /// Local models, downloads, readiness, benchmark, engines & runtimes.
  late final ModelController models;

  /// The VoxBar Cloud account (sign-in, plan, usage, upgrade).
  late final CloudController cloud;

  /// A newer release, when there is one.
  late final UpdateController updates;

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

  /// Customers, courses, projects…: linking meetings, where they stand.
  late final SubjectsController subjects = SubjectsController(this);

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
    subjects,
  ];

  /// High-frequency recording state (meters, captions, clock, playback).
  final LiveCaptureStore live = LiveCaptureStore();

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  final LocalDatabase db;
  final DiagnosticsService diagnostics;
  late final AiRouterService aiRouter;
  late final AudioCaptureService audioCapture;
  final ModelDownloadService modelDownloader;
  late final LiveTranscriptionService liveTranscription;
  final HardwareAdvisorService hardwareAdvisor;
  final BrandedShareService brandedShare;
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
  final MeetingReminderService meetingReminders;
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
    busy.value = _busyCount > 0;
  }

  /// [isBusy] as a listenable, for widgets that listen to individual
  /// controllers rather than the whole app.
  final ValueNotifier<bool> busy = ValueNotifier(false);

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
    await cloud.load();
    for (final domain in domains) {
      domain.start();
    }
    models.startIdleModelUnloading(
      isRecording: () => recording.activeLiveSessionId != null,
    );
    isInitialized = true;
    notifyListeners();

    if (!_startupTasksLaunched) {
      _startupTasksLaunched = true;
      runStartupTask(models.refreshNativeFfiEnginesAsync);
      runStartupTask(_watchNativeCrashes);
      runStartupTask(_startUsageStats);
      runStartupTask(cloud.refreshStatus);
      _statusTimer = Timer.periodic(
        const Duration(minutes: 30),
        (_) => unawaited(cloud.refreshStatus()),
      );
      runStartupTask(recording.refreshAudioDevices);
      runStartupTask(() => models.runDeviceBenchmark(silent: true));
      runStartupTask(recording.pruneExpiredSessionAudio);
      if (settings.mcpServerEnabled) {
        runStartupTask(
          () => automation.startMcpServer(port: settings.mcpServerPort),
        );
      }
      runStartupTask(() => meetings.applyRetentionPolicies(silent: true));
      runStartupTask(automation.refreshInstalledAiTools);
      runStartupTask(updates.check);
      runStartupTask(system.handlePendingQuickAction, urgent: true);
      runStartupTask(() => system.ingestSharedInboxFiles(silent: true));
      recording.initMeetingDetectorLoop();
      runStartupTask(_startMeetingReminders);
      // Catching up: transcripts recorded before a speech model was ready,
      // notes written while the cloud couldn't be reached.
      _sttWasReady = models.modelReadiness.sttReady;
      models.addListener(_onModelsChanged);
      runStartupTask(recording.transcribeWaitingRecordings);
      runStartupTask(meetings.writeWaitingCloudNotes);
      _catchUpTimer = Timer.periodic(
        const Duration(minutes: 5),
        (_) => unawaited(meetings.writeWaitingCloudNotes()),
      );
    }
  }

  bool _sttWasReady = false;
  Timer? _catchUpTimer;

  /// The opt-in usage statistics: loaded, kept in step with the setting,
  /// and sent when a week is up (checked now and every six hours).
  Future<void> _startUsageStats() async {
    final stats = UsageStats(
      File(
        p.join(
          (await getApplicationSupportDirectory()).path,
          'usage_stats.json',
        ),
      ),
    );
    await stats.load();
    if (_disposed) return;
    UsageStats.instance = _usageStats = stats;
    _syncUsageStats();
    settingsController.addListener(_syncUsageStats);
    stats.count('launches');
    await _sendUsageStats();
    _usageStatsTimer = Timer.periodic(
      const Duration(hours: 6),
      (_) => unawaited(_sendUsageStats()),
    );
  }

  Timer? _usageStatsTimer;
  Timer? _statusTimer;
  UsageStats? _usageStats;

  void _syncUsageStats() =>
      UsageStats.instance?.setEnabled(settings.shareUsageStats);

  Future<void> _sendUsageStats() async {
    await UsageStats.instance?.sendIfDue(
      baseUrl: cloud.baseUrl,
      client: cloud.api.client,
      preset: models.activeModelPresetId ?? '',
    );
  }

  /// Reads the record of a native crash that ended the last run, and has
  /// the speech engines record the next one.
  Future<void> _watchNativeCrashes() async {
    final dir = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'crash'),
    );
    await dir.create(recursive: true);
    final record = await CrashReporter.takeNativeCrash(dir.path);
    if (record != null && !_disposed) {
      system.lastRunCrash = record;
      system.notifyListeners();
    }
    await nativeFfi.probeAllEnginesAsync();
    nativeFfi.installCrashGuard(p.join(dir.path, 'native_crash.txt'));
  }

  /// A speech model became ready: transcribe what was recorded without one.
  void _onModelsChanged() {
    final ready = models.modelReadiness.sttReady;
    if (ready && !_sttWasReady) {
      unawaited(recording.transcribeWaitingRecordings());
    }
    _sttWasReady = ready;
  }

  // ---- Meeting reminders ----

  bool _reminderSyncQueued = false;
  String _reminderSignature = '';

  Future<void> _startMeetingReminders() async {
    meetingReminders.onResponse = _openMeetingReminder;
    final launch = await meetingReminders.init(chinese: isZh);
    calendar.addListener(_queueReminderSync);
    settingsController.addListener(_queueReminderSync);
    _queueReminderSync();
    if (launch != null) await _openMeetingReminder(launch);
  }

  /// Reschedules the reminders after the calendar or the settings change
  /// (once per burst of changes).
  void _queueReminderSync() {
    if (_reminderSyncQueued || _disposed) return;
    _reminderSyncQueued = true;
    scheduleMicrotask(() {
      _reminderSyncQueued = false;
      if (_disposed) return;
      final enabled = settings.meetingRemindersEnabled;
      final events = calendar.calendarEvents;
      final briefs = {
        for (final e in events)
          if (calendar.prepBriefForEvent(e.id) case final brief?)
            e.id: MeetingReminderService.briefLine(brief.summaryMarkdown),
      };
      final signature = [
        enabled,
        isZh,
        for (final e in events)
          '${e.id}/${e.startsAt.millisecondsSinceEpoch}/${e.reminderMinutes}/'
              '${e.occurrenceStatus}/${e.linkedSessionId}/${e.title}/'
              '${briefs[e.id]}',
      ].join('|');
      if (signature == _reminderSignature) return;
      _reminderSignature = signature;
      unawaited(
        meetingReminders.schedule(
          events,
          enabled: enabled,
          chinese: isZh,
          briefs: briefs,
        ),
      );
    });
  }

  Future<void> _openMeetingReminder(MeetingReminderResponse r) async {
    if (r.keepRecording) return recording.keepRecording();
    if (r.stopRecording) return recording.stopLiveSession();
    final noteId = r.noteId;
    if (noteId != null) {
      if (meetings.getSessionById(noteId) != null) shell.openNote(noteId);
      return;
    }
    final event = calendar.calendarEvents
        .where((e) => e.id == r.eventId)
        .firstOrNull;
    if (event == null) return;
    await calendar.openCalendarEventNote(event, record: r.record);
  }

  /// Whether VoxBar is on screen (set by the app's lifecycle observer).
  bool appInForeground = true;

  /// Runs [task] in the background: right away when [urgent] (a recording
  /// asked for from a widget), otherwise once the first frame is drawn and
  /// the UI is idle, so startup work doesn't compete with the first frames.
  void runStartupTask(Future<Object?> Function() task, {bool urgent = false}) {
    unawaited(
      Future<void>(() async {
        if (!urgent) await _whenIdle();
        if (_disposed) return;
        try {
          await task();
        } catch (_) {
          // Isolate non-critical background startup work.
        }
      }),
    );
  }

  /// After the next frame, at idle priority; at most ~2 s either way (no
  /// frames are drawn in the background or in tests).
  static Future<void> _whenIdle() async {
    const limit = Duration(seconds: 2);
    try {
      final binding = SchedulerBinding.instance;
      await binding.endOfFrame.timeout(limit, onTimeout: () {});
      final idle = Completer<void>();
      binding.scheduleTask(idle.complete, Priority.idle);
      await idle.future.timeout(limit, onTimeout: () {});
    } catch (_) {
      // No Flutter binding: run now.
    }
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
    _catchUpTimer?.cancel();
    _usageStatsTimer?.cancel();
    _statusTimer?.cancel();
    settingsController.removeListener(_syncUsageStats);
    final stats = _usageStats;
    if (stats != null) {
      unawaited(stats.flush());
      if (identical(UsageStats.instance, stats)) UsageStats.instance = null;
    }
    models.removeListener(_onModelsChanged);
    calendar.removeListener(_queueReminderSync);
    settingsController.removeListener(_queueReminderSync);
    shell.removeListener(notifyListeners);
    settingsController.removeListener(notifyListeners);
    models.removeListener(notifyListeners);
    cloud.removeListener(notifyListeners);
    updates.removeListener(notifyListeners);
    for (final domain in domains) {
      domain.removeListener(notifyListeners);
      domain.dispose();
    }
    live.dispose();
    models.dispose();
    cloud.dispose();
    updates.dispose();
    settingsController.dispose();
    shell.dispose();
    nativeFfi.dispose();
    audioPlayback.dispose();
    calendarSync.dispose();
    meetingReminders.dispose();
    externalConnectors.dispose();
    unawaited(encryptedSync.dispose());
    liveTranscription.dispose();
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

  void navigateTo(AppDestination destination) {
    meetings.selectedSessionId = null;
    meetings.activePrepSessionId = null;
    shell.goTo(destination);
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
    shell.openNote(sessionId);
    notifyListeners();
  }

  void openLiveSessionView() {
    if (recording.activeLiveSessionId == null) return;
    meetings.selectedSessionId = null;
    meetings.activePrepSessionId = null;
    shell.openNote(recording.activeLiveSessionId);
    notifyListeners();
  }

  // ---- Search (SQLite FTS5) ----

  Future<void> completeOnboardingTour() async {
    shell.setSetupWizardVisible(false);
    await settingsController.setOnboardingCompleted(true);
  }

  void openOnboardingTour() => shell.setSetupWizardVisible(true);

  Future<void> emptyTrash() async {
    await meetings.emptySessionTrash();
    await docs.emptyNotesTrash();
    await chat.emptyChatTrash();
    shell.showMessage(tx('Emptied the trash.'));
  }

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

/// Keeps the VoxBar Cloud refresh token in the OS keystore.
class _KeystoreSecrets implements CloudSecretStore {
  _KeystoreSecrets(this.platform);

  final NativePlatformBridge platform;

  @override
  Future<String?> read(String key) => platform.readSecureSecret(key);

  @override
  Future<void> write(String key, String value) =>
      platform.saveSecureSecret(key, value);

  @override
  Future<void> delete(String key) => platform.deleteSecureSecret(key);
}
