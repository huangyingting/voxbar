import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'data/local_database.dart';
import 'l10n/ui_text.dart';
import 'l10n/vox_strings.dart';
import 'models/domain_models.dart';
import 'services/ai_router_service.dart';
import 'services/audio_capture_service.dart';
import 'services/crash_reporter.dart';
import 'services/model_download_service.dart';
import 'state/app_state.dart';
import 'theme/voxbar_theme.dart';
import 'ui/workspace/workspace_shell.dart';
import 'services/op_trace.dart';

/// When the app process started, for the cold-start time in the log.
final DateTime _launchedAt = DateTime.now();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  CrashReporter.install();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Silero VAD',
    ], await rootBundle.loadString('assets/models/SILERO_VAD_LICENSE'));
  });
  // Call runApp immediately so Flutter paints frame #1 and Win32
  // FlutterWindow::OnCreate shows the window right away instead of blocking
  // behind SQLite/FFI startup work.
  runApp(const _VoxBarBootstrapApp());
}

class _VoxBarBootstrapApp extends StatefulWidget {
  const _VoxBarBootstrapApp();

  @override
  State<_VoxBarBootstrapApp> createState() => _VoxBarBootstrapAppState();
}

class _VoxBarBootstrapAppState extends State<_VoxBarBootstrapApp> {
  AppState? _state;
  String? _error;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    if (mounted && _error != null) {
      setState(() => _error = null);
    }
    try {
      final db = await LocalDatabase.open(
        systemLocale: WidgetsBinding.instance.platformDispatcher.locale
            .toLanguageTag(),
      );
      final state = AppState(
        db: db,
        aiRouter: AiRouterService(),
        audioCapture: AudioCaptureService(),
        modelDownloader: ModelDownloadService(),
      );
      CrashReporter.attach(state.diagnostics);
      OpTrace.diagnostics = state.diagnostics;
      await state.initialize();
      state.diagnostics.info(
        'app',
        'started',
        data: {
          'client': OpTrace.client,
          'ms': DateTime.now().difference(_launchedAt).inMilliseconds,
        },
      );
      // First launch: walk the user through language, speech model, and
      // audio setup before they meet an empty (or sample) workspace.
      if (!state.settings.onboardingCompleted) {
        state.shell.setSetupWizardVisible(true);
      }
      if (!mounted) {
        state.dispose();
        await db.close();
        return;
      }
      setState(() => _state = state);
    } catch (e, st) {
      CrashReporter.record(e, st, 'startup');
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    final state = _state;
    if (state != null) {
      CrashReporter.detach(state.diagnostics);
      if (OpTrace.diagnostics == state.diagnostics) OpTrace.diagnostics = null;
    }
    _state?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state != null) {
      return VoxBarApp(state: state);
    }
    final error = _error;
    if (error != null) {
      return _StartupErrorApp(error: error, onRetry: _boot);
    }
    return MaterialApp(
      title: 'VoxBar',
      debugShowCheckedModeBanner: false,
      theme: VoxbarTheme.build(Brightness.light),
      darkTheme: VoxbarTheme.build(Brightness.dark),
      home: const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              SizedBox(height: 14),
              Text(
                'Starting VoxBar…',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class VoxBarApp extends StatefulWidget {
  const VoxBarApp({super.key, required this.state});

  final AppState state;

  @override
  State<VoxBarApp> createState() => _VoxBarAppState();
}

typedef _AppChrome = (String title, AccentPreset accent, ThemeMode mode);

class _VoxBarAppState extends State<VoxBarApp> with WidgetsBindingObserver {
  late _AppChrome _chrome;
  late ThemeData _lightTheme;
  late ThemeData _darkTheme;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applyChrome(_chromeOf(widget.state));
    widget.state.addListener(_handleStateChanged);
  }

  static _AppChrome _chromeOf(AppState state) => (
    VoxStrings.of(state.settings.uiLocale).appTitle,
    state.settings.accentPreset,
    state.settingsController.themeMode,
  );

  void _applyChrome(_AppChrome chrome) {
    _chrome = chrome;
    UiText.setLocale(widget.state.settings.uiLocale);
    _lightTheme = VoxbarTheme.build(Brightness.light, accent: chrome.$2);
    _darkTheme = VoxbarTheme.build(Brightness.dark, accent: chrome.$2);
  }

  /// The root [MaterialApp] (themes, navigator) only rebuilds when the title,
  /// accent, or theme mode actually change — not on every AppState update.
  /// Building ThemeData and diffing the whole app on each notification was a
  /// major source of jank while downloads/recording were active.
  void _handleStateChanged() {
    final next = _chromeOf(widget.state);
    if (next == _chrome) return;
    setState(() => _applyChrome(next));
  }

  @override
  void didUpdateWidget(covariant VoxBarApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.state, widget.state)) {
      oldWidget.state.removeListener(_handleStateChanged);
      widget.state.addListener(_handleStateChanged);
      _applyChrome(_chromeOf(widget.state));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    widget.state.appInForeground =
        lifecycleState == AppLifecycleState.resumed ||
        lifecycleState == AppLifecycleState.inactive;
    if (lifecycleState == AppLifecycleState.resumed) {
      widget.state.security.recordUserActivity();
      // Back from a widget, the quick tile or a notification button.
      unawaited(widget.state.system.handlePendingQuickAction());
      // Back online, maybe: notes that waited for the cloud.
      unawaited(widget.state.meetings.writeWaitingCloudNotes());
    }
    // Interim captions only help someone looking at them; skip that work
    // while the window is minimized or the app is in the background.
    widget.state.liveTranscription.captionsVisible =
        lifecycleState == AppLifecycleState.resumed ||
        lifecycleState == AppLifecycleState.inactive;
    // Behind another window (in a call, say) the meters move once a second.
    widget.state.audioCapture.slowLevels =
        lifecycleState != AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    widget.state.removeListener(_handleStateChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: _chrome.$1,
      debugShowCheckedModeBanner: false,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      themeMode: _chrome.$3,
      home: WorkspaceShell(state: widget.state),
    );
  }
}

class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.error, this.onRetry});

  final String error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VoxBar',
      debugShowCheckedModeBanner: false,
      theme: VoxbarTheme.build(Brightness.light),
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline_rounded, size: 42),
                    const SizedBox(height: 12),
                    const Text(
                      'VoxBar failed to initialize local storage',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      error,
                      style: const TextStyle(fontSize: 12.5),
                      textAlign: TextAlign.center,
                    ),
                    if (onRetry != null) ...[
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Retry'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
