import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

void main() {
  group('Live transcription cost controls', () {
    test('interim captions stop in low-power mode or when not visible', () {
      final service = LiveTranscriptionService(
        audioCapture: AudioCaptureService(),
      );
      expect(service.interimCaptionsEnabled, isTrue);
      service.captionsVisible = false;
      expect(service.interimCaptionsEnabled, isFalse);
      service.captionsVisible = true;
      service.setLowPowerMode(true);
      expect(service.interimCaptionsEnabled, isFalse);
      service.setLowPowerMode(false);
      expect(service.interimCaptionsEnabled, isTrue);
      service.dispose();
    });

    test('live captions start right away, except in low-power mode', () async {
      final capture = AudioCaptureService();
      final service = LiveTranscriptionService(audioCapture: capture);
      for (final (id, lowPower) in const [
        ('cohere-transcribe-2-nano-q5_k', false),
        ('cohere-transcribe-2-q5_k', false),
        ('sensevoice-small-int8', false),
        ('cohere-transcribe-2-nano-q5_k', true),
      ]) {
        service.start(
          sessionId: 'sess_$id',
          settings: WorkspaceSettings(
            activeAsrModelId: id,
            lowPowerMode: lowPower,
          ),
          providers: const [],
        );
        // The first interim pass measures the engine; captions stop only if
        // it turns out too slow.
        expect(service.interimCaptionsEnabled, !lowPower, reason: id);
        await service.stop(flush: false);
      }
      await service.dispose();
      capture.dispose();
    });

    test('the speech engine\'s OpenMP threads sleep instead of spinning', () {
      NativeFfiEngineService(additionalSearchPaths: const []);
      final getenv = DynamicLibrary.process()
          .lookupFunction<
            Pointer<Utf8> Function(Pointer<Utf8>),
            Pointer<Utf8> Function(Pointer<Utf8>)
          >('getenv');
      final name = 'OMP_WAIT_POLICY'.toNativeUtf8();
      final value = getenv(name);
      malloc.free(name);
      expect(
        value == nullptr ? null : value.toDartString(),
        Platform.environment['OMP_WAIT_POLICY'] ?? 'PASSIVE',
      );
    }, skip: Platform.isLinux || Platform.isMacOS ? null : 'libgomp only');

    test('meters update once a second in the background or low power', () {
      final capture = AudioCaptureService();
      expect(capture.levelInterval, const Duration(milliseconds: 250));
      capture.slowLevels = true;
      expect(capture.levelInterval, const Duration(seconds: 1));
      capture.slowLevels = false;
      expect(capture.levelInterval, const Duration(milliseconds: 250));
      capture.savePower = true;
      expect(capture.levelInterval, const Duration(seconds: 1));
      capture.savePower = false;
      expect(capture.levelInterval, const Duration(milliseconds: 250));
      capture.dispose();
    });

    test('stray brackets from short-context decodes are stripped', () {
      expect(
        NativeFfiEngineService.stripNonSpeechAnnotations('( 开放时间早上9点'),
        '开放时间早上9点',
      );
      expect(
        NativeFfiEngineService.stripNonSpeechAnnotations('(note) kept'),
        '(note) kept',
      );
    });

    test('old per-turn timelines are thinned to one beat per minute', () {
      final beats = [
        for (var i = 0; i < 100; i++)
          TimelineBeat(id: 'b$i', offsetSeconds: i * 9, text: 'turn $i'),
      ];
      final kept = LocalDatabase.thinTimeline(beats);
      expect(kept.first.id, 'b0');
      expect(
        kept.length,
        lessThanOrEqualTo(beats.last.offsetSeconds ~/ 60 + 1),
      );
      for (var i = 1; i < kept.length; i++) {
        expect(
          kept[i].offsetSeconds - kept[i - 1].offsetSeconds,
          greaterThanOrEqualTo(60),
        );
      }
    });

    test('idle release is a no-op when no model was ever loaded', () async {
      final ffi = NativeFfiEngineService(additionalSearchPaths: const []);
      expect(ffi.asrLastUsedAt, isNull);
      final released = await ffi.releaseIdleModels(idleFor: Duration.zero);
      expect(released, isEmpty);
    });
  });

  group('Lazy transcripts', () {
    late Directory dir;
    late LocalDatabase db;
    late AppState state;
    final savedPreload = MeetingsController.preloadRecentTranscripts;
    final savedMax = MeetingsController.maxCachedTurns;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('voxbar_lazy_');
      db = await LocalDatabase.open(
        customPath: p.join(dir.path, 'lazy.db'),
        seedIfEmpty: false,
      );
      final now = DateTime.now();
      for (var s = 0; s < 6; s++) {
        final id = 'lazy_$s';
        await db.upsertSession(
          SessionRecord(
            id: id,
            title: 'Meeting $s',
            templateId: 'meeting',
            status: SessionStatus.completed,
            audioMode: AudioSourceMode.microphone,
            createdAt: now.subtract(Duration(hours: s)),
            speakers: [
              SessionSpeaker(id: 'sp', name: 'Speaker $s', colorHex: '#000000'),
            ],
          ),
        );
        await db.batchUpsertTurns([
          for (var t = 0; t < 10; t++)
            TranscriptTurn(
              id: '${id}_$t',
              sessionId: id,
              speakerId: 'sp',
              speakerName: 'Speaker $s',
              startSeconds: t * 5,
              endSeconds: t * 5 + 4,
              text: s == 5 && t == 3
                  ? '我们下周三发布 beta 版本'
                  : 'line $t of meeting $s',
            ),
        ]);
      }
      MeetingsController.preloadRecentTranscripts = 2;
      MeetingsController.maxCachedTurns = 30;
      state = AppState(
        db: db,
        aiRouter: AiRouterService(),
        audioCapture: AudioCaptureService(),
        modelDownloader: ModelDownloadService(
          customModelsDir: p.join(dir.path, 'models'),
        ),
      );
      await state.reloadWorkspaceFromDb();
    });

    tearDown(() async {
      MeetingsController.preloadRecentTranscripts = savedPreload;
      MeetingsController.maxCachedTurns = savedMax;
      state.dispose();
      await db.close();
      await deleteTempDir(dir);
    });

    test('only the newest transcripts load at startup', () {
      final m = state.meetings;
      expect(m.isTranscriptLoaded('lazy_0'), isTrue);
      expect(m.isTranscriptLoaded('lazy_1'), isTrue);
      expect(m.isTranscriptLoaded('lazy_4'), isFalse);
      expect(m.turnsForSession('lazy_4'), isEmpty);
    });

    test('ensureTurnsLoaded loads on demand and evicts the oldest', () async {
      final m = state.meetings;
      await m.ensureTurnsLoaded(['lazy_3', 'lazy_4']);
      expect(m.turnsForSession('lazy_4'), hasLength(10));
      // 4 sessions × 10 turns exceeds the 30-turn budget: the least
      // recently used session is dropped.
      final cached = m.turnsBySession.values.fold<int>(
        0,
        (sum, l) => sum + l.length,
      );
      expect(cached, lessThanOrEqualTo(30));
      expect(m.isTranscriptLoaded('lazy_0'), isFalse);
    });

    test('the open note is never evicted', () async {
      final m = state.meetings;
      state.shell.openNote('lazy_0');
      await m.ensureTurnsLoaded(['lazy_2', 'lazy_3', 'lazy_4']);
      expect(m.isTranscriptLoaded('lazy_0'), isTrue);
    });

    test('visible turns load in the background and notify', () async {
      final m = state.meetings;
      var notified = 0;
      m.addListener(() => notified++);
      expect(m.visibleTurnsForSession('lazy_5'), isEmpty);
      await m.ensureTurnsLoaded(['lazy_5']);
      await Future<void>.delayed(Duration.zero);
      expect(m.visibleTurnsForSession('lazy_5'), hasLength(10));
      expect(notified, greaterThan(0));
    });

    test('bulk reads for AI do not grow the cache', () async {
      final m = state.meetings;
      final all = await m.transcriptsFor(
        state.meetings.sessions.map((s) => s.id),
      );
      expect(all, hasLength(6));
      expect(all['lazy_5'], hasLength(10));
      expect(m.isTranscriptLoaded('lazy_5'), isFalse);
    });

    test(
      'notes search finds text in transcripts that are not loaded',
      () async {
        final m = state.meetings;
        expect(m.isTranscriptLoaded('lazy_5'), isFalse);
        await m.searchTranscripts('beta 版本');
        final notes = m.workspaceNotes(query: 'beta 版本');
        expect(notes.map((s) => s.id), ['lazy_5']);
      },
    );

    test('editing an unloaded transcript keeps its other turns', () async {
      final m = state.meetings;
      expect(m.isTranscriptLoaded('lazy_4'), isFalse);
      await m.renameSpeakerInSession(
        sessionId: 'lazy_4',
        speakerId: 'sp',
        newName: 'Dana',
      );
      final reloaded = await db.listTurns('lazy_4');
      expect(reloaded, hasLength(10));
      expect(reloaded.every((t) => t.speakerName == 'Dana'), isTrue);
    });
  });
}
