import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Scheduling priority for a job submitted to a [NativeEngineWorker].
///
/// The worker executes one native call at a time (the C shims serialize on a
/// global lock anyway), so priority only decides which *queued* job starts
/// next. A running job is never preempted.
enum EngineJobPriority {
  /// Model release/teardown; jumps ahead of everything queued.
  urgent,

  /// Final VAD segments, user-initiated generations, warm-ups.
  normal,

  /// Speculative work such as rolling interim captions.
  background,
}

/// Thrown when a job submitted with `skipIfBusy: true` was not started
/// because the worker was already running or had queued work.
class EngineBusyException implements Exception {
  const EngineBusyException(this.lane);
  final String lane;

  @override
  String toString() => 'EngineBusyException: $lane worker is busy';
}

/// Thrown when the worker isolate died or was disposed before replying.
class EngineWorkerException implements Exception {
  const EngineWorkerException(this.message);
  final String message;

  @override
  String toString() => 'EngineWorkerException: $message';
}

/// Result of one native inference call executed on a worker isolate.
class EngineCallResult {
  const EngineCallResult({
    required this.ok,
    this.text,
    this.error,
    this.latencyMs = 0,
  });

  factory EngineCallResult.fromMessage(Object? message) {
    final map = (message as Map).cast<String, Object?>();
    return EngineCallResult(
      ok: map['ok'] == true,
      text: map['text'] as String?,
      error: map['error'] as String?,
      latencyMs: (map['latencyMs'] as int?) ?? 0,
    );
  }

  final bool ok;
  final String? text;
  final String? error;
  final int latencyMs;
}

class _EngineJob {
  _EngineJob(this.op, this.args, this.priority);

  final String op;
  final Map<String, Object?> args;
  final EngineJobPriority priority;
  final Completer<Object?> completer = Completer<Object?>();
}

/// Long-lived background isolate that owns all native AI (FFI) execution for
/// one engine family ("lane").
///
/// Compared with spawning `Isolate.run` per call, the worker:
/// - opens each shim `DynamicLibrary` and resolves its symbols once;
/// - keeps the UI isolate free of any FFI, file conversion, or PCM math;
/// - runs jobs strictly one at a time with a priority queue on the UI side, so
///   final segments are never stuck behind speculative interim passes and
///   stale background work can be dropped before it starts;
/// - reports real native error strings (`voxbar_last_error`) instead of null.
///
/// Separate lanes (ASR vs LLM) map to separate shim libraries with separate
/// native locks, so a long LLM generation never blocks live transcription.
class NativeEngineWorker {
  NativeEngineWorker(this.lane);

  final String lane;

  /// The speech shim keeping [CrashNotes] (set once it is found).
  String? crashNotesLib;

  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _replyPort;
  Future<void>? _starting;
  bool _disposed = false;

  final Queue<_EngineJob> _queue = Queue<_EngineJob>();
  _EngineJob? _running;
  final Map<int, _EngineJob> _awaitingReply = {};
  int _nextId = 0;

  bool get isSpawned => _sendPort != null;
  bool get isBusy => _running != null || _queue.isNotEmpty;

  /// Submits [op] to the worker. Completes with the worker's raw reply or
  /// throws [EngineBusyException] / [EngineWorkerException].
  Future<Object?> submit(
    String op,
    Map<String, Object?> args, {
    EngineJobPriority priority = EngineJobPriority.normal,
    bool skipIfBusy = false,
  }) {
    if (_disposed) {
      return Future.error(EngineWorkerException('$lane worker disposed'));
    }
    if (skipIfBusy && isBusy) {
      return Future.error(EngineBusyException(lane));
    }
    final notes = crashNotesLib;
    final job = _EngineJob(
      op,
      notes == null ? args : {...args, '_notes': notes, '_lane': lane},
      priority,
    );
    _enqueue(job);
    _pump();
    return job.completer.future;
  }

  /// Fails every job that has not started yet with [EngineBusyException]
  /// while letting the running job finish.
  void dropQueued({EngineJobPriority? onlyPriority}) {
    final keep = <_EngineJob>[];
    while (_queue.isNotEmpty) {
      final job = _queue.removeFirst();
      if (onlyPriority != null && job.priority != onlyPriority) {
        keep.add(job);
      } else {
        job.completer.completeError(EngineBusyException(lane));
      }
    }
    _queue.addAll(keep);
  }

