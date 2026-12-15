import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/domain_models.dart';
import 'native_ffi_engine_service.dart';

/// Speaker separation and identity for transcripts:
/// a streaming diarizer (Sortformer / Nemotron 3) decides who spoke when, and
/// WeSpeaker voiceprints keep speakers stable across pauses and recognize
/// known people (including "You").

const int speechSampleRate = 16000;

/// Diarizer output frame (80 ms) in 16 kHz samples.
const int diarFrameSamples = 1280;

/// Voiceprints with at least this cosine similarity belong to one person.
/// On FLEURS speech the WeSpeaker ResNet34 scores 0.8–0.9 for the same speaker
/// and at most 0.2 for different speakers.
const double voiceMatchThreshold = 0.5;

/// Shortest speech that gets a voiceprint (shorter clips embed unreliably).
const int minVoiceprintSamples = speechSampleRate;

/// Longest speech a voiceprint is taken from: its middle 3 s. A voiceprint
/// costs about 30 ms of CPU per second of audio, and 3 s describe a voice.
const int maxVoiceprintSamples = 3 * speechSampleRate;

/// Voiceprints taken for one speaker in a recording: after these, more of
/// the same voice change its average little and cost CPU on every turn.
/// A turn whose speaker isn't known yet always gets one.
const int voiceprintsPerSpeaker = 10;

/// The part of [audio] a voiceprint is taken from.
Float32List voiceprintAudio(Float32List audio) {
  if (audio.length <= maxVoiceprintSamples) return audio;
  final start = (audio.length - maxVoiceprintSamples) ~/ 2;
  return audio.sublist(start, start + maxVoiceprintSamples);
}

bool _wantsVoiceprint(SessionVoice? voice) =>
    voice == null || (voice.voiceprint?.count ?? 0) < voiceprintsPerSpeaker;

const sortformer4ModelId = 'sortformer-4spk';
const sortformer8ModelId = 'ultra-sortformer-8spk';
const nemotronModelId = 'nemotron3-diarization';
const speakerEmbeddingModelId = 'wespeaker-voxceleb-resnet34-LM';
const sileroVadModelId = 'silero-vad';

/// Speech detection in noisy places hears the mic denoised by this model.
const denoiserModelId = 'dpdfnet-baseline';

/// Diarizer for a session: Automatic runs Sortformer for
/// up to four speakers and Nemotron 3 when the session expects more; any
/// choice falls back to another installed model. `null` for solo sessions or
/// when no diarizer is installed.
String? pickDiarizerModel({
  required String choice,
  required String speakerMode,
  required bool Function(String modelId) isInstalled,
}) {
  if (speakerMode == 'solo') return null;
  final large = speakerMode == 'large';
  final order = switch (choice) {
    'nemotron3' => const [
      nemotronModelId,
      sortformer4ModelId,
      sortformer8ModelId,
    ],
    'sortformer' when large => const [
      sortformer8ModelId,
      sortformer4ModelId,
      nemotronModelId,
    ],
    'sortformer' => const [
      sortformer4ModelId,
      sortformer8ModelId,
      nemotronModelId,
    ],
    _ when large => const [
      nemotronModelId,
      sortformer8ModelId,
      sortformer4ModelId,
    ],
    _ => const [sortformer4ModelId, sortformer8ModelId, nemotronModelId],
  };
  for (final id in order) {
    if (isInstalled(id)) return id;
  }
  return null;
}

/// Little-endian PCM16 at [sampleRate] as 16 kHz float samples.
Float32List pcm16To16kFloat(Uint8List pcm16, int sampleRate) {
  final data = ByteData.sublistView(pcm16);
  final n = pcm16.length ~/ 2;
  if (sampleRate == speechSampleRate || sampleRate <= 0) {
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }
  final count = math.max(1, (n * speechSampleRate / sampleRate).round());
  final out = Float32List(count);
  final ratio = sampleRate / speechSampleRate;
  for (var i = 0; i < count; i++) {
    final pos = i * ratio;
    final idx = math.min(pos.floor(), n - 1);
    final next = math.min(idx + 1, n - 1);
    final frac = pos - idx;
    final a = data.getInt16(idx * 2, Endian.little);
    final b = data.getInt16(next * 2, Endian.little);
    out[i] = (a * (1 - frac) + b * frac) / 32768.0;
  }
  return out;
}

