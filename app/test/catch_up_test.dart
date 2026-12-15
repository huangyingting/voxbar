import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/state/app_state.dart';

void main() {
  group('On-device notes language', () {
    test('follows what was mostly said', () {
      expect(mostlyChinese('我们下周五之前要把方案发给客户', uiChinese: false), isTrue);
      expect(
        mostlyChinese(
          'Let us ship on Friday. 好的 And then the release notes.',
          uiChinese: false,
        ),
        isFalse,
      );
      expect(mostlyChinese('うちの中学は弁当制で持っていけない場合は', uiChinese: true), isFalse);
      // Code-switching that is mostly Chinese stays Chinese.
      expect(
        mostlyChinese(
          '我们下周五之前要把 pricing proposal 发给客户，这个 deadline 很重要',
          uiChinese: false,
        ),
        isTrue,
      );
      expect(mostlyChinese('', uiChinese: true), isTrue);
      expect(mostlyChinese('', uiChinese: false), isFalse);
    });
  });

  // Recorded before a speech model was ready: placeholders, then the real
  // transcript once it is (needs the speech shim and SenseVoice).
  final env = Platform.environment;
  final nativeDir =
      env['VOXBAR_NATIVE_LIB_DIR'] ?? '${Directory.current.path}/build/native';
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
  final modelsDir =
      env['VOXBAR_MODELS_DIR'] ?? '$home/.local/share/voxbar/models';
  final ready =
      Directory('$modelsDir/sensevoice-small-int8').existsSync() &&
      [
        'libvoxbar_sherpa.so',
        'voxbar_sherpa.dll',
        'libvoxbar_sherpa.dylib',
      ].any((f) => File('$nativeDir/$f').existsSync());

  test(
    'a recording made before speech recognition was ready is transcribed '
    'once it is',
    () async {
      final dir = await Directory.systemTemp.createTemp('voxbar_catchup_');
      final db = await LocalDatabase.open(
        customPath: p.join(dir.path, 'c.db'),
        seedIfEmpty: false,
      );
      final state = AppState(
        db: db,
        aiRouter: AiRouterService(),
        audioCapture: AudioCaptureService(),
        modelDownloader: ModelDownloadService(customModelsDir: modelsDir),
        nativeFfi: NativeFfiEngineService(
          additionalSearchPaths: [nativeDir],
          diagnostics: DiagnosticsService(enableFileLogging: false),
        ),
      );
      await state.initialize();
      await state.nativeFfi.probeAllEnginesAsync();
      await state.settingsController.updateSettings(
        state.settings.copyWith(
          activeAsrModelId: 'sensevoice-small-int8',
          sttBackendMode: 'local',
          privateAiMode: true,
        ),
      );
      await state.models.load();
      expect(state.models.modelReadiness.sttReady, isTrue);

      final wav = p.join(dir.path, 'memo.wav');
      File('test/fixtures/audio/en_jfk.wav').copySync(wav);
      final session = SessionRecord(
        id: 'sess_waiting',
        title: 'Memo',
        templateId: '',
        status: SessionStatus.completed,
        audioMode: AudioSourceMode.microphone,
        createdAt: DateTime.now(),
        audioFilePath: wav,
        durationSeconds: 11,
      );
      await db.upsertSession(session);
      await db.batchUpsertTurns([
        TranscriptTurn(
          id: 't1',
          sessionId: session.id,
          speakerId: 'sp_you',
          speakerName: 'You',
          startSeconds: 0,
          endSeconds: 11,
          text:
              '${LiveTranscriptionService.placeholderPrefix}11.0s speech on '
              'microphone · VAD flush · download a speech model]',
        ),
      ]);
      await state.meetings.load();

      await state.recording.transcribeWaitingRecordings();
      await state.meetings.ensureTurnsLoaded([session.id]);
      final text = state.meetings
          .turnsForSession(session.id)
          .map((t) => t.text)
          .join(' ')
          .toLowerCase();
      expect(text, contains('what your country can do'));
      expect(text, isNot(contains(LiveTranscriptionService.placeholderPrefix)));
      expect(
        state.meetings.getSessionById(session.id)!.summary,
        isNotNull,
        reason: 'notes rewritten from the transcript',
      );

      await state.nativeFfi.releaseCachedModels();
      state.dispose();
      await db.close();
      await dir.delete(recursive: true);
    },
    skip: ready ? null : 'needs the speech shim and SenseVoice',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
