import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/domain_models.dart';
import 'audio_capture_service.dart';
import 'echo_canceller.dart';
import 'live_transcription_service.dart';
import 'native_ffi_engine_service.dart';
import 'speaker_pipeline.dart';
import 'speech_gain.dart';
import 'native_engine_worker.dart';

Float32List _raised(Float32List samples, double db) {
  final factor = math.pow(10, db / 20).toDouble();
  return Float32List.fromList([
    for (final s in samples) (s * factor).clamp(-1.0, 1.0),
  ]);
}

/// How a channel's speech is found and cut, sent to the pipeline isolate.
class PipelineChannelConfig {
  const PipelineChannelConfig({
    required this.speechThreshold,
    required this.silenceTailMs,
    required this.maxSegmentMs,
    required this.speechProbability,
    this.realtime = true,
  });

  final double speechThreshold;
  final int silenceTailMs;
  final int maxSegmentMs;
  final double speechProbability;
  final bool realtime;

  List<Object?> _encode() => [
    speechThreshold,
    silenceTailMs,
    maxSegmentMs,
    speechProbability,
    realtime,
  ];

  static PipelineChannelConfig _decode(List<Object?> v) =>
      PipelineChannelConfig(
        speechThreshold: v[0]! as double,
        silenceTailMs: v[1]! as int,
        maxSegmentMs: v[2]! as int,
        speechProbability: v[3]! as double,
        realtime: v[4]! as bool,
      );
}

/// What the pipeline reports, in the order the audio produced it.
sealed class PipelineEvent {
  const PipelineEvent(this.channel);
  final AudioChannel channel;
}

/// Speech started or stopped on a channel.
class PipelineSpeaking extends PipelineEvent {
  const PipelineSpeaking(super.channel, this.speaking);
  final bool speaking;
}

/// A pause began: the speech so far (see [ChannelVadBuffer.takePauseOnset]).
class PipelinePauseOnset extends PipelineEvent {
  PipelinePauseOnset(this.segment) : super(segment.channel);
  final VadSegment segment;
}

/// A finished segment.
class PipelineSegment extends PipelineEvent {
  PipelineSegment(this.segment) : super(segment.channel);
  final VadSegment segment;
}

/// The mic's speech detection started or stopped hearing denoised audio
/// ([noisy]: a noisy place).
class PipelineNoisyPlace extends PipelineEvent {
  const PipelineNoisyPlace({required this.noisy}) : super(AudioChannel.mic);
  final bool noisy;
}

/// When the mic's speech detection hears denoised audio.
enum MicDenoise {
  /// Never (a quiet room: the denoiser's CPU isn't needed).
  off,

  /// While [NoisyPlaceDetector] finds the place noisy.
  auto,

  /// Always (the user says they record somewhere noisy).
  on,
}

/// Whether the microphone is somewhere noisy: even its quietest moments
/// (the 10th percentile of the last 15 s of frame levels) are loud. Speech
/// pauses often enough to leave them quiet in a quiet room (-75 dBFS for
/// clean recordings); street, café, office and station noise 20 dB under
/// -26 dBFS speech keeps them at -48 to -55 dBFS (DEMAND). Babble can't be
/// told apart by Silero: it is speech to it.
class NoisyPlaceDetector {
  /// Noisy from -55 dBFS; quiet again under -60 dBFS.
  static const double noisyRms = 0.00178;
  static const double quietRms = 0.001;
  static const int windowFrames = 150;

  /// Frames needed for a judgment (3 s of 100 ms frames).
  static const int minFrames = 30;

  final Queue<double> _levels = Queue();
  bool noisy = false;

  /// Whether enough has been heard to tell.
  bool get decided => _levels.length >= minFrames;