double voiceSimilarity(List<double> a, List<double> b) {
  if (a.length != b.length || a.isEmpty) return -1;
  var dot = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
  }
  return dot;
}

/// A transcript turn's speaker changed after diarization or identification.
class SpeakerUpdate {
  const SpeakerUpdate({
    required this.sessionId,
    required this.turnId,
    required this.speakerId,
    required this.speakerName,
    this.contactId,
  });

  final String sessionId;
  final String turnId;
  final String speakerId;
  final String speakerName;
  final String? contactId;
}

/// One speaker of a session as seen by the speaker pipeline.
class SessionVoice {
  SessionVoice({
    required this.id,
    required this.name,
    this.contactId,
    this.voiceprint,
  });

  final String id;
  String name;
  String? contactId;
  Voiceprint? voiceprint;

  /// Whether the name came from a saved voice (or the user), not "Speaker N".
  bool identified = false;
  final Set<String> turnIds = {};
}

/// Speakers of one session across channels and pause/resume, plus the saved
/// voiceprints of people the user has named.
class SpeakerDirectory {
  SpeakerDirectory({
    required this.sessionId,
    required this.youName,
    this.savedVoices = const [],
    List<SessionVoice> existing = const [],
  }) {
    for (final v in existing) {
      voices[v.id] = v;
      final m = RegExp(r'^Speaker (\d+)$').firstMatch(v.name);
      if (m == null) {
        v.identified = true;
      } else {
        _nextGeneric = math.max(_nextGeneric, int.parse(m[1]!) + 1);
      }
    }
  }

  static const youId = 'sp_you';

  final String sessionId;
  final String youName;
  final List<Voiceprint> savedVoices;
  final Map<String, SessionVoice> voices = {};
  int _nextGeneric = 1;

  SessionVoice get you =>
      voices.putIfAbsent(youId, () => SessionVoice(id: youId, name: youName))
        ..identified = true;

  /// A new "Speaker N".
  SessionVoice newSpeaker() {
    final n = _nextGeneric++;
    final voice = SessionVoice(id: 'sp_speaker_$n', name: 'Speaker $n');
    voices[voice.id] = voice;
    return voice;
  }

  /// The session speaker or saved person whose voice best matches
  /// [embedding], excluding [exclude] (speakers already mapped to another
  /// slot of the same diarizer stream).
  SessionVoice? identify(
    List<double> embedding, {
    Set<String> exclude = const {},
  }) {
    SessionVoice? best;
    var bestScore = voiceMatchThreshold;
    for (final v in voices.values) {
      final print = v.voiceprint;
      if (print == null || exclude.contains(v.id)) continue;
      final score = voiceSimilarity(print.vector, embedding);
      if (score >= bestScore) {
        best = v;
        bestScore = score;
      }
    }
    Voiceprint? saved;
    for (final p in savedVoices) {
      final score = voiceSimilarity(p.vector, embedding);
      if (score >= bestScore) {
        saved = p;
        bestScore = score;
      }
    }
    if (saved == null) return best;
    final id = saved.isYou ? youId : 'sp_${_slug(saved.name)}';
    if (exclude.contains(id)) return best;
    final voice = voices.putIfAbsent(
      id,
      () => SessionVoice(
        id: id,
        name: saved!.isYou ? youName : saved.name,
        contactId: saved.contactId,
      ),
    );
    voice.identified = true;
    return voice;
  }

  void addEmbedding(SessionVoice voice, List<double> embedding) {
    voice.voiceprint =
        voice.voiceprint?.merge(embedding) ??
        Voiceprint(
          name: voice.name,
          vector: List<double>.from(embedding),
          contactId: voice.contactId,
          isYou: voice.id == youId,
        );
  }

  static String _slug(String name) {
    final s = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9一-鿿]+'), '_');
    return s.isEmpty ? 'speaker' : s;
  }
}

/// Speaker activity from a streaming diarizer, as consecutive 80 ms frames.
class DiarizerStream {
  DiarizerStream._(this._ffi, this._id, this.speakers);