  void _enqueue(_EngineJob job) {
    if (_queue.isEmpty || job.priority.index >= _queue.last.priority.index) {
      _queue.addLast(job);
      return;
    }
    final ordered = _queue.toList();
    final insertAt = ordered.indexWhere(
      (j) => j.priority.index > job.priority.index,
    );
    ordered.insert(insertAt < 0 ? ordered.length : insertAt, job);
    _queue
      ..clear()
      ..addAll(ordered);
  }

  void _pump() {
    if (_running != null || _queue.isEmpty || _disposed) return;
    final job = _queue.removeFirst();
    _running = job;
    unawaited(_execute(job));
  }

  Future<void> _execute(_EngineJob job) async {
    try {
      await _ensureStarted();
      if (_disposed) {
        throw EngineWorkerException('$lane worker disposed');
      }
      final port = _sendPort;
      if (port == null) {
        throw EngineWorkerException('$lane worker failed to start');
      }
      final id = _nextId++;
      _awaitingReply[id] = job;
      port.send(<Object?>[id, job.op, job.args]);
    } catch (e) {
      _finish(
        job,
        error: e is EngineWorkerException ? e : EngineWorkerException('$e'),
      );
    }
  }

  /// Settles [job] and immediately starts the next queued one, so the worker
  /// is never reported busy after its last job has replied.
  void _finish(_EngineJob job, {Object? result, Object? error}) {
    if (identical(_running, job)) _running = null;
    if (!job.completer.isCompleted) {
      if (error != null) {
        job.completer.completeError(error);
      } else {
        job.completer.complete(result);
      }
    }
    _pump();
  }

  Future<void> _ensureStarted() {
    if (_sendPort != null) return Future.value();
    return _starting ??= _spawn().whenComplete(() => _starting = null);
  }

  Future<void> _spawn() async {
    final reply = ReceivePort('voxbar-$lane-reply');
    final ready = Completer<SendPort>();
    reply.listen((message) {
      // Exit notification (null) shares this port, so every reply the worker
      // sent before dying is processed first.
      if (message == null) {
        _handleWorkerExit();
        return;
      }
      if (message is SendPort) {
        if (!ready.isCompleted) ready.complete(message);
        return;
      }
      if (message is List && message.length == 3) {
        final job = _awaitingReply.remove(message[0] as int);
        if (job == null) return;
        if (message[1] == true) {
          _finish(job, result: message[2]);
        } else {
          _finish(
            job,
            error: EngineWorkerException(
              message[2]?.toString() ?? 'unknown error',
            ),
          );
        }
      }
    });
    _replyPort = reply;
    final isolate = await Isolate.spawn<SendPort>(
      _engineWorkerMain,
      reply.sendPort,
      debugName: 'voxbar-$lane-engine',
      onExit: reply.sendPort,
      errorsAreFatal: false,
    );
    if (_disposed) {
      isolate.kill(priority: Isolate.immediate);
      return;
    }
    _isolate = isolate;
    final port = await ready.future;
    if (!_disposed) _sendPort = port;
  }

  void _handleWorkerExit() {
    _sendPort = null;
    _isolate = null;
    _replyPort?.close();
    _replyPort = null;
    final orphaned = _awaitingReply.values.toList();
    _awaitingReply.clear();
    for (final job in orphaned) {
      _finish(
        job,
        error: EngineWorkerException('$lane worker exited unexpectedly'),
      );
    }
  }

  /// Kills the worker isolate (after its current native call returns) and
  /// fails all outstanding jobs.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    dropQueued();
    final running = _running;
    if (running != null) {
      _finish(running, error: EngineWorkerException('$lane worker disposed'));
    }
    _isolate?.kill(priority: Isolate.immediate);
    _handleWorkerExit();
  }
}

// ---------------------------------------------------------------------------
// Worker isolate side. Everything below runs off the UI isolate.
// ---------------------------------------------------------------------------

typedef _SherpaTranscribeNative = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Float>,
  Int32,
  Int32,
  Pointer<Utf8>,
  Int32,
);
typedef _SherpaTranscribeDart = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Float>,
  int,
  int,
  Pointer<Utf8>,
  int,
);

