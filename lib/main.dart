import 'package:material_ui/material_ui.dart';

import 'data/local_database.dart';
import 'l10n/vox_strings.dart';
import 'services/ai_router_service.dart';
import 'services/audio_capture_service.dart';
import 'services/model_download_service.dart';
import 'state/app_state.dart';
import 'theme/voxbar_theme.dart';
import 'ui/granola/granola_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    final db = await LocalDatabase.open();
    final state = AppState(
      db: db,
      aiRouter: AiRouterService(),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(),
    );
    await state.initialize();
    runApp(VoxBarApp(state: state));
  } catch (e) {
    runApp(_StartupErrorApp(error: e.toString()));
  }
}

class VoxBarApp extends StatefulWidget {
  const VoxBarApp({super.key, required this.state});

  final AppState state;

  @override
  State<VoxBarApp> createState() => _VoxBarAppState();
}

class _VoxBarAppState extends State<VoxBarApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState == AppLifecycleState.resumed) {
      widget.state.recordUserActivity();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final strings = VoxStrings.of(state.settings.uiLocale);
        return MaterialApp(
          title: strings.appTitle,
          debugShowCheckedModeBanner: false,
          theme: VoxbarTheme.build(
            Brightness.light,
            accent: state.settings.accentPreset,
          ),
          darkTheme: VoxbarTheme.build(
            Brightness.dark,
            accent: state.settings.accentPreset,
          ),
          themeMode: state.themeMode,
          home: GranolaShell(state: state),
        );
      },
    );
  }
}

class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.error});

  final String error;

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
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      error,
                      style: const TextStyle(fontSize: 12.5),
                      textAlign: TextAlign.center,
                    ),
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
