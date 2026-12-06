import 'package:material_ui/material_ui.dart';

import 'data/local_database.dart';
import 'l10n/vox_strings.dart';
import 'services/ai_router_service.dart';
import 'services/audio_capture_service.dart';
import 'services/model_download_service.dart';
import 'state/app_state.dart';
import 'theme/voxbar_theme.dart';
import 'ui/shell/app_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final db = await LocalDatabase.open();
  final state = AppState(
    db: db,
    aiRouter: AiRouterService(),
    audioCapture: AudioCaptureService(),
    modelDownloader: ModelDownloadService(),
  );
  await state.initialize();

  runApp(VoxBarApp(state: state));
}

class VoxBarApp extends StatelessWidget {
  const VoxBarApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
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
          home: AppShell(state: state),
        );
      },
    );
  }
}