typedef _CrispTranscribeNative = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Float>,
  Int32,
  Int32,
  Pointer<Utf8>,
  Int32,
);
typedef _CrispTranscribeDart = Pointer<Utf8> Function(
  Pointer<Utf8>,
  Pointer<Float>,
  int,
  int,
  Pointer<Utf8>,
  int,
);

typedef _FreeStringNative = Void Function(Pointer<Utf8>);
typedef _FreeStringDart = void Function(Pointer<Utf8>);
typedef _LastErrorNative = Pointer<Utf8> Function();
typedef _LastErrorDart = Pointer<Utf8> Function();
typedef _VoidNative = Void Function();
typedef _VoidDart = void Function();

typedef _SpeakerEmbedNative = Int32 Function(
  Pointer<Utf8>,
  Pointer<Float>,
  Int32,
  Pointer<Float>,
  Int32,
  Int32,
);
typedef _SpeakerEmbedDart = int Function(
  Pointer<Utf8>,
  Pointer<Float>,
  int,
  Pointer<Float>,
  int,
  int,
);
typedef _DiarOpenNative = Pointer<Void> Function(Pointer<Utf8>, Int32, Int32);
typedef _DiarOpenDart = Pointer<Void> Function(Pointer<Utf8>, int, int);
typedef _DiarIntNative = Int32 Function(Pointer<Void>);
typedef _DiarIntDart = int Function(Pointer<Void>);
typedef _DiarFeedNative = Pointer<Float> Function(
  Pointer<Void>,
  Pointer<Float>,
  Int32,
  Pointer<Int32>,
);
typedef _DiarFeedDart = Pointer<Float> Function(
  Pointer<Void>,
  Pointer<Float>,
  int,
  Pointer<Int32>,
);
typedef _DiarFlushNative = Pointer<Float> Function(
  Pointer<Void>,
  Pointer<Int32>,
);
typedef _DiarFlushDart = Pointer<Float> Function(Pointer<Void>, Pointer<Int32>);
typedef _DiarCloseNative = Void Function(Pointer<Void>);
typedef _DiarCloseDart = void Function(Pointer<Void>);

typedef _CrispOpenNative = Pointer<Void> Function(Pointer<Utf8>, Int32);
typedef _CrispOpenDart = Pointer<Void> Function(Pointer<Utf8>, int);
typedef _CrispRunNative = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Float>,
  Int32,
);
typedef _CrispRunDart = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Float>,
  int,
);
typedef _CrispRunLangNative = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Float>,
  Int32,
  Pointer<Utf8>,
);
typedef _CrispRunLangDart = Pointer<Void> Function(
  Pointer<Void>,
  Pointer<Float>,
  int,
  Pointer<Utf8>,
);
typedef _CrispCountNative = Int32 Function(Pointer<Void>);
typedef _CrispCountDart = int Function(Pointer<Void>);
typedef _CrispSegTextNative = Pointer<Utf8> Function(Pointer<Void>, Int32);
typedef _CrispSegTextDart = Pointer<Utf8> Function(Pointer<Void>, int);
typedef _CrispFreeNative = Void Function(Pointer<Void>);
typedef _CrispFreeDart = void Function(Pointer<Void>);

/// Shim library opened once per worker, with its common symbols resolved.
class _ShimHandle {
  _ShimHandle(this.lib)
    : free = lib.providesSymbol('voxbar_free_string')
          ? lib.lookupFunction<_FreeStringNative, _FreeStringDart>(
              'voxbar_free_string',
            )
          : null,
      lastError = lib.providesSymbol('voxbar_last_error')
          ? lib.lookupFunction<_LastErrorNative, _LastErrorDart>(
              'voxbar_last_error',
            )
          : null;

  final DynamicLibrary lib;
  final _FreeStringDart? free;
  final _LastErrorDart? lastError;
  final Map<String, Object> fns = {};

  T fn<T extends Function>(String symbol, T Function() resolve) =>
      fns.putIfAbsent(symbol, resolve) as T;

  /// Reads the native failure reason; must be called in the same synchronous
  /// turn as the failing call (thread-local storage in the shim).
  String? readLastError() {
    final reader = lastError;
    if (reader == null) return null;
    try {
      final ptr = reader();
      if (ptr == nullptr) return null;
      final msg = ptr.toDartString().trim();
      return msg.isEmpty ? null : msg;
    } catch (_) {
      return null;
    }
  }
}

