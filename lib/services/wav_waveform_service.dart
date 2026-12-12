import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../models/domain_models.dart';
import 'background_compute.dart';

/// Parsed WAV peak amplitude envelope for waveform scrubber rendering.
class WavWaveformData {
  const WavWaveformData({
    required this.peaks,
    required this.durationSeconds,
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
    required this.isRealAudio,
    this.filePath,
  });

  final List<double> peaks;
  final double durationSeconds;
  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final bool isRealAudio;
  final String? filePath;
}

/// Result of exporting a byte-accurate WAV highlight clip.
class WavClipExportResult {
  const WavClipExportResult({
    required this.outputPath,
    required this.durationSeconds,
  });

  final String outputPath;
  final double durationSeconds;
}

class _ParsedWavLayout {
  const _ParsedWavLayout({
    required this.audioFormat,
    required this.channels,
    required this.sampleRate,
    required this.bitsPerSample,
    required this.blockAlign,
    required this.dataOffset,
    required this.dataSize,
  });

  final int audioFormat; // 1 = PCM, 3 = IEEE float
  final int channels;
  final int sampleRate;
  final int bitsPerSample;
  final int blockAlign;
  final int dataOffset;
  final int dataSize;

  int get totalFrames => blockAlign > 0 ? dataSize ~/ blockAlign : 0;
  double get durationSeconds => sampleRate > 0 ? totalFrames / sampleRate : 0.0;
}

