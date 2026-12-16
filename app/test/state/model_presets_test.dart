import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late LocalDatabase db;
  late AppState state;
  String models() => p.join(dir.path, 'models');

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_presets_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'presets.db'),
      seedIfEmpty: false,
    );
    state = AppState(
      db: db,
      aiRouter: AiRouterService(),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(customModelsDir: models()),
    );
    await state.initialize();
  });

  tearDown(() async {
    state.dispose();
    await db.close();
    await deleteTempDir(dir);
  });

  /// Puts placeholder files where [id]'s model is installed.
  Future<void> fakeInstall(String id) async {
    final spec = AppCatalogs.modelById(id)!;
    final files = spec.isArchive
        ? [p.join(models(), spec.id, 'model.bin')]
        : spec.isMultiFile
        ? [
            for (final a in spec.artifacts)
              p.join(models(), spec.id, a.fileName),
          ]
        : [p.join(models(), spec.fileName)];
    for (final f in files) {
      await File(f).create(recursive: true);
      await File(f).writeAsString('x');
    }
  }

  test('Silero VAD ships with the app and is installed on start', () {
    final vad = state.models.liveLocalModelById('silero-vad')!;
    expect(vad.isInstalled, isTrue);
    expect(File(p.join(models(), vad.fileName)).lengthSync(), vad.sizeBytes);
  });

  test('a device gets a preset it can run', () {
    expect([
      'light',
      'balanced',
    ], contains(state.models.recommendedModelPresetId));
  });

  test('Chinese meetings get the light preset (SenseVoice)', () async {
    await state.settingsController.updateSettings(
      state.settings.copyWith(transcriptionLanguage: 'zh,en'),
    );
    expect(state.models.recommendedModelPresetId, 'light');
    expect(
      AppCatalogs.modelPresetById('light')!.asrModelId,
      'sensevoice-small-int8',
    );
  });

  test('applying an installed preset switches every model at once', () async {
    final best = AppCatalogs.modelPresetById('best')!;
    for (final id in best.modelIds) {
      await fakeInstall(id);
    }
    await state.models.load();
    expect(state.models.modelPresetBytes(best).installed, isPositive);

    await state.models.applyModelPreset(best);
    final s = state.settings;
    expect(s.sttBackendMode, 'local');
    expect(s.activeAsrModelId, best.asrModelId);
    expect(s.diarizationModel, 'sortformer');
    expect(state.models.activeModelPresetId, 'best');
    expect(state.models.downloadingPresetModel(best), isNull);
  });
}