/// What each part of VoxBar is doing in native code, kept in the speech
/// shim (`voxbar_crash_note`) so a native crash's record says what was
/// running. Any isolate can note; each part has its own slot.
class CrashNotes {
  CrashNotes._();

  static const int ui = 0;
  static const int pipeline = 1;
  static const int asr = 2;
  static const int speaker = 3;
  static const int decode = 4;

  static final Map<String, void Function(int, Pointer<Utf8>)?> _note = {};

  /// Notes [text] for [slot] in the shim at [shimPath] (empty: done).
  static void note(String? shimPath, int slot, String text) {
    if (shimPath == null || shimPath.isEmpty) return;
    final fn = _note.putIfAbsent(shimPath, () {
      try {
        preloadShimDependencies(shimPath);
        final lib = DynamicLibrary.open(shimPath);
        if (!lib.providesSymbol('voxbar_crash_note')) return null;
        return lib.lookupFunction<
          Void Function(Int32, Pointer<Utf8>),
          void Function(int, Pointer<Utf8>)
        >('voxbar_crash_note');
      } catch (_) {
        return null;
      }
    });
    if (fn == null) return;
    final ptr = text.toNativeUtf8();
    try {
      fn(slot, ptr);
    } finally {
      malloc.free(ptr);
    }
  }
}

final Map<String, _ShimHandle> _workerLibs = {};

/// Runs model work on Apple platforms at the utility quality of service,
/// which the system schedules for energy (efficiency cores, lower clocks):
/// for work that keeps up with a recording rather than racing to finish
/// (`voxbar_efficient_begin` in the shims). Does nothing elsewhere.
class EfficientThread {
  EfficientThread._();

  static final Map<String, (int Function(), void Function(int))?> _fns = {};

  /// Runs [work] efficiently with the shim at [shimPath].
  static T run<T>(String? shimPath, T Function() work) {
    final fns = shimPath == null || !(Platform.isIOS || Platform.isMacOS)
        ? null
        : _fns.putIfAbsent(shimPath, () {
            try {
              final lib = shimPath == 'process-static-link'
                  ? DynamicLibrary.process()
                  : DynamicLibrary.open(shimPath);
              if (!lib.providesSymbol('voxbar_efficient_begin')) return null;
              return (
                lib.lookupFunction<Int32 Function(), int Function()>(
                  'voxbar_efficient_begin',
                ),
                lib.lookupFunction<Void Function(Int32), void Function(int)>(
                  'voxbar_efficient_end',
                ),
              );
            } catch (_) {
              return null;
            }
          });
    if (fns == null) return work();
    final saved = fns.$1();
    try {
      return work();
    } finally {
      fns.$2(saved);
    }
  }
}

_ShimHandle _openShim(String path) => _workerLibs.putIfAbsent(path, () {
  if (path == 'process-static-link') {
    return _ShimHandle(DynamicLibrary.process());
  }
  preloadShimDependencies(path);
  return _ShimHandle(DynamicLibrary.open(path));
});

/// The speech runtimes each Windows shim imports, dependencies first.
const _windowsShimDependencies = [
  'onnxruntime.dll',
  'sherpa-onnx-c-api.dll',
  'ggml-base.dll',
  'ggml-cpu.dll',
  'ggml.dll',
  'crispasr.dll',
];

final Set<String> _preloadedDirs = {};

/// Windows looks for a DLL's imports next to the program, then in System32,
/// not next to the DLL. Windows 11 ships an older onnxruntime.dll in
/// System32, which sherpa-onnx can't use and crashes on. Loading the
/// runtimes that sit beside the shim first, by full path, makes the shim's
/// imports bind to them (Windows reuses a loaded DLL of the same name).
void preloadShimDependencies(String shimPath) {
  if (!Platform.isWindows) return;
  final sep = shimPath.lastIndexOf(RegExp(r'[\\/]'));
  if (sep < 0) return;
  final dir = shimPath.substring(0, sep);
  if (!_preloadedDirs.add(dir.toLowerCase())) return;
  for (final name in _windowsShimDependencies) {
    final path = '$dir\\$name';
    if (!File(path).existsSync()) continue;
    try {
      DynamicLibrary.open(path);
    } catch (_) {
      // The shim's own load reports what is missing.
    }
  }
}

