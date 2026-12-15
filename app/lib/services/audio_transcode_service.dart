import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'background_compute.dart';
import 'native_ffi_engine_service.dart';

class AudioTranscodeResult {
  const AudioTranscodeResult({
    required this.wavPath,
    required this.durationMs,
    required this.transcoded,
    required this.sourceFormat,
    required this.engine,
    this.warning,
  });

  final String wavPath;
  final int durationMs;
  final bool transcoded;
  final String sourceFormat;
  final String engine;
  final String? warning;
}

class MicSelfTestResult {
  const MicSelfTestResult({
    required this.passed,
    required this.peakRms,
    required this.averageRms,
    required this.sampleCount,
    required this.recordingPath,
    required this.message,
  });

  final bool passed;
  final double peakRms;
  final double averageRms;
  final int sampleCount;
  final String? recordingPath;
  final String message;
}

/// An audio file VoxBar couldn't turn into audio it can transcribe; the
/// message is for the user.
class AudioImportException implements Exception {
  const AudioImportException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Turns imported recordings (`.m4a`, `.mp3`, `.mp4`, `.aac`, `.wav`...)
/// into 16 kHz mono PCM16 WAV: the platform's codecs on Android, Apple and
/// Windows; ffmpeg or GStreamer on Linux. Also a deterministic WAV
/// generator and a microphone self-test helper.
class AudioTranscodeService {
  const AudioTranscodeService();

  static bool? _cachedHasFfmpeg;

  Future<bool> hasFfmpeg({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedHasFfmpeg != null) {
      return _cachedHasFfmpeg!;
    }
    try {
      final res = await Process.run('ffmpeg', [
        '-version',
      ]).timeout(const Duration(seconds: 5));
      _cachedHasFfmpeg = res.exitCode == 0;
      return _cachedHasFfmpeg!;
    } catch (_) {
      _cachedHasFfmpeg = false;
      return false;
    }
  }

  static String _sanitizeFileStem(String name) {
    final cleaned = name
        .replaceAll(RegExp(r'[^A-Za-z0-9._\-\u4e00-\u9fff]'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '_')
        .trim();
    return cleaned.isEmpty ? 'audio' : cleaned;
  }

  Future<AudioTranscodeResult> importAudioToWav({
    required String sourcePath,
    String? outputDirectoryPath,
    Duration ffmpegTimeout = const Duration(minutes: 5),
    String? decoderShimPath,
  }) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw AudioImportException('Audio file not found: $sourcePath');
    }

    final ext = p.extension(sourcePath).toLowerCase();
    final format = ext.startsWith('.') ? ext.substring(1) : 'raw';
    final outDir = outputDirectoryPath != null
        ? Directory(outputDirectoryPath)
        : Directory(
            p.join(
              (await getApplicationSupportDirectory()).path,
              'imported_audio',
            ),
          );
    await outDir.create(recursive: true);

    final baseName = _sanitizeFileStem(p.basenameWithoutExtension(sourcePath));
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final destWav = p.join(outDir.path, '${baseName}_$stamp.wav');

    if (ext == '.wav') {
      await sourceFile.copy(destWav);
      final duration = await _probeWavDurationMs(destWav);
      return AudioTranscodeResult(
        wavPath: destWav,
        durationMs: duration,
        transcoded: false,
        sourceFormat: 'wav',
        engine: 'direct-wav-copy',
      );
    }

    // The platform's own codecs (Android, Apple, Windows), in the speech
    // shim, off the UI isolate.
    if (decoderShimPath != null) {
      final (ms, error) = await _decodeWithShim(
        decoderShimPath,
        sourcePath,
        destWav,
      );
      if (ms >= 0) {
        return AudioTranscodeResult(
          wavPath: destWav,
          durationMs: ms,
          transcoded: true,
          sourceFormat: format,
          engine: 'platform-decoder',
        );
      }
      if (ms == -1 && !Platform.isLinux) {
        throw AudioImportException(
          "Couldn't read ${p.basename(sourcePath)}"
          '${error == null || error.isEmpty ? '' : ' ($error)'}.',
        );
      }
    }

    if (await hasFfmpeg()) {
      final proc = await Process.run('ffmpeg', [
        '-y',
        '-i',
        sourcePath,
        '-vn',
        '-ac',
        '1',
        '-ar',
        '16000',
        '-c:a',
        'pcm_s16le',
        destWav,
      ]).timeout(ffmpegTimeout);
      if (proc.exitCode == 0 && await File(destWav).exists()) {
        final duration = await _probeWavDurationMs(destWav);
        return AudioTranscodeResult(
          wavPath: destWav,
          durationMs: duration,
          transcoded: true,
          sourceFormat: format,
          engine: 'ffmpeg-16k-mono',
        );
      }
      throw AudioImportException(
        "Couldn't read ${p.basename(sourcePath)} (ffmpeg exit "
        '${proc.exitCode}).',
      );
    }

