import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/speaker_pipeline.dart';

/// Speaker separation and identity with the real TalkBar models: a
/// conversation of three voices from the audio fixtures is imported with
/// Silero VAD, SenseVoice ASR, each diarizer and WeSpeaker.
///
/// Needs the shims in `build/native/` (or `VOXBAR_NATIVE_LIB_DIR`) and the
/// models in `~/.local/share/voxbar/models/` (or `VOXBAR_MODELS_DIR`);
/// skipped when they are missing.
String _nativeDir() {
  final env = Platform.environment['VOXBAR_NATIVE_LIB_DIR']?.trim() ?? '';
  return env.isNotEmpty ? env : '${Directory.current.path}/build/native';
}

String _modelsDir() {
  final env = Platform.environment['VOXBAR_MODELS_DIR']?.trim() ?? '';
  final home = Platform.environment['HOME'] ?? '';
  return env.isNotEmpty ? env : '$home/.local/share/voxbar/models';
}

String? _installed(String modelId) {
  final spec = AppCatalogs.modelById(modelId);
  if (spec == null) return null;
  final path = spec.isMultiFile
      ? '${_modelsDir()}/${spec.id}'
      : '${_modelsDir()}/${spec.fileName}';
  return FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound
      ? null
      : path;
}

Int16List _pcm(String file) {
  final decoded = WavCodec.decodeWavTo16kMono(
    File('test/fixtures/audio/$file').readAsBytesSync(),
  );
  return Int16List.sublistView(Uint8List.fromList(decoded.pcm16));
}

/// Halves of three voices, interleaved A B C A B C with [pauseMs] pauses.
/// Returns the WAV and each true speaker's time spans (seconds).
(Uint8List, List<(int, double, double)>) _conversation({int pauseMs = 1200}) {
  final voices = [_pcm('en_jfk.wav'), _pcm('ja.wav'), _pcm('zh.wav')];
  final gap = Int16List(pauseMs * 16);
  final parts = <Int16List>[gap];
  final spans = <(int, double, double)>[];
  var t = gap.length;
  for (final half in [0, 1]) {
    for (var s = 0; s < voices.length; s++) {
      final v = voices[s];
      final mid = v.length ~/ 2;
      final piece = half == 0 ? v.sublist(0, mid) : v.sublist(mid);
      spans.add((s, t / 16000, (t + piece.length) / 16000));
      parts.addAll([piece, gap]);
      t += piece.length + gap.length;
    }
  }
  final all = Int16List(t);
  var o = 0;
  for (final p in parts) {
    all.setAll(o, p);
    o += p.length;
  }
  return (
    WavCodec.encodePcm16ToWav(all.buffer.asUint8List(), sampleRate: 16000),
    spans,
  );
}

class _FrameCapture extends AudioCaptureService {
  final StreamController<AudioPcmFrame> _pcm =
      StreamController<AudioPcmFrame>.broadcast();

  @override
  Stream<AudioPcmFrame> get pcmFrames => _pcm.stream;

