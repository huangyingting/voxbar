import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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

/// Handles multi-format audio/video import (`.mp3`, `.m4a`, `.wav`, `.ogg`,
/// `.flac`, `.webm`, `.mp4`, `.mov`, `.aac`) by converting to 16 kHz mono
/// PCM16 WAV via `ffmpeg` when installed, or passing through native WAV files,
/// plus a deterministic WAV generator and microphone self-test helper.
class AudioTranscodeService {
  const AudioTranscodeService();

  static const supportedAudioExtensions = <String>{
    '.wav',
    '.mp3',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
    '.flac',
    '.webm',
    '.mp4',
    '.mov',
    '.mkv',
  };

  Future<bool> hasFfmpeg() async {
    try {
      final res = await Process.run('ffmpeg', ['-version']);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<AudioTranscodeResult> importAudioToWav({
    required String sourcePath,
    String? outputDirectoryPath,
  }) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw StateError('Audio file not found: $sourcePath');
    }

    final ext = p.extension(sourcePath).toLowerCase();
    final format = ext.startsWith('.') ? ext.substring(1) : 'raw';
    final outDir = outputDirectoryPath != null
        ? Directory(outputDirectoryPath)
        : Directory(
            p.join((await getApplicationSupportDirectory()).path, 'imported_audio'),
          );
    await outDir.create(recursive: true);

    final baseName = p.basenameWithoutExtension(sourcePath);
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

    if (await hasFfmpeg()) {
      final proc = await Process.run(
        'ffmpeg',
        [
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
        ],
      );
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
      throw StateError(
        'ffmpeg failed to transcode $sourcePath (exit ${proc.exitCode}): ${proc.stderr}',
      );
    }

    // Preserve original file copy with an explicit warning when ffmpeg is absent.
    final fallbackDest = p.join(outDir.path, '${baseName}_$stamp$ext');
    await sourceFile.copy(fallbackDest);
    return AudioTranscodeResult(
      wavPath: fallbackDest,
      durationMs: 0,
      transcoded: false,
      sourceFormat: format,
      engine: 'passthrough-no-ffmpeg',
      warning:
          'ffmpeg was not found on PATH. Kept original .$format file; install ffmpeg to transcode non-WAV audio to 16 kHz mono WAV for local STT.',
    );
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
    final sampleCount = ((sampleRate * durationMs) / 1000).round().clamp(1, 960000);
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
      final header = await raf.read(44);
      final bd = ByteData.sublistView(header);
      final byteRate = bd.getUint32(28, Endian.little);
      if (byteRate <= 0) return 0;
      return (((len - 44) * 1000) / byteRate).round();
    } finally {
      await raf.close();
    }
  }
}
