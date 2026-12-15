@Tags(['golden'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

/// The app as a new user first sees it (an empty workspace with the setup
/// wizard), and the empty Settings page, on a phone and on a desktop.
void main() {
  late Directory dir;
  late LocalDatabase db;
  late AppState state;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_golden_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'golden.db'),
      seedIfEmpty: false,
      systemLocale: 'en',
    );
    state = AppState(
      db: db,
      aiRouter: AiRouterService(),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, 'models'),
      ),
    );
    await state.initialize();
  });

  tearDown(() async {
    state.dispose();
    await db.close();
    await deleteTempDir(dir);
  });

  for (final (name, size) in [
    ('phone', const Size(390, 844)),
    ('desktop', const Size(1280, 800)),
  ]) {
    testWidgets('first launch, $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await expectLater(
        find.byType(VoxBarApp),
        matchesGoldenFile('goldens/first_launch_$name.png'),
      );
    });
  }
}
