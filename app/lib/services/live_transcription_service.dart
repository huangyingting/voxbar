import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../data/app_catalogs.dart';
import '../models/domain_models.dart';
import 'audio_capture_service.dart';
import 'audio_pipeline.dart';
import 'background_compute.dart';
import 'diagnostics_service.dart';
import 'glossary_service.dart';
import 'native_ffi_engine_service.dart';
import 'performance_monitor.dart';
import 'speaker_pipeline.dart';
import 'speech_gain.dart';
import 'transcription_languages.dart';

enum VadTriggerReason { settled, overflow, flush }

class VadSegment {
  const VadSegment({
    required this.channel,
    required this.pcm16,
    required this.sampleRate,
    required this.startMs,
    required this.endMs,
    required this.peakRms,
    required this.reason,
    this.startSample = 0,
    this.endSample = 0,
    int? speechEndMs,
    this.echo = false,
  }) : speechEndMs = speechEndMs ?? endMs;

  final AudioChannel channel;
  final Uint8List pcm16;
  final int sampleRate;
  final int startMs;
  final int endMs;
  final double peakRms;
  final VadTriggerReason reason;

  /// Position in the channel's audio, in 16 kHz samples (for diarization).
  final int startSample;

  /// When the speech in it ended; [endMs] also counts the silence that
  /// confirmed the end.
  final int speechEndMs;
  final int endSample;

  /// Mic speech that was only the system audio heard again (speakers): not
  /// transcribed ([MicEchoCanceller]).
  final bool echo;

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

/// A recording has gone without speech for a while: ask whether it is
/// still wanted ([shouldRemind], once per quiet stretch) or stop it
/// ([shouldAutoStop]). See [WorkspaceSettings.silenceReminderMinutes].
class InactivityAlert {
  const InactivityAlert({
    required this.silentSeconds,
    this.shouldRemind = false,
    this.shouldAutoStop = false,
  });

  final int silentSeconds;
  final bool shouldRemind;
  final bool shouldAutoStop;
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

/// How speech is told from noise where the user records: how sure Silero
/// must be, the loudness gate without it, and the pause that ends a
/// segment.
class VadPreset {
  const VadPreset({
    required this.sileroProbability,
    required this.speechThreshold,
    required this.silenceTailMs,
  });

  final double sileroProbability;
  final double speechThreshold;
  final int silenceTailMs;

  static const environments = ['quiet', 'normal', 'noisy', 'far'];

  /// The preset for [environment], from the user's loudness gate
  /// ([speechThreshold]) and pause ([silenceTailMs]).
  static VadPreset of(
    String environment, {
    double speechThreshold = 0.015,
    int silenceTailMs = 1100,
  }) => switch (environment) {
    // Soft voices count; little noise to mistake for speech.
    'quiet' => VadPreset(
      sileroProbability: 0.4,
      speechThreshold: speechThreshold * 0.6,
      silenceTailMs: silenceTailMs,
    ),
    // Chatter, music and clatter must not open segments.
    'noisy' => VadPreset(
      sileroProbability: 0.65,
      speechThreshold: math.max(speechThreshold * 2.2, 0.03),
      silenceTailMs: math.max(700, silenceTailMs - 200),
    ),
    // A lecturer across the room: quiet and with long pauses.
    'far' => VadPreset(
      sileroProbability: 0.35,
      speechThreshold: speechThreshold * 0.5,
      silenceTailMs: silenceTailMs + 300,
    ),
    _ => VadPreset(
      sileroProbability: ChannelVadBuffer.sileroSpeechProbability,
      speechThreshold: speechThreshold,
      silenceTailMs: silenceTailMs,
    ),
  };
}

/// One frame of the speech being collected.
class _VadFrame {
  const _VadFrame({
    required this.pcm,
    required this.samples,
    required this.startMs,
    required this.endMs,
    required this.rms,
    required this.score,
  });

  final Uint8List pcm;

  /// Length in 16 kHz samples.
  final int samples;
  final int startMs;
  final int endMs;
  final double rms;

  /// How much it sounds like speech: Silero's probability, or loudness
  /// without Silero. The lowest point is where a long segment is cut.
  final double score;
}

/// Per-channel speech segmenter with a settled / overflow / flush cadence.
/// Speech frames come from Silero VAD when [silero] is set, otherwise from an
/// energy + zero-crossing gate.
///
/// For live recording ([realtime]) text should appear soon after each
/// pause, so segments are committed at natural pauses: after
/// [softMinMs] of speech a short pause ([shortTailMs]) ends one, a segment
/// never runs past [maxSegmentMs] and is then cut where speech is weakest in
/// its last [cutWindowMs] (not mid-word), and the start of a pause
/// ([pauseOnsetMs]) is reported ([takePauseOnset]) so decoding can start
/// before the pause is confirmed.
class ChannelVadBuffer {
  ChannelVadBuffer({
    required this.channel,
    this.speechThreshold = 0.025,
    this.silenceTailMs = 700,
    this.maxSegmentMs = 12000,
    this.minSegmentMs = 300,
    this.sampleRate = 16000,
    this.silero,
    this.speechProbability = sileroSpeechProbability,
    this.realtime = false,
    this.shortTailMs = defaultShortTailMs,
  });

  final AudioChannel channel;
  double speechThreshold;
  int silenceTailMs;
  int maxSegmentMs;
  int minSegmentMs;
  final int sampleRate;

  /// Streaming Silero VAD (owned by the caller).
  final SileroVad? silero;

  /// Silero probability above which a 32 ms window is speech, by default.
  static const double sileroSpeechProbability = 0.5;

  /// This buffer's: see [VadPreset].
  double speechProbability;

  /// Frames quieter than this (-90 dBFS) are silence without asking
  /// Silero: an output playing nothing or a muted mic (exact zeros). Not
  /// higher: quietly recorded speech can be under -60 dBFS and Silero still
  /// hears it (FLEURS English lost a third of its words at -60 dBFS).
  static const double silenceRms = 0.00003;

  /// Silero still hears the start of a silence, so its state settles as
  /// it would hearing all of it.
  static const int silenceSettleMs = 300;

  /// Live recording: commit at natural pauses and report pause onsets.
  final bool realtime;

  /// Set while the speech engine is behind: longer segments, fewer decodes,
  /// so it catches up.
  bool catchingUp = false;

  /// Decode time / audio time of the speech engine, once measured. An early
  /// decode then starts just soon enough to finish as the pause is
  /// confirmed: later starts waste fewer decodes on speech that resumes.
  double? decodeRealtimeFactor;

  /// After this much speech a short pause ends a segment (live).
  static const int softMinMs = 2500;

  /// The short pause.
  final int shortTailMs;
  static const int defaultShortTailMs = 500;

  /// The earliest a pause may count as a possible end, so decoding can
  /// start (live); see [decodeRealtimeFactor].
  static const int pauseOnsetMs = 200;

  /// Speech shorter than this isn't worth decoding early.
  static const int minSpeculativeMs = 900;

  /// Where a segment at [maxSegmentMs] may be cut.
  static const int cutWindowMs = 1500;

  static const int maxActiveBufferBytes = 16 * 1024 * 1024; // 16 MiB OOM guard

  final List<_VadFrame> _preRoll = [];
  final List<_VadFrame> _active = [];
  int _activeBytes = 0;
  bool _inSpeech = false;
  int _lastSpeechMs = 0;
  int _samples = 0; // 16 kHz samples seen on this channel
  int _segmentStartSample = 0;
  double _sileroProbability = 0;
  int _silentMs = 0;
  int _sileroSkipped = 0;

  /// Samples per Silero decision (32 ms).
  static const int sileroWindow = 512;
  bool _pauseSignaled = false;
  bool _pauseReady = false;

  bool get isSpeaking => _inSpeech;
  int get activeDurationMs => _inSpeech && _active.isNotEmpty
      ? math.max(0, _active.last.endMs - _active.first.startMs)
      : 0;

