import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/hardware_advisor_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/local_runtime_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/model_download_service.dart';

class _FakeAudioCaptureService extends AudioCaptureService {
  final StreamController<AudioPcmFrame> _pcm =
      StreamController<AudioPcmFrame>.broadcast();

  @override
  Stream<AudioPcmFrame> get pcmFrames => _pcm.stream;

  void emitFrame(AudioPcmFrame frame) => _pcm.add(frame);

  @override
  void dispose() {
    unawaited(_pcm.close());
    super.dispose();
  }
}

class _TrackingFfiEngine extends NativeFfiEngineService {
  int releaseCallCount = 0;

  @override
  Future<bool> releaseCachedModels() async {
    releaseCallCount += 1;
    return true;
  }
}

Uint8List _tonePcm16(
  int durationMs, {
  int amplitude = 14000,
  int sampleRate = 16000,
}) {
  final sampleCount = (sampleRate * durationMs) ~/ 1000;
  final bytes = Uint8List(sampleCount * 2);
  final bd = ByteData.sublistView(bytes);
  for (var i = 0; i < sampleCount; i++) {
    final val = (i % 16 < 8) ? amplitude : -amplitude;
    bd.setInt16(i * 2, val, Endian.little);
  }
  return bytes;
}

Uint8List _silencePcm16(int durationMs, {int sampleRate = 16000}) {
  final sampleCount = (sampleRate * durationMs) ~/ 1000;
  return Uint8List(sampleCount * 2);
}

void _emitSpeechBurst(
  _FakeAudioCaptureService capture, {
  required int startMs,
  int speechMs = 600,
  int silenceMs = 1200,
}) {
  capture.emitFrame(
    AudioPcmFrame(
      channel: AudioChannel.mic,
      sampleRate: 16000,
      pcm16: _tonePcm16(speechMs),
      rms: 0.45,
      timestampMs: startMs,
    ),
  );
  capture.emitFrame(
    AudioPcmFrame(
      channel: AudioChannel.mic,
      sampleRate: 16000,
      pcm16: _silencePcm16(silenceMs),
      rms: 0.0,
      timestampMs: startMs + speechMs,
    ),
  );
}

