import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../data/app_catalogs.dart';
import '../models/domain_models.dart';
import 'audio_capture_service.dart';
import 'background_compute.dart';
import 'diagnostics_service.dart';
import 'glossary_service.dart';
import 'native_ffi_engine_service.dart';

enum VadTriggerReason { settled, overflow, flush }

class VadSegment {
  const VadSegment({
    required this.channel,
    required this.pcm16,
    required this.sampleRate,
    required this.startMs,
    required this.endMs,
    required this.peakRms,
    required this.zeroCrossingRate,
    required this.reason,
    this.diarizedSpeakerHint,
  });

  final AudioChannel channel;
  final Uint8List pcm16;
  final int sampleRate;
  final int startMs;
  final int endMs;
  final double peakRms;
  final double zeroCrossingRate;
  final VadTriggerReason reason;
  final String? diarizedSpeakerHint;

  int get durationMs => math.max(0, endMs - startMs);
}

class LivePartialTranscript {
  const LivePartialTranscript({
    required this.channel,
    required this.speakerLabel,
    required this.text,
    required this.rms,
    required this.durationMs,
    required this.isActive,
    this.isInterimResult = false,
  });

  final AudioChannel channel;
  final String speakerLabel;
  final String text;
  final double rms;
  final int durationMs;
  final bool isActive;

  /// `true` when [text] contains real interim ASR speech words decoded while
  /// the user is still speaking; `false` when it is only an acoustic/status
  /// placeholder (e.g., "Listening...").
  final bool isInterimResult;
}

class TranscriptionResult {
  const TranscriptionResult({
    required this.text,
    required this.language,
    required this.confidence,
    required this.backend,
    this.blockedByPrivateAi = false,
    this.error,
  });

  final String text;
  final String language;
  final double confidence;
  final String backend;
  final bool blockedByPrivateAi;
  final String? error;
}

class DecodedWavAudio {
  const DecodedWavAudio({
    required this.pcm16,
    required this.sampleRate,
    required this.originalSampleRate,
    required this.originalChannels,
    required this.durationMs,
  });

  final Uint8List pcm16;
  final int sampleRate;
  final int originalSampleRate;
  final int originalChannels;
  final int durationMs;
}

class InactivityAlert {
  const InactivityAlert({
    required this.silentSeconds,
    required this.shouldAutoPause,
    required this.shouldAutoStop,
  });

  final int silentSeconds;
  final bool shouldAutoPause;
  final bool shouldAutoStop;

  String get message => shouldAutoStop
      ? 'Auto-stopped after ${silentSeconds}s of silence'
      : 'Auto-paused after ${silentSeconds}s of silence';
}

/// Encodes and decodes 16-bit PCM WAV files and resamples to 16 kHz mono.
class WavCodec {
  static const int targetSampleRate = 16000;