  /// Processes one PCM16 frame and returns a finalized [VadSegment] when a
  /// settled silence tail or overflow duration boundary is reached.
  /// [samples16k] is the frame as 16 kHz floats, when the caller has it;
  /// [heard] is what Silero hears instead, when set: the frame denoised in
  /// a noisy place (segments keep the audio as recorded).
  VadSegment? ingestFrame(
    AudioPcmFrame frame, {
    Float32List? samples16k,
    Float32List? heard,
  }) {
    final frameMs = frame.durationMs > 0 ? frame.durationMs : 100;
    final endMs = frame.timestampMs + frameMs;
    final rms = frame.rms > 0 ? frame.rms : computeRms(frame.pcm16);
    final frameSamples =
        samples16k?.length ??
        (frame.pcm16.length ~/ 2) * 16000 ~/ math.max(1, frame.sampleRate);
    final vad = silero;
    final bool isSpeechFrame;
    final double score;
    final silent = rms < silenceRms;
    _silentMs = silent ? _silentMs + frameMs : 0;
    if (vad != null && silent && _silentMs > silenceSettleMs) {
      // Digital silence that Silero has settled into: more of it changes
      // nothing, so it isn't run.
      _sileroProbability = 0;
      isSpeechFrame = false;
      score = 0;
      _sileroSkipped += frameSamples;
    } else if (vad != null) {
      var input =
          heard ?? samples16k ?? pcm16To16kFloat(frame.pcm16, frame.sampleRate);
      final phase = _sileroSkipped % sileroWindow;
      if (phase > 0) {
        // Silero judges 512-sample windows: the zeros it missed keep its
        // windows where they would have been.
        input = Float32List(phase + input.length)..setAll(phase, input);
      }
      _sileroSkipped = 0;
      final probs = vad.accept(input);
      if (probs.isNotEmpty) _sileroProbability = probs.reduce(math.max);
      isSpeechFrame = _sileroProbability >= speechProbability;
      score = _sileroProbability;
    } else {
      final zcr = computeZeroCrossingRate(frame.pcm16);
      // Speech: energy above threshold with a moderate zero-crossing rate.
      isSpeechFrame = rms >= speechThreshold && zcr >= 0.005 && zcr <= 0.45;
      score = rms;
    }
    final f = _VadFrame(
      pcm: frame.pcm16,
      samples: frameSamples,
      startMs: frame.timestampMs,
      endMs: endMs,
      rms: rms,
      score: score,
    );
    final frameStartSample = _samples;
    _samples += frameSamples;

    if (!_inSpeech) {
      if (isSpeechFrame) {
        _inSpeech = true;
        // Only audio right before this frame leads into the speech: not a
        // frame from before a gap in capture.
        _preRoll.removeWhere((p) => p.endMs < frame.timestampMs - 300);
        _segmentStartSample = frameStartSample;
        for (final p in _preRoll) {
          _segmentStartSample -= p.samples;
        }
        _active
          ..clear()
          ..addAll(_preRoll)
          ..add(f);
        _activeBytes = _active.fold(0, (n, x) => n + x.pcm.length);
        _preRoll.clear();
        _lastSpeechMs = endMs;
        _pauseSignaled = false;
        _pauseReady = false;
      } else {
        _preRoll.add(f);
        if (_preRoll.length > 2) _preRoll.removeAt(0);
      }
      return null;
    }

    // Currently in an active speech segment.
    _active.add(f);
    _activeBytes += f.pcm.length;
    if (isSpeechFrame) {
      _lastSpeechMs = endMs;
      _pauseSignaled = false;
      _pauseReady = false;
    }

    final segmentDuration = endMs - _active.first.startMs;
    final cap = catchingUp ? maxSegmentMs * 3 ~/ 2 : maxSegmentMs;
    if (segmentDuration >= cap || _activeBytes >= maxActiveBufferBytes) {
      return realtime ? _cutAtWeakest() : _finalize(VadTriggerReason.overflow);
    }

    final silenceDuration = endMs - _lastSpeechMs;
    if (!isSpeechFrame && silenceDuration >= _tailFor(segmentDuration)) {
      return _finalize(VadTriggerReason.settled);
    }
    if (realtime &&
        !isSpeechFrame &&
        !_pauseSignaled &&
        silenceDuration >= _onsetFor(segmentDuration) &&
        segmentDuration >= minSpeculativeMs) {
      _pauseSignaled = true;
      _pauseReady = true;
    }
    return null;
  }

  /// The pause that ends a segment of [segmentMs]. Silero VAD is precise
  /// enough for a short pause; and the longer someone talks, the shorter the
  /// pause that cuts the segment, so text keeps arriving during a monologue
  /// instead of after it.
  int _tailFor(int segmentMs) {
    final base = silero != null ? math.min(silenceTailMs, 700) : silenceTailMs;
    if (!realtime) {
      if (segmentMs < 4000) return base;
      if (segmentMs < 8000) return math.max(300, base ~/ 2);
      return 250;
    }
    final soft = catchingUp ? softMinMs * 2 : softMinMs;
    return segmentMs < soft ? base : math.min(base, shortTailMs);
  }

  /// When to start decoding in a pause: the decode should end as the pause
  /// is confirmed, with 100 ms to spare.
  int _onsetFor(int segmentMs) {
    final tail = _tailFor(segmentMs);
    final rtf = decodeRealtimeFactor;
    if (rtf == null) return pauseOnsetMs;
    final decodeMs = (segmentMs * rtf).round() + 100;
    return (tail - decodeMs).clamp(
      pauseOnsetMs,
      math.max(pauseOnsetMs, tail - 50),
    );
  }

  /// The speech so far, once per pause, when a pause starts (live): decode
  /// it now, and if the pause holds it is the segment.
  VadSegment? takePauseOnset() {
    if (!_pauseReady) return null;
    _pauseReady = false;
    return snapshotActiveSegment();
  }

  /// Non-destructively snapshots the currently buffered speech bytes so
  /// rolling real-time partial transcription can decode words while the user
  /// is still speaking without resetting VAD state.
  VadSegment? snapshotActiveSegment() {
    if (!_inSpeech || _active.isEmpty) return null;
    if (_active.last.endMs - _active.first.startMs < minSegmentMs) return null;
    return _segmentOf(
      _active,
      VadTriggerReason.settled,
      startSample: _segmentStartSample,
      speechEndMs: _lastSpeechMs,
    );
  }

  /// Flushes any active speech segment on pause/stop.
  VadSegment? flush() {
    if (!_inSpeech || _active.isEmpty) {
      reset();
      return null;
    }
    return _finalize(VadTriggerReason.flush);
  }

  void reset() {
    _inSpeech = false;
    _preRoll.clear();
    _active.clear();
    _activeBytes = 0;
    _lastSpeechMs = 0;
    _pauseSignaled = false;
    _pauseReady = false;
  }

  VadSegment? _finalize(VadTriggerReason reason) {
    final frames = List<_VadFrame>.of(_active);
    final speechEnd = _lastSpeechMs > 0 ? _lastSpeechMs : frames.last.endMs;
    final startSample = _segmentStartSample;
    reset();
    if (frames.isEmpty ||
        frames.last.endMs - frames.first.startMs < minSegmentMs) {
      return null;
    }
    return _segmentOf(
      frames,
      reason,
      startSample: startSample,
      speechEndMs: speechEnd,
    );
  }

  /// At [maxSegmentMs] mid-speech: commit up to where speech is weakest in
  /// the last [cutWindowMs] and keep collecting the rest as the next segment.
  VadSegment? _cutAtWeakest() {
    final end = _active.last.endMs;
    var cut = -1;
    for (var i = _active.length - 2; i >= 1; i--) {
      if (_active[i].endMs < end - cutWindowMs) break;
      if (cut < 0 || _active[i].score < _active[cut].score) cut = i;
    }
    if (cut < 0) return _finalize(VadTriggerReason.overflow);
    final head = _active.sublist(0, cut + 1);
    final rest = _active.sublist(cut + 1);
    final startSample = _segmentStartSample;
    final headSamples = head.fold(0, (n, f) => n + f.samples);
    _active
      ..clear()
      ..addAll(rest);
    _activeBytes = rest.fold(0, (n, f) => n + f.pcm.length);
    _segmentStartSample = startSample + headSamples;
    _pauseSignaled = false;
    _pauseReady = false;
    if (head.last.endMs - head.first.startMs < minSegmentMs) return null;
    return _segmentOf(
      head,
      VadTriggerReason.overflow,
      startSample: startSample,
      speechEndMs: head.last.endMs,
    );
  }