  static Future<DiarizerStream?> open(
    NativeFfiEngineService ffi,
    String modelPath, {
    bool lowPower = false,
  }) async {
    final opened = await ffi.openDiarizer(modelPath, lowPower: lowPower);
    return opened == null ? null : DiarizerStream._(ffi, opened.$1, opened.$2);
  }

  final NativeFfiEngineService _ffi;
  final int _id;
  final int speakers;
  Float32List _probs = Float32List(0);
  int _frames = 0;
  bool _finished = false;
  bool _closed = false;
  Future<void> _tail = Future.value();

  /// Samples (from the stream start) whose speakers are known.
  int get coveredSamples => _finished ? 1 << 62 : _frames * diarFrameSamples;

  /// Queues [samples] (16 kHz); completes once they are processed.
  Future<void> feed(Float32List samples) => _enqueue(() async {
    _append(await _ffi.feedDiarizer(_id, speakers, samples));
  });

  /// Processes the buffered tail; after this every sample is covered.
  Future<void> finish() => _enqueue(() async {
    _append(await _ffi.feedDiarizer(_id, speakers, null));
    _finished = true;
  });

  Future<void> close() {
    final done = _enqueue(() async {
      if (_closed) return;
      _closed = true;
      await _ffi.closeDiarizer(_id);
    });
    return done;
  }

  Future<void> _enqueue(Future<void> Function() step) {
    final next = _tail.then((_) => _closed ? null : step());
    _tail = next.catchError((Object _) {});
    return next;
  }

  void _append(Float32List? frames) {
    if (frames == null || frames.isEmpty) return;
    final needed = (_frames * speakers) + frames.length;
    if (needed > _probs.length) {
      final grown = Float32List(math.max(needed, _probs.length * 2));
      grown.setAll(0, _probs.sublist(0, _frames * speakers));
      _probs = grown;
    }
    _probs.setAll(_frames * speakers, frames);
    _frames += frames.length ~/ speakers;
  }

  /// The speaker slot dominating samples [start, end), `-1` when the
  /// diarizer heard no speech there, or `null` while not yet covered.
  int? slotFor(int start, int end) {
    if (end > coveredSamples) return null;
    var f0 = math.max(0, start ~/ diarFrameSamples);
    var f1 = math.min(
      _frames,
      math.max(f0 + 1, (end + diarFrameSamples - 1) ~/ diarFrameSamples),
    );
    if (f0 >= f1) return -1;
    // Widen short or silent spans (as the Nemotron 3 reference does).
    for (var pad = 0; pad <= 12; pad = pad == 0 ? 3 : pad * 2) {
      final a = math.max(0, f0 - pad), b = math.min(_frames, f1 + pad);
      final mass = List<double>.filled(speakers, 0);
      for (var f = a; f < b; f++) {
        for (var s = 0; s < speakers; s++) {
          mass[s] += _probs[f * speakers + s];
        }
      }
      var best = 0;
      for (var s = 1; s < speakers; s++) {
        if (mass[s] > mass[best]) best = s;
      }
      final avg = mass[best] / (b - a);
      if (avg >= 0.2) return best;
      if (pad == 12) return avg >= 0.05 ? best : -1;
    }
    return -1;
  }
}

class _PendingTurn {
  _PendingTurn(this.turnId, this.speakerId, this.start, this.end, this.audio);
  final String turnId;
  final String speakerId; // shown until the diarizer decides
  final int start;
  final int end;
  final Float32List? audio;
}

/// Assigns speakers to one audio channel's turns.
///
/// With a diarizer, turns are emitted with a provisional speaker and updated
/// once the diarizer has processed their audio; each diarizer slot maps to a
/// session speaker, matched by voice against earlier speakers (resume after a
/// pause) and saved voices before a new "Speaker N" is created. Without one,
/// every turn belongs to [fixedSpeaker].
class ChannelSpeakerTracker {
  ChannelSpeakerTracker({
    required this.ffi,
    required this.directory,
    required this.onUpdate,
    this.diarizerModelPath,
    this.embeddingModelPath,
    this.fixedSpeaker,
    this.canBeYou = true,
    this.lowPower = false,
  });

  /// Needed when [diarizerModelPath] or [embeddingModelPath] is set.
  final NativeFfiEngineService? ffi;
  final SpeakerDirectory directory;
  final void Function(SpeakerUpdate update) onUpdate;
  final String? diarizerModelPath;
  final String? embeddingModelPath;