  /// Adds one frame's level (RMS, 0-1); returns [noisy].
  bool add(double rms) {
    _levels.addLast(rms);
    if (_levels.length > windowFrames) _levels.removeFirst();
    if (!decided) return noisy;
    final floor = (_levels.toList()..sort())[_levels.length ~/ 10];
    if (!noisy && floor >= noisyRms) noisy = true;
    if (noisy && floor < quietRms) noisy = false;
    return noisy;
  }
}

/// What the mic's speech detection hears: in a noisy place ([mode]) the
/// audio denoised (DPDFNet), where Silero tells speech from noise far
/// better; otherwise nothing different. Until [NoisyPlaceDetector] can tell
/// (3 s), it is denoised too: speech at the start of a recording in a café
/// is found as well. The recognizer gets the audio as recorded either way.
/// The denoiser is opened when first needed.
class MicDenoiser {
  MicDenoiser(this.mode, {required this.open, this.onChange});

  final MicDenoise mode;
  final SpeechDenoiser? Function() open;

  /// Denoising for a noisy place started ([true]) or stopped.
  final void Function(bool on)? onChange;

  final NoisyPlaceDetector detector = NoisyPlaceDetector();
  SpeechDenoiser? _denoiser;
  bool _failed = false;
  bool denoising = false;
  bool _reported = false;

  /// [samples] (the frame at 16 kHz) denoised for Silero, or null: hear
  /// the frame as it is.
  Float32List? heard(AudioPcmFrame frame, Float32List samples) {
    final noisy = switch (mode) {
      MicDenoise.off => false,
      MicDenoise.on => true,
      MicDenoise.auto =>
        detector.add(
              frame.rms > 0
                  ? frame.rms
                  : ChannelVadBuffer.computeRms(frame.pcm16),
            ) ||
            !detector.decided,
    };
    if (noisy && _denoiser == null && !_failed) {
      _denoiser = open();
      _failed = _denoiser == null;
    }
    final on = noisy && _denoiser != null;
    if (on != denoising) {
      denoising = on;
      if (on) _denoiser!.reset();
    }
    final noisyPlace = on && (mode == MicDenoise.on || detector.decided);
    if (noisyPlace != _reported &&
        (mode != MicDenoise.auto || detector.decided)) {
      _reported = noisyPlace;
      onChange?.call(noisyPlace);
    }
    return on ? _denoiser!.process(samples) : null;
  }

  void close() {
    _denoiser?.close();
    _denoiser = null;
  }
}

/// A frame of 16 kHz audio for the speaker tracker (diarized channels).
class PipelineSpeakerAudio extends PipelineEvent {
  const PipelineSpeakerAudio(super.channel, this.samples);
  final Float32List samples;
}

/// How much audio a channel without diarization got (its tracker counts
/// samples to place segments).
class PipelineSpeakerCount extends PipelineEvent {
  const PipelineSpeakerCount(super.channel, this.samples);
  final int samples;
}

/// The mic's echo canceller moved its reference ([leadMs] ahead of the
/// mic), keeping what it learned or starting over ([relearn]).
class PipelineEchoAlign extends PipelineEvent {
  const PipelineEchoAlign(this.leadMs, {required this.relearn})
    : super(AudioChannel.mic);
  final int leadMs;
  final bool relearn;
}

/// Mic speech from [startMs] to [endMs] let through while the echo canceller
/// was still learning turned out to be the system audio's echo: its text
/// should go.
class PipelineEchoRetract extends PipelineEvent {
  const PipelineEchoRetract(this.startMs, this.endMs) : super(AudioChannel.mic);
  final int startMs;
  final int endMs;
}

/// Audio of a diarized channel left out of diarization: a long silence
/// ([ChannelSpeakerTracker.skipAudio]).
class PipelineSpeakerSkip extends PipelineEvent {
  const PipelineSpeakerSkip(super.channel, this.samples);
  final int samples;
}

/// Live audio's speech detection and segmenting on a long-lived isolate of
/// its own: per 100 ms frame the resampling, Silero VAD, segment rules and
/// speaker-tracker audio, which on a slow phone took up to ~40 ms of the UI
/// isolate's frame budget. The UI isolate only forwards frames and handles
/// the events (segments, pause onsets, speech on/off).
class AudioPipeline {
  AudioPipeline._(this._onEvent);