void _engineWorkerMain(SendPort replyTo) {
  final inbox = ReceivePort('voxbar-engine-inbox');
  replyTo.send(inbox.sendPort);
  inbox.listen((message) {
    final msg = message as List;
    final id = msg[0] as int;
    final op = msg[1] as String;
    final args = (msg[2] as Map).cast<String, Object?>();
    final notes = args['_notes'] as String?;
    final slot = args['_lane'] == 'speaker'
        ? CrashNotes.speaker
        : CrashNotes.asr;
    CrashNotes.note(notes, slot, _describe(op, args));
    try {
      final efficient = args['efficient'] == true;
      final lib = (args['lib'] as String?) ?? _diarizers[args['id']]?.$1;
      replyTo.send(<Object?>[
        id,
        true,
        efficient
            ? EfficientThread.run(lib, () => _dispatch(op, args))
            : _dispatch(op, args),
      ]);
    } catch (e) {
      replyTo.send(<Object?>[id, false, '$op: $e']);
    } finally {
      CrashNotes.note(notes, slot, '');
    }
  });
}

/// What [op] is doing, for the crash notes: the model file and the audio.
String _describe(String op, Map<String, Object?> args) {
  final model = (args['model'] as String?) ?? '';
  final name = model.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty);
  final samples = args['sampleCount'] as int?;
  final rate = (args['sampleRate'] as int?) ?? 16000;
  return [
    '${args['_lane'] ?? 'engine'}: $op',
    if (name.isNotEmpty) name.last,
    if (samples != null) '${(samples / rate).toStringAsFixed(1)} s',
  ].join(' ');
}

Map<String, Object?> _dispatch(String op, Map<String, Object?> args) {
  switch (op) {
    case 'sherpa':
      return _runSherpa(args);
    case 'crispShim':
      return _runCrispShim(args);
    case 'crispDirect':
      return _runCrispDirect(args);
    case 'release':
      return _runRelease(args);
    case 'crispHotwords':
      return _runCrispHotwords(args);
    case 'speakerEmbed':
      return _runSpeakerEmbed(args);
    case 'diarOpen':
      return _runDiarOpen(args);
    case 'diarFeed':
      return _runDiarFeed(args, flush: false);
    case 'diarFlush':
      return _runDiarFeed(args, flush: true);
    case 'diarClose':
      return _runDiarClose(args);
    case 'ping':
      return {'ok': true};
  }
  throw UnsupportedError('unknown engine op "$op"');
}

Int16List _materializePcm(Map<String, Object?> args) {
  final transfer = args['pcm'] as TransferableTypedData;
  final count = args['sampleCount'] as int;
  return transfer.materialize().asInt16List(0, count);
}

/// Converts PCM16 to float32 in native memory, linearly resampling to
/// [targetRate] when the source rate differs. Caller frees the buffer.
(Pointer<Float>, int) _toNativeFloat(
  Int16List pcm16,
  int sourceRate, {
  int? targetRate,
}) {
  final n = pcm16.length;
  if (targetRate == null || sourceRate == targetRate || sourceRate <= 0) {
    final buf = calloc<Float>(n);
    final view = buf.asTypedList(n);
    for (var i = 0; i < n; i++) {
      view[i] = pcm16[i] / 32768.0;
    }
    return (buf, n);
  }
  final outCount = ((n * targetRate) / sourceRate).round().clamp(1, 1 << 30);
  final buf = calloc<Float>(outCount);
  final view = buf.asTypedList(outCount);
  final ratio = sourceRate / targetRate;
  for (var i = 0; i < outCount; i++) {
    final pos = i * ratio;
    final idx = pos.floor().clamp(0, n - 1);
    final next = (idx + 1).clamp(0, n - 1);
    final frac = pos - idx;
    view[i] = (pcm16[idx] * (1.0 - frac) + pcm16[next] * frac) / 32768.0;
  }
  return (buf, outCount);
}

Map<String, Object?> _textResult(
  _ShimHandle shim,
  Pointer<Utf8> out,
  Stopwatch sw,
  String failureStage,
) {
  if (out == nullptr) {
    return {
      'ok': false,
      'error': shim.readLastError() ?? '$failureStage returned no result',
      'latencyMs': sw.elapsedMilliseconds,
    };
  }
  try {
    return {
      'ok': true,
      'text': out.toDartString().trim(),
      'latencyMs': sw.elapsedMilliseconds,
    };
  } finally {
    shim.free?.call(out);
  }
}