  /// Speaker of every turn when the channel is not diarized ("You" for the
  /// microphone of a mic + system recording).
  final SessionVoice? fixedSpeaker;

  /// False for the system audio: the user speaks into the microphone, so a
  /// voice like theirs on the call (or their own voice echoed back) is
  /// someone else.
  final bool canBeYou;

  /// Low-power mode: the next diarizer stream runs at a fraction of the CPU
  /// and decides speakers a little later ([NativeFfiEngineService
  /// .openDiarizer]). A stream already open keeps its pace.
  bool lowPower;

  DiarizerStream? _stream;
  Future<DiarizerStream?>? _opening;
  int _streamBase = 0; // channel sample where the current stream started
  int _samples = 0; // channel samples seen
  final List<Float32List> _batch = [];
  int _batchSamples = 0;
  final Map<int, String> _slots = {}; // slot -> speaker id (current stream)
  final List<_PendingTurn> _pending = [];
  SessionVoice? _last;
  Future<void> _work = Future.value();

  bool get isDiarized => diarizerModelPath != null;

  /// Whether [track] uses turn audio (for voiceprints).
  bool get wantsAudio => embeddingModelPath != null;

  /// Name of the speaker shown for live captions on this channel.
  String? get currentSpeakerName => (fixedSpeaker ?? _last)?.name;

  /// Feeds the channel's audio (every frame, speech or not).
  /// Counts [samples] of audio without keeping it (no diarizer).
  void countAudio(int samples) => _samples += samples;

  /// [samples] of the channel's audio left out of diarization (a long
  /// silence): the diarizer hears the speech around it as continuous, and
  /// turns are placed on its timeline without the gap.
  void skipAudio(int samples) {
    if (samples <= 0) return;
    if (isDiarized && (_stream != null || _opening != null)) {
      _sendBatch();
      final last = _skipped.isEmpty ? null : _skipped.last;
      if (last != null && last.$1 + last.$2 == _samples) {
        _skipped[_skipped.length - 1] = (last.$1, last.$2 + samples);
      } else {
        _skipped.add((_samples, samples));
      }
    }
    _samples += samples;
  }

  /// Audio left out of the current stream: (channel sample, length).
  final List<(int, int)> _skipped = [];

  @visibleForTesting
  int streamPositionOf(int at) => _streamPosition(at);

  /// Where channel sample [at] is in the current stream's audio.
  int _streamPosition(int at) {
    var position = at - _streamBase;
    for (final (start, length) in _skipped) {
      if (at <= start) break;
      position -= math.min(length, at - start);
    }
    return position;
  }

  void addAudio(Float32List samples) {
    if (!isDiarized) {
      _samples += samples.length;
      return;
    }
    _ensureStream();
    _batch.add(samples);
    _batchSamples += samples.length;
    _samples += samples.length;
    if (_batchSamples >= speechSampleRate) _sendBatch();
  }

  void _ensureStream() {
    if (_stream != null || _opening != null) return;
    _streamBase = _samples;
    _skipped.clear();
    _slots.clear();
    _opening = DiarizerStream.open(ffi!, diarizerModelPath!, lowPower: lowPower)
        .then((s) {
          _stream = s;
          _opening = null;
          return s;
        });
  }

  void _sendBatch() {
    if (_batch.isEmpty) return;
    final joined = Float32List(_batchSamples);
    var o = 0;
    for (final b in _batch) {
      joined.setAll(o, b);
      o += b.length;
    }
    _batch.clear();
    _batchSamples = 0;
    final opening = _opening;
    _work = _work.then((_) async {
      final stream = _stream ?? await opening;
      if (stream == null) return;
      await stream.feed(joined);
      await _resolve(stream);
    });
  }

  /// Speaker to show for a finished turn right away: the channel's last
  /// speaker, or a first "Speaker N" that the first diarized voice adopts.
  SessionVoice provisionalSpeaker() =>
      fixedSpeaker ?? _last ?? (_firstSpeaker ??= directory.newSpeaker());

  SessionVoice? _firstSpeaker;