  final void Function(PipelineEvent event) _onEvent;
  final ReceivePort _inbox = ReceivePort('voxbar-audio-pipeline');
  SendPort? _send;
  Isolate? _isolate;
  final List<Object?> _early = [];
  final Map<int, Completer<List<VadSegment>>> _flushes = {};
  int _nextFlush = 0;
  bool _closed = false;

  /// Starts the pipeline; frames pushed before it is up are kept and sent
  /// in order.
  static AudioPipeline start({
    required Map<AudioChannel, PipelineChannelConfig> channels,
    required void Function(PipelineEvent event) onEvent,
    String? shimPath,
    String? sileroModelPath,
    Set<AudioChannel> speakerAudio = const {},
    String? echoShimPath,
    String? denoiserModelPath,
    MicDenoise denoise = MicDenoise.auto,
    bool speechGain = false,
  }) {
    final pipeline = AudioPipeline._(onEvent);
    pipeline._inbox.listen(pipeline._receive);
    unawaited(
      Isolate.spawn<List<Object?>>(_pipelineMain, [
        pipeline._inbox.sendPort,
        [
          for (final ch in AudioChannel.values)
            (channels[ch] ?? channels.values.first)._encode(),
        ],
        shimPath,
        sileroModelPath,
        [for (final ch in speakerAudio) ch.index],
        echoShimPath,
        denoiserModelPath,
        denoise.index,
        speechGain,
      ], debugName: 'voxbar-audio-pipeline').then((isolate) {
        pipeline._isolate = isolate;
        if (pipeline._closed) isolate.kill(priority: Isolate.immediate);
      }),
    );
    return pipeline;
  }

  void _post(List<Object?> message) {
    if (_closed) return;
    final send = _send;
    if (send == null) {
      _early.add(message);
    } else {
      send.send(message);
    }
  }

  /// Sends one frame (its timestamp already in recording time).
  void push(AudioPcmFrame frame) => _post([
    'frame',
    frame.channel.index,
    frame.sampleRate,
    TransferableTypedData.fromList([frame.pcm16]),
    frame.rms,
    frame.timestampMs,
  ]);

  /// Updates both channels' segmenting.
  void configure({
    int? maxSegmentMs,
    bool? catchingUp,
    double? decodeRealtimeFactor,
  }) => _post(['config', maxSegmentMs, catchingUp, decodeRealtimeFactor]);

  /// Ends any speech in progress on both channels and returns it, after
  /// every frame pushed before.
  Future<List<VadSegment>> flush() {
    // Not up yet and given nothing: nothing to end.
    if (_closed || (_send == null && _early.isEmpty)) {
      return Future.value(const []);
    }
    final id = _nextFlush++;
    final done = Completer<List<VadSegment>>();
    _flushes[id] = done;
    _post(['flush', id]);
    return done.future;
  }

  /// Frees the pipeline (its Silero sessions and isolate).
  Future<void> close() async {
    if (_closed) return;
    _post(['close']);
    _closed = true;
    for (final f in _flushes.values) {
      if (!f.isCompleted) f.complete(const []);
    }
    _flushes.clear();
    // Let the isolate close its native handles and exit; stop it if it
    // hasn't.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _inbox.close();
  }

