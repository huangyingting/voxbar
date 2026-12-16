import 'dart:async';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../data/local_database.dart';
import '../../data/app_catalogs.dart';
import '../../models/domain_models.dart';
import '../../services/crash_reporter.dart';
import '../../services/diagnostics_service.dart';
import '../../services/native_platform_bridge.dart';
import '../../services/op_trace.dart';
import '../../services/transcription_languages.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';

class SystemController extends WorkspaceDomain {
  SystemController(super.app);

  /// Connects tray, global hotkey, and platform capability reporting.
  @override
  void start() {
    nativePlatformCaps = nativePlatform.getCapabilities();
    nativePlatform.attachEventListeners();
    _hotkeyEventSub?.cancel();
    _hotkeyEventSub = nativePlatform.hotkeyActions.listen(_handleNativeAction);
    _trayEventSub?.cancel();
    _trayEventSub = nativePlatform.trayActions.listen(_handleNativeAction);
  }

  @override
  Future<void> load() async {
    hasSampleData = await db.hasSampleData();
  }

  @override
  void dispose() {
    _hotkeyEventSub?.cancel();
    _trayEventSub?.cancel();
    super.dispose();
  }

  NativePlatformCapabilities? nativePlatformCaps;

  /// The record of the native crash that ended the last run, until the
  /// user has been told.
  String? lastRunCrash;

  /// Whether the bundled sample workspace (demo meetings, notes, contacts,
  /// events…) is still present.
  bool hasSampleData = false;

  /// Removes the sample workspace and reloads every domain. The user's own
  /// records are untouched and the samples are not re-seeded later.
  Future<void> clearSampleData() async {
    await db.clearSampleData();
    final openId = shell.openNoteId;
    if (openId != null &&
        LocalDatabase.sampleRecordIds['sessions']!.contains(openId)) {
      shell.openNote(null);
    }
    await app.reloadWorkspaceFromDb();
    message(isZh ? '示例数据已清除' : 'Sample data removed.');
    notifyListeners();
  }

  Map<String, HotkeyRegistrationStatus> hotkeyStatuses = {};

  bool trayConfigured = false;

  bool autoStartEnabled = false;

  StreamSubscription<String>? _hotkeyEventSub;

  StreamSubscription<String>? _trayEventSub;

  HardwareBenchmarkResult? lastHardwareBenchmark;

  /// Opens the local rolling log directory (or highlights today's log file).
  Future<bool> openDiagnosticsLogsFolder() async {
    await diagnostics.initialize();
    final target =
        diagnostics.currentLogFilePath ?? diagnostics.logDirectoryPath;
    if (target == null || target.isEmpty) return false;
    return DiagnosticsService.openInFileExplorer(target);
  }