  static Uint8List encodePcm16ToWav(
    Uint8List pcm16, {
    int sampleRate = targetSampleRate,
    int channels = 1,
  }) {
    final byteRate = sampleRate * channels * 2;
    final blockAlign = channels * 2;
    final dataSize = pcm16.length;
    final totalSize = 36 + dataSize;
    final header = ByteData(44);

    // RIFF header
    header.setUint8(0, 0x52); // R
    header.setUint8(1, 0x49); // I
    header.setUint8(2, 0x46); // F
    header.setUint8(3, 0x46); // F
    header.setUint32(4, totalSize, Endian.little);
    header.setUint8(8, 0x57); // W
    header.setUint8(9, 0x41); // A
    header.setUint8(10, 0x56); // V
    header.setUint8(11, 0x45); // E

    // fmt chunk
    header.setUint8(12, 0x66); // f
    header.setUint8(13, 0x6D); // m
    header.setUint8(14, 0x74); // t
    header.setUint8(15, 0x20); // ' '
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little); // PCM
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, 16, Endian.little); // 16-bit

    // data chunk
    header.setUint8(36, 0x64); // d
    header.setUint8(37, 0x61); // a
    header.setUint8(38, 0x74); // t
    header.setUint8(39, 0x61); // a
    header.setUint32(40, dataSize, Endian.little);

    final out = Uint8List(44 + dataSize);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataSize, pcm16);
    return out;
  }

  /// Decodes a standard RIFF/WAVE file (8-bit unsigned PCM, 16-bit signed PCM,
  /// 24-bit signed PCM, or 32-bit IEEE float) into 16 kHz mono PCM16 bytes.
  static DecodedWavAudio decodeWavTo16kMono(Uint8List wavBytes) {
    if (wavBytes.length < 44) {
      throw const FormatException('WAV file too small (< 44 bytes).');
    }
    final bd = ByteData.sublistView(wavBytes);
    final riff = String.fromCharCodes(wavBytes.sublist(0, 4));
    final wave = String.fromCharCodes(wavBytes.sublist(8, 12));
    if (riff != 'RIFF' || wave != 'WAVE') {
      throw const FormatException('Not a valid RIFF/WAVE file.');
    }

    int audioFormat = 1;
    int channels = 1;
    int sampleRate = targetSampleRate;
    int bitsPerSample = 16;
    Uint8List? dataBytes;

    var offset = 12;
    while (offset + 8 <= wavBytes.length) {
      final chunkId = String.fromCharCodes(
        wavBytes.sublist(offset, offset + 4),
      );
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final chunkStart = offset + 8;
      final chunkEnd = math.min(wavBytes.length, chunkStart + chunkSize);

      if (chunkId == 'fmt ' && chunkEnd - chunkStart >= 16) {
        audioFormat = bd.getUint16(chunkStart, Endian.little);
        channels = bd.getUint16(chunkStart + 2, Endian.little);
        sampleRate = bd.getUint32(chunkStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(chunkStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataBytes = wavBytes.sublist(chunkStart, chunkEnd);
        break;
      }

      final nextOffset = chunkStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
      if (nextOffset <= offset) break;
      offset = nextOffset;
    }

    if (dataBytes == null || dataBytes.isEmpty) {
      throw const FormatException('WAV file missing PCM data chunk.');
    }
    final isPcm =
        audioFormat == 1 &&
        (bitsPerSample == 8 || bitsPerSample == 16 || bitsPerSample == 24);
    final isIeeeFloat = audioFormat == 3 && bitsPerSample == 32;
    if (!isPcm && !isIeeeFloat) {
      throw FormatException(
        'Unsupported WAV format (format=$audioFormat, bits=$bitsPerSample). Expected 8/16/24-bit PCM or 32-bit IEEE float.',
      );
    }
    if (channels < 1 || sampleRate < 8000) {
      throw FormatException(
        'Invalid WAV stream parameters (channels=$channels, sampleRate=$sampleRate).',
      );
    }

    final bytesPerSample = bitsPerSample ~/ 8;
    final frameCount = dataBytes.length ~/ (channels * bytesPerSample);
    final dataView = ByteData.sublistView(dataBytes);
    final monoSamples = Float64List(frameCount);
    for (var i = 0; i < frameCount; i++) {
      var sum = 0.0;
      for (var c = 0; c < channels; c++) {
        final byteOffset = (i * channels + c) * bytesPerSample;
        if (isIeeeFloat) {
          final f = dataView.getFloat32(byteOffset, Endian.little);
          final clamped = f.isNaN ? 0.0 : f.clamp(-1.0, 1.0);
          sum += clamped * 32767.0;
        } else if (bitsPerSample == 16) {
          sum += dataView.getInt16(byteOffset, Endian.little);
        } else if (bitsPerSample == 24) {
          final b0 = dataBytes[byteOffset];
          final b1 = dataBytes[byteOffset + 1];
          final b2 = dataBytes[byteOffset + 2];
          var val = b0 | (b1 << 8) | (b2 << 16);
          if ((val & 0x800000) != 0) val |= ~0xFFFFFF;
          sum += val / 256.0;
        } else {
          // 8-bit unsigned PCM centered at 128
          sum += (dataBytes[byteOffset] - 128) * 256.0;
        }
      }
      monoSamples[i] = sum / channels;
    }

    final Uint8List outPcm;
    if (sampleRate == targetSampleRate) {
      final outBd = ByteData(frameCount * 2);
      for (var i = 0; i < frameCount; i++) {
        outBd.setInt16(
          i * 2,
          monoSamples[i].round().clamp(-32768, 32767),
          Endian.little,
        );
      }
      outPcm = outBd.buffer.asUint8List();
    } else {
      final ratio = sampleRate / targetSampleRate;
      final outCount = (frameCount / ratio).floor();
      final outBd = ByteData(outCount * 2);
      for (var i = 0; i < outCount; i++) {
        final srcPos = i * ratio;
        final idx0 = srcPos.floor().clamp(0, frameCount - 1);
        final idx1 = math.min(idx0 + 1, frameCount - 1);
        final frac = srcPos - idx0;
        final sample =
            monoSamples[idx0] * (1.0 - frac) + monoSamples[idx1] * frac;
        outBd.setInt16(
          i * 2,
          sample.round().clamp(-32768, 32767),
          Endian.little,
        );
      }
      outPcm = outBd.buffer.asUint8List();
    }

    final durationMs = ((outPcm.length / 2) / targetSampleRate * 1000).round();
    return DecodedWavAudio(
      pcm16: outPcm,
      sampleRate: targetSampleRate,
      originalSampleRate: sampleRate,
      originalChannels: channels,
      durationMs: durationMs,
    );
  }
}

/// Per-channel energy + zero-crossing VAD state machine modeled after TalkBar's
/// `voice:segment` settled / overflow / flush cadence.
class ChannelVadBuffer {
  ChannelVadBuffer({
    required this.channel,
    this.speechThreshold = 0.025,
    this.silenceTailMs = 700,
    this.maxSegmentMs = 12000,
    this.minSegmentMs = 300,
    this.sampleRate = 16000,
    this.diarizationEnabled = true,
  });

  final AudioChannel channel;
  double speechThreshold;
  int silenceTailMs;
  int maxSegmentMs;
  int minSegmentMs;
  final int sampleRate;
  bool diarizationEnabled;

  static const int maxActiveBufferBytes = 16 * 1024 * 1024; // 16 MiB OOM guard

  final List<Uint8List> _preRoll = [];
  final BytesBuilder _activeBytes = BytesBuilder(copy: false);
  bool _inSpeech = false;
  int _segmentStartMs = 0;
  int _lastSpeechMs = 0;
  int _currentEndMs = 0;
  double _peakRms = 0;
  double _zcrSum = 0;
  int _zcrCount = 0;
  double _noiseFloorRms = 0.0;
  int _noiseSamples = 0;
  int maxDiarizedSpeakers = 4;
  final List<List<double>> _speakerCentroids = [];
  final List<int> _speakerCounts = [];

  bool get isSpeaking => _inSpeech;
  int get activeDurationMs =>
      _inSpeech ? math.max(0, _currentEndMs - _segmentStartMs) : 0;
  double get estimatedNoiseFloorRms => _noiseFloorRms;

  void resetSpeakerClusters() {
    _speakerCentroids.clear();
    _speakerCounts.clear();
  }

  /// Processes one PCM16 frame and returns a finalized [VadSegment] when a
  /// settled silence tail or overflow duration boundary is reached.
  VadSegment? ingestFrame(AudioPcmFrame frame) {
    final frameMs = frame.durationMs > 0 ? frame.durationMs : 100;
    final endMs = frame.timestampMs + frameMs;
    final rms = frame.rms > 0 ? frame.rms : computeRms(frame.pcm16);
    final zcr = computeZeroCrossingRate(frame.pcm16);
    // Speech typically exhibits energy above threshold and moderate zero-crossing.
    final isSpeechFrame = rms >= speechThreshold && zcr >= 0.005 && zcr <= 0.45;
    if (!isSpeechFrame) {
      _noiseSamples++;
      _noiseFloorRms = _noiseSamples == 1
          ? rms
          : (_noiseFloorRms * 0.9 + rms * 0.1);
    }

    if (!_inSpeech) {
      if (isSpeechFrame) {
        _inSpeech = true;
        _segmentStartMs = math.max(
          0,
          frame.timestampMs - (_preRoll.length * frameMs),
        );
        _lastSpeechMs = endMs;
        _currentEndMs = endMs;
        _peakRms = rms;
        _zcrSum = zcr;
        _zcrCount = 1;
        _activeBytes.clear();
        for (final pre in _preRoll) {
          _activeBytes.add(pre);
        }
        _preRoll.clear();
        _activeBytes.add(frame.pcm16);
      } else {
        _preRoll.add(frame.pcm16);
        if (_preRoll.length > 2) {
          _preRoll.removeAt(0);
        }
      }
      return null;
    }

    // Currently in an active speech segment.
    _activeBytes.add(frame.pcm16);
    _currentEndMs = endMs;
    if (rms > _peakRms) _peakRms = rms;
    if (isSpeechFrame) {
      _lastSpeechMs = endMs;
      _zcrSum += zcr;
      _zcrCount += 1;
    }

    final segmentDuration = _currentEndMs - _segmentStartMs;
    if (segmentDuration >= maxSegmentMs ||
        _activeBytes.length >= maxActiveBufferBytes) {
      return _finalize(VadTriggerReason.overflow);
    }

    final silenceDuration = _currentEndMs - _lastSpeechMs;
    if (!isSpeechFrame && silenceDuration >= silenceTailMs) {
      return _finalize(VadTriggerReason.settled);
    }

    return null;
  }

  /// Non-destructively snapshots the currently buffered speech bytes so
  /// rolling real-time partial transcription can decode words while the user
  /// is still speaking without resetting VAD state.
  VadSegment? snapshotActiveSegment() {
    if (!_inSpeech || _activeBytes.isEmpty) return null;
    final duration = _currentEndMs - _segmentStartMs;
    if (duration < minSegmentMs) return null;
    final bytes = _activeBytes.toBytes();
    if (bytes.isEmpty) return null;
    return VadSegment(
      channel: channel,
      sampleRate: sampleRate,
      pcm16: bytes,
      startMs: _segmentStartMs,
      endMs: _currentEndMs,
      peakRms: _peakRms,
      zeroCrossingRate: _zcrCount > 0 ? _zcrSum / _zcrCount : 0.0,
      reason: VadTriggerReason.settled,
      diarizedSpeakerHint: channel == AudioChannel.mic ? 'You' : 'Others',
    );
  }

  /// Flushes any active speech segment on pause/stop.
  VadSegment? flush() {
    if (!_inSpeech || _activeBytes.isEmpty) {
      reset();
      return null;
    }
    return _finalize(VadTriggerReason.flush);
  }

  void reset() {
    _inSpeech = false;
    _preRoll.clear();
    _activeBytes.clear();
    _segmentStartMs = 0;
    _lastSpeechMs = 0;
    _currentEndMs = 0;
    _peakRms = 0;
    _zcrSum = 0;
    _zcrCount = 0;
  }

  VadSegment? _finalize(VadTriggerReason reason) {
    final bytes = _activeBytes.takeBytes();
    final start = _segmentStartMs;
    final end = _currentEndMs;
    final peak = _peakRms;
    final avgZcr = _zcrCount > 0 ? _zcrSum / _zcrCount : 0.0;
    final duration = end - start;

    _inSpeech = false;
    _segmentStartMs = 0;
    _lastSpeechMs = 0;
    _currentEndMs = 0;
    _peakRms = 0;
    _zcrSum = 0;
    _zcrCount = 0;

    if (duration < minSegmentMs || bytes.isEmpty) {
      return null;
    }

    String? speakerHint;
    if (channel == AudioChannel.mic) {
      speakerHint = 'You';
    } else if (diarizationEnabled) {
      // Multi-feature acoustic centroid clustering (RMS energy, zero-crossing
      // rate, spectral centroid proxy, and low/high band ratio) supporting up
      // to 8 speakers offline when no external ONNX diarizer server is running.
      final features = extractAcousticFeatures(bytes, peak, avgZcr);
      final speakerIdx = _assignSpeakerCluster(features);
      speakerHint = 'Speaker ${speakerIdx + 1}';
    } else {
      speakerHint = 'Others';
    }

    return VadSegment(
      channel: channel,
      pcm16: bytes,
      sampleRate: sampleRate,
      startMs: start,
      endMs: end,
      peakRms: peak,
      zeroCrossingRate: avgZcr,
      reason: reason,
      diarizedSpeakerHint: speakerHint,
    );
  }

  /// Extracts a normalized 4-dimensional acoustic voice signature:
  /// `[energyLog, zeroCrossingRate, spectralDeltaRatio, lowHighBandRatio]`.
  static List<double> extractAcousticFeatures(
    Uint8List pcm16,
    double peakRms,
    double avgZcr,
  ) {
    final samples = pcm16.length ~/ 2;
    if (samples < 8) {
      return [peakRms.clamp(0.0, 1.0), avgZcr.clamp(0.0, 1.0), 0.1, 0.5];
    }
    final bd = ByteData.sublistView(pcm16);
    var deltaSum = 0.0;
    var lowEnergy = 0.0;
    var highEnergy = 0.0;
    var prev = bd.getInt16(0, Endian.little) / 32768.0;
    var lpState = prev;
    const alpha = 0.18; // ~500 Hz 1st-order low-pass separator at 16 kHz
    final step = math.max(1, samples ~/ 4000);
    var count = 0;
    for (var i = step; i < samples; i += step) {
      final cur = bd.getInt16(i * 2, Endian.little) / 32768.0;
      deltaSum += (cur - prev).abs();
      lpState = lpState + alpha * (cur - lpState);
      final hp = cur - lpState;
      lowEnergy += lpState * lpState;
      highEnergy += hp * hp;
      prev = cur;
      count++;
    }
    final avgDelta = count > 0 ? (deltaSum / count).clamp(0.0, 1.0) : 0.1;
    final totalBand = lowEnergy + highEnergy + 1e-9;
    final lowRatio = (lowEnergy / totalBand).clamp(0.0, 1.0);
    final energyLog = (math.log(1.0 + peakRms * 15.0) / math.log(16.0)).clamp(
      0.0,
      1.0,
    );
    return [
      energyLog,
      (avgZcr * 2.5).clamp(0.0, 1.0),
      (avgDelta * 2.5).clamp(0.0, 1.0),
      lowRatio,
    ];
  }

  int _assignSpeakerCluster(List<double> feat) {
    if (_speakerCentroids.isEmpty) {
      _speakerCentroids.add(List<double>.from(feat));
      _speakerCounts.add(1);
      return 0;
    }
    var bestIdx = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < _speakerCentroids.length; i++) {
      final c = _speakerCentroids[i];
      var d2 = 0.0;
      for (var k = 0; k < feat.length; k++) {
        final diff = feat[k] - c[k];
        // Weight pitch/spectral cues (ZCR, delta, band ratio) higher than volume
        final w = k == 0 ? 0.5 : 1.3;
        d2 += diff * diff * w;
      }
      final dist = math.sqrt(d2);
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    const newSpeakerThreshold = 0.36;
    if (bestDist > newSpeakerThreshold &&
        _speakerCentroids.length < maxDiarizedSpeakers.clamp(2, 8)) {
      _speakerCentroids.add(List<double>.from(feat));
      _speakerCounts.add(1);
      return _speakerCentroids.length - 1;
    }
    // Online running centroid mean update
    final n = _speakerCounts[bestIdx] + 1;
    _speakerCounts[bestIdx] = n;
    final c = _speakerCentroids[bestIdx];
    for (var k = 0; k < feat.length; k++) {
      c[k] = c[k] + (feat[k] - c[k]) / n;
    }
    return bestIdx;
  }

  static double computeRms(Uint8List pcm16) {
    final samples = pcm16.length ~/ 2;
    if (samples == 0) return 0;
    final bd = ByteData.sublistView(pcm16);
    var sumSq = 0.0;
    for (var i = 0; i < samples; i++) {
      final norm = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sumSq += norm * norm;
    }
    return math.sqrt(sumSq / samples).clamp(0.0, 1.0);
  }

  static double computeZeroCrossingRate(Uint8List pcm16) {
    final samples = pcm16.length ~/ 2;
    if (samples < 2) return 0;
    final bd = ByteData.sublistView(pcm16);
    var crossings = 0;
    var prev = bd.getInt16(0, Endian.little);
    for (var i = 1; i < samples; i++) {
      final cur = bd.getInt16(i * 2, Endian.little);
      if ((prev >= 0 && cur < 0) || (prev < 0 && cur >= 0)) {
        crossings++;
      }
      prev = cur;
    }
    return crossings / (samples - 1);
  }
}

typedef LiveTranslationFn = Future<String?> Function(
  String text,
  String targetLanguage,
);

/// Dual-channel live transcription engine replicating TalkBar's VAD -> ASR ->
class _QueuedSegment {
  const _QueuedSegment({required this.segment, required this.sessionId});

  final VadSegment segment;
  final String sessionId;
}

/// diarization -> live translation -> inactivity guard -> post-enhancement flow.
class LiveTranscriptionService {
  LiveTranscriptionService({
    required this.audioCapture,
    http.Client? httpClient,
    this.ffiEngine,
    this.activeAsrModelPathResolver,
    this.diagnostics,
    int maxPendingSegments = 8,
    this.partialUpdateIntervalMs = 1400,
    this.minPartialSpeechMs = 900,
  }) : _client = httpClient ?? http.Client(),
       maxPendingSegments = maxPendingSegments < 1 ? 1 : maxPendingSegments;

  final AudioCaptureService audioCapture;
  final http.Client _client;
  final NativeFfiEngineService? ffiEngine;
  final String? Function(String modelId)? activeAsrModelPathResolver;
  final DiagnosticsService? diagnostics;
  final int maxPendingSegments;

  /// Minimum interval between rolling interim ASR passes per audio channel.
  final int partialUpdateIntervalMs;

  /// Minimum active speech duration before dispatching the first interim pass.
  final int minPartialSpeechMs;
  final _uuid = const Uuid();

  /// Cooldown duration after a local/remote HTTP ASR endpoint fails to connect
  /// or times out, preventing repeated multi-second stalls on every VAD turn.
  static const Duration unreachableEndpointCooldown = Duration(seconds: 60);
  static const Duration loopbackHttpTimeout = Duration(seconds: 3);
  static const Duration remoteHttpTimeout = Duration(seconds: 15);

  final Map<String, DateTime> _unreachableHttpBackoffUntil = {};

  /// Clears HTTP unreachable backoff entries so the next segment retries.
  void resetHttpBackoff() {
    _unreachableHttpBackoffUntil.clear();
    _syncBackoffTelemetry();
  }

  /// Active endpoints currently in unreachable cooldown (origin strings).
  List<String> get backedOffEndpoints {
    final now = DateTime.now();
    _unreachableHttpBackoffUntil.removeWhere(
      (_, until) => !now.isBefore(until),
    );
    return _unreachableHttpBackoffUntil.keys.toList(growable: false);
  }

  static bool _isLoopbackHost(String host) {
    final h = host.trim().toLowerCase();
    return h == '127.0.0.1' ||
        h == 'localhost' ||
        h == '::1' ||
        h == '0.0.0.0' ||
        h.endsWith('.local');
  }

  static Duration _httpTimeoutForUri(Uri uri) {
    return _isLoopbackHost(uri.host) ? loopbackHttpTimeout : remoteHttpTimeout;
  }

  static String _originKey(Uri uri) {
    final portPart = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$portPart';
  }

  bool _isEndpointBackedOff(Uri uri) {
    final key = _originKey(uri);
    final until = _unreachableHttpBackoffUntil[key];
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) {
      return true;
    }
    _unreachableHttpBackoffUntil.remove(key);
    _syncBackoffTelemetry();
    return false;
  }

  void _markEndpointUnreachable(Uri uri, Object error) {
    final key = _originKey(uri);
    final until = DateTime.now().add(unreachableEndpointCooldown);
    _unreachableHttpBackoffUntil[key] = until;
    _syncBackoffTelemetry();
    diagnostics?.warn(
      'stt',
      'Endpoint unreachable; backing off for ${unreachableEndpointCooldown.inSeconds}s',
      data: {'origin': key, 'path': uri.path, 'error': error.toString()},
    );
  }

  void _syncBackoffTelemetry() {
    final active = backedOffEndpoints;
    diagnostics?.updateTelemetry(
      (cur) => cur.copyWith(
        localHttpBackoffSummary: active.isEmpty ? null : active.join(', '),
        clearLocalHttpBackoffSummary: active.isEmpty,
      ),
    );
  }

  StreamSubscription<AudioPcmFrame>? _pcmSub;
  Timer? _inactivityTimer;

  late ChannelVadBuffer _micVad;
  late ChannelVadBuffer _systemVad;

  final Queue<_QueuedSegment> _pendingSegments = Queue<_QueuedSegment>();
  Future<void>? _drainTask;
  int _droppedSegments = 0;

  final Map<AudioChannel, int> _channelEpoch = {
    AudioChannel.mic: 0,
    AudioChannel.system: 0,
  };
  final Map<AudioChannel, bool> _partialInFlight = {
    AudioChannel.mic: false,
    AudioChannel.system: false,
  };
  final Map<AudioChannel, DateTime> _lastPartialDispatchedAt = {};
  final Map<AudioChannel, String> _latestInterimText = {};
  final Map<AudioChannel, DateTime> _fallbackBackoffUntil = {};

  /// Interim captions re-decode the whole growing speech buffer on every
  /// pass, so they are only worth running when the engine decodes much faster
  /// than real time. Above this real-time factor they are suspended so final
  /// segments get the CPU (and the UI keeps its cores).
  static const double maxInterimRealtimeFactor = 0.5;

  /// Exponential moving average of decode latency / audio duration for the
  /// current session's backend; `null` until the first successful decode.
  double? _measuredRealtimeFactor;

  /// whisper.cpp pads every call to a 30 s window, so short interim passes
  /// cost as much as a full window; wait for a real measurement first.
  bool _interimRequiresMeasurement = false;

  double? get measuredRealtimeFactor => _measuredRealtimeFactor;

  bool get interimCaptionsEnabled {
    final rtf = _measuredRealtimeFactor;
    if (rtf != null) return rtf <= maxInterimRealtimeFactor;
    return !_interimRequiresMeasurement;
  }

  void _recordDecodeSpeed(int latencyMs, int audioMs) {
    if (audioMs <= 0 || latencyMs <= 0) return;
    final rtf = latencyMs / audioMs;
    final prev = _measuredRealtimeFactor;
    _measuredRealtimeFactor = prev == null ? rtf : prev * 0.6 + rtf * 0.4;
  }

  String? _activeSessionId;
  WorkspaceSettings _settings = const WorkspaceSettings();
  List<AiProviderProfile> _providers = const [];
  LiveTranslationFn? _translateFn;
  DateTime? _lastSpeechAt;
  bool _running = false;
  bool _paused = false;
  int _inFlightTranscriptions = 0;
  String _activeBackendLabel = 'Idle';
  bool _usedFallbackInSession = false;
  String? _lastFallbackReason;

  final StreamController<TranscriptTurn> _finalTurnsController =
      StreamController<TranscriptTurn>.broadcast();
  final StreamController<LivePartialTranscript> _partialsController =
      StreamController<LivePartialTranscript>.broadcast();
  final StreamController<InactivityAlert> _inactivityController =
      StreamController<InactivityAlert>.broadcast();

  Stream<TranscriptTurn> get finalTurns => _finalTurnsController.stream;
  Stream<LivePartialTranscript> get partialTranscripts =>
      _partialsController.stream;
  Stream<InactivityAlert> get inactivityAlerts => _inactivityController.stream;

  bool get isRunning => _running;
  bool get isPaused => _paused;
  int get inFlightTranscriptions => _inFlightTranscriptions;
  int get queuedSegments => _pendingSegments.length;
  int get droppedSegments => _droppedSegments;
  String get activeBackendLabel => _activeBackendLabel;
  bool get usedFallbackInSession => _usedFallbackInSession;
  String? get lastFallbackReason => _lastFallbackReason;

  void _resetInterimState({AudioChannel? channel}) {
    if (channel != null) {
      _channelEpoch[channel] = (_channelEpoch[channel] ?? 0) + 1;
      _latestInterimText.remove(channel);
      _lastPartialDispatchedAt.remove(channel);
      _partialInFlight[channel] = false;
      return;
    }
    for (final ch in AudioChannel.values) {
      _channelEpoch[ch] = (_channelEpoch[ch] ?? 0) + 1;
      _partialInFlight[ch] = false;
    }
    _latestInterimText.clear();
    _lastPartialDispatchedAt.clear();
    _fallbackBackoffUntil.clear();
  }

  void start({
    required String sessionId,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String? language,
    bool? sessionPrivateOnly,
    LiveTranslationFn? translateFn,
    LiveTranslationFn? translator,
  }) {
    final prevSub = _pcmSub;
    _pcmSub = null;
    if (prevSub != null) {
      unawaited(prevSub.cancel());
    }
    _inactivityTimer?.cancel();
    _inactivityTimer = null;
    _pendingSegments.clear();
    _droppedSegments = 0;
    _usedFallbackInSession = false;
    _lastFallbackReason = null;
    _unreachableHttpBackoffUntil.clear();
    _resetInterimState();
    _measuredRealtimeFactor = null;
    _interimRequiresMeasurement =
        AppCatalogs.modelById(settings.activeAsrModelId)?.runtimeEngine ==
            'whisper.cpp' &&
        (ffiEngine?.isWhisperFfiReady ?? false);

    _activeSessionId = sessionId;
    var effectiveSettings = settings;
    if (language != null && language.isNotEmpty) {
      effectiveSettings = effectiveSettings.copyWith(
        transcriptionLanguage: language,
      );
    }
    if (sessionPrivateOnly == true && !effectiveSettings.privateAiMode) {
      effectiveSettings = effectiveSettings.copyWith(privateAiMode: true);
    }
    _settings = effectiveSettings;
    _providers = providers;
    _translateFn = translator ?? translateFn;
    _running = true;
    _paused = false;
    _lastSpeechAt = DateTime.now();

    final resolvedModelPath = activeAsrModelPathResolver?.call(
      effectiveSettings.activeAsrModelId,
    );
    diagnostics?.info(
      'stt',
      'Live transcription started',
      data: {
        'sessionId': sessionId,
        'sttBackendMode': effectiveSettings.sttBackendMode,
        'activeAsrModelId': effectiveSettings.activeAsrModelId,
        'resolvedModelPath': resolvedModelPath ?? '(missing)',
        'vadThreshold': effectiveSettings.vadSpeechThreshold,
        'whisperServerUrl': effectiveSettings.whisperServerUrl,
        'onnxWorkerUrl': effectiveSettings.onnxWorkerUrl,
        'privateAiMode': effectiveSettings.privateAiMode,
      },
    );
    diagnostics?.updateTelemetry(
      (cur) => cur.copyWith(
        vadSpeechThreshold: effectiveSettings.vadSpeechThreshold,
        vadMicSpeaking: false,
        vadSystemSpeaking: false,
        vadSegmentsEmitted: 0,
        vadSegmentsDropped: 0,
        sttQueueDepth: 0,
        sttInFlight: 0,
        sttActiveBackend: 'Listening',
        sttFallbackCount: 0,
        activeAsrModelId: effectiveSettings.activeAsrModelId,
        activeAsrModelPath: resolvedModelPath,
        clearActiveAsrModelPath: resolvedModelPath == null,
        activeAsrModelExists: resolvedModelPath != null,
        sttBackendMode: effectiveSettings.sttBackendMode,
        clearLocalHttpBackoffSummary: true,
        clearLastSttError: true,
      ),
      immediate: true,
    );

    _micVad = ChannelVadBuffer(
      channel: AudioChannel.mic,
      speechThreshold: effectiveSettings.vadSpeechThreshold,
      silenceTailMs: effectiveSettings.vadSilenceTailMs,
      maxSegmentMs: effectiveSettings.vadMaxSegmentMs,
      diarizationEnabled: effectiveSettings.activeDiarizerModelId.isNotEmpty,
    );
    _systemVad =
        ChannelVadBuffer(
            channel: AudioChannel.system,
            speechThreshold: effectiveSettings.vadSpeechThreshold,
            silenceTailMs: effectiveSettings.vadSilenceTailMs,
            maxSegmentMs: effectiveSettings.vadMaxSegmentMs,
            diarizationEnabled:
                effectiveSettings.activeDiarizerModelId.isNotEmpty,
          )
          ..maxDiarizedSpeakers =
              effectiveSettings.activeDiarizerModelId.contains('8spk') ? 8 : 4;

    _pcmSub = audioCapture.pcmFrames.listen(_handlePcmFrame);
    _inactivityTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _checkInactivity(),
    );
  }

  void updateConfig({
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) {
    _settings = settings;
    _providers = providers;
    if (_running) {
      for (final vad in [_micVad, _systemVad]) {
        vad.speechThreshold = settings.vadSpeechThreshold;
        vad.silenceTailMs = settings.vadSilenceTailMs;
        vad.maxSegmentMs = settings.vadMaxSegmentMs;
        vad.diarizationEnabled = settings.activeDiarizerModelId.isNotEmpty;
      }
    }
  }

  Future<void> pause() async {
    if (!_running || _paused) return;
    _paused = true;
    _resetInterimState();
    await _flushBothChannels();
  }

  void resume() {
    if (!_running) return;
    _paused = false;
    _lastSpeechAt = DateTime.now();
  }

  Future<void> stop({bool flush = true, bool releaseModelsAsync = true}) async {
    final sw = Stopwatch()..start();
    await _pcmSub?.cancel();
    _pcmSub = null;
    _inactivityTimer?.cancel();
    _inactivityTimer = null;
    _resetInterimState();
    var flushTimedOut = false;
    if (flush && _running) {
      try {
        await _flushBothChannels().timeout(const Duration(milliseconds: 2500));
      } on TimeoutException {
        flushTimedOut = true;
        final cleared = _pendingSegments.length;
        _pendingSegments.clear();
        diagnostics?.warn(
          'stt',
          'Stop flush timed out after 2500ms; dropped remaining queued segments',
          data: {'clearedSegments': cleared},
        );
      }
    } else {
      _activeSessionId = null;
      _pendingSegments.clear();
    }
    _running = false;
    _paused = false;
    _activeSessionId = null;
    _activeBackendLabel = 'Idle';
    if (ffiEngine != null) {
      if (releaseModelsAsync) {
        unawaited(
          ffiEngine!
              .releaseCachedModels()
              .timeout(const Duration(seconds: 3))
              .catchError((Object e) {
                diagnostics?.warn('ffi', 'Async releaseCachedModels error: $e');
                return false;
              }),
        );
      } else {
        try {
          await ffiEngine!.releaseCachedModels().timeout(
            const Duration(seconds: 3),
          );
        } catch (e) {
          diagnostics?.warn('ffi', 'releaseCachedModels error: $e');
        }
      }
    }
    sw.stop();
    diagnostics?.info(
      'stt',
      'Live transcription stopped',
      data: {
        'elapsedMs': sw.elapsedMilliseconds,
        'flush': flush,
        'flushTimedOut': flushTimedOut,
        'droppedSegments': _droppedSegments,
      },
    );
    diagnostics?.updateTelemetry(
      (cur) => cur.copyWith(
        vadMicSpeaking: false,
        vadSystemSpeaking: false,
        sttQueueDepth: 0,
        sttInFlight: 0,
        sttActiveBackend: 'Idle',
      ),
      immediate: true,
    );
  }

  Future<void> _flushBothChannels() async {
    final micSeg = _micVad.flush();
    if (micSeg != null) _enqueueSegment(micSeg);
    final sysSeg = _systemVad.flush();
    if (sysSeg != null) _enqueueSegment(sysSeg);
    final pendingDrain = _drainTask;
    if (pendingDrain != null) {
      await pendingDrain;
      await Future<void>.delayed(Duration.zero);
    }
  }

  void _enqueueSegment(VadSegment segment) {
    final sessionId = _activeSessionId;
    if (sessionId == null) return;
    while (_pendingSegments.length >= maxPendingSegments) {
      _pendingSegments.removeFirst();
      _droppedSegments += 1;
      diagnostics?.warn(
        'vad',
        'Segment queue full ($maxPendingSegments); dropped oldest segment',
        data: {'droppedTotal': _droppedSegments},
      );
    }
    _pendingSegments.addLast(
      _QueuedSegment(segment: segment, sessionId: sessionId),
    );
    diagnostics?.info(
      'vad',
      'VAD segment enqueued',
      data: {
        'channel': segment.channel.name,
        'durationMs': segment.durationMs,
        'peakRms': double.parse(segment.peakRms.toStringAsFixed(4)),
        'reason': segment.reason.name,
        'queueDepth': _pendingSegments.length,
      },
    );
    diagnostics?.updateTelemetry(
      (cur) => cur.copyWith(
        vadSegmentsEmitted: cur.vadSegmentsEmitted + 1,
        sttQueueDepth: _pendingSegments.length,
        vadSegmentsDropped: _droppedSegments,
        lastVadDecision:
            '${segment.channel.name} ${segment.durationMs}ms (${segment.reason.name})',
      ),
    );
    _drainTask ??= _drainPendingSegments();
  }

  Future<void> _drainPendingSegments() async {
    try {
      while (_pendingSegments.isNotEmpty) {
        final item = _pendingSegments.removeFirst();
        if (_activeSessionId != item.sessionId) {
          continue;
        }
        await _processSegment(item.segment, sessionId: item.sessionId);
      }
    } finally {
      _drainTask = null;
      if (_pendingSegments.isNotEmpty && _activeSessionId != null) {
        _drainTask = _drainPendingSegments();
      }
    }
  }

  void _safeEmitPartial(LivePartialTranscript partial) {
    if (!_partialsController.isClosed) {
      _partialsController.add(partial);
    }
  }

  void _safeEmitTurn(TranscriptTurn turn) {
    if (!_finalTurnsController.isClosed) {
      _finalTurnsController.add(turn);
    }
  }

  void _safeEmitInactivity(InactivityAlert alert) {
    if (!_inactivityController.isClosed) {
      _inactivityController.add(alert);
    }
  }

  void _handlePcmFrame(AudioPcmFrame frame) {
    if (!_running || _paused) return;
    final vad = frame.channel == AudioChannel.mic ? _micVad : _systemVad;
    final wasSpeaking = vad.isSpeaking;
    final completed = vad.ingestFrame(frame);
    if (vad.isSpeaking != wasSpeaking) {
      diagnostics?.updateTelemetry(
        (cur) => cur.copyWith(
          vadMicSpeaking: frame.channel == AudioChannel.mic
              ? vad.isSpeaking
              : cur.vadMicSpeaking,
          vadSystemSpeaking: frame.channel == AudioChannel.system
              ? vad.isSpeaking
              : cur.vadSystemSpeaking,
        ),
      );
    }

    if (vad.isSpeaking) {
      final now = DateTime.now();
      _lastSpeechAt = now;
      final interim = _latestInterimText[frame.channel];
      final hasInterim = interim != null && interim.isNotEmpty;
      _safeEmitPartial(
        LivePartialTranscript(
          channel: frame.channel,
          speakerLabel: frame.channel == AudioChannel.mic ? 'You' : 'Others',
          text: hasInterim
              ? interim
              : 'Listening on ${frame.channel == AudioChannel.mic ? 'mic' : 'system audio'} (${(vad.activeDurationMs / 1000).toStringAsFixed(1)}s)...',
          rms: frame.rms,
          durationMs: vad.activeDurationMs,
          isActive: true,
          isInterimResult: hasInterim,
        ),
      );

      final backoffUntil = _fallbackBackoffUntil[frame.channel];
      final inBackoff = backoffUntil != null && now.isBefore(backoffUntil);
      final lastDispatched = _lastPartialDispatchedAt[frame.channel];
      final intervalReady =
          lastDispatched == null ||
          now.difference(lastDispatched).inMilliseconds >=
              partialUpdateIntervalMs;
      if (!inBackoff &&
          intervalReady &&
          interimCaptionsEnabled &&
          _inFlightTranscriptions == 0 &&
          _pendingSegments.isEmpty &&
          !(ffiEngine?.isAsrBusy ?? false) &&
          vad.activeDurationMs >= minPartialSpeechMs &&
          !(_partialInFlight[frame.channel] ?? false)) {
        final snap = vad.snapshotActiveSegment();
        final sessionId = _activeSessionId;
        if (snap != null && sessionId != null) {
          final epoch = _channelEpoch[frame.channel] ?? 0;
          _lastPartialDispatchedAt[frame.channel] = now;
          _partialInFlight[frame.channel] = true;
          unawaited(
            _runPartialTranscription(
              channel: frame.channel,
              segment: snap,
              epoch: epoch,
              sessionId: sessionId,
            ),
          );
        }
      }
    }

    if (completed != null) {
      _resetInterimState(channel: frame.channel);
      _safeEmitPartial(
        LivePartialTranscript(
          channel: frame.channel,
          speakerLabel:
              completed.diarizedSpeakerHint ??
              (frame.channel == AudioChannel.mic ? 'You' : 'Others'),
          text: '',
          rms: 0,
          durationMs: 0,
          isActive: false,
          isInterimResult: false,
        ),
      );
      _enqueueSegment(completed);
    }
  }

  Future<void> _runPartialTranscription({
    required AudioChannel channel,
    required VadSegment segment,
    required int epoch,
    required String sessionId,
  }) async {
    try {
      final sw = Stopwatch()..start();
      final result = await transcribeSegment(
        segment: segment,
        settings: _settings,
        providers: _providers,
        interim: true,
      );
      if (result.backend != 'offline-vad-fallback') {
        _recordDecodeSpeed(sw.elapsedMilliseconds, segment.durationMs);
      }
      if (!_running ||
          _paused ||
          _activeSessionId != sessionId ||
          (_channelEpoch[channel] ?? -1) != epoch) {
        return;
      }
      if (result.backend == 'offline-vad-fallback') {
        _usedFallbackInSession = true;
        _lastFallbackReason = result.blockedByPrivateAi
            ? 'private-ai-blocked'
            : 'no-asr-engine';
        _fallbackBackoffUntil[channel] = DateTime.now().add(
          const Duration(seconds: 6),
        );
        return;
      }
      _activeBackendLabel = result.backend;
      final normalized = GlossaryService.applyReplacements(
        applyCustomVocabulary(result.text.trim(), _settings.customVocabulary),
        _settings.glossaryReplacements,
      );
      if (normalized.isEmpty) return;
      _latestInterimText[channel] = normalized;
      final vad = channel == AudioChannel.mic ? _micVad : _systemVad;
      _safeEmitPartial(
        LivePartialTranscript(
          channel: channel,
          speakerLabel: channel == AudioChannel.mic ? 'You' : 'Others',
          text: normalized,
          rms: segment.peakRms,
          durationMs: vad.isSpeaking
              ? vad.activeDurationMs
              : segment.durationMs,
          isActive: true,
          isInterimResult: true,
        ),
      );
    } catch (_) {
      // Interim ASR failures (including EngineBusyException when a final
      // segment claimed the engine) are non-fatal; the final turn is decoded.
    } finally {
      _partialInFlight[channel] = false;
    }
  }

  Future<void> _processSegment(
    VadSegment segment, {
    required String sessionId,
  }) async {
    if (_activeSessionId != sessionId) return;
    _inFlightTranscriptions += 1;
    final sw = Stopwatch()..start();
    diagnostics?.updateTelemetry(
      (cur) => cur.copyWith(
        sttQueueDepth: _pendingSegments.length,
        sttInFlight: _inFlightTranscriptions,
        sttSegmentsAttempted: cur.sttSegmentsAttempted + 1,
      ),
    );
    try {
      final result = await transcribeSegment(
        segment: segment,
        settings: _settings,
        providers: _providers,
      );
      sw.stop();
      if (_activeSessionId != sessionId) return;
      _activeBackendLabel = result.backend;
      if (result.backend == 'offline-vad-fallback') {
        _usedFallbackInSession = true;
        _lastFallbackReason = result.blockedByPrivateAi
            ? 'private-ai-blocked'
            : 'no-asr-engine';
      } else {
        _usedFallbackInSession = false;
        _lastFallbackReason = null;
        _recordDecodeSpeed(sw.elapsedMilliseconds, segment.durationMs);
      }
      final trimmedOut = result.text.trim();
      final isFallback = result.backend == 'offline-vad-fallback';
      diagnostics?.updateTelemetry(
        (cur) => cur.copyWith(
          sttActiveBackend: result.backend,
          lastSttEngine: result.backend,
          lastSttLatencyMs: sw.elapsedMilliseconds,
          sttFallbackCount: isFallback
              ? cur.sttFallbackCount + 1
              : cur.sttFallbackCount,
          sttSegmentsSucceeded: !isFallback && trimmedOut.isNotEmpty
              ? cur.sttSegmentsSucceeded + 1
              : cur.sttSegmentsSucceeded,
          sttSegmentsEmpty: !isFallback && trimmedOut.isEmpty
              ? cur.sttSegmentsEmpty + 1
              : cur.sttSegmentsEmpty,
          lastSttError: isFallback
              ? (_lastFallbackReason ?? 'offline-vad-fallback')
              : null,
          clearLastSttError: !isFallback,
        ),
      );
      diagnostics?.info(
        'stt',
        'Segment transcribed via ${result.backend}',
        data: {
          'channel': segment.channel.name,
          'durationMs': segment.durationMs,
          'latencyMs': sw.elapsedMilliseconds,
          'textChars': result.text.trim().length,
          'language': result.language,
          'fallback': result.backend == 'offline-vad-fallback',
        },
      );
      final normalizedText = GlossaryService.applyReplacements(
        applyCustomVocabulary(result.text.trim(), _settings.customVocabulary),
        _settings.glossaryReplacements,
      );
      if (normalizedText.isEmpty) return;

      String translated = '';
      final targetLang = _settings.liveTranslationTarget.trim();
      if (_settings.liveTranslationEnabled &&
          targetLang.isNotEmpty &&
          _translateFn != null) {
        translated = (await _translateFn!(normalizedText, targetLang)) ?? '';
      }

      String? onnxSpeaker;
      if (segment.channel == AudioChannel.system &&
          _settings.activeDiarizerModelId.isNotEmpty &&
          _settings.onnxWorkerUrl.trim().isNotEmpty) {
        final wavBytes = WavCodec.encodePcm16ToWav(
          segment.pcm16,
          sampleRate: segment.sampleRate,
        );
        onnxSpeaker = await diarizeWithOnnxWorker(
          wavBytes: wavBytes,
          settings: _settings,
          maxSpeakers: _settings.activeDiarizerModelId.contains('8spk') ? 8 : 4,
        );
      }

      final speakerName =
          onnxSpeaker ??
          segment.diarizedSpeakerHint ??
          (segment.channel == AudioChannel.mic ? 'You' : 'Others');
      final speakerId = segment.channel == AudioChannel.mic
          ? 'sp_you'
          : 'sp_${speakerName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';

      final turn = TranscriptTurn(
        id: 'turn_${_uuid.v4().substring(0, 8)}',
        sessionId: sessionId,
        speakerId: speakerId,
        speakerName: speakerName,
        startSeconds: segment.startMs ~/ 1000,
        endSeconds: math.max(
          (segment.startMs ~/ 1000) + 1,
          (segment.endMs / 1000).ceil(),
        ),
        text: normalizedText,
        channel: segment.channel.name,
        translatedText: translated,
        confidence: result.confidence,
      );
      if (_activeSessionId != sessionId) return;
      _safeEmitTurn(turn);
    } catch (e) {
      // One failing segment must never break the drain loop (or surface as an
      // unhandled async error); record it and continue with the next one.
      diagnostics?.error(
        'stt',
        'Segment transcription failed: $e',
        data: {
          'channel': segment.channel.name,
          'durationMs': segment.durationMs,
        },
      );
      diagnostics?.updateTelemetry(
        (cur) => cur.copyWith(
          sttSegmentsFailed: cur.sttSegmentsFailed + 1,
          lastSttError: e.toString(),
        ),
      );
    } finally {
      _inFlightTranscriptions = math.max(0, _inFlightTranscriptions - 1);
      diagnostics?.updateTelemetry(
        (cur) => cur.copyWith(
          sttInFlight: _inFlightTranscriptions,
          sttQueueDepth: _pendingSegments.length,
        ),
      );
    }
  }

  void _checkInactivity() {
    if (!_running || _paused || _lastSpeechAt == null) return;
    final silentSeconds = DateTime.now().difference(_lastSpeechAt!).inSeconds;
    final pauseThresholdSec = _settings.inactivityAutoPauseSec;
    final stopThresholdSec = _settings.inactivityAutoStopSec;
    if ((pauseThresholdSec > 0 && silentSeconds >= pauseThresholdSec) ||
        (stopThresholdSec > 0 && silentSeconds >= stopThresholdSec)) {
      _safeEmitInactivity(
        InactivityAlert(
          silentSeconds: silentSeconds,
          shouldAutoPause:
              pauseThresholdSec > 0 && silentSeconds >= pauseThresholdSec,
          shouldAutoStop:
              stopThresholdSec > 0 && silentSeconds >= stopThresholdSec,
        ),
      );
    }
  }

  /// Transcribes one PCM16 [VadSegment] across TalkBar's priority chain while
  /// strictly respecting Private AI Mode & Trusted Local Hosts.
  ///
  /// With [interim] the in-process engine runs the segment as low-priority
  /// background work and throws [EngineBusyException] instead of queueing
  /// behind (or delaying) final segments.
  Future<TranscriptionResult> transcribeSegment({
    required VadSegment segment,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String? languageOverride,
    bool interim = false,
  }) async {
    final wavBytes = WavCodec.encodePcm16ToWav(
      segment.pcm16,
      sampleRate: segment.sampleRate,
    );
    final language = languageOverride ?? settings.transcriptionLanguage;

    // -2. Dedicated Cloud STT when user explicitly selected a cloud STT mode
    // (OpenAI Speech, Azure AI Speech, Groq Whisper, Deepgram Nova-3, Custom).
    // Strictly enforces Private AI Mode so audio never leaves trusted local
    // hosts when Private AI Mode is enabled.
    var cloudSttBlockedByPrivateAi = false;
    final sttMode = settings.sttBackendMode.trim().toLowerCase();
    if (sttMode.isNotEmpty && sttMode != 'local') {
      final cloudAttempt = await _tryDedicatedCloudStt(
        mode: sttMode,
        wavBytes: wavBytes,
        language: language,
        settings: settings,
      );
      if (cloudAttempt.blockedByPrivateAi) {
        cloudSttBlockedByPrivateAi = true;
      } else if (cloudAttempt.result != null) {
        return cloudAttempt.result!;
      }
    }

    // -1. In-process Native FFI (sherpa-onnx, CrispASR, or whisper.cpp) on the
    // background ASR worker isolate.
    final activeAsrSpec = AppCatalogs.modelById(settings.activeAsrModelId);
    final attemptNotes = <String>[];
    final ffi = ffiEngine;
    if (ffi != null && segment.pcm16.length >= 2) {
      if (ffi.lastSnapshot == null) {
        await ffi.probeAllEnginesAsync();
      }
      final modelPath = activeAsrModelPathResolver?.call(
        settings.activeAsrModelId,
      );
      if (modelPath == null || modelPath.isEmpty) {
        attemptNotes.add('ffi:no-local-model(${settings.activeAsrModelId})');
      } else {
        final samples = pcm16SamplesView(segment.pcm16);
        final engine = activeAsrSpec?.runtimeEngine ?? 'whisper.cpp';
        final priority = interim
            ? EngineJobPriority.background
            : EngineJobPriority.normal;
        final snapshot = ffi.lastSnapshot;
        FfiTranscriptionOutput? ffiOut;
        String? unavailable;
        var attempted = false;
        String errorKey = 'whisper';
        if (engine == 'onnx-asr') {
          errorKey = 'sherpa';
          if (ffi.isSherpaFfiReady) {
            attempted = true;
            ffiOut = await ffi.transcribeSherpaOnnxPcm16(
              modelDirOrFile: modelPath,
              pcm16: samples,
              sampleRate: segment.sampleRate,
              language: language,
              priority: priority,
              skipIfBusy: interim,
            );
          } else {
            unavailable = _engineUnavailableReason(
              snapshot?.voxbarSherpaShim ?? snapshot?.sherpaOnnx,
            );
          }
        } else if (engine == 'crispasr') {
          errorKey = 'crispasr';
          if (ffi.isCrispAsrFfiReady) {
            attempted = true;
            ffiOut = await ffi.transcribeCrispAsrPcm16(
              modelPath: modelPath,
              pcm16: samples,
              sampleRate: segment.sampleRate,
              language: language,
              priority: priority,
              skipIfBusy: interim,
            );
          } else {
            unavailable = _engineUnavailableReason(
              snapshot?.voxbarCrispAsrShim ?? snapshot?.crispAsr,
            );
          }
        } else if (engine == 'whisper.cpp') {
          if (ffi.isWhisperFfiReady) {
            attempted = true;
            ffiOut = await ffi.transcribeWhisperPcm16(
              modelPath: modelPath,
              pcm16: samples,
              sampleRate: segment.sampleRate,
              language: language,
              priority: priority,
              skipIfBusy: interim,
            );
          } else {
            unavailable = _engineUnavailableReason(snapshot?.voxbarWhisperShim);
          }
        }
        if (ffiOut != null && ffiOut.text.trim().isNotEmpty) {
          return TranscriptionResult(
            text: ffiOut.text,
            language: ffiOut.language,
            confidence: engine == 'whisper.cpp' ? 0.93 : 0.94,
            backend: ffiOut.engine,
          );
        }
        final engineError = attempted ? ffi.lastEngineErrors[errorKey] : null;
        attemptNotes.add(
          unavailable != null
              ? 'ffi-$errorKey:unavailable($unavailable)'
              : engineError != null
              ? 'ffi-$errorKey:error($engineError)'
              : 'ffi-$errorKey:empty-result',
        );
        if (attempted && engineError == null) {
          // The engine ran and heard no words (silence/noise): that is a
          // valid result, not a reason to fall through to other backends.
          return TranscriptionResult(
            text: '',
            language: language,
            confidence: 0.0,
            backend: 'ffi-$errorKey-no-speech',
          );
        }
      }
    }

    // 0. Local ONNX ASR worker (Parakeet v3, Orukeet, GigaAM v3, Canary 180M/1B, Cohere Transcribe 2.0 Nano INT4)
    final onnxUrl = settings.onnxWorkerUrl.trim();
    if (activeAsrSpec?.runtimeEngine == 'onnx-asr' && onnxUrl.isNotEmpty) {
      final allowed =
          !settings.privateAiMode || settings.isUrlTrustedLocal(onnxUrl);
      if (allowed) {
        final onnxResult = await _transcribeViaOnnxWorker(
          workerBaseUrl: onnxUrl,
          wavBytes: wavBytes,
          language: language,
          modelId: settings.activeAsrModelId,
        );
        if (onnxResult != null && onnxResult.text.trim().isNotEmpty) {
          return onnxResult;
        }
      }
    }

    // 1. Local Whisper / CrispASR HTTP server (whisper.cpp server, crispasr --server, or local OpenAI ASR)
    final localUrl = settings.whisperServerUrl.trim();
    if (localUrl.isNotEmpty) {
      final allowed =
          !settings.privateAiMode || settings.isUrlTrustedLocal(localUrl);
      if (allowed) {
        final parsedLocal = Uri.tryParse(localUrl);
        final resolvedLocalUrl =
            (parsedLocal != null &&
                (parsedLocal.path.isEmpty || parsedLocal.path == '/'))
            ? '${localUrl.replaceAll(RegExp(r'/+$'), '')}/inference'
            : localUrl;
        final localBackendName = activeAsrSpec?.runtimeEngine == 'crispasr'
            ? 'local-crispasr-http'
            : 'local-whisper-http';
        final localResult = await _transcribeViaHttp(
          endpointUrl: resolvedLocalUrl,
          wavBytes: wavBytes,
          language: language,
          modelId: settings.activeAsrModelId,
          backendName: localBackendName,
        );
        if (localResult != null && localResult.text.trim().isNotEmpty) {
          return localResult;
        }
      }
    }

    // 2. Local whisper-cli binary if explicitly configured
    final cliPath = settings.whisperCliPath.trim();
    if (cliPath.isNotEmpty && File(cliPath).existsSync()) {
      final cliResult = await _transcribeViaCli(
        cliPath: cliPath,
        wavBytes: wavBytes,
        language: language,
      );
      if (cliResult != null && cliResult.text.trim().isNotEmpty) {
        return cliResult;
      }
    }

    // 3. Cloud OpenAI-compatible & Cohere v2 Transcribe API (blocked if Private
    //    AI Mode is ON and provider host is not loopback or in Trusted Local Hosts)
    final cloudAsrProvider = providers.where(
      (p) =>
          p.enabled &&
          p.type == AiProviderType.openAiCompatible &&
          p.apiKey.trim().isNotEmpty,
    );
    var blockedByPrivateAi = cloudSttBlockedByPrivateAi;
    for (final provider in cloudAsrProvider) {
      if (settings.privateAiMode &&
          !provider.isTrustedWithHosts(settings.trustedLocalHosts)) {
        blockedByPrivateAi = true;
        continue;
      }
      final plan = resolveCloudAsrRequest(
        provider: provider,
        language: language,
      );
      final cloudResult = await _transcribeViaHttp(
        endpointUrl: plan.endpointUrl,
        wavBytes: wavBytes,
        language: plan.languageField ?? 'auto',
        modelId: plan.modelId,
        apiKey: provider.apiKey,
        backendName: plan.backendName,
        includeResponseFormat: plan.includeResponseFormat,
        alwaysSendLanguage: plan.alwaysSendLanguage,
      );
      if (cloudResult != null && cloudResult.text.trim().isNotEmpty) {
        return cloudResult;
      }
    }

    // 4. Deterministic offline VAD speech fallback when no external ASR server
    //    is running locally, preserving exact channel, duration, and privacy.
    final sec = (segment.durationMs / 1000).toStringAsFixed(1);
    final channelLabel = segment.channel == AudioChannel.mic
        ? 'microphone'
        : 'system audio';
    final reasonTag = segment.reason.name;
    final privacyNote = blockedByPrivateAi
        ? ' [Private AI blocked cloud STT]'
        : '';
    diagnostics?.warn(
      'stt',
      'All STT backends failed or unavailable; returning offline VAD fallback',
      data: {
        'modelId': settings.activeAsrModelId,
        'sttMode': settings.sttBackendMode,
        'durationMs': segment.durationMs,
        'blockedByPrivateAi': blockedByPrivateAi,
        'attempts': attemptNotes.join('; '),
        'backedOff': backedOffEndpoints.join(', '),
      },
    );
    return TranscriptionResult(
      text:
          '[Captured ${sec}s speech on $channelLabel · VAD $reasonTag · start whisper-server at ${localUrl.isEmpty ? '127.0.0.1:8178' : localUrl} for live ASR]$privacyNote',
      language: language == 'auto' ? 'en' : language,
      confidence: 0.65,
      backend: 'offline-vad-fallback',
      blockedByPrivateAi: blockedByPrivateAi,
    );
  }

  /// Little-endian PCM16 bytes as an [Int16List]. Platform-channel byte
  /// buffers can start at odd offsets, where a zero-copy view would throw, so
  /// those are copied once.
  static Int16List pcm16SamplesView(Uint8List bytes) {
    final usable = bytes.lengthInBytes & ~1;
    if (bytes.offsetInBytes.isEven) {
      return bytes.buffer.asInt16List(bytes.offsetInBytes, usable ~/ 2);
    }
    final copy = Uint8List(usable)..setRange(0, usable, bytes);
    return copy.buffer.asInt16List(0, usable ~/ 2);
  }

  static String _engineUnavailableReason(FfiEngineAvailability? status) {
    if (status == null) return 'not-probed';
    return status.lastError ?? status.message;
  }

  /// Maps short ASR language codes to BCP-47 locales for Azure AI Speech STT.
  static String toAzureSpeechLocale(String language) {
    final trimmed = language.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'auto') return 'en-US';
    if (trimmed.contains('-')) return trimmed;
    return switch (trimmed.toLowerCase()) {
      'zh' || 'zh_cn' => 'zh-CN',
      'zh_tw' || 'zh_hk' => 'zh-TW',
      'en' => 'en-US',
      'ja' => 'ja-JP',
      'ko' => 'ko-KR',
      'es' => 'es-ES',
      'fr' => 'fr-FR',
      'de' => 'de-DE',
      'pt' => 'pt-BR',
      'ru' => 'ru-RU',
      'ar' => 'ar-SA',
      'hi' => 'hi-IN',
      'it' => 'it-IT',
      _ => 'en-US',
    };
  }

  /// Resolves the Azure AI Speech REST conversation transcription URI.
  static Uri resolveAzureSpeechUri({
    required String region,
    String customEndpoint = '',
    required String language,
  }) {
    final locale = toAzureSpeechLocale(language);
    final custom = customEndpoint.trim();
    if (custom.isNotEmpty) {
      final cleaned = custom.replaceAll(RegExp(r'/+$'), '');
      if (cleaned.contains('cognitiveservices/v1')) {
        return Uri.parse(
          cleaned.contains('language=') ? cleaned : '$cleaned?language=$locale',
        );
      }
      return Uri.parse(
        '$cleaned/speech/recognition/conversation/cognitiveservices/v1?language=$locale',
      );
    }
    final safeRegion = region.trim().isEmpty ? 'eastus' : region.trim();
    return Uri.parse(
      'https://$safeRegion.stt.speech.microsoft.com/speech/recognition/conversation/cognitiveservices/v1?language=$locale',
    );
  }

  /// Resolves the Deepgram REST `/v1/listen` transcription URI.
  static Uri resolveDeepgramUri({
    required String model,
    String customEndpoint = '',
    required String language,
  }) {
    final base = customEndpoint.trim().isNotEmpty
        ? customEndpoint.trim().replaceAll(RegExp(r'/+$'), '')
        : 'https://api.deepgram.com/v1/listen';
    final effectiveModel = model.trim().isEmpty ? 'nova-3' : model.trim();
    final normLang = NativeFfiEngineService.normalizeAsrLanguageCode(language);
    final params = <String, String>{
      'model': effectiveModel,
      'smart_format': 'true',
      if (normLang.isEmpty || normLang == 'auto')
        'detect_language': 'true'
      else
        'language': normLang,
    };
    final existing = Uri.parse(base);
    return existing.replace(
      queryParameters: {...existing.queryParameters, ...params},
    );
  }

  Future<({TranscriptionResult? result, bool blockedByPrivateAi})>
  _tryDedicatedCloudStt({
    required String mode,
    required Uint8List wavBytes,
    required String language,
    required WorkspaceSettings settings,
  }) async {
    bool isTrustedEndpoint(Uri uri) {
      final probe = AiProviderProfile(
        id: 'cloud-stt-probe',
        name: mode,
        type: AiProviderType.openAiCompatible,
        baseUrl: uri.toString(),
        modelId: '',
        isLocal: false,
      );
      return probe.isTrustedWithHosts(settings.trustedLocalHosts);
    }

    if (mode == 'azure') {
      final key = settings.azureSpeechKey.trim();
      if (key.isEmpty) return (result: null, blockedByPrivateAi: false);
      final uri = resolveAzureSpeechUri(
        region: settings.azureSpeechRegion,
        customEndpoint: settings.azureSpeechEndpoint,
        language: language,
      );
      if (settings.privateAiMode && !isTrustedEndpoint(uri)) {
        return (result: null, blockedByPrivateAi: true);
      }
      final res = await _transcribeViaAzureSpeech(
        uri: uri,
        wavBytes: wavBytes,
        subscriptionKey: key,
        language: language,
      );
      return (result: res, blockedByPrivateAi: false);
    }

    if (mode == 'deepgram') {
      final key = settings.cloudSttApiKey.trim();
      if (key.isEmpty) return (result: null, blockedByPrivateAi: false);
      final uri = resolveDeepgramUri(
        model: settings.cloudSttModel,
        customEndpoint: settings.cloudSttEndpoint,
        language: language,
      );
      if (settings.privateAiMode && !isTrustedEndpoint(uri)) {
        return (result: null, blockedByPrivateAi: true);
      }
      final res = await _transcribeViaDeepgram(
        uri: uri,
        wavBytes: wavBytes,
        apiKey: key,
        language: language,
      );
      return (result: res, blockedByPrivateAi: false);
    }

    // OpenAI Speech, Groq Whisper, or Custom OpenAI-compatible STT
    final defaultEndpoint = switch (mode) {
      'groq' => 'https://api.groq.com/openai/v1/audio/transcriptions',
      _ => 'https://api.openai.com/v1/audio/transcriptions',
    };
    final defaultModel = switch (mode) {
      'groq' => 'whisper-large-v3-turbo',
      _ => 'gpt-4o-mini-transcribe',
    };
    final endpoint = settings.cloudSttEndpoint.trim().isNotEmpty
        ? settings.cloudSttEndpoint.trim()
        : defaultEndpoint;
    final uri = Uri.tryParse(endpoint);
    if (uri == null || !uri.hasScheme) {
      return (result: null, blockedByPrivateAi: false);
    }
    if (settings.privateAiMode && !isTrustedEndpoint(uri)) {
      return (result: null, blockedByPrivateAi: true);
    }
    final key = settings.cloudSttApiKey.trim();
    if (key.isEmpty && !isTrustedEndpoint(uri)) {
      return (result: null, blockedByPrivateAi: false);
    }
    final model = settings.cloudSttModel.trim().isNotEmpty
        ? settings.cloudSttModel.trim()
        : defaultModel;
    final normLang = NativeFfiEngineService.normalizeAsrLanguageCode(language);
    final res = await _transcribeViaHttp(
      endpointUrl: endpoint,
      wavBytes: wavBytes,
      language: normLang.isEmpty ? 'auto' : normLang,
      modelId: model,
      apiKey: key.isEmpty ? null : key,
      backendName: 'cloud-$mode-stt',
    );
    return (result: res, blockedByPrivateAi: false);
  }

  Future<TranscriptionResult?> _transcribeViaAzureSpeech({
    required Uri uri,
    required Uint8List wavBytes,
    required String subscriptionKey,
    required String language,
  }) async {
    try {
      final resp = await _client
          .post(
            uri,
            headers: {
              'Ocp-Apim-Subscription-Key': subscriptionKey,
              'Content-Type': 'audio/wav; codecs=audio/pcm; samplerate=16000',
              'Accept': 'application/json',
            },
            body: wavBytes,
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      var text = (decoded['DisplayText'] as String?)?.trim() ?? '';
      if (text.isEmpty && decoded['NBest'] is List) {
        final nbest = decoded['NBest'] as List;
        if (nbest.isNotEmpty && nbest.first is Map<String, dynamic>) {
          final first = nbest.first as Map<String, dynamic>;
          text =
              ((first['Display'] ?? first['Lexical']) as String?)?.trim() ?? '';
        }
      }
      if (text.isEmpty) return null;
      return TranscriptionResult(
        text: text,
        language: toAzureSpeechLocale(language),
        confidence: 0.94,
        backend: 'cloud-azure-stt',
      );
    } catch (_) {
      return null;
    }
  }

  Future<TranscriptionResult?> _transcribeViaDeepgram({
    required Uri uri,
    required Uint8List wavBytes,
    required String apiKey,
    required String language,
  }) async {
    try {
      final resp = await _client
          .post(
            uri,
            headers: {
              'Authorization': 'Token $apiKey',
              'Content-Type': 'audio/wav',
              'Accept': 'application/json',
            },
            body: wavBytes,
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final results = decoded['results'] as Map<String, dynamic>?;
      final channels = (results?['channels'] as List?) ?? const [];
      if (channels.isEmpty || channels.first is! Map<String, dynamic>) {
        return null;
      }
      final ch = channels.first as Map<String, dynamic>;
      final alts = (ch['alternatives'] as List?) ?? const [];
      if (alts.isEmpty || alts.first is! Map<String, dynamic>) return null;
      final alt = alts.first as Map<String, dynamic>;
      final text = (alt['transcript'] as String?)?.trim() ?? '';
      if (text.isEmpty) return null;
      final detectedLang =
          (ch['detected_language'] as String?) ??
          (language == 'auto' ? 'en' : language);
      final conf = (alt['confidence'] as num?)?.toDouble() ?? 0.93;
      return TranscriptionResult(
        text: text,
        language: detectedLang,
        confidence: conf.clamp(0.0, 1.0),
        backend: 'cloud-deepgram-stt',
      );
    } catch (_) {
      return null;
    }
  }

  /// Calls the local Python ONNX speech worker (`/transcribe`) for non-Whisper
  /// TalkBar ASR models (Parakeet v3, Orukeet, GigaAM v3, Canary).
  Future<TranscriptionResult?> _transcribeViaOnnxWorker({
    required String workerBaseUrl,
    required Uint8List wavBytes,
    required String language,
    required String modelId,
  }) async {
    final base = workerBaseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse(
      base.endsWith('/transcribe') ? base : '$base/transcribe',
    );
    if (_isEndpointBackedOff(uri)) {
      return null;
    }
    try {
      final resp = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'audio/wav',
              'X-VoxBar-Language': language,
              'X-VoxBar-Model-Id': modelId,
            },
            body: wavBytes,
          )
          .timeout(_httpTimeoutForUri(uri));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        diagnostics?.warn(
          'stt',
          'ONNX worker returned HTTP ${resp.statusCode}',
          data: {'url': uri.toString()},
        );
        return null;
      }
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final text = (decoded['text'] as String?)?.trim() ?? '';
      if (text.isEmpty) return null;
      return TranscriptionResult(
        text: text,
        language:
            (decoded['language'] as String?) ??
            (language == 'auto' ? 'en' : language),
        confidence: (decoded['confidence'] as num?)?.toDouble() ?? 0.90,
        backend: (decoded['backend'] as String?) ?? 'local-onnx-asr',
      );
    } catch (e) {
      _markEndpointUnreachable(uri, e);
      return null;
    }
  }

  /// Calls the local Python ONNX speech worker (`/diarize`) to identify the
  /// dominant speaker label for a system-channel audio segment (Sortformer,
  /// WeSpeaker, or Nemotron diarization).
  Future<String?> diarizeWithOnnxWorker({
    required Uint8List wavBytes,
    required WorkspaceSettings settings,
    int maxSpeakers = 4,
  }) async {
    final workerUrl = settings.onnxWorkerUrl.trim();
    if (workerUrl.isEmpty) return null;
    if (settings.privateAiMode && !settings.isUrlTrustedLocal(workerUrl)) {
      return null;
    }
    final base = workerUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse(base.endsWith('/diarize') ? base : '$base/diarize');
    if (_isEndpointBackedOff(uri)) {
      return null;
    }
    try {
      final resp = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'audio/wav',
              'X-VoxBar-Model-Id': settings.activeDiarizerModelId,
              'X-VoxBar-Max-Speakers': '$maxSpeakers',
            },
            body: wavBytes,
          )
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final direct = (decoded['speaker'] as String?)?.trim();
      if (direct != null && direct.isNotEmpty) return direct;
      final segments = decoded['segments'] as List?;
      if (segments != null && segments.isNotEmpty) {
        final first = segments.first;
        if (first is Map<String, dynamic>) {
          final sp = (first['speaker'] as String?)?.trim();
          if (sp != null && sp.isNotEmpty) return sp;
        }
      }
      return null;
    } catch (e) {
      _markEndpointUnreachable(uri, e);
      return null;
    }
  }

  /// Resolves the HTTP multipart transcription request parameters for a cloud
  /// OpenAI-compatible or Cohere v2 Audio Transcriptions provider.
  ///
  /// Cohere's `POST /v2/audio/transcriptions` endpoint requires the `language`
  /// multipart field (using `'auto'` for auto-detection) and does not accept
  /// OpenAI's `response_format` field.
  static ({
    String endpointUrl,
    String modelId,
    String? languageField,
    bool includeResponseFormat,
    bool alwaysSendLanguage,
    String backendName,
  })
  resolveCloudAsrRequest({
    required AiProviderProfile provider,
    required String language,
  }) {
    final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final endpoint = base.endsWith('/audio/transcriptions')
        ? base
        : '$base/audio/transcriptions';
    final lowerBase = base.toLowerCase();
    final lowerModel = provider.modelId.trim().toLowerCase();
    final isCohere =
        lowerBase.contains('cohere.com') ||
        lowerModel.contains('cohere-transcribe');
    final normalizedLang = NativeFfiEngineService.normalizeAsrLanguageCode(
      language,
    );

    if (isCohere) {
      final modelId = lowerModel.contains('transcribe')
          ? provider.modelId.trim()
          : 'cohere-transcribe-2.0-nano';
      return (
        endpointUrl: endpoint,
        modelId: modelId,
        languageField: normalizedLang.isEmpty ? 'auto' : normalizedLang,
        includeResponseFormat: false,
        alwaysSendLanguage: true,
        backendName: 'cloud-cohere-transcribe-api',
      );
    }

    final isExplicitAsrModel =
        lowerModel.contains('whisper') || lowerModel.contains('transcribe');
    final modelId = isExplicitAsrModel ? provider.modelId.trim() : 'whisper-1';
    return (
      endpointUrl: endpoint,
      modelId: modelId,
      languageField: (normalizedLang.isEmpty || normalizedLang == 'auto')
          ? null
          : normalizedLang,
      includeResponseFormat: true,
      alwaysSendLanguage: false,
      backendName: 'cloud-whisper-api',
    );
  }

  Future<TranscriptionResult?> _transcribeViaHttp({
    required String endpointUrl,
    required Uint8List wavBytes,
    required String language,
    required String modelId,
    required String backendName,
    String? apiKey,
    bool includeResponseFormat = true,
    bool alwaysSendLanguage = false,
  }) async {
    final uri = Uri.tryParse(endpointUrl);
    if (uri == null) return null;
    if (_isEndpointBackedOff(uri)) {
      return null;
    }
    try {
      final req = http.MultipartRequest('POST', uri);
      if (apiKey != null && apiKey.isNotEmpty) {
        req.headers['Authorization'] = 'Bearer $apiKey';
      }
      if (includeResponseFormat) {
        req.fields['response_format'] = 'json';
      }
      req.fields['model'] = modelId;
      if (alwaysSendLanguage) {
        req.fields['language'] = language.trim().isEmpty
            ? 'auto'
            : language.trim();
      } else if (language != 'auto' && language.isNotEmpty) {
        req.fields['language'] = language;
      }
      req.files.add(
        http.MultipartFile.fromBytes('file', wavBytes, filename: 'segment.wav'),
      );

      final streamed = await _client.send(req).timeout(_httpTimeoutForUri(uri));
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        diagnostics?.warn(
          'stt',
          '$backendName returned HTTP ${streamed.statusCode}',
          data: {
            'url': endpointUrl,
            'bodyPreview': body.length > 200 ? body.substring(0, 200) : body,
          },
        );
        return null;
      }

      final trimmed = body.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.startsWith('{')) {
        final decoded = jsonDecode(trimmed) as Map<String, dynamic>;
        final text = (decoded['text'] as String?)?.trim() ?? '';
        if (text.isEmpty) return null;
        return TranscriptionResult(
          text: text,
          language:
              (decoded['language'] as String?) ??
              (language == 'auto' ? 'en' : language),
          confidence: (decoded['confidence'] as num?)?.toDouble() ?? 0.92,
          backend: backendName,
        );
      }
      return TranscriptionResult(
        text: trimmed,
        language: language == 'auto' ? 'en' : language,
        confidence: 0.9,
        backend: backendName,
      );
    } catch (e) {
      _markEndpointUnreachable(uri, e);
      return null;
    }
  }

  Future<TranscriptionResult?> _transcribeViaCli({
    required String cliPath,
    required Uint8List wavBytes,
    required String language,
  }) async {
    File? tmp;
    try {
      tmp = File(
        '${Directory.systemTemp.path}/voxbar_seg_${DateTime.now().microsecondsSinceEpoch}.wav',
      );
      await tmp.writeAsBytes(wavBytes, flush: true);
      final args = <String>[
        '-f',
        tmp.path,
        '-nt',
        if (language != 'auto' && language.isNotEmpty) ...['-l', language],
      ];
      final res = await Process.run(
        cliPath,
        args,
      ).timeout(const Duration(seconds: 25));
      if (res.exitCode != 0) return null;
      final out = (res.stdout as String).trim();
      if (out.isEmpty) return null;
      return TranscriptionResult(
        text: out,
        language: language == 'auto' ? 'en' : language,
        confidence: 0.91,
        backend: 'local-whisper-cli',
      );
    } catch (_) {
      return null;
    } finally {
      if (tmp != null && tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
    }
  }

  /// Imports a 16-bit PCM WAV file from disk, slices it through the exact same
  /// VAD engine, and transcribes every detected speech segment.
  Future<List<TranscriptTurn>> importWavFile({
    required String filePath,
    required String sessionId,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    AudioChannel channel = AudioChannel.system,
  }) async {
    final bytes = await File(filePath).readAsBytes();
    return importWavBytes(
      wavBytes: bytes,
      sessionId: sessionId,
      settings: settings,
      providers: providers,
      channel: channel,
    );
  }

  Future<List<TranscriptTurn>> importWavBytes({
    required Uint8List wavBytes,
    required String sessionId,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    bool? sessionPrivateOnly,
    AudioChannel channel = AudioChannel.system,
  }) async {
    resetHttpBackoff();
    final effectiveSettings =
        sessionPrivateOnly == true && !settings.privateAiMode
        ? settings.copyWith(privateAiMode: true)
        : settings;
    final decoded = await BackgroundCompute.run(
      () => WavCodec.decodeWavTo16kMono(wavBytes),
      debugLabel: 'wav_decode_16k_mono',
    );
    final vad = ChannelVadBuffer(
      channel: channel,
      speechThreshold: effectiveSettings.vadSpeechThreshold,
      silenceTailMs: effectiveSettings.vadSilenceTailMs,
      maxSegmentMs: effectiveSettings.vadMaxSegmentMs,
      diarizationEnabled: effectiveSettings.activeDiarizerModelId.isNotEmpty,
    );

    const bytesPer100ms = 16000 ~/ 10 * 2; // 3200 bytes
    final segments = <VadSegment>[];
    var timestampMs = 0;
    var overallPeakRms = 0.0;

    for (
      var offset = 0;
      offset < decoded.pcm16.length;
      offset += bytesPer100ms
    ) {
      final end = math.min(decoded.pcm16.length, offset + bytesPer100ms);
      final slice = decoded.pcm16.sublist(offset, end);
      final rms = ChannelVadBuffer.computeRms(slice);
      if (rms > overallPeakRms) overallPeakRms = rms;
      final frame = AudioPcmFrame(
        channel: channel,
        sampleRate: decoded.sampleRate,
        pcm16: slice,
        rms: rms,
        timestampMs: timestampMs,
      );
      final seg = vad.ingestFrame(frame);
      if (seg != null) segments.add(seg);
      timestampMs += frame.durationMs > 0 ? frame.durationMs : 100;
    }
    final flushed = vad.flush();
    if (flushed != null) segments.add(flushed);

    // If VAD found 0 segments on a recording that still contains audible audio
    // (e.g. quiet mic gain), fall back to 30-second contiguous chunks so the
    // user can compare against the live VAD pipeline when troubleshooting.
    if (segments.isEmpty &&
        decoded.pcm16.length >= 16000 * 2 * 3 ~/ 10 &&
        overallPeakRms >= 0.002) {
      const chunkBytes = 16000 * 2 * 30;
      var cursorMs = 0;
      for (var off = 0; off < decoded.pcm16.length; off += chunkBytes) {
        final end = math.min(decoded.pcm16.length, off + chunkBytes);
        final chunk = decoded.pcm16.sublist(off, end);
        final chunkMs = (chunk.length * 1000) ~/ (16000 * 2);
        segments.add(
          VadSegment(
            channel: channel,
            pcm16: chunk,
            sampleRate: decoded.sampleRate,
            startMs: cursorMs,
            endMs: cursorMs + math.max(100, chunkMs),
            peakRms: ChannelVadBuffer.computeRms(chunk),
            zeroCrossingRate: 0.0,
            reason: VadTriggerReason.flush,
          ),
        );
        cursorMs += chunkMs;
      }
      diagnostics?.warn(
        'stt',
        'WAV VAD found 0 segments (peakRms=${overallPeakRms.toStringAsFixed(4)}); falling back to ${segments.length} whole-file chunk(s)',
        data: {'sessionId': sessionId, 'durationMs': timestampMs},
      );
    }

    diagnostics?.info(
      'stt',
      'WAV transcription decoded ${decoded.pcm16.length} PCM bytes (${segments.length} segment(s))',
      data: {
        'sessionId': sessionId,
        'durationMs': timestampMs,
        'peakRms': double.parse(overallPeakRms.toStringAsFixed(4)),
        'segments': segments.length,
      },
    );

    final turns = <TranscriptTurn>[];
    for (final seg in segments) {
      final res = await transcribeSegment(
        segment: seg,
        settings: effectiveSettings,
        providers: providers,
      );
      if (res.text.trim().isEmpty) continue;
      final speakerName =
          seg.diarizedSpeakerHint ??
          (channel == AudioChannel.mic ? 'You' : 'Speaker 1');
      final speakerId = channel == AudioChannel.mic
          ? 'sp_you'
          : 'sp_${speakerName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';
      turns.add(
        TranscriptTurn(
          id: 'turn_${_uuid.v4().substring(0, 8)}',
          sessionId: sessionId,
          speakerId: speakerId,
          speakerName: speakerName,
          startSeconds: seg.startMs ~/ 1000,
          endSeconds: math.max(
            (seg.startMs ~/ 1000) + 1,
            (seg.endMs / 1000).ceil(),
          ),
          text: res.text.trim(),
          channel: 'file',
          confidence: res.confidence,
        ),
      );
    }
    return turns;
  }

  /// Applies custom vocabulary terms (canonical casing for ASCII terms or
  /// explicit `wrong=>right` mappings) to recognized text.
  static String applyCustomVocabulary(String text, List<String> terms) {
    if (text.isEmpty || terms.isEmpty) return text;
    var out = text;
    for (final raw in terms) {
      final entry = raw.trim();
      if (entry.isEmpty) continue;
      if (entry.contains('=>')) {
        final parts = entry.split('=>');
        final src = parts.first.trim();
        final dst = parts.sublist(1).join('=>').trim();
        if (src.isNotEmpty && dst.isNotEmpty) {
          out = out.replaceAll(
            RegExp(RegExp.escape(src), caseSensitive: false),
            dst,
          );
        }
      } else if (RegExp(r'^[A-Za-z0-9._\-+ ]+$').hasMatch(entry)) {
        out = out.replaceAll(
          RegExp('\\b${RegExp.escape(entry)}\\b', caseSensitive: false),
          entry,
        );
      }
    }
    return out;
  }

  /// Generates a TalkBar-style post-recording [TranscriptEnhancementCandidate]
  /// (English & Chinese filler removal, capitalization/punctuation polish,
  /// custom vocabulary normalization & speaker consolidation) without mutating
  /// stored turns until the user approves it.
  TranscriptEnhancementCandidate? generateEnhancementCandidate(
    List<TranscriptTurn> turns, {
    String engineLabel = 'Local Whisper + 3D-Speaker Enhancement',
    List<String> customVocabulary = const [],
  }) {
    final englishFillerPattern = RegExp(
      r'\b(um+|uh+|like,|you know,|sort of|kind of)\b\s*',
      caseSensitive: false,
    );
    final cjkFillerPattern = RegExp(r'(?:嗯+|呃+|啊+|那个[，,]?|就是说[，,]?|然后呢[，,]?)');
    final cjkCharPattern = RegExp(r'[\u4e00-\u9fff]');
    final enhancedTurns = <TranscriptTurn>[];
    final speakerDurations = <String, int>{};
    final speakerNames = <String, String>{};
    var changedCount = 0;

    for (final turn in turns) {
      var cleaned = turn.text
          .replaceAll(englishFillerPattern, '')
          .replaceAll(cjkFillerPattern, '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      cleaned = applyCustomVocabulary(cleaned, customVocabulary);
      if (cleaned.isNotEmpty) {
        final isCjk = cjkCharPattern.hasMatch(cleaned);
        if (!isCjk) {
          cleaned = cleaned[0].toUpperCase() + cleaned.substring(1);
        }
        if (!RegExp(r'[.!?。！？…]$').hasMatch(cleaned)) {
          cleaned = isCjk ? '$cleaned。' : '$cleaned.';
        }
      }
      final suggestedName = turn.speakerName == 'Others'
          ? 'Speaker 1'
          : turn.speakerName;
      final suggestedId = turn.speakerName == 'Others'
          ? 'sp_speaker_1'
          : turn.speakerId;

      if (cleaned != turn.text || suggestedName != turn.speakerName) {
        changedCount++;
      }

      final updated = turn.copyWith(
        speakerId: suggestedId,
        speakerName: suggestedName,
        text: cleaned.isEmpty ? turn.text : cleaned,
      );
      enhancedTurns.add(updated);
      speakerNames[suggestedId] = suggestedName;
      speakerDurations[suggestedId] =
          (speakerDurations[suggestedId] ?? 0) +
          math.max(1, updated.endSeconds - updated.startSeconds);
    }

    if (changedCount == 0 && turns.isNotEmpty) {
      return null;
    }

    const palette = ['#D97706', '#2563EB', '#059669', '#7C3AED', '#DB2777'];
    var idx = 0;
    final speakers = speakerNames.entries.map((e) {
      final color = palette[idx % palette.length];
      idx++;
      return SessionSpeaker(
        id: e.key,
        name: e.value,
        colorHex: color,
        talkSeconds: speakerDurations[e.key] ?? 0,
      );
    }).toList();

    return TranscriptEnhancementCandidate(
      id: 'enh_${_uuid.v4().substring(0, 8)}',
      engineLabel: engineLabel,
      turns: enhancedTurns,
      speakers: speakers,
      createdAt: DateTime.now(),
      notes:
          'Refined $changedCount of ${turns.length} turn(s): filler removal, punctuation polish & speaker consolidation.',
    );
  }

  Future<void> dispose() async {
    await stop(flush: false);
    await _finalTurnsController.close();
    await _partialsController.close();
    await _inactivityController.close();
    _client.close();
  }
}