  void _receive(Object? message) {
    final m = message! as List<Object?>;
    switch (m[0]) {
      case 'ready':
        _send = m[1]! as SendPort;
        for (final early in _early) {
          _send!.send(early);
        }
        _early.clear();
      case 'speaking':
        _onEvent(
          PipelineSpeaking(AudioChannel.values[m[1]! as int], m[2]! as bool),
        );
      case 'onset':
        _onEvent(PipelinePauseOnset(_decodeSegment(m[1]! as List<Object?>)));
      case 'segment':
        _onEvent(PipelineSegment(_decodeSegment(m[1]! as List<Object?>)));
      case 'speakerAudio':
        _onEvent(
          PipelineSpeakerAudio(
            AudioChannel.values[m[1]! as int],
            (m[2]! as TransferableTypedData).materialize().asFloat32List(),
          ),
        );
      case 'speakerCount':
        _onEvent(
          PipelineSpeakerCount(AudioChannel.values[m[1]! as int], m[2]! as int),
        );
      case 'echoRetract':
        _onEvent(PipelineEchoRetract(m[1]! as int, m[2]! as int));
      case 'noisy':
        _onEvent(PipelineNoisyPlace(noisy: m[1]! as bool));
      case 'echoAlign':
        _onEvent(PipelineEchoAlign(m[1]! as int, relearn: m[2]! as bool));
      case 'speakerSkip':
        _onEvent(
          PipelineSpeakerSkip(AudioChannel.values[m[1]! as int], m[2]! as int),
        );
      case 'flushed':
        _flushes.remove(m[1]! as int)?.complete([
          for (final s in m[2]! as List<Object?>)
            _decodeSegment(s! as List<Object?>),
        ]);
    }
  }
}

List<Object?> _encodeSegment(VadSegment s, {bool echo = false}) => [
  s.channel.index,
  TransferableTypedData.fromList([s.pcm16]),
  s.sampleRate,
  s.startMs,
  s.endMs,
  s.peakRms,
  s.reason.index,
  s.startSample,
  s.endSample,
  s.speechEndMs,
  echo,
];

VadSegment _decodeSegment(List<Object?> v) => VadSegment(
  channel: AudioChannel.values[v[0]! as int],
  pcm16: (v[1]! as TransferableTypedData).materialize().asUint8List(),
  sampleRate: v[2]! as int,
  startMs: v[3]! as int,
  endMs: v[4]! as int,
  peakRms: v[5]! as double,
  reason: VadTriggerReason.values[v[6]! as int],
  startSample: v[7]! as int,
  endSample: v[8]! as int,
  speechEndMs: v[9]! as int,
  echo: v[10]! as bool,
);