  /// The diagnostic report support needs: the app and device, the
  /// settings and models in use, the account's plan, crashes and the last
  /// recording's performance, then the diagnostics log's report. No notes,
  /// transcripts, names, emails or keys.
  String buildSupportReport() {
    final s = settings;
    final hw = models.hardwareProfile;
    final ramMb = models.deviceBenchmark?.probe.totalRamMb ?? 0;
    final account = app.cloud.account;
    final installed = [
      for (final m in models.localModels)
        if (m.isInstalled) m.id,
    ];
    final lt = liveTranscription;
    final perf = lt.perf.isRunning ? lt.perf.snapshot() : lt.lastPerformance;
    final buf = StringBuffer()
      ..writeln('=== VoxBar Support Report ===')
      ..writeln('App: ${OpTrace.client}')
      ..writeln(
        'OS: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      )
      ..writeln(
        'Device: ${hw.cpuCores} cores, '
        '${ramMb > 0 ? '${(ramMb / 1024).toStringAsFixed(1)} GB' : '~${hw.estimatedRamGb} GB'} RAM, '
        '${hw.tierLabel}',
      )
      ..writeln('Locale: ${Platform.localeName} (UI ${s.uiLocale})')
      ..writeln()
      ..writeln('--- Settings ---')
      ..writeln(
        'Speech: ${s.sttBackendMode}, ASR ${s.activeAsrModelId}, '
        'VAD ${s.activeVadModelId}, diarization ${s.diarizationModel} '
        '(${s.speakerMode}), language ${s.transcriptionLanguage}',
      )
      ..writeln(
        'Recording: ${s.defaultAudioMode.name}, place ${s.recordingEnvironment}, '
        'keep audio ${s.keepAudioLocally}, low power ${s.lowPowerMode}',
      )
      ..writeln(
        'AI: private mode ${s.privateAiMode}, '
        'VoxBar Cloud ${account == null ? 'signed out' : 'plan ${account.plan}'}',
      )
      ..writeln('Installed models: ${installed.join(', ')}')
      ..writeln()
      ..writeln('--- Health ---')
      ..writeln('Errors since launch: ${CrashReporter.count}')
      ..writeln('UI stalls since launch: ${CrashReporter.stalls}');
    final crash = CrashReporter.lastNativeCrash;
    if (crash != null) {
      buf
        ..writeln()
        ..writeln('--- Native crash that ended the last run ---')
        ..writeln(crash);
    }
    if (perf != null) buf.writeln('Last recording: $perf');
    buf
      ..writeln()
      ..write(diagnostics.buildDiagnosticReport());
    return DiagnosticsService.redact(buf.toString());
  }

  /// Sends a problem report to VoxBar Cloud (signed in or not), with the
  /// support report when [includeReport]; returns its reference.
  Future<String> sendProblemReport({
    required String message,
    String contact = '',
    bool includeReport = true,
  }) async {
    final cloud = app.cloud;
    final token = cloud.signedIn ? await cloud.accessToken() : null;
    return cloud.api.sendFeedback(
      cloud.baseUrl,
      token: token,
      message: message,
      contact: contact,
      report: includeReport ? buildSupportReport() : '',
    );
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
      await File(outPath).writeAsString(buildSupportReport());
      diagnostics.info(
        'diagnostics',
        'Exported diagnostic report',
        data: {'path': outPath},
      );
      message(txf('Diagnostic report saved: {0}', [outPath]));
      return outPath;
    } catch (e) {
      diagnostics.warn('diagnostics', 'Failed exporting diagnostic report: $e');
      return null;
    }
  }

  void _handleNativeAction(String action) {
    if (action == 'toggle_recording') {
      if (recording.activeLiveSessionId != null) {
        unawaited(recording.stopLiveSession());
      } else {
        unawaited(
          recording.createSession(
            title:
                'Quick Capture ${DateFormat('HH:mm').format(DateTime.now())}',
            templateId: AppCatalogs.adaptiveFormatId,
            audioMode: recording.defaultCaptureMode,
            speakers: [
              SessionSpeaker(
                id: 'sp1',
                name: settings.userName,
                colorHex: '#D98A1C',
              ),
              const SessionSpeaker(
                id: 'sp2',
                name: 'Remote',
                colorHex: '#2563EB',
              ),
            ],
          ),
        );
      }
    } else if (action == 'toggle_dictation') {
      shell.toggleDictationOverlay();
    } else if (action == 'open_global_chat') {
      shell.toggleGlobalChatDrawer();
    }
  }

