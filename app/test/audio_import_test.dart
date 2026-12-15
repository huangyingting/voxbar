import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/services/audio_transcode_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';

/// Recordings people import (phone memos, meeting apps' recordings, mp3s)
/// become 16 kHz mono WAV: the platform's codecs in the speech shim
/// (Windows here in CI; Android and Apple share the C entry point), ffmpeg
/// or GStreamer on Linux.
void main() {
  final env = Platform.environment;
  final nativeDir =
      env['VOXBAR_NATIVE_LIB_DIR'] ?? '${Directory.current.path}/build/native';
  final shim = [
    '$nativeDir/libvoxbar_sherpa.so',
    '$nativeDir/voxbar_sherpa.dll',
    '$nativeDir/libvoxbar_sherpa.dylib',
  ].firstWhere((path) => File(path).existsSync(), orElse: () => '');
  final required = env['VOXBAR_REQUIRE_NATIVE'] == '1';
  const service = AudioTranscodeService();
  const fixtures = 'test/fixtures/audio';

  Future<bool> canDecode() async {
    if (shim.isNotEmpty && !Platform.isLinux) return true;
    if (await service.hasFfmpeg()) return true;
    try {
      return (await Process.run('gst-launch-1.0', ['--version'])).exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Float32List samples(Uint8List pcm16) {
    final data = ByteData.sublistView(pcm16);
    return Float32List.fromList([
      for (var i = 0; i < pcm16.length ~/ 2; i++)
        data.getInt16(i * 2, Endian.little) / 32768.0,
    ]);
  }

  /// The best correlation of [a] and [b] within ±200 ms (decoders may keep
  /// the codec's priming: AAC's ~50 ms, MP3's ~80 ms of silence first, at
  /// any sample offset): searched in steps of 8 samples, then of 1.
  double similarity(Float32List a, Float32List b) {
    double at(int lag) {
      final n = math.min(a.length, b.length) - lag.abs();
      var sab = 0.0, saa = 0.0, sbb = 0.0;
      for (var i = 0; i < n; i++) {
        final x = a[i + math.max(0, lag)];
        final y = b[i + math.max(0, -lag)];
        sab += x * y;
        saa += x * x;
        sbb += y * y;
      }
      return sab / math.sqrt(saa * sbb + 1e-12);
    }

    var coarse = 0;
    var top = -1.0;
    for (var lag = -3200; lag <= 3200; lag += 8) {
      final r = at(lag);
      if (r > top) (coarse, top) = (lag, r);
    }
    var best = -1.0;
    for (var lag = coarse - 8; lag <= coarse + 8; lag++) {
      best = math.max(best, at(lag));
    }
    return best;
  }

  late Directory out;
  setUp(() async => out = await Directory.systemTemp.createTemp('vb_import_'));
  tearDown(() => out.delete(recursive: true));

  for (final (file, original, ms) in const [
    ('en_stereo44k.m4a', 'en.wav', 7150),
    ('zh.mp3', 'zh.wav', 5590),
    ('en_jfk.mp4', 'en_jfk.wav', 11000),
  ]) {
    test('imports $file', () async {
      if (!await canDecode()) {
        if (required) fail('no decoder for $file');
        markTestSkipped('no decoder here (shim, ffmpeg or GStreamer)');
        return;
      }
      final res = await service.importAudioToWav(
        sourcePath: '$fixtures/$file',
        outputDirectoryPath: out.path,
        decoderShimPath: shim.isEmpty ? null : shim,
      );
      // ignore: avoid_print
      print('[import] $file: ${res.engine}, ${res.durationMs} ms');
      if (!Platform.isLinux && shim.isNotEmpty) {
        expect(res.engine, 'platform-decoder');
      }
      final bytes = File(res.wavPath).readAsBytesSync();
      final header = ByteData.sublistView(bytes, 0, 44);
      expect(header.getUint16(22, Endian.little), 1, reason: 'mono');
      expect(header.getUint32(24, Endian.little), 16000, reason: 'rate');
      expect(res.durationMs, closeTo(ms, 150));
      final decoded = WavCodec.decodeWavTo16kMono(bytes);
      final reference = WavCodec.decodeWavTo16kMono(
        File('$fixtures/$original').readAsBytesSync(),
      );
      expect(
        similarity(samples(decoded.pcm16), samples(reference.pcm16)),
        greaterThan(0.95),
      );
    });
  }

  test('a file that is not audio says so', () async {
    final bogus = File('${out.path}/notes.m4a')..writeAsStringSync('hello');
    await expectLater(
      service.importAudioToWav(
        sourcePath: bogus.path,
        outputDirectoryPath: out.path,
        decoderShimPath: shim.isEmpty ? null : shim,
      ),
      throwsA(isA<AudioImportException>()),
    );
    await expectLater(
      service.importAudioToWav(
        sourcePath: '${out.path}/missing.mp3',
        outputDirectoryPath: out.path,
      ),
      throwsA(isA<AudioImportException>()),
    );
  });

  final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
  final sensevoice =
      env['VOXBAR_SENSEVOICE_MODEL_DIR'] ??
      '$home/.local/share/voxbar/models/sensevoice-small-int8';
  test(
    'an imported video is transcribed',
    () async {
      if (!await canDecode()) {
        if (required) fail('no decoder');
        markTestSkipped('no decoder here');
        return;
      }
      final res = await service.importAudioToWav(
        sourcePath: '$fixtures/en_jfk.mp4',
        outputDirectoryPath: out.path,
        decoderShimPath: shim.isEmpty ? null : shim,
      );
      final ffi = NativeFfiEngineService(
        additionalSearchPaths: [nativeDir],
        diagnostics: DiagnosticsService(enableFileLogging: false),
      );
      await ffi.probeAllEnginesAsync();
      final pcm = WavCodec.decodeWavTo16kMono(
        File(res.wavPath).readAsBytesSync(),
      ).pcm16;
      final text = await ffi.transcribeSherpaOnnxPcm16(
        modelDirOrFile: sensevoice,
        pcm16: Int16List.sublistView(Uint8List.fromList(pcm)),
      );
      await ffi.releaseCachedModels();
      expect(text?.text.toLowerCase(), contains('ask not what your country'));
    },
    skip: shim.isEmpty || !Directory(sensevoice).existsSync()
        ? (required ? null : 'needs the speech shim and SenseVoice')
        : null,
  );
}