  VadSegment _segmentOf(
    List<_VadFrame> frames,
    VadTriggerReason reason, {
    required int startSample,
    required int speechEndMs,
  }) {
    final bytes = BytesBuilder(copy: false);
    var peak = 0.0;
    var samples = 0;
    for (final f in frames) {
      bytes.add(f.pcm);
      if (f.rms > peak) peak = f.rms;
      samples += f.samples;
    }
    return VadSegment(
      channel: channel,
      pcm16: bytes.takeBytes(),
      sampleRate: sampleRate,
      startMs: frames.first.startMs,
      endMs: frames.last.endMs,
      peakRms: peak,
      reason: reason,
      startSample: startSample,
      endSample: startSample + samples,
      speechEndMs: math.min(speechEndMs, frames.last.endMs),
    );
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

class _QueuedSegment {
  const _QueuedSegment({required this.segment, required this.sessionId});

  final VadSegment segment;
  final String sessionId;
}

/// A decode started when a pause began. If the pause holds, it is the
/// segment's text, ready before the pause is confirmed; if speech resumes it
/// is shown as the caption.
class _Speculation {
  _Speculation({required this.segment, required this.epoch});

  final VadSegment segment;
  final int epoch;
  final Stopwatch clock = Stopwatch()..start();
  late final Future<TranscriptionResult?> result;
  int decodeMs = 0;

  /// Taken as a segment's final text.
  bool reused = false;

  /// Replaced or dropped without being taken: its decode was extra work.
  bool retired = false;
  bool counted = false;
}

/// Where the last final segment of a channel ended, to tell whether the
/// next one continues it.
class _LastFinal {
  const _LastFinal({
    required this.endMs,
    required this.speakerId,
    required this.cutMidSpeech,
  });

  final int endMs;
  final String speakerId;
  final bool cutMidSpeech;
}

/// diarization -> live translation -> inactivity guard -> post-enhancement flow.
class LiveTranscriptionService {
  LiveTranscriptionService({
    required this.audioCapture,
    http.Client? httpClient,
    this.ffiEngine,
    this.modelPathResolver,
    this.diagnostics,
    int maxPendingSegments = 48,
  }) : _client = httpClient ?? http.Client(),
       maxPendingSegments = maxPendingSegments < 1 ? 1 : maxPendingSegments;

  final AudioCaptureService audioCapture;
  final http.Client _client;
  final NativeFfiEngineService? ffiEngine;

  /// Installed path of a catalog model (ASR, VAD, diarizer, speaker), or null.
  final String? Function(String modelId)? modelPathResolver;
  final DiagnosticsService? diagnostics;

  /// Segments waiting for the speech engine before the oldest is dropped.
  /// Live segments get longer when it falls behind (see
  /// [ChannelVadBuffer.catchingUp]), so this is only a memory guard.
  final int maxPendingSegments;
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

  /// Speech detection and segmenting, on its own isolate.
  AudioPipeline? _pipeline;

  /// Which channels have speech going on (from the pipeline).
  final Map<AudioChannel, bool> _speaking = {};
  bool _catchingUp = false;
  ChannelSpeakerTracker? _micSpeakers;
  ChannelSpeakerTracker? _systemSpeakers;
  SpeakerDirectory? _speakerDirectory;
  Future<void> _speakersSettled = Future.value();

  final StreamController<SpeakerUpdate> _speakerUpdatesController =
      StreamController<SpeakerUpdate>.broadcast();

  /// Speakers that diarization or voice identification assigned to turns
  /// after they were emitted.
  Stream<SpeakerUpdate> get speakerUpdates => _speakerUpdatesController.stream;

  /// Speakers (with voiceprints) of the current or last live session.
  SpeakerDirectory? get speakerDirectory => _speakerDirectory;

  /// Completes once every turn of the last session has its final speaker.
  Future<void> get speakersSettled => _speakersSettled;

  final Queue<_QueuedSegment> _pendingSegments = Queue<_QueuedSegment>();
  Future<void>? _drainTask;
  int _droppedSegments = 0;

  final Map<AudioChannel, int> _channelEpoch = {
    AudioChannel.mic: 0,
    AudioChannel.system: 0,
  };
  final Map<AudioChannel, _Speculation> _speculations = {};

  /// Speculative decodes taken as segments' final text.
  final Expando<_Speculation> _reusedDecode = Expando<_Speculation>();
  final Map<AudioChannel, _LastFinal> _lastFinal = {};
  final Map<AudioChannel, String> _latestInterimText = {};
  final Map<AudioChannel, DateTime> _fallbackBackoffUntil = {};

  /// Above this real-time factor a decode that speech interrupts costs too
  /// much: pauses aren't decoded early and captions wait for the segment.
  static const double maxInterimRealtimeFactor = 0.5;

  /// A live segment should decode in about this long, so text follows a
  /// pause quickly; slow engines get shorter segments.
  static const int targetDecodeMs = 2000;

  /// A segment starting within this of the previous one's end (which
  /// includes the pause that ended it) continues the same sentence.
  static const int continuationGapMs = 500;

  /// Exponential moving average of decode latency / audio duration for the
  /// current session's backend; `null` until the first successful decode.
  double? _measuredRealtimeFactor;

  double? get measuredRealtimeFactor => _measuredRealtimeFactor;

  /// Whether anyone can see live captions (false while the app is hidden or
  /// minimized); interim passes are skipped when nobody is watching.
  bool captionsVisible = true;

  bool get interimCaptionsEnabled {
    if (_settings.lowPowerMode || !captionsVisible) return false;
    // Until a decode is measured the first interim pass is the probe: on a
    // machine too slow for interim captions it is the only one.
    final rtf = _measuredRealtimeFactor;
    return rtf == null || rtf <= maxInterimRealtimeFactor;
  }

  /// ASR threads: the engine default, or 1 in low-power mode (which also
  /// runs it at the efficient quality of service on Apple platforms).
  static int? _asrThreads(WorkspaceSettings settings) =>
      settings.lowPowerMode ? 1 : null;

  /// The longest live segment: [targetDecodeMs] of decoding at the measured
  /// speed, between 5 and 8 s (the setting can only shorten it).
  int _liveSegmentCapMs() {
    final rtf = _measuredRealtimeFactor;
    final bySpeed = rtf == null || rtf <= 0
        ? 8000
        : (targetDecodeMs / rtf).round().clamp(5000, 8000);
    return math.min(bySpeed, math.max(4000, _settings.vadMaxSegmentMs));
  }

  /// Loads the speech model, then measures how fast it decodes on this
  /// device, so live segments fit the device from the first sentence.
  Future<void> _warmUpAndMeasure(
    String runtimeEngine,
    String modelPath,
    String sessionId,
  ) async {
    final engine = ffiEngine;
    if (engine == null) return;
    try {
      final loaded = await engine.warmupAsrModel(
        runtimeEngine: runtimeEngine,
        modelPath: modelPath,
      );
      if (!loaded || _activeSessionId != sessionId) return;
      final rtf = await engine.measureAsrSpeed(
        runtimeEngine: runtimeEngine,
        modelPath: modelPath,
      );
      if (rtf != null &&
          _activeSessionId == sessionId &&
          _measuredRealtimeFactor == null) {
        _recordDecodeSpeed((rtf * 1000).round(), 1000);
        diagnostics?.info(
          'stt',
          'Speech model speed on this device',
          data: {'realtimeFactor': rtf.toStringAsFixed(3)},
        );
      }
    } catch (_) {
      // The first real decode measures it instead.
    }
  }

  /// Records the speed of a final (not interim) decode.
  void _recordDecodeSpeed(int latencyMs, int audioMs) {
    if (audioMs <= 0 || latencyMs <= 0) return;
    final rtf = latencyMs / audioMs;
    final prev = _measuredRealtimeFactor;
    final next = prev == null ? rtf : prev * 0.6 + rtf * 0.4;
    _measuredRealtimeFactor = next;
    if (_running) {
      _pipeline?.configure(
        maxSegmentMs: _liveSegmentCapMs(),
        decodeRealtimeFactor: next,
      );
    }
  }

  String? _activeSessionId;
  WorkspaceSettings _settings = const WorkspaceSettings();
  List<AiProviderProfile> _providers = const [];
  DateTime? _lastSpeechAt;
  bool _running = false;
  bool _paused = false;
  int _inFlightTranscriptions = 0;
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

  /// Mic speech (recording ms from, to) whose text turned out to be the
  /// system audio's echo once the echo canceller learned it: remove it.
  Stream<(int, int)> get echoRetractions => _retractions.stream;
  final StreamController<(int, int)> _retractions =
      StreamController<(int, int)>.broadcast();
  final List<(int, int)> _retracted = [];

  bool _wasRetracted(VadSegment s) =>
      s.channel == AudioChannel.mic &&
      _retracted.any((r) => s.startMs >= r.$1 - 50 && s.endMs <= r.$2 + 50);

  int get inFlightTranscriptions => _inFlightTranscriptions;
  int get queuedSegments => _pendingSegments.length;
  int get droppedSegments => _droppedSegments;
  bool get usedFallbackInSession => _usedFallbackInSession;

  void _resetInterimState({AudioChannel? channel}) {
    if (channel != null) {
      _channelEpoch[channel] = (_channelEpoch[channel] ?? 0) + 1;
      _latestInterimText.remove(channel);
      _retire(_speculations.remove(channel));
      return;
    }
    for (final ch in AudioChannel.values) {
      _channelEpoch[ch] = (_channelEpoch[ch] ?? 0) + 1;
    }
    _latestInterimText.clear();
    _speculations.values.forEach(_retire);
    _speculations.clear();
    _lastFinal.clear();
    _fallbackBackoffUntil.clear();
  }

  void start({
    required String sessionId,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String? language,
    bool? sessionPrivateOnly,
    AudioSourceMode audioMode = AudioSourceMode.micAndSystem,
    SpeakerDirectory? speakers,
    int offsetMs = 0,
    Iterable<String> names = const [],
  }) {
    unawaited(_useHotwords(settings, names: names, speakers: speakers));
    // Turn times count from the start of the recording (plus [offsetMs]
    // already recorded when continuing), not wall-clock time.
    _startOffsetMs = offsetMs;
    _channelClockMs.clear();
    _recordingClock
      ..reset()
      ..start();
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
    _retracted.clear();
    _lastFallbackReason = null;
    _unreachableHttpBackoffUntil.clear();
    _lastPartial.clear();
    _resetInterimState();
    _measuredRealtimeFactor = null;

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
    _running = true;
    _paused = false;
    _lastSpeechAt = DateTime.now();
    perf.begin();

    final resolvedModelPath = modelPathResolver?.call(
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
        'recordingEnvironment': effectiveSettings.recordingEnvironment,
        'privateAiMode': effectiveSettings.privateAiMode,
      },
    );
    // Load the speech model while the first words are spoken, not after.
    final asrSpec = AppCatalogs.modelById(effectiveSettings.activeAsrModelId);
    if (effectiveSettings.sttBackendMode == 'local' &&
        resolvedModelPath != null &&
        asrSpec != null &&
        ffiEngine != null) {
      unawaited(
        _warmUpAndMeasure(asrSpec.runtimeEngine, resolvedModelPath, sessionId),
      );
    }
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

    final sileroPath = modelPathResolver?.call(
      effectiveSettings.activeVadModelId,
    );
    final preset = VadPreset.of(
      effectiveSettings.recordingEnvironment,
      speechThreshold: effectiveSettings.vadSpeechThreshold,
      silenceTailMs: effectiveSettings.vadSilenceTailMs,
    );
    final denoiserPath = sileroPath == null
        ? null
        : modelPathResolver?.call(denoiserModelId);
    final directory =
        speakers ?? SpeakerDirectory(sessionId: sessionId, youName: 'You');
    _speakerDirectory = directory;
    _micSpeakers = _speakerTracker(
      directory,
      effectiveSettings,
      // A microphone-only recording can hold a whole room; with system audio
      // the microphone is the user.
      diarize: audioMode == AudioSourceMode.microphone,
      fixed: audioMode == AudioSourceMode.microphone ? null : directory.you,
    );
    _systemSpeakers = _speakerTracker(
      directory,
      effectiveSettings,
      diarize: true,
      fixed: null,
      canBeYou: false,
    );

    // Speech detection and segmenting run on the pipeline's isolate; this
    // one forwards frames and handles what it finds.
    final previous = _pipeline;
    if (previous != null) unawaited(previous.close());
    _speaking.clear();
    _catchingUp = false;
    final channel = PipelineChannelConfig(
      speechThreshold: preset.speechThreshold,
      silenceTailMs: preset.silenceTailMs,
      maxSegmentMs: _liveSegmentCapMs(),
      // Silero hearing the mic denoised needs no stricter threshold in a
      // noisy place (FLEURS in DEMAND noise: as good or better).
      speechProbability: denoiserPath != null
          ? math.min(
              preset.sileroProbability,
              ChannelVadBuffer.sileroSpeechProbability,
            )
          : preset.sileroProbability,
    );
    _pipeline = AudioPipeline.start(
      channels: {for (final ch in AudioChannel.values) ch: channel},
      shimPath: sileroPath == null ? null : ffiEngine?.speechShimPath,
      sileroModelPath: sileroPath,
      // The mic hears the system audio from the speakers: find its echo.
      echoShimPath: audioMode == AudioSourceMode.micAndSystem
          ? ffiEngine?.speechShimPath
          : null,
      denoiserModelPath: denoiserPath,
      // In low-power mode the denoiser runs only where the user says it is
      // noisy.
      denoise: switch (effectiveSettings.recordingEnvironment) {
        'noisy' => MicDenoise.on,
        'quiet' => MicDenoise.off,
        _ when effectiveSettings.lowPowerMode => MicDenoise.off,
        _ => MicDenoise.auto,
      },
      speakerAudio: {
        for (final ch in AudioChannel.values)
          if (_trackerFor(ch)?.isDiarized ?? false) ch,
      },
      speechGain: effectiveSettings.speechGain,
      onEvent: _onPipelineEvent,
    );

    _pcmSub = audioCapture.pcmFrames.listen(_handlePcmFrame);
    _inactivityTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _checkInactivity(),
    );
  }