    // Linux without ffmpeg: GStreamer, which desktops usually have.
    if (Platform.isLinux && await _hasGstreamer()) {
      final proc = await Process.run('gst-launch-1.0', [
        '-q',
        'filesrc',
        'location=${_gstQuote(sourcePath)}',
        '!',
        'decodebin',
        '!',
        'audioconvert',
        '!',
        'audioresample',
        '!',
        'audio/x-raw,format=S16LE,channels=1,rate=16000',
        '!',
        'wavenc',
        '!',
        'filesink',
        'location=${_gstQuote(destWav)}',
      ]).timeout(ffmpegTimeout);
      if (proc.exitCode == 0 && await File(destWav).exists()) {
        final duration = await _probeWavDurationMs(destWav);
        return AudioTranscodeResult(
          wavPath: destWav,
          durationMs: duration,
          transcoded: true,
          sourceFormat: format,
          engine: 'gstreamer-16k-mono',
        );
      }
      throw AudioImportException(
        "Couldn't read ${p.basename(sourcePath)} (GStreamer exit "
        '${proc.exitCode}).',
      );
    }

    throw AudioImportException(
      Platform.isLinux
          ? 'To import .$format recordings, install ffmpeg or GStreamer.'
          : "Couldn't read ${p.basename(sourcePath)}.",
    );
  }

  static Future<(int, String?)> _decodeWithShim(
    String shim,
    String input,
    String output,
  ) => BackgroundCompute.run(
    () => decodeAudioFileWithShim(shim, input, output),
    debugLabel: 'decode_audio_file',
  );

  static Future<bool> _hasGstreamer() async {
    try {
      final res = await Process.run('gst-launch-1.0', ['--version']);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static String _gstQuote(String path) =>
      '"${path.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  /// Peak-normalizes 16-bit signed PCM audio to [targetPeak] (0.1..0.98) for
  /// clearer ASR recognition on quiet voice memos and laptop microphones.
  static Uint8List normalizePcm16(Uint8List pcm16, {double targetPeak = 0.85}) {
    final samples = pcm16.length ~/ 2;
    if (samples == 0) return Uint8List(0);
    final bd = ByteData.sublistView(pcm16);
    var maxAbs = 0;
    for (var i = 0; i < samples; i++) {
      final v = bd.getInt16(i * 2, Endian.little).abs();
      if (v > maxAbs) maxAbs = v;
    }
    if (maxAbs < 32) {
      return Uint8List.fromList(pcm16);
    }
    final desired = (targetPeak.clamp(0.1, 0.98) * 32767.0);
    final gain = desired / maxAbs;
    if ((gain - 1.0).abs() < 0.05) {
      return Uint8List.fromList(pcm16);
    }
    final out = Uint8List(samples * 2);
    final outBd = ByteData.sublistView(out);
    for (var i = 0; i < samples; i++) {
      final scaled = (bd.getInt16(i * 2, Endian.little) * gain).round().clamp(
        -32768,
        32767,
      );
      outBd.setInt16(i * 2, scaled, Endian.little);
    }
    return out;
  }

  /// Computes [bars] normalized amplitude peaks (0.0..1.0) from PCM16 audio for
  /// rendering waveform scrubbers on voice memos and imported recordings.
  static List<double> extractWaveformPeaks(Uint8List pcm16, {int bars = 48}) {
    final count = bars.clamp(4, 512);
    final samples = pcm16.length ~/ 2;
    if (samples == 0) return List<double>.filled(count, 0.0);
    final bd = ByteData.sublistView(pcm16);
    final window = max(1, samples ~/ count);
    final peaks = <double>[];
    for (var b = 0; b < count; b++) {
      final start = b * window;
      final end = b == count - 1 ? samples : min(samples, start + window);
      var maxAbs = 0;
      for (var i = start; i < end; i++) {
        final v = bd.getInt16(i * 2, Endian.little).abs();
        if (v > maxAbs) maxAbs = v;
      }
      peaks.add((maxAbs / 32768.0).clamp(0.0, 1.0));
    }
    return peaks;
  }

  /// Generates a valid 16 kHz mono PCM16 WAV test tone or silence sample
  /// (useful for mic loopback verification and automated tests).
  Future<File> writeSyntheticWav({
    required String destinationPath,
    int durationMs = 1500,
    int sampleRate = 16000,
    double frequencyHz = 440.0,
    double amplitude = 0.25,
  }) async {
    final sampleCount = ((sampleRate * durationMs) / 1000).round().clamp(
      1,
      960000,
    );
    final pcmBytes = Uint8List(sampleCount * 2);
    final bd = ByteData.sublistView(pcmBytes);
    for (var i = 0; i < sampleCount; i++) {
      final value =
          sin(2 * pi * frequencyHz * (i / sampleRate)) * amplitude * 32767;
      bd.setInt16(i * 2, value.round().clamp(-32768, 32767), Endian.little);
    }
    final wavBytes = buildWavBytes(pcmBytes, sampleRate: sampleRate);
    final out = File(destinationPath);
    await out.parent.create(recursive: true);
    await out.writeAsBytes(wavBytes, flush: true);
    return out;
  }

  /// Wraps raw PCM16 little-endian mono samples into a standard RIFF/WAV file.
  static Uint8List buildWavBytes(Uint8List pcm16, {int sampleRate = 16000}) {
    final dataSize = pcm16.length;
    final header = ByteData(44);
    // "RIFF"
    header.setUint32(0, 0x52494646, Endian.big);
    header.setUint32(4, 36 + dataSize, Endian.little);
    // "WAVE"
    header.setUint32(8, 0x57415645, Endian.big);
    // "fmt "
    header.setUint32(12, 0x666d7420, Endian.big);
    header.setUint32(16, 16, Endian.little); // PCM fmt chunk size
    header.setUint16(20, 1, Endian.little); // PCM format
    header.setUint16(22, 1, Endian.little); // Mono
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 2, Endian.little); // Byte rate
    header.setUint16(32, 2, Endian.little); // Block align
    header.setUint16(34, 16, Endian.little); // Bits per sample
    // "data"
    header.setUint32(36, 0x64617461, Endian.big);
    header.setUint32(40, dataSize, Endian.little);

    final out = Uint8List(44 + dataSize);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataSize, pcm16);
    return out;
  }

