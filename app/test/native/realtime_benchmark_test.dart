@Tags(['native', 'benchmark'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/performance_monitor.dart';

import '../support/native_env.dart';

/// Real-time transcription benchmark: replays speech into the live pipeline
/// at the speed it was spoken, with the real speech engines, and prints where
/// the time goes (UI-isolate work, event-loop lag, decode multiplier,
/// end-of-speech → text latency, CPU per minute).
///
/// Opt in (it runs in real time):
///
///   VOXBAR_BENCH=1 [VOXBAR_BENCH_SECONDS=120] \
///   [VOXBAR_BENCH_MODEL=sensevoice-small-int8|cohere-transcribe-2-nano-q5_k] \
///   flutter test test/native/realtime_benchmark_test.dart
///
/// Needs the speech libraries and models (test/support/native_env.dart);
/// with VOXBAR_REQUIRE_NATIVE=1 a missing one fails the run.
///
/// Fails if live audio work holds up the UI isolate (over 16 ms in more than
/// 1 frame in 500) or text arrives late:
/// the bounds CI checks (VOXBAR_BENCH_MAX_P95_MS overrides the latency one).
void main() {
  final env = Platform.environment;
  final modelId = env['VOXBAR_BENCH_MODEL'] ?? 'sensevoice-small-int8';
  final seconds = int.tryParse(env['VOXBAR_BENCH_SECONDS'] ?? '') ?? 120;
  final maxP95Ms = int.tryParse(env['VOXBAR_BENCH_MAX_P95_MS'] ?? '') ?? 3000;
  final skip = env['VOXBAR_BENCH'] != '1'
      ? 'set VOXBAR_BENCH=1 to run (real time)'
      : NativeEnv.skipUnless(
          libs: ['voxbar_sherpa', 'voxbar_crispasr'],
          models: [modelId],
        );

  test(
    'real-time pipeline',
    () async {
      final diagnostics = DiagnosticsService(enableFileLogging: false);
      final ffi = NativeFfiEngineService(
        additionalSearchPaths: [NativeEnv.libDir],
        diagnostics: diagnostics,
      );
      await ffi.probeAllEnginesAsync();
      final capture = AudioCaptureService(diagnostics: diagnostics);
      final live = LiveTranscriptionService(
        audioCapture: capture,
        ffiEngine: ffi,
        modelPathResolver: NativeEnv.model,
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
          silenceReminderMinutes: 0,
          silenceStopMinutes: 0,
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
      _summarize(modelId, seconds, live.measuredRealtimeFactor, report);
      expect(turns, isNotEmpty);
      // The speech model ran (not a placeholder for missing libraries).
      expect(report.finalDecodeSeconds, greaterThan(0), reason: '$report');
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

/// A row of the CI run's summary: the same numbers for every platform.
void _summarize(String model, int seconds, double? rtf, PerformanceReport r) {
  final path = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (path == null || path.isEmpty) return;
  String cpu() {
    try {
      if (Platform.isMacOS) {
        return (Process.runSync('sysctl', [
                  '-n',
                  'machdep.cpu.brand_string',
                ]).stdout
                as String)
            .trim();
      }
      if (Platform.isLinux) {
        return RegExp(r'model name\s*:\s*(.*)')
                .firstMatch(File('/proc/cpuinfo').readAsStringSync())
                ?.group(1)
                ?.trim() ??
            '';
      }
      return Platform.environment['PROCESSOR_IDENTIFIER'] ?? '';
    } catch (_) {
      return '';
    }
  }

  final file = File(path);
  if (!file.readAsStringSync().contains('| Platform | CPU |')) {
    file.writeAsStringSync(
      '### Real-time transcription benchmark\n\n'
      '| Platform | CPU | Model | Seconds | CPU s per minute | Decode speed (RTF) | Text latency p95 | Extra decodes |\n'
      '| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |\n',
      mode: FileMode.append,
    );
  }
  file.writeAsStringSync(
    '| ${Platform.operatingSystem} | ${cpu()} (${Platform.numberOfProcessors}) '
    '| $model | $seconds | ${r.cpuPerMinute?.toStringAsFixed(1) ?? '-'} '
    '| ${rtf?.toStringAsFixed(3) ?? '-'} | ${r.textLatencyP95Ms} ms '
    '| ${((r.decodeMultiplier - 1) * 100).round()}% |\n',
    mode: FileMode.append,
  );
}