  /// Speaker assignment for one channel. Without a diarizer, every turn
  /// goes to [fixed], or else to one [undiarizedName] speaker.
  ChannelSpeakerTracker _speakerTracker(
    SpeakerDirectory directory,
    WorkspaceSettings settings, {
    required bool diarize,
    required SessionVoice? fixed,
    bool canBeYou = true,
    String undiarizedId = 'sp_others',
    String undiarizedName = 'Others',
    void Function(SpeakerUpdate update)? onUpdate,
  }) {
    final resolve = modelPathResolver;
    final ffi = ffiEngine;
    final speechReady =
        ffi != null && resolve != null && ffi.isSpeechModelsReady;
    final diarizerId = diarize && speechReady
        ? pickDiarizerModel(
            choice: settings.diarizationModel,
            speakerMode: settings.speakerMode,
            isInstalled: (id) => resolve(id) != null,
          )
        : null;
    return ChannelSpeakerTracker(
      ffi: ffi,
      directory: directory,
      onUpdate: onUpdate ?? _safeEmitSpeakerUpdate,
      diarizerModelPath: diarizerId == null ? null : resolve!(diarizerId),
      embeddingModelPath: speechReady ? resolve(speakerEmbeddingModelId) : null,
      canBeYou: canBeYou,
      lowPower: settings.lowPowerMode,
      fixedSpeaker:
          fixed ??
          (diarizerId == null
              ? directory.voices.putIfAbsent(
                  undiarizedId,
                  () => SessionVoice(id: undiarizedId, name: undiarizedName),
                )
              : null),
    );
  }

  ChannelSpeakerTracker? _trackerFor(AudioChannel channel) =>
      channel == AudioChannel.mic ? _micSpeakers : _systemSpeakers;

  void _safeEmitSpeakerUpdate(SpeakerUpdate update) {
    if (!_speakerUpdatesController.isClosed) {
      _speakerUpdatesController.add(update);
    }
  }

  void _closePipeline() {
    final pipeline = _pipeline;
    _pipeline = null;
    if (pipeline != null) unawaited(pipeline.close());
  }

  /// Ends the diarizer streams so every turn gets its final speaker.
  Future<void> _finishSpeakerStreams() {
    final done = Future.wait([
      ?_micSpeakers?.finishStream(),
      ?_systemSpeakers?.finishStream(),
    ]).then((_) {});
    _speakersSettled = done.catchError((Object e) {
      diagnostics?.warn('diarization', 'Speaker assignment failed: $e');
    });
    return _speakersSettled;
  }

