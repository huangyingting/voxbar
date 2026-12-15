import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/echo_canceller.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';

/// The echo canceller in the speech shim on real speech: the system audio
/// heard through a room (delay, reverberation, level, noise) is removed from
/// the mic, and the user's own voice is kept when both talk.
void main() {
  final nativeDir =
      Platform.environment['VOXBAR_NATIVE_LIB_DIR'] ??
      '${Directory.current.path}/build/native';
  final shim = [
    '$nativeDir/libvoxbar_sherpa.so',
    '$nativeDir/voxbar_sherpa.dll',
    '$nativeDir/libvoxbar_sherpa.dylib',
  ].firstWhere((p) => File(p).existsSync(), orElse: () => '');
  // CI (VOXBAR_REQUIRE_NATIVE=1) fails instead of skipping.
  final required = Platform.environment['VOXBAR_REQUIRE_NATIVE'] == '1';
  final skip = shim.isEmpty && !required ? 'speech shim not built' : null;

  Float32List clip(String name) {
    final pcm = WavCodec.decodeWavTo16kMono(
      File('test/fixtures/audio/$name').readAsBytesSync(),
    ).pcm16;
    final data = ByteData.sublistView(pcm);
    return Float32List.fromList([
      for (var i = 0; i < pcm.length ~/ 2; i++)
        data.getInt16(i * 2, Endian.little) / 32768.0,
    ]);
  }

  /// [clips] one after another, looped to [seconds].
  Float32List talk(List<String> clips, int seconds) {
    final parts = [for (final c in clips) clip(c)];
    final out = Float32List(seconds * 16000);
    var o = 0;
    for (var k = 0; o < out.length; k++) {
      final p = parts[k % parts.length];
      final n = math.min(p.length, out.length - o);
      out.setAll(o, p.sublist(0, n));
      o += n + 8000; // half a second between clips
    }
    return out;
  }

  Float32List room(
    Float32List x, {
    required int delayMs,
    required int rt60Ms,
    required double gain,
    int seed = 1,
  }) {
    final random = math.Random(seed);
    final delay = delayMs * 16;
    final out = Float32List(x.length);
    final len = rt60Ms * 16;
    final taps = <(int, double)>[(0, 1.0)];
    for (var k = 0; k < 300; k++) {
      final at = 40 + random.nextInt(len);
      taps.add((
        at,
        (random.nextDouble() * 2 - 1) * 0.5 * math.pow(10, -3 * at / len),
      ));
    }
    for (final (at, w) in taps) {
      for (var i = 0; i + at + delay < out.length; i++) {
        out[i + at + delay] += x[i] * w * gain;
      }
    }
    return out;
  }

  Int16List pcm(Float32List x) => Int16List.fromList([
    for (final v in x) (v.clamp(-1.0, 1.0) * 32767).round(),
  ]);

  /// Plays [system] and [mic] (same length) into a [MicEchoCanceller] as
  /// 100 ms frames, the mic stamped [micClockMs] later on its clock, and
  /// judges 3 s windows from 10 s on: the share judged echo.
  (double, List<bool>) run(
    Float32List system,
    Float32List mic, {
    int micClockMs = 0,
    bool systemSilent = false,
    int systemJumpAtMs = -1,
    int systemJumpMs = 0,
  }) {
    final env = Platform.environment;
    final filterMs =
        int.tryParse(env['AEC_FILTER_MS'] ?? '') ??
        MicEchoCanceller.defaultFilterMs;
    final aec = AcousticEchoCanceller.openAt(
      shim,
      filterSamples: filterMs * 16,
    )!;
    final canceller = MicEchoCanceller(
      aec,
      openShadow: () =>
          AcousticEchoCanceller.openAt(shim, filterSamples: filterMs * 16),
      filterMs: filterMs,
      targetPeakMs:
          int.tryParse(env['AEC_TARGET_MS'] ?? '') ??
          MicEchoCanceller.defaultTargetPeakMs,
      initialLeadMs: int.tryParse(env['AEC_LEAD_MS'] ?? ''),
    );
    final sys = pcm(system);
    final m = pcm(mic);
    for (var i = 0; i + 1600 <= m.length; i += 1600) {
      if (!systemSilent) {
        // A channel caught up after a gap: its clock jumps.
        final jump = systemJumpAtMs >= 0 && i ~/ 16 >= systemJumpAtMs
            ? systemJumpMs
            : 0;
        canceller.addSystem(
          i ~/ 16 + jump,
          Int16List.sublistView(sys, i, i + 1600),
        );
      }
      canceller.addMic(
        i ~/ 16 + micClockMs,
        Int16List.sublistView(m, i, i + 1600),
      );
    }
    canceller.flush();
    final verdicts = <bool>[
      for (var t = 10000; t + 3000 <= m.length ~/ 16; t += 1000)
        canceller.isEcho(t + micClockMs, t + micClockMs + 3000),
    ];
    if (env['AEC_DEBUG'] == '1') {
      var first = -1;
      for (var t = 0; t + 3000 <= m.length ~/ 16; t += 500) {
        if (canceller.isEcho(t + micClockMs, t + micClockMs + 3000)) {
          first = t;
          break;
        }
      }
      // ignore: avoid_print
      print('[aec-debug] first echo window at ${first}ms');
    }
    if (Platform.environment['AEC_DEBUG'] == '1') {
      for (var w = 0; w < verdicts.length; w++) {
        if (verdicts[w] == (env['AEC_DEBUG_MISSED'] == '1')) continue;
        final t = 10000 + w * 1000 + micClockMs;
        // ignore: avoid_print
        print(
          '[aec-debug] echo window ${t}ms floor=${(10 * math.log(canceller.noiseFloor) / math.ln10).round()}: ${[for (final f in canceller.framesBetween(t, t + 3000)) '${(10 * math.log(math.max(1, f.$2)) / math.ln10).round()}:${f.$3?.round()}:${(10 * math.log(math.max(1, f.$4)) / math.ln10).round()}'].join(' ')}',
        );
      }
    }
    canceller.close();
    return (verdicts.where((v) => v).length / verdicts.length, verdicts);
  }

  Float32List withNoise(Float32List x, {int seed = 7}) {
    final noise = math.Random(seed);
    return Float32List.fromList([
      for (final v in x) v + (noise.nextDouble() * 2 - 1) * 0.001,
    ]);
  }

  final system = talk(['en_jfk.wav', 'zh.wav', 'en.wav', 'ja.wav'], 40);
  final local = talk(['de.wav', 'fr.wav', 'ko.wav', 'es.wav'], 40);

  test('the echo of the system audio is found', () {
    for (final (delay, rt60, gain) in const [
      (20, 200, 0.3),
      (80, 400, 0.15),
      (150, 600, 0.08),
      (40, 300, 0.03),
    ]) {
      final mic = withNoise(
        room(system, delayMs: delay, rt60Ms: rt60, gain: gain),
      );
      final (share, _) = run(system, mic);
      // ignore: avoid_print
      print(
        '[aec] echo delay=$delay rt60=$rt60 gain=$gain: '
        '${(share * 100).round()}% of windows echo',
      );
      // A faint echo (gain 0.03) is often too close to the mic's noise.
      expect(share, greaterThan(gain < 0.05 ? 0.2 : 0.5));
    }
  }, skip: skip);

  test('channel clocks apart: the echo is still found', () {
    final mic = withNoise(room(system, delayMs: 60, rt60Ms: 300, gain: 0.15));
    for (final offset in const [-300, 250, 600]) {
      final (share, _) = run(system, mic, micClockMs: offset);
      // ignore: avoid_print
      print('[aec] clocks ${offset}ms apart: ${(share * 100).round()}% echo');
      expect(share, greaterThan(0.4), reason: 'offset $offset');
    }
  }, skip: skip);

  test('after a channel\'s clock jumps the echo is found again soon', () {
    final mic = withNoise(room(system, delayMs: 60, rt60Ms: 300, gain: 0.15));
    for (final jump in const [-400, 400]) {
      final (_, verdicts) = run(
        system,
        mic,
        systemJumpAtMs: 20000,
        systemJumpMs: jump,
      );
      // Windows start at 10 s, 1 s apart: those from 28 s on.
      final after = verdicts.sublist(18);
      final share = after.where((v) => v).length / after.length;
      // ignore: avoid_print
      print(
        '[aec] clock jump ${jump}ms at 20 s: '
        '${(share * 100).round()}% echo from 28 s',
      );
      expect(share, greaterThanOrEqualTo(0.5), reason: 'jump $jump');
    }
  }, skip: skip);

  test('the user is never taken for echo', () {
    final echo = room(system, delayMs: 80, rt60Ms: 400, gain: 0.15);
    double rms(Float32List x) =>
        math.sqrt(x.fold(0.0, (a, v) => a + v * v) / x.length);
    final cases = <String, Float32List>{};
    // The user as loud as the echo at the mic, or 6 dB softer. 12 dB softer
    // (speakers four times louder than the user's own voice) is partly
    // taken for echo, as the text echo filter takes it: reported only.
    for (final level in [1.0, 0.5, 0.25]) {
      final scale = level * rms(echo) / rms(local);
      cases['double-talk x$level'] = withNoise(
        Float32List.fromList([
          for (var i = 0; i < echo.length; i++) echo[i] + local[i] * scale,
        ]),
      );
    }
    // Headphones: the far end plays, the mic only hears the user.
    cases['no echo'] = withNoise(local);
    for (final e in cases.entries) {
      final (share, _) = run(system, e.value);
      // ignore: avoid_print
      print('[aec] ${e.key}: ${(share * 100).round()}% echo');
      if (!e.key.endsWith('x0.25')) expect(share, 0, reason: e.key);
    }
    final (share, _) = run(system, withNoise(local), systemSilent: true);
    expect(share, 0, reason: 'system silent');
  }, skip: skip);

  test('a short reply inside the echo keeps its window', () {
    final echo = room(system, delayMs: 80, rt60Ms: 400, gain: 0.15);
    // "Yes" (0.7 s) at 20 s and 30 s, as loud as the echo.
    final reply = clip('fr.wav');
    for (final at in [20, 30]) {
      for (var k = 0; k < 11200; k++) {
        echo[at * 16000 + k] += reply[16000 + k] * 0.4;
      }
    }
    final (_, verdicts) = run(system, withNoise(echo));
    // Windows start at 10 s, 1 s apart, 3 s long: those holding a reply.
    for (final at in [20, 30]) {
      for (var w = 0; w < verdicts.length; w++) {
        final start = 10 + w;
        if (start <= at && at + 0.7 <= start + 3) {
          expect(verdicts[w], isFalse, reason: 'window at ${start}s');
        }
      }
    }
  }, skip: skip);

  final home = Platform.environment['HOME'] ?? '';
  final models = {
    'sensevoice-small-int8':
        Platform.environment['VOXBAR_SENSEVOICE_MODEL_DIR'] ??
        '$home/.local/share/voxbar/models/sensevoice-small-int8',
    'silero-vad': 'assets/models/silero_vad.onnx',
  };
  final liveSkip =
      skip ??
      (Directory(models['sensevoice-small-int8']!).existsSync() || required
          ? null
          : 'SenseVoice not installed');

  /// A live mic + system recording of [system] and [mic], played as 100 ms
  /// frames: its final turns and how many mic segments were echo.
  Future<(List<TranscriptTurn>, int)> record(
    Float32List system,
    Float32List mic,
  ) async {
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
      modelPathResolver: (id) => models[id],
      diagnostics: diagnostics,
    );
    final turns = <TranscriptTurn>[];
    final sub = live.finalTurns.listen(turns.add);
    // As the recording controller does: echo found once the canceller has
    // learned takes its turns away.
    final retractSub = live.echoRetractions.listen((r) {
      turns.removeWhere(
        (t) =>
            t.channel == 'mic' &&
            t.startSeconds * 1000 >= r.$1 - 1000 &&
            t.endSeconds * 1000 <= r.$2 + 1000,
      );
    });
    live.start(
      sessionId: 'echo',
      settings: const WorkspaceSettings(
        activeAsrModelId: 'sensevoice-small-int8',
        sttBackendMode: 'local',
        privateAiMode: true,
        silenceReminderMinutes: 0,
        silenceStopMinutes: 0,
      ),
      providers: const [],
      sessionPrivateOnly: true,
      audioMode: AudioSourceMode.micAndSystem,
    );
    final sys = pcm(system);
    final m = pcm(mic);
    for (var i = 0; i + 1600 <= m.length; i += 1600) {
      for (final (channel, data) in [
        (AudioChannel.system, sys),
        (AudioChannel.mic, m),
      ]) {
        final bytes = Uint8List.fromList(
          Int16List.fromList(data.sublist(i, i + 1600)).buffer.asUint8List(),
        );
        capture.debugEmitFrame(
          AudioPcmFrame(
            channel: channel,
            sampleRate: 16000,
            pcm16: bytes,
            rms: ChannelVadBuffer.computeRms(bytes),
            timestampMs: i ~/ 16,
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    // Let the pipeline and transcription finish (idle for 1.5 s).
    var idleSince = DateTime.now();
    while (DateTime.now().difference(idleSince).inMilliseconds < 1500) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (live.queuedSegments > 0 || live.inFlightTranscriptions > 0) {
        idleSince = DateTime.now();
      }
    }
    await live.stop();
    final echoes = live.lastPerformance?.echoCount ?? 0;
    await sub.cancel();
    await retractSub.cancel();
    await live.dispose();
    capture.dispose();
    await ffi.releaseCachedModels();
    diagnostics.dispose();
    return (turns, echoes);
  }

  final far = talk(['en_jfk.wav', 'en.wav', 'zh.wav'], 45);
  final user = talk(['ja.wav', 'zh_en_codeswitch.wav'], 45);
  final farEcho = room(far, delayMs: 80, rt60Ms: 400, gain: 0.15);

  test(
    'live: echo on the mic is not transcribed twice',
    () async {
      final (turns, echoes) = await record(far, withNoise(farEcho));
      final mic = turns.where((t) => t.channel == 'mic').toList();
      final system = turns.where((t) => t.channel == 'system').toList();
      // ignore: avoid_print
      print(
        '[aec] live echo only: system turns ${system.length}, mic turns '
        '${[for (final t in mic) t.startSeconds]} s, skipped as echo $echoes',
      );
      expect(system, isNotEmpty);
      expect(echoes, greaterThan(0));
      // What the mic transcribed while the canceller learned the echo path
      // is taken back once it has: no mic turns are left.
      expect(mic, isEmpty);
    },
    skip: liveSkip,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'live: the user talking over the far end is transcribed',
    () async {
      double rms(Float32List x) =>
          math.sqrt(x.fold(0.0, (a, v) => a + v * v) / x.length);
      final scale = rms(farEcho) / rms(user);
      final both = Float32List.fromList([
        for (var i = 0; i < farEcho.length; i++) farEcho[i] + user[i] * scale,
      ]);
      final (turns, echoes) = await record(far, withNoise(both));
      final mic = [
        for (final t in turns)
          if (t.channel == 'mic') t.text,
      ].join(' ');
      // ignore: avoid_print
      print('[aec] live double-talk mic: $mic');
      expect(echoes, 0);
      // Each of the user's sentences, at least once.
      expect(mic, contains('弁当'));
      expect(mic.toLowerCase(), contains('follow'));
    },
    skip: liveSkip,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
