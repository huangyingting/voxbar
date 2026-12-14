import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';

/// Real-time transcription benchmark: replays speech into the live pipeline
/// at the speed it was spoken, with the real speech engines, and prints where
/// the time goes (UI-isolate work, event-loop lag, decode multiplier,
/// end-of-speech → text latency, CPU per minute).
///
/// Opt in (it runs in real time):
///
///   VOXBAR_BENCH=1 [VOXBAR_BENCH_SECONDS=120] \
///   [VOXBAR_BENCH_MODEL=sensevoice-small-int8|cohere-transcribe-2-nano-q5_k] \
///   flutter test test/realtime_pipeline_benchmark_test.dart
///
/// Needs the native shims in build/native (or VOXBAR_NATIVE_LIB_DIR) and the
/// models in ~/.local/share/voxbar/models (or VOXBAR_SENSEVOICE_MODEL_DIR /
/// VOXBAR_COHERE_MODEL_PATH), like local_asr_integration_test.dart; with
/// VOXBAR_REQUIRE_NATIVE=1 a missing one fails the run instead of skipping.
///
/// Fails if live audio work holds up the UI isolate (over 16 ms in more than
/// 1 frame in 500) or text arrives late:
/// the bounds CI checks (VOXBAR_BENCH_MAX_P95_MS overrides the latency one).
void main() {
  final env = Platform.environment;
  final home = env['HOME'] ?? '';
  final nativeDir =
      env['VOXBAR_NATIVE_LIB_DIR'] ?? '${Directory.current.path}/build/native';
  final modelsDir = '$home/.local/share/voxbar/models';
  final modelId = env['VOXBAR_BENCH_MODEL'] ?? 'sensevoice-small-int8';
  final seconds = int.tryParse(env['VOXBAR_BENCH_SECONDS'] ?? '') ?? 120;
  final paths = <String, String>{
    'sensevoice-small-int8':
        env['VOXBAR_SENSEVOICE_MODEL_DIR'] ??
        '$modelsDir/sensevoice-small-int8',
    'cohere-transcribe-2-nano-q5_k':
        env['VOXBAR_COHERE_MODEL_PATH'] ??
        '$modelsDir/cohere-transcribe-2-nano-q5_k.gguf',
    'silero-vad': 'assets/models/silero_vad.onnx',
  };
  final maxP95Ms = int.tryParse(env['VOXBAR_BENCH_MAX_P95_MS'] ?? '') ?? 3000;
  final skip = env['VOXBAR_BENCH'] != '1'
      ? 'set VOXBAR_BENCH=1 to run (real time)'
      : env['VOXBAR_REQUIRE_NATIVE'] == '1'
      ? null
      : !File('$nativeDir/libvoxbar_sherpa.so').existsSync() ||
            FileSystemEntity.typeSync(paths[modelId] ?? '') ==
                FileSystemEntityType.notFound
      ? 'native shims or $modelId not found'
      : null;

  test(
    'real-time pipeline',
    () async {
      final diagnostics = DiagnosticsService(enableFileLogging: false);
      final ffi = NativeFfiEngineService(
        additionalSearchPaths: [nativeDir],
        diagnostics: diagnostics,
      );
      await ffi.probeAllEnginesAsync();
      final capture = AudioCaptureService(diagnostics: diagnostics);
      final live = LiveTranscriptionService(
        audioCapture: capture,
        ffiEngine: ffi,
        modelPathResolver: (id) => paths[id],
        diagnostics: diagnostics,
      );
      final turns = <TranscriptTurn>[];
      final sub = live.finalTurns.listen(turns.add);

      final pcm = _playlist();
      live.start(
        sessionId: 'bench',
        settings: WorkspaceSettings(
          activeAsrModelId: modelId,
          sttBackendMode: 'local',
          transcriptionLanguage: 'zh,en',
          privateAiMode: true,
          inactivityAutoPauseSec: 0,
          inactivityAutoStopSec: 0,
        ),
        providers: const [],
        sessionPrivateOnly: true,
        audioMode: AudioSourceMode.microphone,
      );

      // 100 ms frames on the wall clock, catching up if a timer fires late.
      const frameBytes = 3200;
      final clock = Stopwatch()..start();
      var sent = 0;
      final done = Completer<void>();
      final timer = Timer.periodic(const Duration(milliseconds: 20), (t) {
        final due = clock.elapsedMilliseconds ~/ 100;
        while (sent < due) {
          final offset = (sent * frameBytes) % (pcm.length - frameBytes);
          final frame = Uint8List.sublistView(pcm, offset, offset + frameBytes);
          capture.debugEmitFrame(
            AudioPcmFrame(
              channel: AudioChannel.mic,
              sampleRate: 16000,
              pcm16: frame,
              rms: ChannelVadBuffer.computeRms(frame),
              timestampMs: sent * 100,
            ),
          );
          sent++;
        }
        if (clock.elapsed.inSeconds >= seconds && !done.isCompleted) {
          t.cancel();
          done.complete();
        }
      });
      await done.future;
      timer.cancel();
      await live.stop();
      await sub.cancel();
      final report = live.lastPerformance!;
      // ignore: avoid_print
      print(
        '\n[bench] model=$modelId seconds=$seconds turns=${turns.length} rtf=${live.measuredRealtimeFactor?.toStringAsFixed(3)}\n'
        '[bench] $report\n',
      );
      expect(turns, isNotEmpty);
      // The UI isolate only forwards frames (segmenting is on the pipeline
      // isolate): no more than 1 in 500 takes a display frame (a shared CI
      // machine pauses now and then), and the event loop stays responsive.
      expect(
        report.slowFrameCount,
        lessThanOrEqualTo(report.frameCount ~/ 500),
        reason: '$report',
      );
      expect(report.loopLagP95Ms, lessThan(50), reason: '$report');
      // Text follows the end of speech without a growing backlog.
      expect(report.textLatencyP95Ms, lessThan(maxP95Ms), reason: '$report');
      await live.dispose();
      capture.dispose();
      await ffi.releaseCachedModels();
      diagnostics.dispose();
    },
    skip: skip,
    timeout: Timeout(Duration(seconds: seconds + 120)),
  );
}

/// The speech fixtures one after another with pauses of 1-3 s, as 16 kHz
/// mono PCM16.
Uint8List _playlist() {
  const files = [
    'en_jfk.wav',
    'zh.wav',
    'en.wav',
    'zh_en_codeswitch.wav',
    'ja.wav',
    'zh.wav',
    'en_jfk.wav',
    'zh_en_codeswitch.wav',
  ];
  final out = BytesBuilder();
  for (var i = 0; i < files.length; i++) {
    final decoded = WavCodec.decodeWavTo16kMono(
      File('test/fixtures/audio/${files[i]}').readAsBytesSync(),
    );
    out.add(decoded.pcm16);
    out.add(Uint8List(16000 * 2 * (1 + i % 3)));
  }
  return out.toBytes();
}
