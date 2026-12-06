import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../data/app_catalogs.dart';
import '../models/domain_models.dart';
import 'audio_capture_service.dart';
import 'mobile_ffi_engine_service.dart';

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
  });

  final AudioChannel channel;
  final String speakerLabel;
  final String text;
  final double rms;
  final int durationMs;
  final bool isActive;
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

  /// Decodes a standard 16-bit PCM WAV file into 16 kHz mono PCM16 bytes.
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
      final chunkId = String.fromCharCodes(wavBytes.sublist(offset, offset + 4));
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

      offset = chunkStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (dataBytes == null || dataBytes.isEmpty) {
      throw const FormatException('WAV file missing PCM data chunk.');
    }
    if (audioFormat != 1 || bitsPerSample != 16) {
      throw FormatException(
        'Unsupported WAV format (format=$audioFormat, bits=$bitsPerSample). Expected 16-bit PCM.',
      );
    }
    if (channels < 1 || sampleRate < 8000) {
      throw FormatException(
        'Invalid WAV stream parameters (channels=$channels, sampleRate=$sampleRate).',
      );
    }

    final frameCount = dataBytes.length ~/ (channels * 2);
    final dataView = ByteData.sublistView(dataBytes);
    final monoSamples = Float64List(frameCount);
    for (var i = 0; i < frameCount; i++) {
      var sum = 0.0;
      for (var c = 0; c < channels; c++) {
        sum += dataView.getInt16((i * channels + c) * 2, Endian.little);
      }
      monoSamples[i] = sum / channels;
    }

    final Uint8List outPcm;
    if (sampleRate == targetSampleRate) {
      final outBd = ByteData(frameCount * 2);
      for (var i = 0; i < frameCount; i++) {
        outBd.setInt16(i * 2, monoSamples[i].round().clamp(-32768, 32767), Endian.little);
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
        final sample = monoSamples[idx0] * (1.0 - frac) + monoSamples[idx1] * frac;
        outBd.setInt16(i * 2, sample.round().clamp(-32768, 32767), Endian.little);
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

  final List<Uint8List> _preRoll = [];
  final BytesBuilder _activeBytes = BytesBuilder(copy: false);
  bool _inSpeech = false;
  int _segmentStartMs = 0;
  int _lastSpeechMs = 0;
  int _currentEndMs = 0;
  double _peakRms = 0;
  double _zcrSum = 0;
  int _zcrCount = 0;
  int maxDiarizedSpeakers = 4;
  final List<List<double>> _speakerCentroids = [];
  final List<int> _speakerCounts = [];

  bool get isSpeaking => _inSpeech;
  int get activeDurationMs => _inSpeech ? math.max(0, _currentEndMs - _segmentStartMs) : 0;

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

    if (!_inSpeech) {
      if (isSpeechFrame) {
        _inSpeech = true;
        _segmentStartMs = math.max(0, frame.timestampMs - (_preRoll.length * frameMs));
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
    if (segmentDuration >= maxSegmentMs) {
      return _finalize(VadTriggerReason.overflow);
    }

    final silenceDuration = _currentEndMs - _lastSpeechMs;
    if (!isSpeechFrame && silenceDuration >= silenceTailMs) {
      return _finalize(VadTriggerReason.settled);
    }

    return null;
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
    final energyLog =
        (math.log(1.0 + peakRms * 15.0) / math.log(16.0)).clamp(0.0, 1.0);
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
/// diarization -> live translation -> inactivity guard -> post-enhancement flow.
class LiveTranscriptionService {
  LiveTranscriptionService({
    required this.audioCapture,
    http.Client? httpClient,
    this.ffiEngine,
    this.activeAsrModelPathResolver,
  }) : _client = httpClient ?? http.Client();

  final AudioCaptureService audioCapture;
  final http.Client _client;
  final MobileFfiEngineService? ffiEngine;
  final String? Function(String modelId)? activeAsrModelPathResolver;
  final _uuid = const Uuid();

  StreamSubscription<AudioPcmFrame>? _pcmSub;
  Timer? _inactivityTimer;

  late ChannelVadBuffer _micVad;
  late ChannelVadBuffer _systemVad;

  String? _activeSessionId;
  WorkspaceSettings _settings = const WorkspaceSettings();
  List<AiProviderProfile> _providers = const [];
  LiveTranslationFn? _translateFn;
  DateTime? _lastSpeechAt;
  bool _running = false;
  bool _paused = false;
  int _inFlightTranscriptions = 0;
  String _activeBackendLabel = 'Idle';

  final StreamController<TranscriptTurn> _finalTurnsController =
      StreamController<TranscriptTurn>.broadcast();
  final StreamController<LivePartialTranscript> _partialsController =
      StreamController<LivePartialTranscript>.broadcast();
  final StreamController<InactivityAlert> _inactivityController =
      StreamController<InactivityAlert>.broadcast();

  Stream<TranscriptTurn> get finalTurns => _finalTurnsController.stream;
  Stream<LivePartialTranscript> get partialTranscripts => _partialsController.stream;
  Stream<InactivityAlert> get inactivityAlerts => _inactivityController.stream;

  bool get isRunning => _running;
  bool get isPaused => _paused;
  int get inFlightTranscriptions => _inFlightTranscriptions;
  String get activeBackendLabel => _activeBackendLabel;

  void start({
    required String sessionId,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String? language,
    bool? sessionPrivateOnly,
    LiveTranslationFn? translateFn,
    LiveTranslationFn? translator,
  }) {
    stop(flush: false);
    _activeSessionId = sessionId;
    var effectiveSettings = settings;
    if (language != null && language.isNotEmpty) {
      effectiveSettings =
          effectiveSettings.copyWith(transcriptionLanguage: language);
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

    _micVad = ChannelVadBuffer(
      channel: AudioChannel.mic,
      speechThreshold: effectiveSettings.vadSpeechThreshold,
      silenceTailMs: effectiveSettings.vadSilenceTailMs,
      maxSegmentMs: effectiveSettings.vadMaxSegmentMs,
      diarizationEnabled: effectiveSettings.activeDiarizerModelId.isNotEmpty,
    );
    _systemVad = ChannelVadBuffer(
      channel: AudioChannel.system,
      speechThreshold: effectiveSettings.vadSpeechThreshold,
      silenceTailMs: effectiveSettings.vadSilenceTailMs,
      maxSegmentMs: effectiveSettings.vadMaxSegmentMs,
      diarizationEnabled: effectiveSettings.activeDiarizerModelId.isNotEmpty,
    )..maxDiarizedSpeakers =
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
    await _flushBothChannels();
  }

  void resume() {
    if (!_running) return;
    _paused = false;
    _lastSpeechAt = DateTime.now();
  }

  Future<void> stop({bool flush = true}) async {
    if (flush && _running) {
      await _flushBothChannels();
    }
    await _pcmSub?.cancel();
    _pcmSub = null;
    _inactivityTimer?.cancel();
    _inactivityTimer = null;
    _running = false;
    _paused = false;
    _activeSessionId = null;
    _activeBackendLabel = 'Idle';
  }

  Future<void> _flushBothChannels() async {
    final segments = <VadSegment>[];
    final micSeg = _micVad.flush();
    if (micSeg != null) segments.add(micSeg);
    final sysSeg = _systemVad.flush();
    if (sysSeg != null) segments.add(sysSeg);
    for (final seg in segments) {
      await _processSegment(seg);
    }
  }

  void _handlePcmFrame(AudioPcmFrame frame) {
    if (!_running || _paused) return;
    final vad = frame.channel == AudioChannel.mic ? _micVad : _systemVad;
    final completed = vad.ingestFrame(frame);

    if (vad.isSpeaking) {
      _lastSpeechAt = DateTime.now();
      _partialsController.add(LivePartialTranscript(
        channel: frame.channel,
        speakerLabel: frame.channel == AudioChannel.mic ? 'You' : 'Others',
        text:
            'Listening on ${frame.channel == AudioChannel.mic ? 'mic' : 'system audio'} (${(vad.activeDurationMs / 1000).toStringAsFixed(1)}s)...',
        rms: frame.rms,
        durationMs: vad.activeDurationMs,
        isActive: true,
      ));
    }

    if (completed != null) {
      _partialsController.add(LivePartialTranscript(
        channel: frame.channel,
        speakerLabel: completed.diarizedSpeakerHint ??
            (frame.channel == AudioChannel.mic ? 'You' : 'Others'),
        text: '',
        rms: 0,
        durationMs: 0,
        isActive: false,
      ));
      unawaited(_processSegment(completed));
    }
  }

  Future<void> _processSegment(VadSegment segment) async {
    final sessionId = _activeSessionId;
    if (sessionId == null) return;
    _inFlightTranscriptions += 1;
    try {
      final result = await transcribeSegment(
        segment: segment,
        settings: _settings,
        providers: _providers,
      );
      _activeBackendLabel = result.backend;
      if (result.text.trim().isEmpty) return;

      String translated = '';
      final targetLang = _settings.liveTranslationTarget.trim();
      if (targetLang.isNotEmpty && _translateFn != null) {
        translated = (await _translateFn!(result.text, targetLang)) ?? '';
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

      final speakerName = onnxSpeaker ??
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
        text: result.text.trim(),
        channel: segment.channel.name,
        translatedText: translated,
        confidence: result.confidence,
      );
      _finalTurnsController.add(turn);
    } finally {
      _inFlightTranscriptions = math.max(0, _inFlightTranscriptions - 1);
    }
  }

  void _checkInactivity() {
    if (!_running || _paused || _lastSpeechAt == null) return;
    final silentSeconds = DateTime.now().difference(_lastSpeechAt!).inSeconds;
    final pauseThresholdSec = _settings.inactivityAutoPauseSec;
    final stopThresholdSec = _settings.inactivityAutoStopSec;
    if ((pauseThresholdSec > 0 && silentSeconds >= pauseThresholdSec) ||
        (stopThresholdSec > 0 && silentSeconds >= stopThresholdSec)) {
      _inactivityController.add(InactivityAlert(
        silentSeconds: silentSeconds,
        shouldAutoPause:
            pauseThresholdSec > 0 && silentSeconds >= pauseThresholdSec,
        shouldAutoStop:
            stopThresholdSec > 0 && silentSeconds >= stopThresholdSec,
      ));
    }
  }

  /// Transcribes one PCM16 [VadSegment] across TalkBar's priority chain while
  /// strictly respecting Private AI Mode & Trusted Local Hosts.
  Future<TranscriptionResult> transcribeSegment({
    required VadSegment segment,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String? languageOverride,
  }) async {
    final wavBytes = WavCodec.encodePcm16ToWav(
      segment.pcm16,
      sampleRate: segment.sampleRate,
    );
    final language = languageOverride ?? settings.transcriptionLanguage;

    // -1. In-process Mobile/Desktop FFI (sherpa-onnx or whisper.cpp)
    final activeAsrSpec = AppCatalogs.modelById(settings.activeAsrModelId);
    if (ffiEngine != null && segment.pcm16.length >= 2) {
      final modelPath = activeAsrModelPathResolver?.call(settings.activeAsrModelId);
      if (modelPath != null && modelPath.isNotEmpty) {
        final samples = Int16List.sublistView(segment.pcm16);
        if (activeAsrSpec?.runtimeEngine == 'onnx-asr' &&
            ffiEngine!.isSherpaFfiReady) {
          final ffiOut = await ffiEngine!.transcribeSherpaOnnxPcm16(
            modelDirOrFile: modelPath,
            pcm16: samples,
            sampleRate: segment.sampleRate,
            language: language,
          );
          if (ffiOut != null && ffiOut.text.trim().isNotEmpty) {
            return TranscriptionResult(
              text: ffiOut.text,
              language: ffiOut.language,
              confidence: 0.94,
              backend: ffiOut.engine,
            );
          }
        } else if (ffiEngine!.isWhisperFfiReady) {
          final ffiOut = await ffiEngine!.transcribeWhisperPcm16(
            modelPath: modelPath,
            pcm16: samples,
            sampleRate: segment.sampleRate,
            language: language,
          );
          if (ffiOut != null && ffiOut.text.trim().isNotEmpty) {
            return TranscriptionResult(
              text: ffiOut.text,
              language: ffiOut.language,
              confidence: 0.93,
              backend: ffiOut.engine,
            );
          }
        }
      }
    }

    // 0. Local ONNX ASR worker (Parakeet v3, Orukeet, GigaAM v3, Canary 180M/1B)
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

    // 1. Local Whisper HTTP server (whisper.cpp server or local OpenAI ASR)
    final localUrl = settings.whisperServerUrl.trim();
    if (localUrl.isNotEmpty) {
      final allowed = !settings.privateAiMode || settings.isUrlTrustedLocal(localUrl);
      if (allowed) {
        final parsedLocal = Uri.tryParse(localUrl);
        final resolvedLocalUrl = (parsedLocal != null &&
                (parsedLocal.path.isEmpty || parsedLocal.path == '/'))
            ? '${localUrl.replaceAll(RegExp(r'/+$'), '')}/inference'
            : localUrl;
        final localResult = await _transcribeViaHttp(
          endpointUrl: resolvedLocalUrl,
          wavBytes: wavBytes,
          language: language,
          modelId: settings.activeAsrModelId,
          backendName: 'local-whisper-http',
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

    // 3. Cloud OpenAI-compatible Whisper API (blocked if Private AI Mode is ON
    //    and provider host is not loopback or in Trusted Local Hosts)
    final cloudAsrProvider = providers.where(
      (p) => p.enabled && p.type == AiProviderType.openAiCompatible && p.apiKey.trim().isNotEmpty,
    );
    var blockedByPrivateAi = false;
    for (final provider in cloudAsrProvider) {
      if (settings.privateAiMode &&
          !provider.isTrustedWithHosts(settings.trustedLocalHosts)) {
        blockedByPrivateAi = true;
        continue;
      }
      final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final endpoint = base.endsWith('/audio/transcriptions')
          ? base
          : '$base/audio/transcriptions';
      final cloudResult = await _transcribeViaHttp(
        endpointUrl: endpoint,
        wavBytes: wavBytes,
        language: language,
        modelId: 'whisper-1',
        apiKey: provider.apiKey,
        backendName: 'cloud-whisper-api',
      );
      if (cloudResult != null && cloudResult.text.trim().isNotEmpty) {
        return cloudResult;
      }
    }

    // 4. Deterministic offline VAD speech fallback when no external ASR server
    //    is running locally, preserving exact channel, duration, and privacy.
    final sec = (segment.durationMs / 1000).toStringAsFixed(1);
    final channelLabel =
        segment.channel == AudioChannel.mic ? 'microphone' : 'system audio';
    final reasonTag = segment.reason.name;
    final privacyNote = blockedByPrivateAi
        ? ' [Private AI blocked cloud STT]'
        : '';
    return TranscriptionResult(
      text:
          '[Captured ${sec}s speech on $channelLabel · VAD $reasonTag · start whisper-server at ${localUrl.isEmpty ? '127.0.0.1:8178' : localUrl} for live ASR]$privacyNote',
      language: language == 'auto' ? 'en' : language,
      confidence: 0.65,
      backend: 'offline-vad-fallback',
      blockedByPrivateAi: blockedByPrivateAi,
    );
  }

  /// Calls the local Python ONNX speech worker (`/transcribe`) for non-Whisper
  /// TalkBar ASR models (Parakeet v3, Orukeet, GigaAM v3, Canary).
  Future<TranscriptionResult?> _transcribeViaOnnxWorker({
    required String workerBaseUrl,
    required Uint8List wavBytes,
    required String language,
    required String modelId,
  }) async {
    try {
      final base = workerBaseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse(
        base.endsWith('/transcribe') ? base : '$base/transcribe',
      );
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
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final text = (decoded['text'] as String?)?.trim() ?? '';
      if (text.isEmpty) return null;
      return TranscriptionResult(
        text: text,
        language: (decoded['language'] as String?) ??
            (language == 'auto' ? 'en' : language),
        confidence: (decoded['confidence'] as num?)?.toDouble() ?? 0.90,
        backend: (decoded['backend'] as String?) ?? 'local-onnx-asr',
      );
    } catch (_) {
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
    try {
      final base = workerUrl.replaceAll(RegExp(r'/+$'), '');
      final uri =
          Uri.parse(base.endsWith('/diarize') ? base : '$base/diarize');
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
          .timeout(const Duration(seconds: 5));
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
    } catch (_) {
      return null;
    }
  }

  Future<TranscriptionResult?> _transcribeViaHttp({
    required String endpointUrl,
    required Uint8List wavBytes,
    required String language,
    required String modelId,
    required String backendName,
    String? apiKey,
  }) async {
    try {
      final uri = Uri.parse(endpointUrl);
      final req = http.MultipartRequest('POST', uri);
      if (apiKey != null && apiKey.isNotEmpty) {
        req.headers['Authorization'] = 'Bearer $apiKey';
      }
      req.fields['response_format'] = 'json';
      req.fields['model'] = modelId;
      if (language != 'auto' && language.isNotEmpty) {
        req.fields['language'] = language;
      }
      req.files.add(http.MultipartFile.fromBytes(
        'file',
        wavBytes,
        filename: 'segment.wav',
      ));

      final streamed =
          await _client.send(req).timeout(const Duration(seconds: 20));
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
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
          language: (decoded['language'] as String?) ??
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
    } catch (_) {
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
      final res = await Process.run(cliPath, args)
          .timeout(const Duration(seconds: 25));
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
    final effectiveSettings =
        sessionPrivateOnly == true && !settings.privateAiMode
            ? settings.copyWith(privateAiMode: true)
            : settings;
    final decoded = WavCodec.decodeWavTo16kMono(wavBytes);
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

    for (var offset = 0; offset < decoded.pcm16.length; offset += bytesPer100ms) {
      final end = math.min(decoded.pcm16.length, offset + bytesPer100ms);
      final slice = decoded.pcm16.sublist(offset, end);
      final frame = AudioPcmFrame(
        channel: channel,
        sampleRate: decoded.sampleRate,
        pcm16: slice,
        rms: ChannelVadBuffer.computeRms(slice),
        timestampMs: timestampMs,
      );
      final seg = vad.ingestFrame(frame);
      if (seg != null) segments.add(seg);
      timestampMs += frame.durationMs > 0 ? frame.durationMs : 100;
    }
    final flushed = vad.flush();
    if (flushed != null) segments.add(flushed);

    final turns = <TranscriptTurn>[];
    for (final seg in segments) {
      final res = await transcribeSegment(
        segment: seg,
        settings: effectiveSettings,
        providers: providers,
      );
      if (res.text.trim().isEmpty) continue;
      final speakerName = seg.diarizedSpeakerHint ??
          (channel == AudioChannel.mic ? 'You' : 'Speaker 1');
      final speakerId = channel == AudioChannel.mic
          ? 'sp_you'
          : 'sp_${speakerName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';
      turns.add(TranscriptTurn(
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
      ));
    }
    return turns;
  }

  /// Generates a TalkBar-style post-recording [TranscriptEnhancementCandidate]
  /// (filler removal, capitalization/punctuation polish, speaker consolidation)
  /// without mutating stored turns until the user approves it.
  TranscriptEnhancementCandidate? generateEnhancementCandidate(
    List<TranscriptTurn> turns, {
    String engineLabel = 'Local Whisper + 3D-Speaker Enhancement',
  }) {
    final fillerPattern = RegExp(
      r'\b(um+|uh+|like,|you know,|sort of|kind of)\b\s*',
      caseSensitive: false,
    );
    final enhancedTurns = <TranscriptTurn>[];
    final speakerDurations = <String, int>{};
    final speakerNames = <String, String>{};
    var changedCount = 0;

    for (final turn in turns) {
      var cleaned = turn.text
          .replaceAll(fillerPattern, '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (cleaned.isNotEmpty) {
        cleaned = cleaned[0].toUpperCase() + cleaned.substring(1);
        if (!RegExp(r'[.!?]$').hasMatch(cleaned)) {
          cleaned = '$cleaned.';
        }
      }
      final suggestedName =
          turn.speakerName == 'Others' ? 'Speaker 1' : turn.speakerName;
      final suggestedId =
          turn.speakerName == 'Others' ? 'sp_speaker_1' : turn.speakerId;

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
      speakerDurations[suggestedId] = (speakerDurations[suggestedId] ?? 0) +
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
