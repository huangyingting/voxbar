import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../data/local_database.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/audio_capture_service.dart';
import '../../services/audio_playback_service.dart';
import '../../services/audio_transcode_service.dart';
import '../../services/branded_share_service.dart';
import '../../services/calendar_sync_service.dart';
import '../../services/device_benchmark_service.dart';
import '../../services/diagnostics_service.dart';
import '../../services/document_ingest_service.dart';
import '../../services/encrypted_sync_service.dart';
import '../../services/external_connectors_service.dart';
import '../../services/hardware_advisor_service.dart';
import '../../services/live_transcription_service.dart';
import '../../services/local_runtime_service.dart';
import '../../services/mcp_server_service.dart';
import '../../services/meeting_detector_service.dart';
import '../../services/meeting_prep_service.dart';
import '../../services/model_download_service.dart';
import '../../services/native_ffi_engine_service.dart';
import '../../services/native_platform_bridge.dart';
import '../../services/notification_delivery_service.dart';
import '../../services/vault_security_service.dart';
import '../../services/zip_backup_service.dart';
import '../app_state.dart';

/// Base class for workspace domain controllers (meetings, recording, tasks,
/// knowledge, docs, chat, calendar, dictation, automation, security, system).
///
/// Each controller owns its domain's state and operations and notifies its
/// own listeners; [AppState] (the composition root) forwards those
/// notifications for screens that observe the whole app. Services and
/// sibling domains are reached through the getters below, so cross-domain
/// dependencies are explicit (`meetings.sessions`, `tasks.actionItems`).
abstract class WorkspaceDomain extends ChangeNotifier {
  WorkspaceDomain(this.app);

  /// Composition root: services, shared preferences, sibling domains.
  final AppState app;

  // ---- Services ----
  LocalDatabase get db => app.db;
  DiagnosticsService get diagnostics => app.diagnostics;
  AiRouterService get aiRouter => app.aiRouter;
  AudioCaptureService get audioCapture => app.audioCapture;
  ModelDownloadService get modelDownloader => app.modelDownloader;
  LocalRuntimeService get localRuntime => app.localRuntime;
  LiveTranscriptionService get liveTranscription => app.liveTranscription;
  HardwareAdvisorService get hardwareAdvisor => app.hardwareAdvisor;
  BrandedShareService get brandedShare => app.brandedShare;
  NotificationDeliveryService get notificationDelivery =>
      app.notificationDelivery;
  ZipBackupService get zipBackup => app.zipBackup;
  McpServerService get mcpServer => app.mcpServer;
  MeetingPrepService get meetingPrep => app.meetingPrep;
  DocumentIngestService get documentIngest => app.documentIngest;
  AudioPlaybackService get audioPlayback => app.audioPlayback;
  AudioTranscodeService get audioTranscode => app.audioTranscode;
  VaultSecurityService get vaultSecurity => app.vaultSecurity;
  NativePlatformBridge get nativePlatform => app.nativePlatform;
  NativeFfiEngineService get nativeFfi => app.nativeFfi;
  DeviceBenchmarkService get deviceBenchmarkService =>
      app.deviceBenchmarkService;
  CalendarSyncService get calendarSync => app.calendarSync;
  ExternalConnectorsService get externalConnectors => app.externalConnectors;
  EncryptedSyncService get encryptedSync => app.encryptedSync;
  MeetingDetectorService get meetingDetector => app.meetingDetector;

  // ---- Shared preferences ----
  WorkspaceSettings get settings => app.settings;
  set settings(WorkspaceSettings value) => app.settings = value;
  List<AiProviderProfile> get providers => app.providers;
  set providers(List<AiProviderProfile> value) => app.providers = value;
  bool get isZh => app.isZh;

  /// Shared "work in progress" counter driving global busy indicators.
  bool get isBusy => app.isBusy;
  set isBusy(bool value) => app.isBusy = value;

  // ---- Sibling domains ----
  ShellController get shell => app.shell;
  SettingsController get settingsController => app.settingsController;
  ModelController get models => app.models;
  LiveCaptureStore get live => app.live;
  MeetingsController get meetings => app.meetings;
  RecordingController get recording => app.recording;
  TasksController get tasks => app.tasks;
  KnowledgeController get knowledge => app.knowledge;
  DocsController get docs => app.docs;
  ChatController get chat => app.chat;
  CalendarController get calendar => app.calendar;
  DictationController get dictation => app.dictation;
  AutomationController get automation => app.automation;
  SecurityController get security => app.security;
  SystemController get system => app.system;

  // ---- Lifecycle ----

  /// Loads this domain's persisted state (startup and after restores).
  Future<void> load() async {}

  /// Starts background work (timers, stream subscriptions) once loaded.
  void start() {}

  // ---- Utilities ----
  Uuid get uuid => app.uuid;
  bool get isDisposed => app.isDisposed;

  /// Shows a short status message to the user.
  void message(String text) {
    if (!isDisposed) shell.showMessage(text);
  }

  @override
  void notifyListeners() {
    if (isDisposed) return;
    super.notifyListeners();
  }
}