  /// Switches low-power mode for the running session, keeping its other
  /// per-session overrides (language, private mode).
  void setLowPowerMode(bool enabled) {
    if (_settings.lowPowerMode == enabled) return;
    _settings = _settings.copyWith(lowPowerMode: enabled);
    _micSpeakers?.lowPower = enabled;
    _systemSpeakers?.lowPower = enabled;
  }

  Future<void> pause() async {
    if (!_running || _paused) return;
    _paused = true;
    _recordingClock.stop();
    _resetInterimState();
    // Paused at once; the speech in progress is transcribed as the
    // pipeline hands it over.
    unawaited(_flushBothChannels().then((_) => _finishSpeakerStreams()));
  }

  void resume() {
    if (!_running) return;
    _paused = false;
    _recordingClock.start();
    _lastSpeechAt = DateTime.now();
  }

  Future<void> stop({bool flush = true, bool releaseModelsAsync = true}) async {
    final sw = Stopwatch()..start();
    _recordingClock.stop();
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
    if (perf.isRunning) {
      final report = perf.end();
      lastPerformance = report;
      diagnostics?.info('perf', 'Recording performance', data: report.toJson());
    }
    _closePipeline();
    unawaited(_finishSpeakerStreams());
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
    final pipeline = _pipeline;
    if (pipeline != null) {
      for (final segment in await pipeline.flush()) {
        _onSegment(segment);
      }
    }
    final pendingDrain = _drainTask;
    if (pendingDrain != null) {
      await pendingDrain;
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Longer live segments while the engine is behind, so it catches up.
  void _updateCatchUp() {
    if (!_running) return;
    final behind = _pendingSegments.length >= 2;
    if (behind == _catchingUp) return;
    _catchingUp = behind;
    _pipeline?.configure(catchingUp: behind);
  }

  void _enqueueSegment(VadSegment segment) {
    final sessionId = _activeSessionId;
    if (sessionId == null) return;
    _queuedAtUs[segment] = _perfClock.elapsedMicroseconds;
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
    _updateCatchUp();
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
        _updateCatchUp();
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

  /// The last caption sent per channel: one that looks the same isn't sent
  /// again (every 100 ms frame would otherwise redraw the captions).
  final Map<AudioChannel, LivePartialTranscript> _lastPartial = {};

  void _safeEmitPartial(LivePartialTranscript partial) {
    final last = _lastPartial[partial.channel];
    if (last != null &&
        last.text == partial.text &&
        last.isActive == partial.isActive &&
        last.isInterimResult == partial.isInterimResult &&
        last.speakerLabel == partial.speakerLabel) {
      return;
    }
    _lastPartial[partial.channel] = partial;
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

  String _speakerLabel(AudioChannel channel) =>
      _trackerFor(channel)?.currentSpeakerName ??
      (channel == AudioChannel.mic ? 'You' : 'Others');

  /// Recording time already elapsed when this run started.
  int _startOffsetMs = 0;

  /// Where this recording's time goes (Diagnostics; logged at stop).
  final PerformanceMonitor perf = PerformanceMonitor();

  /// The last finished recording's report.
  PerformanceReport? lastPerformance;

  /// When each segment was queued, for the end-of-speech → text latency.
  final Expando<int> _queuedAtUs = Expando<int>();
  final Stopwatch _perfClock = Stopwatch()..start();

  /// Recording time of each channel: the audio it has delivered, so pauses
  /// are left out.
  final Map<AudioChannel, int> _channelClockMs = {};

  /// Time recorded in this run, without pauses.
  final Stopwatch _recordingClock = Stopwatch();

  void _handlePcmFrame(AudioPcmFrame raw) {
    if (!_running || _paused) return;
    final work = Stopwatch()..start();
    try {
      _handlePcmFrameTimed(raw);
    } finally {
      perf.recordFrameWork(work.elapsedMicroseconds);
    }
  }

  void _handlePcmFrameTimed(AudioPcmFrame raw) {
    // Native capture stamps frames with wall-clock time; transcript turns
    // need the position in the recording. A channel's audio is counted
    // sample by sample, but some capture delivers nothing for silence (a
    // muted mic, an output playing nothing): after such a gap the channel
    // catches up with the recording time.
    final now = _startOffsetMs + _recordingClock.elapsedMilliseconds;
    var clock = _channelClockMs[raw.channel] ?? _startOffsetMs;
    if (now - clock > 1500) {
      diagnostics?.info(
        'audio',
        'Channel caught up with the recording after a gap',
        data: {'channel': raw.channel.name, 'gapMs': now - clock},
      );
      clock = now - raw.durationMs;
    }
    _channelClockMs[raw.channel] = clock + raw.durationMs;
    final frame = AudioPcmFrame(
      channel: raw.channel,
      sampleRate: raw.sampleRate,
      pcm16: raw.pcm16,
      rms: raw.rms,
      timestampMs: clock,
    );
    _pipeline?.push(frame);
  }

  /// What the pipeline found, in the order the audio produced it.
  void _onPipelineEvent(PipelineEvent event) {
    if (!_running) return;
    final channel = event.channel;
    switch (event) {
      case PipelineSpeakerAudio(:final samples):
        _trackerFor(channel)?.addAudio(samples);
      case PipelineSpeakerCount(:final samples):
        _trackerFor(channel)?.countAudio(samples);
      case PipelineSpeakerSkip(:final samples):
        _trackerFor(channel)?.skipAudio(samples);
      case PipelineEchoRetract(:final startMs, :final endMs):
        _retracted.add((startMs, endMs));
        if (_retracted.length > 40) _retracted.removeAt(0);
        perf.recordEcho(endMs - startMs);
        diagnostics?.info(
          'vad',
          'Mic speech from the echo canceller\'s first seconds was echo; '
              'its text is removed',
          data: {'startMs': startMs, 'endMs': endMs},
        );
        if (!_retractions.isClosed) _retractions.add((startMs, endMs));
      case PipelineEchoAlign(:final leadMs, :final relearn):
        diagnostics?.info(
          'vad',
          relearn
              ? 'Echo canceller looking for the echo again'
              : 'Echo canceller followed a clock change',
          data: {'referenceLeadMs': leadMs},
        );
      case PipelineNoisyPlace(:final noisy):
        diagnostics?.info(
          'vad',
          noisy
              ? 'Noisy here: speech is found in the mic audio denoised'
              : 'Quiet again: speech is found in the mic audio as recorded',
        );
      case PipelineSpeaking(:final speaking):
        _speaking[channel] = speaking;
        _lastSpeechAt = DateTime.now();
        _silenceReminded = false;
        diagnostics?.updateTelemetry(
          (cur) => cur.copyWith(
            vadMicSpeaking: channel == AudioChannel.mic
                ? speaking
                : cur.vadMicSpeaking,
            vadSystemSpeaking: channel == AudioChannel.system
                ? speaking
                : cur.vadSystemSpeaking,
          ),
        );
        if (speaking) {
          final interim = _latestInterimText[channel];
          final hasInterim = interim != null && interim.isNotEmpty;
          _safeEmitPartial(
            LivePartialTranscript(
              channel: channel,
              speakerLabel: _speakerLabel(channel),
              text: hasInterim
                  ? interim
                  : 'Listening on ${channel == AudioChannel.mic ? 'mic' : 'system audio'}…',
              rms: 0,
              durationMs: 0,
              isActive: true,
              isInterimResult: hasInterim,
            ),
          );
        }
      case PipelinePauseOnset(:final segment):
        // A pause may be the end: decode what was said so far now, so the
        // text is ready when the pause is confirmed (or is the caption).
        if (!segment.echo) _speculate(channel, segment);
      case PipelineSegment(:final segment):
        _onSegment(segment);
    }
  }

  /// A finished segment: decoded already at its pause when no speech came
  /// after it, otherwise queued.
  void _onSegment(VadSegment completed) {
    final channel = completed.channel;
    final speculation = _speculations[channel];
    if (speculation != null &&
        speculation.segment.startSample == completed.startSample &&
        speculation.segment.speechEndMs == completed.speechEndMs) {
      speculation.reused = true;
      _reusedDecode[completed] = speculation;
    }
    _resetInterimState(channel: channel);
    _safeEmitPartial(
      LivePartialTranscript(
        channel: channel,
        speakerLabel: _speakerLabel(channel),
        text: '',
        rms: 0,
        durationMs: 0,
        isActive: false,
        isInterimResult: false,
      ),
    );
    if (completed.echo) {
      // The system audio heard again: its own channel has the words.
      perf.recordEcho(completed.durationMs);
      diagnostics?.info(
        'vad',
        'Mic segment is echo of the system audio; not transcribed',
        data: {'durationMs': completed.durationMs},
      );
      return;
    }
    _enqueueSegment(completed);
  }

  /// A speculation that was not taken as a segment's text: its decode
  /// counts as extra (interim) work once it is done.
  void _retire(_Speculation? speculation) {
    if (speculation == null || speculation.reused) return;
    speculation.retired = true;
    _countExtraDecode(speculation);
  }

  void _countExtraDecode(_Speculation speculation) {
    if (speculation.counted || speculation.decodeMs == 0) return;
    speculation.counted = true;
    perf.recordDecode(
      interim: true,
      audioMs: speculation.segment.durationMs,
      decodeMs: speculation.decodeMs,
    );
  }

  /// Starts decoding [segment], the speech up to a pause that just began,
  /// while the engine is idle. If the pause holds, the segment finalizes
  /// with no new speech and takes this result (see [_processSegment]); if
  /// speech resumes it is shown as the caption.
  void _speculate(AudioChannel channel, VadSegment segment) {
    final sessionId = _activeSessionId;
    // Not in low-power mode, nor while nobody sees the captions: the
    // segment waits for its final decode, and a speculation is lost work
    // whenever speech goes on.
    if (sessionId == null ||
        _paused ||
        !interimCaptionsEnabled ||
        _inFlightTranscriptions > 0 ||
        _pendingSegments.isNotEmpty ||
        (ffiEngine?.isAsrBusy ?? false)) {
      return;
    }
    final backoffUntil = _fallbackBackoffUntil[channel];
    if (backoffUntil != null && DateTime.now().isBefore(backoffUntil)) return;
    final epoch = _channelEpoch[channel] ?? 0;
    final speculation = _Speculation(segment: segment, epoch: epoch);
    _retire(_speculations[channel]);
    _speculations[channel] = speculation;
    speculation.result = _decodeSpeculation(speculation);
    unawaited(
      speculation.result.then(
        (result) => _showSpeculation(channel, speculation, result, sessionId),
      ),
    );
  }

  Future<TranscriptionResult?> _decodeSpeculation(
    _Speculation speculation,
  ) async {
    try {
      final result = await transcribeSegment(
        segment: speculation.segment,
        settings: _settings,
        providers: _providers,
        interim: true,
      );
      speculation.decodeMs = speculation.clock.elapsedMilliseconds;
      return result;
    } catch (_) {
      // Busy (a final segment claimed the engine) or failed: the segment is
      // decoded when it finalizes.
      return null;
    }
  }

  /// Shows a speculative decode as the caption when speech went on after
  /// the pause; one taken as a segment's text counts as that final decode.
  void _showSpeculation(
    AudioChannel channel,
    _Speculation speculation,
    TranscriptionResult? result,
    String sessionId,
  ) {
    if (result == null) return;
    final segment = speculation.segment;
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
    if (_measuredRealtimeFactor == null && result.text.trim().isNotEmpty) {
      _recordDecodeSpeed(speculation.decodeMs, segment.durationMs);
    }
    if (speculation.reused) return;
    if (speculation.retired) _countExtraDecode(speculation);
    if (!_running ||
        _paused ||
        _activeSessionId != sessionId ||
        (_channelEpoch[channel] ?? -1) != speculation.epoch ||
        !interimCaptionsEnabled) {
      return;
    }
    final normalized = GlossaryService.applyReplacements(
      applyCustomVocabulary(result.text.trim(), _settings.customVocabulary),
      _settings.glossaryReplacements,
    );
    if (normalized.isEmpty) return;
    _latestInterimText[channel] = normalized;
    _safeEmitPartial(
      LivePartialTranscript(
        channel: channel,
        speakerLabel: _speakerLabel(channel),
        text: normalized,
        rms: segment.peakRms,
        durationMs: segment.durationMs,
        isActive: true,
        isInterimResult: true,
      ),
    );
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
      // Decoded already when the pause began?
      final speculation = _reusedDecode[segment];
      var early = speculation == null ? null : await speculation.result;
      if (early?.backend == 'offline-vad-fallback') early = null;
      final result =
          early ??
          await transcribeSegment(
            segment: segment,
            settings: _settings,
            providers: _providers,
          );
      sw.stop();
      if (_activeSessionId != sessionId) return;
      if (result.backend == 'offline-vad-fallback') {
        _usedFallbackInSession = true;
        _lastFallbackReason = result.blockedByPrivateAi
            ? 'private-ai-blocked'
            : 'no-asr-engine';
      } else {
        _usedFallbackInSession = false;
        _lastFallbackReason = null;
        final decodeMs = early != null
            ? speculation!.decodeMs
            : sw.elapsedMilliseconds;
        if (early == null) _recordDecodeSpeed(decodeMs, segment.durationMs);
        perf.recordDecode(
          interim: false,
          audioMs: segment.durationMs,
          decodeMs: decodeMs,
        );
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

      final speakers = _trackerFor(segment.channel);
      final voice = speakers?.provisionalSpeaker();
      final speakerName =
          voice?.name ??
          (segment.channel == AudioChannel.mic ? 'You' : 'Others');
      final speakerId =
          voice?.id ??
          (segment.channel == AudioChannel.mic ? 'sp_you' : 'sp_others');

      // Short live segments of one sentence are joined again: the same
      // voice going on after a short pause (not with diarization, whose
      // per-turn labels may still change).
      final last = _lastFinal[segment.channel];
      final continues =
          !(speakers?.isDiarized ?? false) &&
          last != null &&
          last.speakerId == speakerId &&
          segment.startMs - last.endMs < continuationGapMs;
      _lastFinal[segment.channel] = _LastFinal(
        endMs: segment.endMs,
        speakerId: speakerId,
        cutMidSpeech: segment.reason == VadTriggerReason.overflow,
      );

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
        confidence: result.confidence,
        continuesPrevious: continues,
        joinsMidSentence: continues && last.cutMidSpeech,
      );
      if (_activeSessionId != sessionId) return;
      // Found to be echo while it waited for the engine.
      if (_wasRetracted(segment)) return;
      _safeEmitTurn(turn);
      final queuedAt = _queuedAtUs[segment];
      if (queuedAt != null) {
        // The silence that confirmed the end, then queueing and decoding.
        perf.recordTextLatency(
          segment.endMs -
              segment.speechEndMs +
              (_perfClock.elapsedMicroseconds - queuedAt) ~/ 1000,
        );
      }
      if (speakers != null && voice != null) {
        speakers.track(
          turnId: turn.id,
          provisional: voice,
          start: segment.startSample,
          end: segment.endSample,
          audio: speakers.wantsAudio
              ? pcm16To16kFloat(segment.pcm16, segment.sampleRate)
              : null,
        );
      }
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

  void _checkInactivity() => checkSilenceAt(DateTime.now());

  /// Whether this quiet stretch has been reminded of.
  bool _silenceReminded = false;

  /// The microphone is held by something else (a phone call): that quiet
  /// isn't the meeting's.
  bool micInterrupted = false;

  /// The user wants the recording to go on: the silence count restarts.
  void keepRecording() {
    _lastSpeechAt = DateTime.now();
    _silenceReminded = false;
  }

  /// Asks for a reminder or a stop once the recording has gone without
  /// speech long enough. Silence never pauses: speech after it is
  /// transcribed as it comes.
  @visibleForTesting
  void checkSilenceAt(DateTime now) {
    if (!_running || _paused || _lastSpeechAt == null) return;
    // Speech going on: speech events only mark when it starts and stops.
    if (_speaking.values.any((s) => s) || micInterrupted) {
      _lastSpeechAt = now;
      _silenceReminded = false;
    }
    final silentSeconds = now.difference(_lastSpeechAt!).inSeconds;
    final remindSec = _settings.silenceReminderMinutes * 60;
    final stopSec = _settings.silenceStopMinutes * 60;
    if (stopSec > 0 && silentSeconds >= stopSec) {
      _safeEmitInactivity(
        InactivityAlert(silentSeconds: silentSeconds, shouldAutoStop: true),
      );
    } else if (remindSec > 0 &&
        silentSeconds >= remindSec &&
        !_silenceReminded) {
      _silenceReminded = true;
      _safeEmitInactivity(
        InactivityAlert(silentSeconds: silentSeconds, shouldRemind: true),
      );
    }
  }

  /// Transcribes one PCM16 [VadSegment] across the engine priority chain while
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
    // Only cloud/HTTP backends need a WAV container; in-process engines take
    // raw PCM, so build it lazily.
    late final wavBytes = WavCodec.encodePcm16ToWav(
      segment.pcm16,
      sampleRate: segment.sampleRate,
    );
    final languages = languageOverride ?? settings.transcriptionLanguage;
    final language = TranscriptionLanguages.engineLanguage(languages);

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

    // -1. In-process Native FFI (sherpa-onnx or CrispASR) on the
    // background ASR worker isolate.
    final activeAsrSpec = AppCatalogs.modelById(settings.activeAsrModelId);
    final attemptNotes = <String>[];
    final ffi = ffiEngine;
    if (ffi != null && segment.pcm16.length >= 2) {
      if (ffi.lastSnapshot == null) {
        await ffi.probeAllEnginesAsync();
      }
      final modelPath = modelPathResolver?.call(settings.activeAsrModelId);
      if (modelPath == null || modelPath.isEmpty) {
        attemptNotes.add('ffi:no-local-model(${settings.activeAsrModelId})');
      } else {
        final samples = pcm16SamplesView(segment.pcm16);
        final engine = activeAsrSpec?.runtimeEngine ?? 'crispasr';
        final priority = interim
            ? EngineJobPriority.background
            : EngineJobPriority.normal;
        final snapshot = ffi.lastSnapshot;
        FfiTranscriptionOutput? ffiOut;
        String? unavailable;
        var attempted = false;
        String errorKey = 'crispasr';
        Future<FfiTranscriptionOutput?> run(String lang) => engine == 'onnx-asr'
            ? ffi.transcribeSherpaOnnxPcm16(
                modelDirOrFile: modelPath,
                pcm16: samples,
                sampleRate: segment.sampleRate,
                language: lang,
                threads: _asrThreads(settings),
                priority: priority,
                skipIfBusy: interim,
                efficient: settings.lowPowerMode,
              )
            : ffi.transcribeCrispAsrPcm16(
                modelPath: modelPath,
                pcm16: samples,
                sampleRate: segment.sampleRate,
                language: lang,
                threads: _asrThreads(settings),
                priority: priority,
                skipIfBusy: interim,
                efficient: settings.lowPowerMode,
              );
        if (engine == 'onnx-asr') {
          errorKey = 'sherpa';
          if (ffi.isSherpaFfiReady) {
            attempted = true;
            ffiOut = await run(language);
          } else {
            unavailable = _engineUnavailableReason(
              snapshot?.voxbarSherpaShim ?? snapshot?.sherpaOnnx,
            );
          }
        } else if (engine == 'crispasr') {
          errorKey = 'crispasr';
          if (ffi.isCrispAsrFfiReady) {
            attempted = true;
            ffiOut = await run(language);
          } else {
            unavailable = _engineUnavailableReason(
              snapshot?.voxbarCrispAsrShim ?? snapshot?.crispAsr,
            );
          }
        }
        // Detected as a language the user doesn't speak: try their first.
        final retry = ffiOut == null
            ? null
            : TranscriptionLanguages.retryLanguage(languages, ffiOut.text);
        if (retry != null) {
          final again = await run(retry);
          if (again != null && again.text.trim().isNotEmpty) ffiOut = again;
        }
        if (ffiOut != null && ffiOut.text.trim().isNotEmpty) {
          return TranscriptionResult(
            text: ffiOut.text,
            language: ffiOut.language,
            confidence: 0.94,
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

    final blockedByPrivateAi = cloudSttBlockedByPrivateAi;

    // No engine produced text: a placeholder that keeps the channel,
    // duration and privacy reason.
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
          '$placeholderPrefix${sec}s speech on $channelLabel · VAD $reasonTag · download a speech model in Settings › Speech & models for live ASR]$privacyNote',
      language: language == 'auto' ? 'en' : language,
      confidence: 0.65,
      backend: 'offline-vad-fallback',
      blockedByPrivateAi: blockedByPrivateAi,
    );
  }

  /// Starts a turn written when no speech model could transcribe it.
  static const String placeholderPrefix = '[Captured ';

  /// Whether [text] is such a placeholder: speech recorded, not transcribed.
  static bool isPlaceholder(String text) =>
      text.startsWith(placeholderPrefix) && text.contains(' speech on ');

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
    // Cohere's v2 endpoint (custom STT pointing at api.cohere.com) wants its
    // own multipart shape.
    final shape = resolveCloudAsrRequest(
      provider: AiProviderProfile(
        id: 'cloud-stt',
        name: mode,
        type: AiProviderType.openAiCompatible,
        baseUrl: endpoint,
        modelId: model,
      ),
      language: language,
    );
    if (shape.backendName == 'cloud-cohere-transcribe-api') {
      final res = await _transcribeViaHttp(
        endpointUrl: shape.endpointUrl,
        wavBytes: wavBytes,
        language: shape.languageField ?? 'auto',
        modelId: shape.modelId,
        apiKey: key.isEmpty ? null : key,
        includeResponseFormat: false,
        alwaysSendLanguage: true,
        backendName: shape.backendName,
      );
      return (result: res, blockedByPrivateAi: false);
    }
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
      final body = await streamed.stream.bytesToString().timeout(
        _httpTimeoutForUri(uri),
      );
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

  Future<List<TranscriptTurn>> importWavBytes({
    required Uint8List wavBytes,
    required String sessionId,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    bool? sessionPrivateOnly,
    AudioChannel channel = AudioChannel.system,
    SpeakerDirectory? speakers,
    Iterable<String> names = const [],
  }) async {
    resetHttpBackoff();
    await _useHotwords(settings, names: names, speakers: speakers);
    final effectiveSettings =
        sessionPrivateOnly == true && !settings.privateAiMode
        ? settings.copyWith(privateAiMode: true)
        : settings;
    final preset = VadPreset.of(
      effectiveSettings.recordingEnvironment,
      speechThreshold: effectiveSettings.vadSpeechThreshold,
      silenceTailMs: effectiveSettings.vadSilenceTailMs,
    );
    final sileroPath = modelPathResolver?.call(
      effectiveSettings.activeVadModelId,
    );
    final audio = await _segmentInBackground(
      wavBytes,
      _ImportVadConfig(
        channel: channel,
        speechThreshold: preset.speechThreshold,
        silenceTailMs: preset.silenceTailMs,
        maxSegmentMs: effectiveSettings.vadMaxSegmentMs,
        speechProbability: preset.sileroProbability,
        shimPath: sileroPath == null ? null : ffiEngine?.speechShimPath,
        sileroModelPath: sileroPath,
        speechGain: effectiveSettings.speechGain,
      ),
    );
    return _importSegments(
      audio: audio,
      sessionId: sessionId,
      settings: effectiveSettings,
      providers: providers,
      channel: channel,
      directory:
          speakers ?? SpeakerDirectory(sessionId: sessionId, youName: 'You'),
    );
  }

  /// Decodes and segments a recording on a background isolate: a long file
  /// is tens of seconds of Silero work that would otherwise stall the UI.
  static Future<_ImportAudio> _segmentInBackground(
    Uint8List wavBytes,
    _ImportVadConfig config,
  ) => BackgroundCompute.run(
    () => _segmentWav(wavBytes, config),
    debugLabel: 'wav_import_segment',
  );

  Future<List<TranscriptTurn>> _importSegments({
    required _ImportAudio audio,
    required String sessionId,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    required AudioChannel channel,
    required SpeakerDirectory directory,
  }) async {
    final effectiveSettings = settings;
    final assigned = <String, SpeakerUpdate>{};
    // A recording is one stream that can hold any number of voices; the
    // microphone channel is the user.
    final speakers = _speakerTracker(
      directory,
      effectiveSettings,
      diarize: channel != AudioChannel.mic,
      fixed: channel == AudioChannel.mic ? directory.you : null,
      undiarizedId: 'sp_speaker_1',
      undiarizedName: 'Speaker 1',
      onUpdate: (u) => assigned[u.turnId] = u,
    );
    if (speakers.isDiarized) {
      // A second at a time (the diarizer's batch), yielding now and then.
      const bytesPerSecond = speechSampleRate * 2;
      final pcm = audio.pcm16;
      for (var off = 0, n = 0; off < pcm.length; off += bytesPerSecond, n++) {
        speakers.addAudio(
          pcm16To16kFloat(
            Uint8List.sublistView(
              pcm,
              off,
              math.min(pcm.length, off + bytesPerSecond),
            ),
            audio.sampleRate,
          ),
        );
        if (n % 60 == 59) await Future<void>.delayed(Duration.zero);
      }
    } else {
      speakers.countAudio(audio.pcm16.length ~/ 2);
    }
    final segments = audio.segments;

    // If VAD found 0 segments on a recording that still contains audible
    // audio (e.g. quiet mic gain), the file was cut into 30-second chunks so
    // the user can compare against the live VAD pipeline when
    // troubleshooting.
    if (audio.chunkedWithoutSpeech) {
      diagnostics?.warn(
        'stt',
        'WAV VAD found 0 segments (peakRms=${audio.peakRms.toStringAsFixed(4)}); falling back to ${segments.length} whole-file chunk(s)',
        data: {'sessionId': sessionId, 'durationMs': audio.durationMs},
      );
    }

    diagnostics?.info(
      'stt',
      'WAV transcription decoded ${audio.pcm16.length} PCM bytes (${segments.length} segment(s))',
      data: {
        'sessionId': sessionId,
        'durationMs': audio.durationMs,
        'peakRms': double.parse(audio.peakRms.toStringAsFixed(4)),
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
      final voice = speakers.provisionalSpeaker();
      final turnId = 'turn_${_uuid.v4().substring(0, 8)}';
      speakers.track(
        turnId: turnId,
        provisional: voice,
        start: seg.startSample,
        end: seg.endSample,
        audio: speakers.wantsAudio
            ? pcm16To16kFloat(seg.pcm16, seg.sampleRate)
            : null,
      );
      turns.add(
        TranscriptTurn(
          id: turnId,
          sessionId: sessionId,
          speakerId: voice.id,
          speakerName: voice.name,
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
    await speakers.finishStream();
    return [
      for (final t in turns)
        if (assigned[t.id] case final u?)
          t.copyWith(speakerId: u.speakerId, speakerName: u.speakerName)
        else
          t,
    ];
  }

  /// Words and names a recording is likely to contain, for the recognizer
  /// to favour: the glossary's spellings, the custom vocabulary and [names]
  /// (a meeting's attendees, the people VoxBar knows by voice). At most
  /// [maxHotwords], each 2-40 characters, without commas.
  static List<String> hotwordsFor(
    WorkspaceSettings settings, {
    Iterable<String> names = const [],
  }) {
    final seen = <String>{};
    final out = <String>[];
    void add(String raw) {
      final word = raw
          .replaceAll(',', ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (word.length < 2 || word.length > 40) return;
      if (!seen.add(word.toLowerCase()) || out.length >= maxHotwords) return;
      out.add(word);
    }

    for (final v in settings.glossaryReplacements.values) {
      add(v);
    }
    for (final term in settings.customVocabulary) {
      add(term.contains('=>') ? term.split('=>').last : term);
    }
    names.forEach(add);
    return out;
  }

  /// Hotwords given to the recognizer at most (each costs a little at every
  /// decoding step).
  static const int maxHotwords = 60;

  Future<void> _useHotwords(
    WorkspaceSettings settings, {
    Iterable<String> names = const [],
    SpeakerDirectory? speakers,
  }) async {
    final ffi = ffiEngine;
    if (ffi == null) return;
    final people = [
      ...names,
      for (final v in speakers?.savedVoices ?? const <Voiceprint>[])
        if (!v.isYou) v.name,
    ];
    await ffi.setAsrHotwords(
      settings.asrHotwords ? hotwordsFor(settings, names: people) : const [],
    );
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

  Future<void> dispose() async {
    await stop(flush: false);
    perf.dispose();
    await _speakersSettled;
    await _speakerUpdatesController.close();
    await _finalTurnsController.close();
    await _partialsController.close();
    await _inactivityController.close();
    await _retractions.close();
    _client.close();
  }
}

/// How an imported recording is segmented (sent to the import isolate).
class _ImportVadConfig {
  const _ImportVadConfig({
    required this.channel,
    required this.speechThreshold,
    required this.silenceTailMs,
    required this.maxSegmentMs,
    required this.speechProbability,
    this.shimPath,
    this.sileroModelPath,
    this.speechGain = false,
  });

  final AudioChannel channel;
  final double speechThreshold;
  final int silenceTailMs;
  final int maxSegmentMs;
  final double speechProbability;
  final String? shimPath;
  final String? sileroModelPath;

  /// Quiet speech raised before it is detected and recognized.
  final bool speechGain;
}

/// An imported recording, decoded and cut into speech segments.
class _ImportAudio {
  const _ImportAudio({
    required this.pcm16,
    required this.sampleRate,
    required this.segments,
    required this.peakRms,
    required this.durationMs,
    required this.chunkedWithoutSpeech,
  });

  final Uint8List pcm16;
  final int sampleRate;
  final List<VadSegment> segments;
  final double peakRms;
  final int durationMs;

  /// No speech was found in audible audio, so [segments] are 30 s chunks.
  final bool chunkedWithoutSpeech;
}

_ImportAudio _segmentWav(Uint8List wavBytes, _ImportVadConfig config) {
  final decoded = WavCodec.decodeWavTo16kMono(wavBytes);
  final shim = config.shimPath;
  final model = config.sileroModelPath;
  final silero = shim == null || model == null
      ? null
      : SileroVad.openAt(shim, model);
  final channel = config.channel;
  try {
    final vad = ChannelVadBuffer(
      channel: channel,
      speechThreshold: config.speechThreshold,
      silenceTailMs: config.silenceTailMs,
      maxSegmentMs: config.maxSegmentMs,
      silero: silero,
      speechProbability: config.speechProbability,
    );

    const bytesPer100ms = 16000 ~/ 10 * 2; // 3200 bytes
    final segments = <VadSegment>[];
    var timestampMs = 0;
    var overallPeakRms = 0.0;
    // Quiet speech raised for speech detection and the recognizer; speaker
    // separation hears the recording as it is.
    final gain = config.speechGain && silero != null ? SpeechGain() : null;

    for (
      var offset = 0;
      offset < decoded.pcm16.length;
      offset += bytesPer100ms
    ) {
      final end = math.min(decoded.pcm16.length, offset + bytesPer100ms);
      final slice = decoded.pcm16.sublist(offset, end);
      final rms = ChannelVadBuffer.computeRms(slice);
      if (rms > overallPeakRms) overallPeakRms = rms;
      final samples = silero != null
          ? pcm16To16kFloat(slice, decoded.sampleRate)
          : null;
      final raised = gain != null && samples != null
          ? gain.apply(samples)
          : samples;
      final frame = AudioPcmFrame(
        channel: channel,
        sampleRate: decoded.sampleRate,
        pcm16: SpeechGain.scalePcm16(slice, gain?.frameGainDb ?? 0),
        rms: rms,
        timestampMs: timestampMs,
      );
      final seg = vad.ingestFrame(frame, samples16k: raised);
      if (seg != null) segments.add(seg);
      timestampMs += frame.durationMs > 0 ? frame.durationMs : 100;
    }
    final flushed = vad.flush();
    if (flushed != null) segments.add(flushed);

    final chunk =
        segments.isEmpty &&
        decoded.pcm16.length >= 16000 * 2 * 3 ~/ 10 &&
        overallPeakRms >= 0.002;
    if (chunk) {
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
            reason: VadTriggerReason.flush,
            startSample: off ~/ 2,
            endSample: end ~/ 2,
          ),
        );
        cursorMs += chunkMs;
      }
    }
    return _ImportAudio(
      pcm16: decoded.pcm16,
      sampleRate: decoded.sampleRate,
      segments: segments,
      peakRms: overallPeakRms,
      durationMs: timestampMs,
      chunkedWithoutSpeech: chunk,
    );
  } finally {
    silero?.close();
  }
}