  /// Evaluates a sequence of RMS meter readings from a short mic self-test.
  MicSelfTestResult evaluateMicSamples({
    required List<double> rmsSamples,
    String? recordingPath,
  }) {
    if (rmsSamples.isEmpty) {
      return MicSelfTestResult(
        passed: false,
        peakRms: 0,
        averageRms: 0,
        sampleCount: 0,
        recordingPath: recordingPath,
        message: 'No audio frames captured during microphone test.',
      );
    }
    var peak = 0.0;
    var sum = 0.0;
    for (final v in rmsSamples) {
      if (v > peak) peak = v;
      sum += v;
    }
    final avg = sum / rmsSamples.length;
    final passed = peak >= 0.02;
    return MicSelfTestResult(
      passed: passed,
      peakRms: peak,
      averageRms: avg,
      sampleCount: rmsSamples.length,
      recordingPath: recordingPath,
      message: passed
          ? 'Microphone active (peak ${(peak * 100).toStringAsFixed(1)}%, avg ${(avg * 100).toStringAsFixed(1)}%).'
          : 'Microphone signal very low — check input selection or OS permission.',
    );
  }

  Future<int> _probeWavDurationMs(String wavPath) async {
    final f = File(wavPath);
    if (!await f.exists()) return 0;
    final len = await f.length();
    if (len < 44) return 0;
    final raf = await f.open();
    try {
      final probeLen = len < 65536 ? len : 65536;
      final header = await raf.read(probeLen);
      if (header.length < 44) return 0;
      final bd = ByteData.sublistView(header);
      var byteRate = 0;
      var dataSize = -1;
      var offset = 12;
      while (offset + 8 <= header.length) {
        final id0 = header[offset];
        final id1 = header[offset + 1];
        final id2 = header[offset + 2];
        final id3 = header[offset + 3];
        final chunkSize = bd.getUint32(offset + 4, Endian.little);
        final chunkStart = offset + 8;
        if (id0 == 0x66 && id1 == 0x6D && id2 == 0x74 && id3 == 0x20) {
          if (chunkStart + 12 <= header.length) {
            byteRate = bd.getUint32(chunkStart + 8, Endian.little);
          }
        } else if (id0 == 0x64 && id1 == 0x61 && id2 == 0x74 && id3 == 0x61) {
          dataSize = chunkSize > 0 ? chunkSize : (len - chunkStart);
          break;
        }
        if (chunkSize == 0 && id0 == 0 && id1 == 0) break;
        final nextOffset = chunkStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
        if (nextOffset <= offset) break;
        offset = nextOffset;
      }
      if (byteRate <= 0) return 0;
      final effectiveBytes = (dataSize >= 0 ? dataSize : (len - 44)).clamp(
        0,
        len,
      );
      return ((effectiveBytes * 1000) / byteRate).round();
    } finally {
      await raf.close();
    }
  }
}