void main() {
  group('P1.3 LiveTranscriptionService bounded FIFO queue & cancellation', () {
    test(
      'preserves strict FIFO turn order even when earlier segment is slower',
      () async {
        final capture = _FakeAudioCaptureService();
        final ffi = _TrackingFfiEngine();
        final firstGate = Completer<void>();
        var requestIndex = 0;

        final mockClient = MockClient((request) async {
          requestIndex += 1;
          final idx = requestIndex;
          if (idx == 1) {
            await firstGate.future;
          }
          return http.Response(
            jsonEncode({'text': 'segment-$idx'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final service = LiveTranscriptionService(
          audioCapture: capture,
          httpClient: mockClient,
          ffiEngine: ffi,
          maxPendingSegments: 8,
        );

        final turns = <TranscriptTurn>[];
        final sub = service.finalTurns.listen(turns.add);

        service.start(
          sessionId: 'sess-fifo',
          settings: const WorkspaceSettings(
            whisperServerUrl: 'http://127.0.0.1:8082',
          ),
          providers: const [],
        );

        _emitSpeechBurst(capture, startMs: 0);
        _emitSpeechBurst(capture, startMs: 2000);
        _emitSpeechBurst(capture, startMs: 4000);

        // Give the first request a tick to enter MockClient while segments 2 & 3 wait queued.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(service.inFlightTranscriptions, 1);
        expect(service.queuedSegments, 2);

        firstGate.complete();
        await service.stop(flush: true);

        expect(turns.map((t) => t.text).toList(), [
          'segment-1',
          'segment-2',
          'segment-3',
        ]);
        expect(service.droppedSegments, 0);
        expect(ffi.releaseCallCount, 1);

        await sub.cancel();
        await service.dispose();
        capture.dispose();
      },
    );

    test(
      'applies oldest-first backpressure when queue exceeds maxPendingSegments',
      () async {
        final capture = _FakeAudioCaptureService();
        final firstGate = Completer<void>();
        var requestIndex = 0;

        final mockClient = MockClient((request) async {
          requestIndex += 1;
          final idx = requestIndex;
          if (idx == 1) {
            await firstGate.future;
          }
          return http.Response(
            jsonEncode({'text': 'turn-$idx'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final service = LiveTranscriptionService(
          audioCapture: capture,
          httpClient: mockClient,
          maxPendingSegments: 2,
        );

        final turns = <TranscriptTurn>[];
        final sub = service.finalTurns.listen(turns.add);

        service.start(
          sessionId: 'sess-cap',
          settings: const WorkspaceSettings(
            whisperServerUrl: 'http://127.0.0.1:8082',
          ),
          providers: const [],
        );

        // Segment 1 starts executing immediately; segments 2..5 enter queue (cap = 2 -> 2 dropped).
        for (var i = 0; i < 5; i++) {
          _emitSpeechBurst(capture, startMs: i * 2000);
        }

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(service.queuedSegments, 2);
        expect(service.droppedSegments, 2);

        firstGate.complete();
        await service.stop(flush: true);

        expect(turns.length, 3);

        await sub.cancel();
        await service.dispose();
        capture.dispose();
      },
    );

    test(
      'stop(flush: false) discards queued segments and suppresses late turns',
      () async {
        final capture = _FakeAudioCaptureService();
        final firstGate = Completer<void>();

        final mockClient = MockClient((request) async {
          await firstGate.future;
          return http.Response(
            jsonEncode({'text': 'late-turn'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final service = LiveTranscriptionService(
          audioCapture: capture,
          httpClient: mockClient,
        );

        final turns = <TranscriptTurn>[];
        final sub = service.finalTurns.listen(turns.add);

        service.start(
          sessionId: 'sess-abort',
          settings: const WorkspaceSettings(
            whisperServerUrl: 'http://127.0.0.1:8082',
          ),
          providers: const [],
        );

        _emitSpeechBurst(capture, startMs: 0);
        _emitSpeechBurst(capture, startMs: 2000);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        await service.stop(flush: false);
        expect(service.queuedSegments, 0);

        // Complete the in-flight request AFTER stop(flush: false); no turn should emit.
        firstGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(turns, isEmpty);

        await sub.cancel();
        await service.dispose();
        capture.dispose();
      },
    );
  });

  group('P2.4 Hugging Face mirror resolution & settings persistence', () {
    test('rewrites huggingface.co URLs for hf_mirror and custom origins only', () {
      const hfUrl =
          'https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano/resolve/main/model.gguf?download=true';
      const ghUrl =
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.12/model.tar.bz2';

      expect(
        ModelDownloadService.resolveDownloadUrl(hfUrl, mirror: 'official'),
        hfUrl,
      );
      expect(
        ModelDownloadService.resolveDownloadUrl(hfUrl, mirror: 'hf_mirror'),
        'https://hf-mirror.com/CohereLabs/cohere-transcribe-2.0-nano/resolve/main/model.gguf?download=true',
      );
      expect(
        ModelDownloadService.resolveDownloadUrl(
          hfUrl,
          mirror: 'mirror.example.internal/hf-proxy/',
        ),
        'https://mirror.example.internal/hf-proxy/CohereLabs/cohere-transcribe-2.0-nano/resolve/main/model.gguf?download=true',
      );
      expect(
        ModelDownloadService.resolveDownloadUrl(
          'https://www.huggingface.co/org/repo/resolve/main/f.bin',
          mirror: 'http://127.0.0.1:9000',
        ),
        'http://127.0.0.1:9000/org/repo/resolve/main/f.bin',
      );
      // Non-HF hosts remain untouched
      expect(
        ModelDownloadService.resolveDownloadUrl(ghUrl, mirror: 'hf_mirror'),
        ghUrl,
      );
      // Invalid mirror safely falls back to original URL
      expect(
        ModelDownloadService.resolveDownloadUrl(hfUrl, mirror: 'not a :// url'),
        hfUrl,
      );
    });

    test('WorkspaceSettings round-trips huggingFaceMirror in JSON', () {
      const settings = WorkspaceSettings(huggingFaceMirror: 'hf_mirror');
      final restored = WorkspaceSettings.fromJson(settings.toJson());
      expect(restored.huggingFaceMirror, 'hf_mirror');

      const defaultRestored = WorkspaceSettings();
      expect(defaultRestored.huggingFaceMirror, 'official');
      expect(
        WorkspaceSettings.fromJson(const {}).huggingFaceMirror,
        'official',
      );
    });
  });

  group(
    'P0.1/P2.5 NativeFfiEngine, LocalRuntime parallel status & HardwareAdvisor',
    () {
      test('NativeFfiEngineService.releaseCachedModels is a safe no-op when unloaded', () async {
        final engine = NativeFfiEngineService();
        expect(await engine.releaseCachedModels(), isFalse);
      });

      test(
        'LocalRuntimeService.inspectAllStatuses probes all 4 roles in parallel',
        () async {
          final requestedPaths = <String>[];
          final client = MockClient((request) async {
            requestedPaths.add(request.url.toString());
            return http.Response('{"status":"ok"}', 200);
          });

          final runtime = LocalRuntimeService(httpClient: client);
          final statuses = await runtime.inspectAllStatuses(
            const WorkspaceSettings(),
          );

          expect(statuses.length, LocalRuntimeService.allRoles.length);
          expect(
            statuses.keys.toList(),
            containsAll(LocalRuntimeService.allRoles),
          );
          expect(statuses.values.every((s) => s.running), isTrue);
          expect(requestedPaths.length, 4);
        },
      );

      test('HardwareAdvisorService recommends Cohere Transcribe 2.0 Nano on non-Chinese tiers and preserves SenseVoice for Chinese mobile', () async {
        final advisor = HardwareAdvisorService();

        final flagshipEn = await advisor.runBenchmark(
          benchmarkIterations: 1000,
          preferredLanguage: 'en',
          isMobileOverride: true,
          ramGbOverride: 12,
        );
        expect(flagshipEn.recommendedAsrId, 'cohere-transcribe-2-nano-q5_k');

        final flagshipZh = await advisor.runBenchmark(
          benchmarkIterations: 1000,
          preferredLanguage: 'zh',
          isMobileOverride: true,
          ramGbOverride: 12,
        );
        expect(flagshipZh.recommendedAsrId, 'sensevoice-small-int8');

        final compactDesktopEn = await advisor.runBenchmark(
          benchmarkIterations: 1000,
          preferredLanguage: 'en',
          isMobileOverride: false,
          ramGbOverride: 8,
        );
        expect(
          compactDesktopEn.recommendedAsrId,
          'cohere-transcribe-2-nano-q5_k',
        );
      });
    },
  );
}