  Future<bool> configureSystemTray({required bool enabled}) async {
    final ok = await nativePlatform.configureSystemTray(
      enabled: enabled,
      tooltip: recording.activeLiveSessionId != null
          ? 'VoxBar — Recording'
          : 'VoxBar — Local Meeting Assistant',
      isRecording: recording.activeLiveSessionId != null,
    );
    trayConfigured = enabled && ok;
    message(
      enabled
          ? (ok
                ? tx('System tray icon enabled.')
                : Platform.isLinux
                ? tx(
                    'The tray icon needs AppIndicator: install libayatana-appindicator3-1 (e.g. sudo apt install libayatana-appindicator3-1).',
                  )
                : tx('System tray unavailable on this platform.'))
          : tx('System tray disabled.'),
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
    message(
      txf('Hotkey [{0} -> {1}]: {2}', [
        actionId,
        shortcut,
        res.registered
            ? 'Registered'
            : (res.errorMessage.isNotEmpty ? res.errorMessage : 'Unavailable'),
      ]),
    );
    return res;
  }

  Future<bool> setDesktopAutoStart(bool enabled) async {
    final ok = await nativePlatform.setAutoStartEnabled(enabled);
    autoStartEnabled = enabled && ok;
    message(
      ok
          ? (enabled
                ? tx('Launch at login enabled.')
                : tx('Launch at login disabled.'))
          : tx(
              'Launch at login is supported on Windows, macOS and Linux desktop.',
            ),
    );
    return ok;
  }

  Future<void> handlePendingQuickAction() async {
    final payload = await nativePlatform.consumePendingQuickAction();
    final action = payload?['action']?.toString() ?? '';
    if (action.isEmpty) return;
    if (action == 'quick_record' || action == 'start_recording') {
      // The quick tile, the home-screen widget, a shortcut: record a new
      // note, or show the one being recorded.
      final live = recording.activeLiveSessionId;
      if (live != null) {
        shell.openNote(live);
      } else {
        final note = await recording.startNewMeetingNote();
        shell.openNote(note.id);
      }
    } else if (action == 'stop_recording') {
      final live = recording.activeLiveSessionId;
      if (live != null) {
        shell.openNote(live);
        await recording.stopLiveSession();
      }
    } else if (action == 'toggle_pause') {
      if (recording.activeLiveSessionId != null) {
        await recording.pauseOrResumeLiveSession();
      }
    } else if (action == 'toggle_recording') {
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
    var failed = 0;
    for (final item in items) {
      try {
        if (item.kind == 'audio') {
          final s = await recording.importMultiFormatAudioFile(
            inputPath: item.filePath,
          );
          if (s != null) imported++;
        } else {
          await knowledge.ingestDocumentFromPath(filePath: item.filePath);
          imported++;
        }
      } catch (_) {
        failed++;
      }
    }
    if (!silent && (imported > 0 || failed > 0)) {
      message(
        failed == 0
            ? txf('Imported {0} shared item(s) into VoxBar.', [imported])
            : txf('Imported {0} shared item(s) ({1} skipped due to errors).', [
                imported,
                failed,
              ]),
      );
    }
    return imported;
  }

  Future<void> setUiLocale(String localeCode) async {
    settings = settings.copyWith(uiLocale: localeCode);
    await db.saveSettings(settings);
    models.modelRecommendation = aiRouter.recommendModels(
      models.hardwareProfile,
      preferredLocale: localeCode,
      chineseMeetings: TranscriptionLanguages.chineseMeetings(
        settings.transcriptionLanguage,
        locale: localeCode,
      ),
    );
    message(
      localeCode.startsWith('zh')
          ? '界面语言已切换为 $localeCode。'
          : 'UI locale updated to $localeCode.',
    );
  }

  /// One-tap configuration for Chinese pocket/mobile usage:
  /// switches UI & ASR to Chinese, selects lightweight SenseVoice Small (230 MB),
  /// enables low-power Pocket Mode, Wi-Fi-only downloads,
  /// and keeps the screen awake while recording.
  Future<void> applyChineseMobilePocketPreset({
    String localeCode = 'zh-CN',
  }) async {
    final normalizedLocale = localeCode == 'zh-TW' ? 'zh-TW' : 'zh-CN';
    settings = settings.copyWith(
      uiLocale: normalizedLocale,
      transcriptionLanguage: 'zh,en',
      activeAsrModelId: 'sensevoice-small-int8',
      activeVadModelId: 'silero-vad',
      computeMode: 'low_power',
      modelBudgetProfile: 'compact',
      pocketMode: true,
      wifiOnlyModelDownloads: true,
      keepScreenAwakeWhileRecording: true,
      compactBarEnabled: true,
    );
    await db.saveSettings(settings);
    models.modelRecommendation = aiRouter.recommendModels(
      models.hardwareProfile,
      preferredLocale: normalizedLocale,
      chineseMeetings: TranscriptionLanguages.chineseMeetings(
        settings.transcriptionLanguage,
        locale: normalizedLocale,
      ),
    );
    message(
      normalizedLocale == 'zh-TW'
          ? '已套用中文手機隨身預設（SenseVoice Small 228MB + 單手隨身模式）。'
          : '已应用中文手机随身预设（SenseVoice Small 228MB + 单手随身模式）。',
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
    notifyListeners();
  }
}