/// Pure-Dart RIFF/WAVE peak envelope extractor and highlight audio clip exporter.
class WavWaveformService {
  static _ParsedWavLayout? _parseLayout(Uint8List bytes) {
    if (bytes.length < 44) return null;
    if (bytes[0] != 0x52 ||
        bytes[1] != 0x49 ||
        bytes[2] != 0x46 ||
        bytes[3] != 0x46 ||
        bytes[8] != 0x57 ||
        bytes[9] != 0x41 ||
        bytes[10] != 0x56 ||
        bytes[11] != 0x45) {
      return null;
    }

    final bd = ByteData.sublistView(bytes);
    var offset = 12;
    int? audioFormat;
    int? channels;
    int? sampleRate;
    int? bitsPerSample;
    int? blockAlign;
    int? dataOffset;
    int? dataSize;

    while (offset + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final bodyStart = offset + 8;
      if (bodyStart + chunkSize > bytes.length) {
        if (chunkId == 'data') {
          dataOffset = bodyStart;
          dataSize = bytes.length - bodyStart;
        }
        break;
      }
      if (chunkId == 'fmt ' && chunkSize >= 16) {
        audioFormat = bd.getUint16(bodyStart, Endian.little);
        channels = bd.getUint16(bodyStart + 2, Endian.little);
        sampleRate = bd.getUint32(bodyStart + 4, Endian.little);
        blockAlign = bd.getUint16(bodyStart + 12, Endian.little);
        bitsPerSample = bd.getUint16(bodyStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = bodyStart;
        dataSize = chunkSize;
        break;
      }
      offset = bodyStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (audioFormat == null ||
        channels == null ||
        channels <= 0 ||
        sampleRate == null ||
        sampleRate <= 0 ||
        bitsPerSample == null ||
        bitsPerSample <= 0 ||
        dataOffset == null ||
        dataSize == null) {
      return null;
    }
    if (audioFormat != 1 && audioFormat != 3) return null;
    final bytesPerSample = bitsPerSample ~/ 8;
    final effectiveBlockAlign = (blockAlign != null && blockAlign > 0)
        ? blockAlign
        : channels * bytesPerSample;
    if (effectiveBlockAlign <= 0) return null;

    return _ParsedWavLayout(
      audioFormat: audioFormat,
      channels: channels,
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      blockAlign: effectiveBlockAlign,
      dataOffset: dataOffset,
      dataSize: dataSize,
    );
  }

  /// Extracts a normalized `[0.0, 1.0]` peak envelope from a WAV file on disk
  /// using a background worker isolate so the UI isolate never stutters.
  static Future<WavWaveformData?> extractEnvelope(
    String filePath, {
    int bucketCount = 96,
  }) async {
    if (filePath.trim().isEmpty || bucketCount <= 0) return null;
    return BackgroundCompute.run<WavWaveformData?>(() {
      final file = File(filePath);
      if (!file.existsSync()) return null;
      try {
        final bytes = file.readAsBytesSync();
        return extractEnvelopeFromBytes(
          bytes,
          bucketCount: bucketCount,
          filePath: filePath,
        );
      } catch (_) {
        return null;
      }
    }, debugLabel: 'wav_extract_envelope');
  }

  /// Extracts a normalized `[0.0, 1.0]` peak envelope from raw WAV bytes.
  static WavWaveformData? extractEnvelopeFromBytes(
    Uint8List bytes, {
    int bucketCount = 96,
    String? filePath,
  }) {
    final layout = _parseLayout(bytes);
    if (layout == null || layout.totalFrames == 0) return null;

    final bd = ByteData.sublistView(bytes);
    final totalFrames = layout.totalFrames;
    final bytesPerSample = layout.bitsPerSample ~/ 8;
    final peaks = List<double>.filled(bucketCount, 0.0);
    final framesPerBucket = totalFrames / bucketCount;

    var maxPeak = 0.0;
    for (var b = 0; b < bucketCount; b++) {
      final startFrame = (b * framesPerBucket).floor();
      final endFrame = max(
        startFrame + 1,
        ((b + 1) * framesPerBucket).floor().clamp(1, totalFrames),
      );
      final span = endFrame - startFrame;
      // Sample at most 128 evenly spaced frames per bucket for instant UI responsiveness.
      final step = max(1, span ~/ 128);
      var bucketPeak = 0.0;

      for (var f = startFrame; f < endFrame; f += step) {
        final framePos = layout.dataOffset + f * layout.blockAlign;
        if (framePos + layout.blockAlign > bytes.length) break;
        for (var ch = 0; ch < layout.channels; ch++) {
          final samplePos = framePos + ch * bytesPerSample;
          final amp = _readSampleAbs(
            bytes,
            bd,
            samplePos,
            layout.audioFormat,
            layout.bitsPerSample,
          );
          if (amp > bucketPeak) bucketPeak = amp;
        }
      }
      peaks[b] = bucketPeak;
      if (bucketPeak > maxPeak) maxPeak = bucketPeak;
    }

    if (maxPeak > 0.0001) {
      for (var i = 0; i < peaks.length; i++) {
        // Gentle sqrt lift so conversational speech dynamics remain legible.
        final norm = (peaks[i] / maxPeak).clamp(0.0, 1.0);
        peaks[i] = double.parse(pow(norm, 0.72).toDouble().toStringAsFixed(3));
      }
    }

    return WavWaveformData(
      peaks: peaks,
      durationSeconds: layout.durationSeconds,
      sampleRate: layout.sampleRate,
      channels: layout.channels,
      bitsPerSample: layout.bitsPerSample,
      isRealAudio: true,
      filePath: filePath,
    );
  }

  static double _readSampleAbs(
    Uint8List bytes,
    ByteData bd,
    int pos,
    int audioFormat,
    int bitsPerSample,
  ) {
    if (audioFormat == 3 && bitsPerSample == 32 && pos + 4 <= bytes.length) {
      return bd.getFloat32(pos, Endian.little).abs().clamp(0.0, 1.0);
    }
    switch (bitsPerSample) {
      case 8:
        return ((bytes[pos] - 128).abs() / 128.0).clamp(0.0, 1.0);
      case 16:
        if (pos + 2 > bytes.length) return 0.0;
        return (bd.getInt16(pos, Endian.little).abs() / 32768.0).clamp(
          0.0,
          1.0,
        );
      case 24:
        if (pos + 3 > bytes.length) return 0.0;
        var val = bytes[pos] | (bytes[pos + 1] << 8) | (bytes[pos + 2] << 16);
        if ((val & 0x800000) != 0) val |= ~0xFFFFFF;
        return (val.abs() / 8388608.0).clamp(0.0, 1.0);
      case 32:
        if (pos + 4 > bytes.length) return 0.0;
        return (bd.getInt32(pos, Endian.little).abs() / 2147483648.0).clamp(
          0.0,
          1.0,
        );
      default:
        return 0.0;
    }
  }

  /// Generates a deterministic turn-density waveform when no WAV file exists yet
  /// so imported/simulated sessions still display an interactive scrubber.
  static WavWaveformData syntheticEnvelopeForTurns(
    List<TranscriptTurn> turns,
    int durationSeconds, {
    int bucketCount = 72,
  }) {
    final total = max(1, durationSeconds);
    final peaks = List<double>.filled(bucketCount, 0.14);
    for (final turn in turns) {
      final startFrac = (turn.startSeconds / total).clamp(0.0, 1.0);
      final endFrac = (max(turn.endSeconds, turn.startSeconds + 2) / total)
          .clamp(0.0, 1.0);
      final sIdx = (startFrac * (bucketCount - 1)).floor();
      final eIdx = (endFrac * (bucketCount - 1)).ceil().clamp(
        sIdx,
        bucketCount - 1,
      );
      final energy = (0.35 + (turn.text.length.clamp(8, 120) / 180.0)).clamp(
        0.35,
        0.96,
      );
      for (var i = sIdx; i <= eIdx; i++) {
        final wave = 0.78 + 0.22 * sin((i + 1) * 1.37 + turn.startSeconds);
        peaks[i] = max(peaks[i], (energy * wave).clamp(0.18, 1.0));
      }
    }
    return WavWaveformData(
      peaks: peaks,
      durationSeconds: total.toDouble(),
      sampleRate: 16000,
      channels: 1,
      bitsPerSample: 16,
      isRealAudio: false,
    );
  }

  /// Extracts a standalone RIFF/WAVE highlight clip `[startSeconds, endSeconds]`
  /// from [sourcePath] and writes it atomically to [outputPath] on a background
  /// isolate.
  ///
  /// Returns the written clip duration in seconds, or `null` if invalid/missing.
  static Future<double?> exportWavClip({
    required String sourcePath,
    required String outputPath,
    required double startSeconds,
    required double endSeconds,
  }) async {
    return BackgroundCompute.run<double?>(() {
      final srcFile = File(sourcePath);
      if (!srcFile.existsSync()) return null;
      final bytes = srcFile.readAsBytesSync();
      final clipped = sliceWavBytes(
        bytes,
        startSeconds: startSeconds,
        endSeconds: endSeconds,
      );
      if (clipped == null) return null;

      final outFile = File(outputPath);
      outFile.parent.createSync(recursive: true);
      outFile.writeAsBytesSync(clipped.$1, flush: true);
      return clipped.$2;
    }, debugLabel: 'wav_export_clip');
  }

  /// Pure byte-level WAV time-range slicer returning `(wavBytes, clipDurationSec)`.
  static (Uint8List, double)? sliceWavBytes(
    Uint8List bytes, {
    required double startSeconds,
    required double endSeconds,
  }) {
    final layout = _parseLayout(bytes);
    if (layout == null || layout.totalFrames == 0) return null;

    final clampedStart = startSeconds.clamp(0.0, layout.durationSeconds);
    final clampedEnd = endSeconds.clamp(clampedStart, layout.durationSeconds);
    final startFrame = (clampedStart * layout.sampleRate).floor();
    final endFrame = min(
      layout.totalFrames,
      (clampedEnd * layout.sampleRate).ceil(),
    );
    final frameCount = endFrame - startFrame;
    if (frameCount <= 0) return null;

    final sliceStart = layout.dataOffset + startFrame * layout.blockAlign;
    final sliceLength = frameCount * layout.blockAlign;
    if (sliceStart + sliceLength > bytes.length) return null;

    final out = Uint8List(44 + sliceLength);
    final bd = ByteData.sublistView(out);
    final byteRate = layout.sampleRate * layout.blockAlign;

    // RIFF header
    out.setRange(0, 4, 'RIFF'.codeUnits);
    bd.setUint32(4, 36 + sliceLength, Endian.little);
    out.setRange(8, 12, 'WAVE'.codeUnits);
    // fmt  chunk
    out.setRange(12, 16, 'fmt '.codeUnits);
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, layout.audioFormat, Endian.little);
    bd.setUint16(22, layout.channels, Endian.little);
    bd.setUint32(24, layout.sampleRate, Endian.little);
    bd.setUint32(28, byteRate, Endian.little);
    bd.setUint16(32, layout.blockAlign, Endian.little);
    bd.setUint16(34, layout.bitsPerSample, Endian.little);
    // data chunk
    out.setRange(36, 40, 'data'.codeUnits);
    bd.setUint32(40, sliceLength, Endian.little);
    out.setRange(44, 44 + sliceLength, bytes, sliceStart);

    return (out, frameCount / layout.sampleRate);
  }
}