void _pipelineMain(List<Object?> args) {
  final out = args[0]! as SendPort;
  final configs = (args[1]! as List<Object?>)
      .map((c) => PipelineChannelConfig._decode(c! as List<Object?>))
      .toList();
  final shimPath = args[2] as String?;
  final sileroModel = args[3] as String?;
  final speakerAudio = {
    for (final i in args[4]! as List<Object?>) AudioChannel.values[i! as int],
  };
  final echoShim = args[5] as String?;
  final aec = echoShim == null
      ? null
      : AcousticEchoCanceller.openAt(
          echoShim,
          filterSamples: MicEchoCanceller.filterSamples,
        );
  final echo =
      aec == null
            ? null
            : MicEchoCanceller(
                aec,
                openShadow: () => AcousticEchoCanceller.openAt(
                  echoShim!,
                  filterSamples: MicEchoCanceller.filterSamples,
                ),
              )
        ?..onRealign = (lead, relearn) =>
            out.send(['echoAlign', lead, relearn]);
  // Mic segments let through as not echo, to judge again once the
  // canceller has learned the echo path: (start, speech end, end).
  final passed = <(int, int, int)>[];
  echo?.onLearned = () {
    for (final (start, speechEnd, end) in List.of(passed)) {
      if (echo.isEcho(start, speechEnd)) {
        passed.remove((start, speechEnd, end));
        out.send(['echoRetract', start, end]);
      }
    }
  };
  bool isEcho(VadSegment s, {bool finished = true}) {
    if (s.channel != AudioChannel.mic || echo == null) return false;
    if (echo.isEcho(s.startMs, s.speechEndMs)) return true;
    if (!finished) return false;
    passed
      ..add((s.startMs, s.speechEndMs, s.endMs))
      ..removeWhere((p) => p.$3 < s.endMs - 60000);
    return false;
  }

  final denoiserModel = args[6] as String?;
  final micDenoiser = denoiserModel == null || shimPath == null
      ? null
      : MicDenoiser(
          MicDenoise.values[args[7]! as int],
          open: () => SpeechDenoiser.openAt(shimPath, denoiserModel),
          onChange: (on) => out.send(['noisy', on]),
        );

  final silero = <SileroVad>[];
  SileroVad? openSilero() {
    if (shimPath == null || sileroModel == null) return null;
    final vad = SileroVad.openAt(shimPath, sileroModel);
    if (vad != null) silero.add(vad);
    return vad;
  }

  final vads = {
    for (final ch in AudioChannel.values)
      ch: ChannelVadBuffer(
        channel: ch,
        speechThreshold: configs[ch.index].speechThreshold,
        silenceTailMs: configs[ch.index].silenceTailMs,
        maxSegmentMs: configs[ch.index].maxSegmentMs,
        speechProbability: configs[ch.index].speechProbability,
        realtime: configs[ch.index].realtime,
        silero: openSilero(),
      ),
  };

  final feeds = {for (final ch in speakerAudio) ch: _DiarizerFeed(ch, out)};
  // Quiet speech raised for speech detection and the recognizer (segments
  // are cut from the raised frames); speaker separation and the echo and
  // noise detectors hear the audio as it came.
  final gains = {
    if (args[8] == true)
      for (final ch in AudioChannel.values) ch: SpeechGain(),
  };
  final notesShim = shimPath ?? echoShim;
  CrashNotes.note(
    notesShim,
    CrashNotes.pipeline,
    [
      'recording: speech detection',
      if (echo != null) 'echo canceller',
      if (micDenoiser != null) 'denoiser in noisy places',
    ].join(', '),
  );

  // Speech detection, echo cancelling and denoising keep pace with the
  // recording: they run at the efficient quality of service.
  void onFrame(List<Object?> m) {
    final channel = AudioChannel.values[m[1]! as int];
    final sampleRate = m[2]! as int;
    final pcm = (m[3]! as TransferableTypedData).materialize().asUint8List();
    final vad = vads[channel]!;
    final wantsAudio = speakerAudio.contains(channel);
    final samples = vad.silero != null || wantsAudio
        ? pcm16To16kFloat(pcm, sampleRate)
        : null;
    if (!wantsAudio && samples != null) {
      out.send(['speakerCount', channel.index, samples.length]);
    }
    final wasSpeaking = vad.isSpeaking;
    final gain = gains[channel];
    final raised = gain != null && samples != null
        ? gain.apply(samples)
        : samples;
    final gainDb = gain?.frameGainDb ?? 0;
    // The level stays the recorded one: digital silence is still silence.
    final frame = AudioPcmFrame(
      channel: channel,
      sampleRate: sampleRate,
      pcm16: SpeechGain.scalePcm16(pcm, gainDb),
      rms: m[4]! as double,
      timestampMs: m[5]! as int,
    );
    if (echo != null) {
      final pcm16k = _int16At16k(pcm, sampleRate, samples);
      if (channel == AudioChannel.system) {
        echo.addSystem(frame.timestampMs, pcm16k);
      } else {
        echo.addMic(frame.timestampMs, pcm16k);
      }
    }
    // In a noisy place Silero hears the microphone denoised, raised too.
    var heard =
        channel == AudioChannel.mic && vad.silero != null && samples != null
        ? micDenoiser?.heard(frame, samples)
        : null;
    if (heard != null && gainDb > 0) heard = _raised(heard, gainDb);
    final completed = vad.ingestFrame(frame, samples16k: raised, heard: heard);
    if (wantsAudio && samples != null) {
      feeds[channel]!.add(
        samples,
        speech: vad.isSpeaking || completed != null,
        endMs: frame.timestampMs + frame.durationMs,
      );
    }
    if (vad.isSpeaking != wasSpeaking) {
      out.send(['speaking', channel.index, vad.isSpeaking]);
    }
    final onset = vad.takePauseOnset();
    if (onset != null) {
      out.send([
        'onset',
        _encodeSegment(onset, echo: isEcho(onset, finished: false)),
      ]);
    }
    if (completed != null) {
      out.send(['segment', _encodeSegment(completed, echo: isEcho(completed))]);
    }
  }

  final inbox = ReceivePort('voxbar-audio-pipeline-inbox');
  out.send(['ready', inbox.sendPort]);
  inbox.listen((message) {
    final m = message! as List<Object?>;
    switch (m[0]) {
      case 'frame':
        EfficientThread.run(notesShim, () => onFrame(m));
      case 'config':
        for (final vad in vads.values) {
          if (m[1] != null) vad.maxSegmentMs = m[1]! as int;
          if (m[2] != null) vad.catchingUp = m[2]! as bool;
          if (m[3] != null) vad.decodeRealtimeFactor = m[3]! as double;
        }
      case 'flush':
        for (final feed in feeds.values) {
          feed.skipHeld();
        }
        echo?.flush();
        final segments = <List<Object?>>[];
        for (final ch in AudioChannel.values) {
          final vad = vads[ch]!;
          final wasSpeaking = vad.isSpeaking;
          final seg = vad.flush();
          if (wasSpeaking) out.send(['speaking', ch.index, false]);
          if (seg != null) segments.add(_encodeSegment(seg, echo: isEcho(seg)));
        }
        out.send(['flushed', m[1], segments]);
      case 'close':
        for (final vad in silero) {
          vad.close();
        }
        echo?.close();
        micDenoiser?.close();
        CrashNotes.note(notesShim, CrashNotes.pipeline, '');
        inbox.close();
        Isolate.exit();
    }
  });
}

