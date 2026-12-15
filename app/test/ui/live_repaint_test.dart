import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/main.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

/// While recording, the meters tick 4 times a second and the clock once:
/// each tick must redraw just the meter or the clock, not the window.
void main() {
  for (final size in const [Size(1280, 800), Size(390, 844)]) {
    testWidgets('a recording repaints only what ticks (${size.width})', (
      tester,
    ) async {
      late final AppState state;
      late final LocalDatabase db;
      late final Directory dir;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('voxbar_repaint_');
        db = await LocalDatabase.open(
          customPath: p.join(dir.path, 'repaint.db'),
          seedIfEmpty: true,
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
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(VoxBarApp(state: state));
      await tester.runAsync(
        () => state.recording.startNewMeetingNote(
          title: 'Repaints',
          startRecording: true,
        ),
      );
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      var paints = 0;
      debugProfilePaintsEnabled = true;
      debugOnProfilePaint = (_) => paints++;
      addTearDown(() {
        debugOnProfilePaint = null;
        debugProfilePaintsEnabled = false;
      });
      Future<int> paintsFor(void Function() change) async {
        paints = 0;
        change();
        await tester.pump(const Duration(milliseconds: 16));
        return paints;
      }

      // A whole window is several hundred render objects.
      expect(
        await paintsFor(
          () => state.live.levels.value = const AudioLevelsSnapshot(
            mic: 0.7,
            system: 0.3,
          ),
        ),
        lessThan(40),
        reason: 'meter',
      );
      expect(
        await paintsFor(() => state.live.elapsedSeconds.value += 1),
        lessThan(10),
        reason: 'clock',
      );

      await tester.runAsync(() async {
        await state.recording.stopLiveSession();
      });
      state.dispose();
      await tester.runAsync(() async {
        await db.close();
        await deleteTempDir(dir);
      });
    });
  }
}