Map<String, Object?> _runSherpa(Map<String, Object?> args) {
  final sw = Stopwatch()..start();
  final shim = _openShim(args['lib'] as String);
  final transcribe = shim.fn<_SherpaTranscribeDart>(
    'voxbar_sherpa_transcribe_pcm16',
    () =>
        shim.lib.lookupFunction<_SherpaTranscribeNative, _SherpaTranscribeDart>(
          'voxbar_sherpa_transcribe_pcm16',
        ),
  );
  final pcm = _materializePcm(args);
  final sampleRate = args['sampleRate'] as int;
  final (buf, count) = _toNativeFloat(pcm, sampleRate);
  final modelPtr = (args['model'] as String).toNativeUtf8();
  final langPtr = (args['language'] as String).toNativeUtf8();
  final threads = (args['threads'] as int?) ?? 0;
  try {
    final out = transcribe(modelPtr, buf, count, sampleRate, langPtr, threads);
    return _textResult(shim, out, sw, 'sherpa-onnx');
  } finally {
    calloc.free(modelPtr);
    calloc.free(langPtr);
    calloc.free(buf);
  }
}

Map<String, Object?> _runCrispShim(Map<String, Object?> args) {
  final sw = Stopwatch()..start();
  final shim = _openShim(args['lib'] as String);
  final transcribe = shim.fn<_CrispTranscribeDart>(
    'voxbar_crispasr_transcribe_pcm16',
    () => shim.lib.lookupFunction<_CrispTranscribeNative, _CrispTranscribeDart>(
      'voxbar_crispasr_transcribe_pcm16',
    ),
  );
  final pcm = _materializePcm(args);
  final sampleRate = args['sampleRate'] as int;
  final (buf, count) = _toNativeFloat(pcm, sampleRate);
  final lang = args['language'] as String;
  final modelPtr = (args['model'] as String).toNativeUtf8();
  final langPtr = (lang.isEmpty ? 'auto' : lang).toNativeUtf8();
  try {
    final out = transcribe(
      modelPtr,
      buf,
      count,
      sampleRate,
      langPtr,
      args['threads'] as int,
    );
    return _textResult(shim, out, sw, 'crispasr');
  } finally {
    calloc.free(modelPtr);
    calloc.free(langPtr);
    calloc.free(buf);
  }
}

