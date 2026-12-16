import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/services/native_engine_worker.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

/// Serves [payload] in 64 KiB chunks with a pause between chunks so tests can
/// observe and cancel an in-flight download.
Future<HttpServer> _slowServer(
  Uint8List payload, {
  Duration gap = const Duration(milliseconds: 40),
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.set(HttpHeaders.contentLengthHeader, payload.length);
    try {
      for (var i = 0; i < payload.length; i += 65536) {
        req.response.add(
          payload.sublist(i, (i + 65536).clamp(0, payload.length)),
        );
        await req.response.flush();
        await Future<void>.delayed(gap);
      }
      await req.response.close();
    } catch (_) {
      // Client aborted (cancellation under test).
    }
  });
  return server;
}

LocalModelSpec _spec({
  required String id,
  required String url,
  required String fileName,
  required int size,
  String sha = '',
  LocalModelKind kind = LocalModelKind.vad,
}) => LocalModelSpec(
  id: id,
  name: id,
  family: 'Test',
  kind: kind,
  sizeLabel: '${size ~/ 1024} KB',
  sizeBytes: size,
  ramRequirementGb: 1,
  downloadUrl: url,
  fileName: fileName,
  sha256: sha,
  runtimeEngine: kind == LocalModelKind.asr ? 'crispasr' : '',
  description: 'test artifact',
);