/// A diarized channel's audio on its way to the speaker tracker: after
/// [skipAfterMs] without speech it is left out (only its length is sent),
/// keeping the last [heldFrames] frames so speech that starts again comes
/// with the audio leading into it.
class _DiarizerFeed {
  _DiarizerFeed(this.channel, this.out);

  final AudioChannel channel;
  final SendPort out;

  static const int skipAfterMs = 2000;
  static const int heldFrames = 2;

  int? _lastSpeechMs;
  final List<Float32List> _held = [];

  void add(Float32List samples, {required bool speech, required int endMs}) {
    final last = _lastSpeechMs ??= endMs;
    if (speech) _lastSpeechMs = endMs;
    if (speech || endMs - last < skipAfterMs) {
      for (final frame in _held) {
        _send(frame);
      }
      _held.clear();
      _send(samples);
      return;
    }
    _held.add(samples);
    if (_held.length > heldFrames) {
      out.send(['speakerSkip', channel.index, _held.removeAt(0).length]);
    }
  }

  /// Ends a silence: held frames are counted as skipped.
  void skipHeld() {
    for (final frame in _held) {
      out.send(['speakerSkip', channel.index, frame.length]);
    }
    _held.clear();
    _lastSpeechMs = null;
  }

  void _send(Float32List samples) => out.send([
    'speakerAudio',
    channel.index,
    TransferableTypedData.fromList([samples]),
  ]);
}

/// A frame as 16 kHz 16-bit samples: the bytes themselves at 16 kHz.
Int16List _int16At16k(Uint8List pcm, int sampleRate, Float32List? samples16k) {
  if (sampleRate == 16000 && pcm.offsetInBytes.isEven) {
    return pcm.buffer.asInt16List(pcm.offsetInBytes, pcm.length ~/ 2);
  }
  final samples = samples16k ?? pcm16To16kFloat(pcm, sampleRate);
  return Int16List.fromList([
    for (final v in samples) (v.clamp(-1.0, 1.0) * 32767).round(),
  ]);
}