Map<String, Object?> _runCrispDirect(Map<String, Object?> args) {
  final sw = Stopwatch()..start();
  final handle = _openShim(args['lib'] as String);
  final lib = handle.lib;
  final open = handle.fn<_CrispOpenDart>(
    'crispasr_session_open',
    () => lib.lookupFunction<_CrispOpenNative, _CrispOpenDart>(
      'crispasr_session_open',
    ),
  );
  final run = handle.fn<_CrispRunDart>(
    'crispasr_session_transcribe',
    () => lib.lookupFunction<_CrispRunNative, _CrispRunDart>(
      'crispasr_session_transcribe',
    ),
  );
  final runLang = lib.providesSymbol('crispasr_session_transcribe_lang')
      ? handle.fn<_CrispRunLangDart>(
          'crispasr_session_transcribe_lang',
          () => lib.lookupFunction<_CrispRunLangNative, _CrispRunLangDart>(
            'crispasr_session_transcribe_lang',
          ),
        )
      : null;
  final count = handle.fn<_CrispCountDart>(
    'crispasr_session_result_n_segments',
    () => lib.lookupFunction<_CrispCountNative, _CrispCountDart>(
      'crispasr_session_result_n_segments',
    ),
  );
  final segText = handle.fn<_CrispSegTextDart>(
    'crispasr_session_result_segment_text',
    () => lib.lookupFunction<_CrispSegTextNative, _CrispSegTextDart>(
      'crispasr_session_result_segment_text',
    ),
  );
  final freeResult = handle.fn<_CrispFreeDart>(
    'crispasr_session_result_free',
    () => lib.lookupFunction<_CrispFreeNative, _CrispFreeDart>(
      'crispasr_session_result_free',
    ),
  );
  final close = handle.fn<_CrispFreeDart>(
    'crispasr_session_close',
    () => lib.lookupFunction<_CrispFreeNative, _CrispFreeDart>(
      'crispasr_session_close',
    ),
  );

  final pcm = _materializePcm(args);
  final (buf, n) = _toNativeFloat(
    pcm,
    args['sampleRate'] as int,
    targetRate: 16000,
  );
  final lang = args['language'] as String;
  final modelPtr = (args['model'] as String).toNativeUtf8();
  Pointer<Utf8>? langPtr;
  try {
    final session = open(modelPtr, args['threads'] as int);
    if (session == nullptr) {
      return {
        'ok': false,
        'error': 'crispasr_session_open failed for ${args['model']}',
        'latencyMs': sw.elapsedMilliseconds,
      };
    }
    try {
      Pointer<Void> result;
      if (lang.isNotEmpty && runLang != null) {
        langPtr = lang.toNativeUtf8();
        result = runLang(session, buf, n, langPtr);
      } else {
        result = run(session, buf, n);
      }
      if (result == nullptr) {
        return {
          'ok': false,
          'error': 'crispasr_session_transcribe returned no result',
          'latencyMs': sw.elapsedMilliseconds,
        };
      }
      try {
        final text = StringBuffer();
        final segments = count(result);
        for (var i = 0; i < segments; i++) {
          final ptr = segText(result, i);
          if (ptr == nullptr) continue;
          final piece = ptr.toDartString();
          if (piece.isEmpty) continue;
          if (text.isNotEmpty &&
              !text.toString().endsWith(' ') &&
              !piece.startsWith(' ')) {
            text.write(' ');
          }
          text.write(piece);
        }
        return {
          'ok': true,
          'text': text.toString().trim(),
          'latencyMs': sw.elapsedMilliseconds,
        };
      } finally {
        freeResult(result);
      }
    } finally {
      close(session);
    }
  } finally {
    calloc.free(modelPtr);
    if (langPtr != null) calloc.free(langPtr);
    calloc.free(buf);
  }
}

Map<String, Object?> _runCrispHotwords(Map<String, Object?> args) {
  final shim = _openShim(args['lib'] as String);
  if (!shim.lib.providesSymbol('voxbar_crispasr_set_hotwords')) {
    return {'ok': false, 'error': 'hotwords not supported by this shim'};
  }
  final set = shim.fn<int Function(Pointer<Utf8>, double)>(
    'voxbar_crispasr_set_hotwords',
    () =>
        shim.lib.lookupFunction<
          Int32 Function(Pointer<Utf8>, Float),
          int Function(Pointer<Utf8>, double)
        >('voxbar_crispasr_set_hotwords'),
  );
  final words = (args['hotwords'] as String).toNativeUtf8();
  try {
    return {'ok': set(words, (args['boost'] as num).toDouble()) == 0};
  } finally {
    calloc.free(words);
  }
}

Map<String, Object?> _runRelease(Map<String, Object?> args) {
  var released = false;
  for (final path in (args['libs'] as List).cast<String>()) {
    final shim = _workerLibs[path];
    if (shim == null ||
        !shim.lib.providesSymbol('voxbar_release_cached_models')) {
      continue;
    }
    shim.fn<_VoidDart>(
      'voxbar_release_cached_models',
      () => shim.lib.lookupFunction<_VoidNative, _VoidDart>(
        'voxbar_release_cached_models',
      ),
    )();
    if (shim.lib.providesSymbol('voxbar_speaker_release')) {
      shim.fn<_VoidDart>(
        'voxbar_speaker_release',
        () => shim.lib.lookupFunction<_VoidNative, _VoidDart>(
          'voxbar_speaker_release',
        ),
      )();
    }
    released = true;
  }
  return {'ok': released};
}

// ---- Speaker embeddings and diarization ("speaker" lane) ----

/// Diarizer handles opened on this worker, by stream id.
final Map<int, (String, Pointer<Void>)> _diarizers = {};
int _nextDiarizerId = 1;

Float32List _materializeFloats(Map<String, Object?> args) {
  final transfer = args['pcm'] as TransferableTypedData;
  return transfer.materialize().asFloat32List();
}