void main() {
  test('efficient model work runs and returns its result anywhere', () {
    // Apple platforms switch the thread's quality of service around it;
    // elsewhere, or without a shim, it just runs.
    expect(EfficientThread.run(null, () => 42), 42);
    expect(EfficientThread.run('/no/such/shim', () => 'done'), 'done');
    expect(
      () => EfficientThread.run(null, () => throw StateError('x')),
      throwsStateError,
    );
  });

  group('NativeEngineWorker scheduling', () {
    test(
      'runs queued jobs by priority while never preempting the running one',
      () async {
        final worker = NativeEngineWorker('test');
        addTearDown(worker.dispose);
        final order = <String>[];
        final first = worker
            .submit('ping', const {})
            .then((_) => order.add('first'));
        final background = worker
            .submit('ping', const {}, priority: EngineJobPriority.background)
            .then((_) => order.add('background'));
        final normal = worker
            .submit('ping', const {})
            .then((_) => order.add('normal'));
        final urgent = worker
            .submit('ping', const {}, priority: EngineJobPriority.urgent)
            .then((_) => order.add('urgent'));
        await Future.wait([first, background, normal, urgent]);
        expect(order, ['first', 'urgent', 'normal', 'background']);
      },
    );

    test(
      'skipIfBusy refuses speculative work instead of queueing it',
      () async {
        final worker = NativeEngineWorker('test');
        addTearDown(worker.dispose);
        final running = worker.submit('ping', const {});
        await expectLater(
          worker.submit('ping', const {}, skipIfBusy: true),
          throwsA(isA<EngineBusyException>()),
        );
        await running;
        expect(worker.isBusy, isFalse);
        // Idle again: speculative work is accepted.
        expect(
          await worker.submit('ping', const {}, skipIfBusy: true),
          isA<Map>(),
        );
      },
    );

    test(
      'reports worker-side failures and fails pending jobs on dispose',
      () async {
        final worker = NativeEngineWorker('test');
        await expectLater(
          worker.submit('no-such-op', const {}),
          throwsA(isA<EngineWorkerException>()),
        );
        final pending = expectLater(
          worker.submit('ping', const {}),
          throwsA(isA<EngineWorkerException>()),
        );
        final queued = expectLater(
          worker.submit('ping', const {}),
          throwsA(isA<EngineBusyException>()),
        );
        worker.dispose();
        await pending;
        await queued;
        await expectLater(
          worker.submit('ping', const {}),
          throwsA(isA<EngineWorkerException>()),
        );
      },
    );
  });

  group('NativeFfiEngineService on background workers', () {
    test('records a readable error instead of failing silently', () async {
      final ffi = NativeFfiEngineService();
      addTearDown(ffi.dispose);
      final out = await ffi.transcribeCrispAsrPcm16(
        modelPath: p.join(Directory.systemTemp.path, 'missing-model.gguf'),
        pcm16: Int16List(1600),
      );
      expect(out, isNull);
      expect(ffi.lastEngineErrors['crispasr'], contains('model not found'));
    });

    test('strips whisper non-speech annotations', () {
      expect(
        NativeFfiEngineService.stripNonSpeechAnnotations('[BLANK_AUDIO]'),
        '',
      );
      expect(NativeFfiEngineService.stripNonSpeechAnnotations(' (Music) '), '');
      expect(
        NativeFfiEngineService.stripNonSpeechAnnotations('Hello [MUSIC] world'),
        'Hello world',
      );
      expect(NativeFfiEngineService.stripNonSpeechAnnotations('（音乐）你好'), '你好');
    });

    test('leaves CPU headroom for the UI when picking inference threads', () {
      final threads = NativeFfiEngineService.recommendedThreads;
      expect(threads, greaterThanOrEqualTo(1));
      expect(threads, lessThanOrEqualTo(8));
      if (Platform.numberOfProcessors > 2) {
        expect(threads, lessThan(Platform.numberOfProcessors));
      }
    });
  });

  group('LiveTranscriptionService scheduling', () {
    test('reads PCM16 from odd-offset platform buffers without throwing', () {
      final backing = Uint8List(9);
      final bd = ByteData.sublistView(backing);
      bd.setInt16(1, 1234, Endian.little);
      bd.setInt16(3, -42, Endian.little);
      final odd = Uint8List.sublistView(backing, 1, 9);
      final samples = LiveTranscriptionService.pcm16SamplesView(odd);
      expect(samples.length, 4);
      expect(samples[0], 1234);
      expect(samples[1], -42);
    });

    test(
      'suspends interim captions when the engine decodes slower than real time',
      () async {
        final capture = _FakeCapture();
        final client = _DelayedClient(const Duration(milliseconds: 1600));
        final service = LiveTranscriptionService(
          audioCapture: capture,
          httpClient: client,
        );
        addTearDown(() async {
          await service.dispose();
          capture.dispose();
        });
        service.start(
          sessionId: 'sess-rtf',
          settings: const WorkspaceSettings(
            sttBackendMode: 'custom',
            cloudSttEndpoint: 'http://127.0.0.1:8080/v1/audio/transcriptions',
          ),
          providers: const [],
        );
        expect(service.interimCaptionsEnabled, isTrue);

        capture.emit(_tone(500), 0, rms: 0.4);
        capture.emit(Uint8List(16000 * 2), 500, rms: 0.0); // 1 s of silence
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await service.stop(flush: true);

        expect(service.measuredRealtimeFactor, isNotNull);
        expect(
          service.measuredRealtimeFactor!,
          greaterThan(LiveTranscriptionService.maxInterimRealtimeFactor),
        );
        expect(service.interimCaptionsEnabled, isFalse);
      },
    );
  });

  test('turn times count from the recording, not the wall clock', () async {
    // Native capture stamps frames with epoch milliseconds.
    final capture = _FakeCapture();
    final service = LiveTranscriptionService(
      audioCapture: capture,
      httpClient: _DelayedClient(Duration.zero),
    );
    addTearDown(() async {
      await service.dispose();
      capture.dispose();
    });
    final turns = <TranscriptTurn>[];
    final sub = service.finalTurns.listen(turns.add);
    addTearDown(sub.cancel);
    service.start(
      sessionId: 'sess-clock',
      settings: const WorkspaceSettings(
        sttBackendMode: 'custom',
        cloudSttEndpoint: 'http://127.0.0.1:8080/v1/audio/transcriptions',
      ),
      providers: const [],
      // Continuing a recording that already has a minute.
      offsetMs: 60000,
    );
    final epoch = DateTime(2026, 12, 13).millisecondsSinceEpoch;
    capture.emit(Uint8List(16000 * 2), epoch, rms: 0.0); // 1 s silence
    capture.emit(_tone(500), epoch + 1000, rms: 0.4);
    capture.emit(Uint8List(16000 * 2), epoch + 1500, rms: 0.0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await service.stop(flush: true);

    expect(turns, isNotEmpty);
    expect(turns.first.startSeconds, inInclusiveRange(60, 62));
    expect(turns.first.endSeconds, lessThan(65));
  });

  test('a channel that was silent catches up with the recording', () async {
    // System audio capture delivers nothing while nothing plays.
    final capture = _FakeCapture();
    final service = LiveTranscriptionService(
      audioCapture: capture,
      httpClient: _DelayedClient(Duration.zero),
    );
    addTearDown(() async {
      await service.dispose();
      capture.dispose();
    });
    final turns = <TranscriptTurn>[];
    final sub = service.finalTurns.listen(turns.add);
    addTearDown(sub.cancel);
    service.start(
      sessionId: 'sess-gap',
      settings: const WorkspaceSettings(
        sttBackendMode: 'custom',
        cloudSttEndpoint: 'http://127.0.0.1:8080/v1/audio/transcriptions',
      ),
      providers: const [],
    );
    final epoch = DateTime(2026, 12, 13).millisecondsSinceEpoch;
    capture.emit(Uint8List(3200), epoch, rms: 0.0); // 100 ms, then nothing
    await Future<void>.delayed(const Duration(seconds: 3));
    capture.emit(_tone(500), epoch + 3000, rms: 0.4);
    capture.emit(Uint8List(16000 * 2), epoch + 3500, rms: 0.0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await service.stop(flush: true);

    expect(turns, isNotEmpty);
    expect(turns.first.startSeconds, inInclusiveRange(2, 4));
  });

  group('Model downloads on the background worker', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_dl_worker_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await deleteTempDir(tempDir);
    });

    test(
      'a replaced model file is deleted once its replacement is there',
      () async {
        final modelsDir = p.join(tempDir.path, 'models');
        final downloader = ModelDownloadService(customModelsDir: modelsDir);
        final replaced = File(p.join(modelsDir, 'm', 'old.onnx'))
          ..createSync(recursive: true);
        final waiting = File(p.join(modelsDir, 'other.onnx'))..createSync();
        final superseded = {
          'm/old.onnx': 'm/new.onnx',
          'other.onnx': 'other.int8.onnx',
        };

        await downloader.refreshCatalog(const [], superseded: superseded);
        expect(replaced.existsSync(), isTrue, reason: 'no replacement yet');

        File(p.join(modelsDir, 'm', 'new.onnx')).createSync();
        await downloader.refreshCatalog(const [], superseded: superseded);
        expect(replaced.existsSync(), isFalse);
        expect(waiting.existsSync(), isTrue);
      },
    );
    test(
      'cancel aborts an in-flight worker download and removes partial data',
      () async {
        final payload = Uint8List(2 * 1024 * 1024);
        final server = await _slowServer(payload);
        addTearDown(() => server.close(force: true));
        final modelsDir = p.join(tempDir.path, 'models');
        final downloader = ModelDownloadService(customModelsDir: modelsDir);
        final spec = _spec(
          id: 'slow-model',
          url: 'http://127.0.0.1:${server.port}/slow.bin',
          fileName: 'slow.bin',
          size: payload.length,
        );

        final stages = <String>[];
        var cancelled = false;
        final download = downloader.downloadModel(
          spec: spec,
          onProgress: (progress) {
            stages.add(progress.stage);
            if (!cancelled && progress.receivedBytes > 0) {
              cancelled = true;
              downloader.cancelDownload(spec.id);
            }
          },
        );
        await expectLater(download, throwsA(isA<StateError>()));
        expect(cancelled, isTrue);
        expect(stages.last, 'error');
        expect(await File(p.join(modelsDir, 'slow.bin')).exists(), isFalse);
        expect(
          await File(p.join(modelsDir, 'slow.bin.part')).exists(),
          isFalse,
        );
      },
    );

    test(
      'cancel also aborts inline downloads that use an injected client',
      () async {
        final payload = Uint8List(2 * 1024 * 1024);
        final server = await _slowServer(payload);
        addTearDown(() => server.close(force: true));
        final downloader = ModelDownloadService(
          customModelsDir: p.join(tempDir.path, 'inline'),
          clientFactory: http.Client.new,
        );
        final spec = _spec(
          id: 'slow-inline',
          url: 'http://127.0.0.1:${server.port}/slow.bin',
          fileName: 'slow-inline.bin',
          size: payload.length,
        );
        var cancelled = false;
        await expectLater(
          downloader.downloadModel(
            spec: spec,
            onProgress: (progress) {
              if (!cancelled && progress.receivedBytes > 0) {
                cancelled = true;
                downloader.cancelDownload(spec.id);
              }
            },
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test('AppState streams progress outside notifyListeners and activates the '
        'downloaded ASR model when the selected one is missing', () async {
      final payload = Uint8List.fromList(
        List.generate(2 * 1024 * 1024, (i) => i % 251),
      );
      final server = await _slowServer(payload);
      addTearDown(() => server.close(force: true));
      final db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'state.db'),
        seedIfEmpty: true,
      );
      final state = AppState(
        db: db,
        aiRouter: AiRouterService(),
        audioCapture: AudioCaptureService(),
        modelDownloader: ModelDownloadService(
          customModelsDir: p.join(tempDir.path, 'state_models'),
        ),
      );
      addTearDown(() async {
        state.dispose();
        await db.close();
      });
      await state.initialize();
      expect(
        state.settings.activeAsrModelId,
        isNot('cohere-transcribe-2-q5_k'),
      );
      expect(state.models.modelReadiness.sttReady, isFalse);

      var appNotifications = 0;
      void onApp() => appNotifications++;
      state.addListener(onApp);
      final progressEvents = <ModelDownloadProgress>[];
      final appNotificationsAtDownloadProgress = <int>[];
      final progress = state.models.downloadProgressListenable(
        'cohere-transcribe-2-q5_k',
      );
      void onProgress() {
        final value = progress.value;
        if (value == null) return;
        progressEvents.add(value);
        if (value.stage == 'downloading' && value.receivedBytes > 0) {
          appNotificationsAtDownloadProgress.add(appNotifications);
        }
      }

      progress.addListener(onProgress);
      addTearDown(() {
        state.removeListener(onApp);
        progress.removeListener(onProgress);
      });

      await state.models.downloadLocalModel(
        _spec(
          id: 'cohere-transcribe-2-q5_k',
          url: 'http://127.0.0.1:${server.port}/cohere-transcribe-2-q5_k.gguf',
          fileName: 'cohere-transcribe-2-q5_k.gguf',
          size: payload.length,
          sha: sha256.convert(payload).toString(),
          kind: LocalModelKind.asr,
        ),
      );

      expect(progressEvents.map((e) => e.stage), contains('downloading'));
      expect(progressEvents.map((e) => e.stage), contains('complete'));
      expect(progress.value, isNull);
      expect(
        state.models.isModelDownloading('cohere-transcribe-2-q5_k'),
        isFalse,
      );
      // Byte progress reaches only the per-model notifier: the app-wide
      // notifier stays silent for the whole transfer.
      expect(appNotificationsAtDownloadProgress.length, greaterThan(1));
      expect(appNotificationsAtDownloadProgress.toSet(), hasLength(1));
      expect(
        state.models
            .liveLocalModelById('cohere-transcribe-2-q5_k')!
            .isInstalled,
        isTrue,
      );
      expect(state.settings.activeAsrModelId, 'cohere-transcribe-2-q5_k');
      expect(state.models.modelReadiness.sttReady, isTrue);
    });
  });
}

Uint8List _tone(int durationMs) {
  final samples = 16 * durationMs;
  final bytes = Uint8List(samples * 2);
  final bd = ByteData.sublistView(bytes);
  for (var i = 0; i < samples; i++) {
    bd.setInt16(i * 2, (i % 16 < 8) ? 14000 : -14000, Endian.little);
  }
  return bytes;
}

class _FakeCapture extends AudioCaptureService {
  final StreamController<AudioPcmFrame> _pcm =
      StreamController<AudioPcmFrame>.broadcast();

  @override
  Stream<AudioPcmFrame> get pcmFrames => _pcm.stream;

  void emit(Uint8List pcm, int timestampMs, {required double rms}) {
    _pcm.add(
      AudioPcmFrame(
        channel: AudioChannel.mic,
        sampleRate: 16000,
        pcm16: pcm,
        rms: rms,
        timestampMs: timestampMs,
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_pcm.close());
    super.dispose();
  }
}

class _DelayedClient extends http.BaseClient {
  _DelayedClient(this.delay);
  final Duration delay;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await Future<void>.delayed(delay);
    return http.StreamedResponse(
      Stream.value('{"text":"slow words"}'.codeUnits),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}