  /// Plays [wav] as 100 ms system-audio frames.
  Future<void> play(Uint8List wav) async {
    final pcm = WavCodec.decodeWavTo16kMono(wav).pcm16;
    for (var o = 0, t = 0; o < pcm.length; o += 3200, t += 100) {
      final frame = Uint8List.fromList(
        pcm.sublist(o, o + 3200 > pcm.length ? pcm.length : o + 3200),
      );
      _pcm.add(
        AudioPcmFrame(
          channel: AudioChannel.system,
          sampleRate: 16000,
          pcm16: frame,
          rms: ChannelVadBuffer.computeRms(frame),
          timestampMs: t,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  void dispose() {
    unawaited(_pcm.close());
    super.dispose();
  }
}

/// True speaker of a turn: the span nearest to its midpoint.
int _speakerOf(TranscriptTurn turn, List<(int, double, double)> spans) {
  final mid = (turn.startSeconds + turn.endSeconds) / 2;
  var best = spans.first;
  var bestDist = double.infinity;
  for (final s in spans) {
    final d = mid < s.$2 ? s.$2 - mid : (mid > s.$3 ? mid - s.$3 : 0.0);
    if (d < bestDist) {
      bestDist = d;
      best = s;
    }
  }
  return best.$1;
}

void main() {
  final nativeDir = _nativeDir();
  final required = [
    sileroVadModelId,
    speakerEmbeddingModelId,
    sortformer4ModelId,
    sortformer8ModelId,
    nemotronModelId,
    'sensevoice-small-int8',
  ];
  final missing = [
    if (!File('$nativeDir/libvoxbar_sherpa.so').existsSync() &&
        !File('$nativeDir/voxbar_sherpa.dll').existsSync() &&
        !File('$nativeDir/libvoxbar_sherpa.dylib').existsSync())
      'voxbar_sherpa',
    for (final id in required)
      if (_installed(id) == null) id,
  ];
  final skip = missing.isEmpty ? null : 'missing: ${missing.join(', ')}';

  group('Speaker separation and identity (real models)', skip: skip, () {
    final diagnostics = DiagnosticsService(enableFileLogging: false);
    late final NativeFfiEngineService ffi;
    late final LiveTranscriptionService live;
    late final AudioCaptureService capture;
    final (wav, conversationSpans) = _conversation();

    setUpAll(() async {
      ffi = NativeFfiEngineService(
        additionalSearchPaths: [nativeDir],
        diagnostics: diagnostics,
      );
      await ffi.probeAllEnginesAsync();
      capture = AudioCaptureService(diagnostics: diagnostics);
      live = LiveTranscriptionService(
        audioCapture: capture,
        ffiEngine: ffi,
        modelPathResolver: _installed,
        diagnostics: diagnostics,
      );
    });
    tearDownAll(() async {
      await live.dispose();
      capture.dispose();
      await ffi.releaseCachedModels();
      ffi.dispose();
      diagnostics.dispose();
    });

    Future<List<TranscriptTurn>> import(
      String choice,
      String mode, {
      SpeakerDirectory? speakers,
    }) => live.importWavBytes(
      wavBytes: wav,
      sessionId: 'sess_$choice$mode',
      settings: WorkspaceSettings(
        activeAsrModelId: 'sensevoice-small-int8',
        sttBackendMode: 'local',
        privateAiMode: true,
        diarizationModel: choice,
        speakerMode: mode,
      ),
      providers: const [],
      sessionPrivateOnly: true,
      speakers: speakers,
    );

    /// Each true speaker's turns share one speaker, and the three differ.
    Map<int, String> expectSeparated(
      List<TranscriptTurn> turns, [
      List<(int, double, double)>? truth,
    ]) {
      final spans = truth ?? conversationSpans;
      expect(turns.length, greaterThanOrEqualTo(6));
      final bySpeaker = <int, Set<String>>{};
      for (final t in turns) {
        bySpeaker.putIfAbsent(_speakerOf(t, spans), () => {}).add(t.speakerId);
      }
      final summary = [
        for (final t in turns) '${_speakerOf(t, spans)}:${t.speakerName}',
      ];
      for (final ids in bySpeaker.values) {
        expect(ids, hasLength(1), reason: '$summary');
      }
      final assigned = {
        for (final e in bySpeaker.entries) e.key: e.value.single,
      };
      expect(assigned.values.toSet(), hasLength(3), reason: '$summary');
      return assigned;
    }

    for (final (choice, mode) in const [
      ('sortformer', 'normal'),
      ('sortformer', 'large'),
      ('nemotron3', 'normal'),
    ]) {
      test(
        'separates three voices with $choice ($mode)',
        () async => expectSeparated(await import(choice, mode)),
        timeout: const Timeout(Duration(minutes: 5)),
      );
    }

    for (final pauseMs in const [1200, 4000]) {
      // Pauses over 2 s are left out of diarization.
      test('live recordings move turns to their diarized speakers '
          '(${pauseMs}ms pauses)', () async {
        final (wav, spans) = _conversation(pauseMs: pauseMs);
        final capture = _FrameCapture();
        final session = LiveTranscriptionService(
          audioCapture: capture,
          ffiEngine: ffi,
          modelPathResolver: _installed,
          diagnostics: diagnostics,
        );
        final turns = <String, TranscriptTurn>{};
        final turnSub = session.finalTurns.listen((t) => turns[t.id] = t);
        final updateSub = session.speakerUpdates.listen((u) {
          final t = turns[u.turnId];
          if (t != null) {
            turns[u.turnId] = t.copyWith(
              speakerId: u.speakerId,
              speakerName: u.speakerName,
            );
          }
        });
        addTearDown(() async {
          await turnSub.cancel();
          await updateSub.cancel();
          await session.dispose();
          capture.dispose();
        });
        session.start(
          sessionId: 'sess_live',
          settings: const WorkspaceSettings(
            activeAsrModelId: 'sensevoice-small-int8',
            sttBackendMode: 'local',
            privateAiMode: true,
          ),
          providers: const [],
          audioMode: AudioSourceMode.systemAudio,
        );
        await capture.play(wav);
        // Audio arrives faster than real time: let the pipeline and
        // transcription catch up (idle for 1.5 s).
        var idleSince = DateTime.now();
        while (DateTime.now().difference(idleSince).inMilliseconds < 1500) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (session.queuedSegments > 0 ||
              session.inFlightTranscriptions > 0) {
            idleSince = DateTime.now();
          }
        }
        await session.stop(releaseModelsAsync: true);
        await session.speakersSettled;
        expectSeparated(turns.values.toList(), spans);
      }, timeout: const Timeout(Duration(minutes: 5)));
    }

    test('names known people by their saved voices', () async {
      final first = SpeakerDirectory(sessionId: 'enroll', youName: 'You');
      final turns = await import('sortformer', 'normal', speakers: first);
      final ids = expectSeparated(turns);
      const names = ['Alice', 'Bob', 'Carol'];
      final saved = [
        for (final e in ids.entries)
          first.voices[e.value]!.voiceprint!.copyWith(name: names[e.key]),
      ];

      final again = await import(
        'nemotron3',
        'normal',
        speakers: SpeakerDirectory(
          sessionId: 'known',
          youName: 'You',
          savedVoices: saved,
        ),
      );
      for (final t in again) {
        expect(
          t.speakerName,
          names[_speakerOf(t, conversationSpans)],
          reason: t.text,
        );
      }
    }, timeout: const Timeout(Duration(minutes: 5)));
  });
}