  /// Registers a turn spanning channel samples [start, end).
  void track({
    required String turnId,
    required SessionVoice provisional,
    required int start,
    required int end,
    Float32List? audio,
  }) {
    provisional.turnIds.add(turnId);
    final useAudio =
        audio != null &&
            audio.length >= minVoiceprintSamples &&
            embeddingModelPath != null
        ? voiceprintAudio(audio)
        : null;
    if (!isDiarized) {
      final speaker = fixedSpeaker;
      if (speaker != null && useAudio != null && _wantsVoiceprint(speaker)) {
        _work = _work.then((_) async {
          final e = await _embed(useAudio);
          if (e != null) directory.addEmbedding(speaker, e);
        });
      }
      return;
    }
    _pending.add(
      _PendingTurn(
        turnId,
        provisional.id,
        _streamPosition(start),
        _streamPosition(end),
        useAudio,
      ),
    );
  }

  Future<List<double>?> _embed(Float32List audio) async {
    final path = embeddingModelPath;
    if (path == null) return null;
    final e = await ffi?.speakerEmbedding(modelPath: path, samples: audio);
    return e == null ? null : List<double>.from(e);
  }

  Future<void> _resolve(DiarizerStream stream) async {
    while (_pending.isNotEmpty) {
      final turn = _pending.first;
      final slot = stream.slotFor(turn.start, turn.end);
      if (slot == null) return; // not yet diarized
      _pending.removeAt(0);
      if (slot < 0) continue; // no speech heard: keep the provisional speaker
      var voice = directory.voices[_slots[slot]];
      final embedding = turn.audio == null || !_wantsVoiceprint(voice)
          ? null
          : await _embed(turn.audio!);
      if (voice == null) {
        final taken = {..._slots.values, if (!canBeYou) SpeakerDirectory.youId};
        final first = _firstSpeaker;
        voice =
            (embedding == null
                ? null
                : directory.identify(embedding, exclude: taken)) ??
            (first != null && !taken.contains(first.id)
                ? first
                : directory.newSpeaker());
        _slots[slot] = voice.id;
      }
      if (embedding != null) {
        directory.addEmbedding(voice, embedding);
        _maybeIdentify(voice);
      }
      _assign(turn, voice);
      _last = voice;
    }
  }

  /// Renames a generic speaker once their voice matches a saved person.
  void _maybeIdentify(SessionVoice voice) {
    final print = voice.voiceprint;
    if (voice.identified || print == null || print.count < 3) return;
    voice.identified = true;
    final match = directory.savedVoices
        .where(
          (p) =>
              (canBeYou || !p.isYou) &&
              voiceSimilarity(p.vector, print.vector) >= voiceMatchThreshold,
        )
        .fold<Voiceprint?>(null, (best, p) {
          if (best == null) return p;
          return voiceSimilarity(p.vector, print.vector) >
                  voiceSimilarity(best.vector, print.vector)
              ? p
              : best;
        });
    if (match == null) return;
    voice.name = match.isYou ? directory.youName : match.name;
    voice.contactId = match.contactId;
    for (final id in voice.turnIds) {
      _emit(id, voice);
    }
  }

  void _assign(_PendingTurn turn, SessionVoice voice) {
    for (final v in directory.voices.values) {
      if (v != voice) v.turnIds.remove(turn.turnId);
    }
    voice.turnIds.add(turn.turnId);
    if (voice.id != turn.speakerId) _emit(turn.turnId, voice);
  }

  void _emit(String turnId, SessionVoice voice) => onUpdate(
    SpeakerUpdate(
      sessionId: directory.sessionId,
      turnId: turnId,
      speakerId: voice.id,
      speakerName: voice.name,
      contactId: voice.contactId,
    ),
  );

  /// Ends the current diarizer stream (pause or stop) and resolves every
  /// pending turn. The next audio starts a new stream, whose speakers are
  /// re-identified by voice.
  Future<void> finishStream() {
    if (!isDiarized) return _work;
    _sendBatch();
    final opening = _opening;
    final done = _work.then((_) async {
      final stream = _stream ?? await opening;
      _stream = null;
      _opening = null;
      if (stream == null) {
        _pending.clear();
        return;
      }
      await stream.finish();
      await _resolve(stream);
      _pending.clear();
      await stream.close();
    });
    _work = done.catchError((Object _) {});
    return done;
  }
}