Map<String, Object?> _runSpeakerEmbed(Map<String, Object?> args) {
  final shim = _openShim(args['lib'] as String);
  final embed = shim.fn<_SpeakerEmbedDart>(
    'voxbar_speaker_embed',
    () => shim.lib.lookupFunction<_SpeakerEmbedNative, _SpeakerEmbedDart>(
      'voxbar_speaker_embed',
    ),
  );
  final pcm = _materializeFloats(args);
  final model = (args['model'] as String).toNativeUtf8();
  final buf = calloc<Float>(pcm.length);
  final out = calloc<Float>(1024);
  try {
    buf.asTypedList(pcm.length).setAll(0, pcm);
    final dim = embed(
      model,
      buf,
      pcm.length,
      out,
      1024,
      args['threads'] as int,
    );
    if (dim <= 0) {
      return {
        'ok': false,
        'error': shim.readLastError() ?? 'speaker embedding failed',
      };
    }
    return {
      'ok': true,
      'embedding': Float32List.fromList(out.asTypedList(dim.clamp(0, 1024))),
    };
  } finally {
    calloc.free(model);
    calloc.free(buf);
    calloc.free(out);
  }
}

Map<String, Object?> _runDiarOpen(Map<String, Object?> args) {
  final libPath = args['lib'] as String;
  final shim = _openShim(libPath);
  final open = shim.fn<_DiarOpenDart>(
    'voxbar_diar_open',
    () => shim.lib.lookupFunction<_DiarOpenNative, _DiarOpenDart>(
      'voxbar_diar_open',
    ),
  );
  final speakers = shim.fn<_DiarIntDart>(
    'voxbar_diar_num_speakers',
    () => shim.lib.lookupFunction<_DiarIntNative, _DiarIntDart>(
      'voxbar_diar_num_speakers',
    ),
  );
  final path = (args['model'] as String).toNativeUtf8();
  try {
    final handle = open(
      path,
      args['threads'] as int,
      (args['chunkFrames'] as int?) ?? 0,
    );
    if (handle == nullptr) {
      return {
        'ok': false,
        'error': shim.readLastError() ?? 'diarizer failed to load',
      };
    }
    final id = _nextDiarizerId++;
    _diarizers[id] = (libPath, handle);
    return {'ok': true, 'id': id, 'speakers': speakers(handle)};
  } finally {
    calloc.free(path);
  }
}

Map<String, Object?> _runDiarFeed(
  Map<String, Object?> args, {
  required bool flush,
}) {
  final entry = _diarizers[args['id'] as int];
  if (entry == null) return {'ok': false, 'error': 'diarizer stream closed'};
  final (libPath, handle) = entry;
  final shim = _openShim(libPath);
  final frames = calloc<Int32>();
  Pointer<Float> out;
  try {
    if (flush) {
      out = shim.fn<_DiarFlushDart>(
        'voxbar_diar_flush',
        () => shim.lib.lookupFunction<_DiarFlushNative, _DiarFlushDart>(
          'voxbar_diar_flush',
        ),
      )(handle, frames);
    } else {
      final pcm = _materializeFloats(args);
      final buf = calloc<Float>(pcm.length);
      try {
        buf.asTypedList(pcm.length).setAll(0, pcm);
        out = shim.fn<_DiarFeedDart>(
          'voxbar_diar_feed',
          () => shim.lib.lookupFunction<_DiarFeedNative, _DiarFeedDart>(
            'voxbar_diar_feed',
          ),
        )(handle, buf, pcm.length, frames);
      } finally {
        calloc.free(buf);
      }
    }
    final count = frames.value;
    if (count < 0) {
      return {
        'ok': false,
        'error': shim.readLastError() ?? 'diarization failed',
      };
    }
    if (out == nullptr) return {'ok': true, 'frames': Float32List(0)};
    final speakers = args['speakers'] as int;
    final probs = Float32List.fromList(out.asTypedList(count * speakers));
    shim.free?.call(out.cast());
    return {'ok': true, 'frames': probs};
  } finally {
    calloc.free(frames);
  }
}

Map<String, Object?> _runDiarClose(Map<String, Object?> args) {
  final entry = _diarizers.remove(args['id'] as int);
  if (entry == null) return {'ok': true};
  final (libPath, handle) = entry;
  final shim = _openShim(libPath);
  shim.fn<_DiarCloseDart>(
    'voxbar_diar_close',
    () => shim.lib.lookupFunction<_DiarCloseNative, _DiarCloseDart>(
      'voxbar_diar_close',
    ),
  )(handle);
  return {'ok': true};
}
