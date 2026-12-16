import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'diagnostics_service.dart';
import 'native_engine_worker.dart';

export 'native_engine_worker.dart' show EngineBusyException, EngineJobPriority;

typedef _VoxBarShimCapabilitiesNative = Int32 Function();
typedef _VoxBarShimCapabilitiesDart = int Function();

class FfiTranscriptionOutput {
  const FfiTranscriptionOutput({
    required this.text,
    required this.engine,
    required this.latencyMs,
    this.language = 'auto',
  });

  final String text;
  final String engine;
  final int latencyMs;
  final String language;
}

class FfiEngineAvailability {
  const FfiEngineAvailability({
    required this.engineName,
    required this.libraryLoaded,
    required this.libraryPath,
    required this.verifiedSymbols,
    required this.platform,
    required this.message,
    this.lastError,
  });

  final String engineName;
  final bool libraryLoaded;
  final String? libraryPath;
  final List<String> verifiedSymbols;
  final String platform;
  final String message;
  final String? lastError;
}

class NativeFfiStatusSnapshot {
  const NativeFfiStatusSnapshot({
    required this.crispAsr,
    required this.sherpaOnnx,
    required this.checkedAt,
    this.voxbarSherpaShim,
    this.voxbarCrispAsrShim,
    this.capabilitiesMask = 0,
    this.isSherpaFfiReady = false,
    this.isCrispAsrFfiReady = false,
  });

  final FfiEngineAvailability crispAsr;
  final FfiEngineAvailability sherpaOnnx;
  final FfiEngineAvailability? voxbarSherpaShim;
  final FfiEngineAvailability? voxbarCrispAsrShim;
  final int capabilitiesMask;
  final bool isSherpaFfiReady;
  final bool isCrispAsrFfiReady;
  final DateTime checkedAt;

  List<FfiEngineAvailability> get all => [
    ?voxbarSherpaShim,
    ?voxbarCrispAsrShim,
    crispAsr,
    sherpaOnnx,
  ];
}

/// In-process Dart FFI binding, discovery, and execution layer for the
/// on-device speech runtimes on mobile (Android `.so` / iOS `.dylib`) and
/// desktop (`libvoxbar_crispasr`, `libvoxbar_sherpa`, plus standalone
/// `libcrispasr` and `libsherpa-onnx-c-api`).
///
/// Supports both:
/// 1. The 2 ABI-stable isolated C shims built from `native/voxbar_ffi_shim.c`:
///    `voxbar_crispasr` (CrispASR) and `voxbar_sherpa` (sherpa-onnx), so
///    upstream struct layout updates never break Dart FFI across platforms.
/// 2. Direct symbol probing & invocation against standalone `libcrispasr`
///    and `libsherpa-onnx-c-api` shared libraries.
class NativeFfiEngineService {
  NativeFfiEngineService({
    this.additionalSearchPaths = const [],
    this.diagnostics,
  }) {
    preferPassiveOpenMpWait();
  }

  /// Lets the speech engine's OpenMP threads sleep between steps instead of
  /// spinning, unless the environment already chooses: when other apps
  /// compete for the CPU (a call, say), spinning threads wait on each other
  /// and burn it — measured under load with Cohere on Linux, about 70% less
  /// CPU and text no later. Must run before the engine library loads (its
  /// OpenMP runtime reads the setting once); Linux and macOS (libgomp).
  static void preferPassiveOpenMpWait() {
    if (_openMpWaitSet || !(Platform.isLinux || Platform.isMacOS)) return;
    _openMpWaitSet = true;
    if (Platform.environment.containsKey('OMP_WAIT_POLICY')) return;
    try {
      final setenv = DynamicLibrary.process()
          .lookupFunction<
            Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32),
            int Function(Pointer<Utf8>, Pointer<Utf8>, int)
          >('setenv');
      final name = 'OMP_WAIT_POLICY'.toNativeUtf8();
      final value = 'PASSIVE'.toNativeUtf8();
      setenv(name, value, 0);
      malloc.free(name);
      malloc.free(value);
    } catch (_) {
      // Spinning stays: correct, just costlier under load.
    }
  }

  static bool _openMpWaitSet = false;

  final DiagnosticsService? diagnostics;

  static const String crispAsrEngineKey =
      'CrispASR (In-Process Cohere/Multi-ASR)';
  static const String voxbarSherpaKey = 'voxbar_sherpa';
  static const String voxbarCrispAsrKey = 'voxbar_crispasr';

  // Bit 0 was Whisper (removed).
  static const int capSherpa = 1 << 1;
  // Bit 2 was llama.cpp (removed: AI runs on VoxBar Cloud).
  static const int capCrispAsr = 1 << 3;

  final List<String> additionalSearchPaths;
  final Map<String, DynamicLibrary> _loadedLibs = {};
  final Map<String, String> _loadedLibPaths = {};
  final Map<String, Set<String>> _verifiedSymbols = {};
  final Map<String, int> _shimCapabilities = {};
  Future<NativeFfiStatusSnapshot>? _probeInFlight;

  NativeFfiStatusSnapshot? _lastSnapshot;
  NativeFfiStatusSnapshot? get lastSnapshot => _lastSnapshot;

  int _capsFor(String key) => _shimCapabilities[key] ?? 0;

  int get _combinedShimCaps =>
      _capsFor(voxbarSherpaKey) | _capsFor(voxbarCrispAsrKey);

  bool get isCrispAsrFfiReady =>
      (_combinedShimCaps & capCrispAsr) != 0 ||
      (_hasSymbol(crispAsrEngineKey, 'crispasr_session_open') &&
          _hasSymbol(crispAsrEngineKey, 'crispasr_session_transcribe') &&
          _hasSymbol(crispAsrEngineKey, 'crispasr_session_result_n_segments') &&
          _hasSymbol(
            crispAsrEngineKey,
            'crispasr_session_result_segment_text',
          ) &&
          _hasSymbol(crispAsrEngineKey, 'crispasr_session_result_free') &&
          _hasSymbol(crispAsrEngineKey, 'crispasr_session_close'));

  bool get isSherpaFfiReady =>
      (_combinedShimCaps & capSherpa) != 0 ||
      _hasSymbol(
        'sherpa-onnx (In-Process ASR)',
        'SherpaOnnxDecodeOfflineStream',
      );

  bool _hasSymbol(String engineKey, String symbol) {
    final cached = _verifiedSymbols[engineKey];
    if (cached != null && cached.contains(symbol)) return true;
    final lib = _loadedLibs[engineKey];
    if (lib == null) return false;
    try {
      return lib.providesSymbol(symbol);
    } catch (_) {
      return false;
    }
  }

  /// Resolves the loaded shim library path that advertises [capabilityBit]
  /// and exports [requiredSymbol]. Prefers [preferredKeys] in order.
  String? _resolveShimPathForCapability(
    int capabilityBit,
    String requiredSymbol, {
    required List<String> preferredKeys,
  }) {
    for (final key in preferredKeys) {
      final path = _loadedLibPaths[key];
      if (path == null) continue;
      if ((_capsFor(key) & capabilityBit) == 0) continue;
      if (_hasSymbol(key, requiredSymbol) &&
          _hasSymbol(key, 'voxbar_free_string')) {
        return path;
      }
    }
    return null;
  }

  static Future<
    (
      NativeFfiStatusSnapshot,
      Map<String, String>,
      Map<String, Set<String>>,
      Map<String, int>,
    )
  >
  _spawnProbeAllEngines(
    List<String> additionalSearchPaths,
    String? modelsDirectory,
  ) {
    return Isolate.run(
      () => _probeAllEnginesInIsolate(
        additionalSearchPaths: additionalSearchPaths,
        modelsDirectory: modelsDirectory,
      ),
    );
  }

  /// Probes all native FFI shims and standalone libraries on a background Dart
  /// isolate so `DynamicLibrary.open` / Windows `DllMain` / loader lock never
  /// stall the Flutter UI thread during startup or activation.
  Future<NativeFfiStatusSnapshot> probeAllEnginesAsync({
    String? modelsDirectory,
  }) {
    final inflight = _probeInFlight;
    if (inflight != null) return inflight;
    final searchPathsCopy = List<String>.from(additionalSearchPaths);
    final future = _spawnProbeAllEngines(searchPathsCopy, modelsDirectory)
        .then((result) {
          _loadedLibs.clear();
          _loadedLibPaths
            ..clear()
            ..addAll(result.$2);
          _verifiedSymbols
            ..clear()
            ..addAll(result.$3);
          _shimCapabilities
            ..clear()
            ..addAll(result.$4);
          _lastSnapshot = result.$1;
          _reportProbeDiagnostics(result.$1);
          return result.$1;
        })
        .whenComplete(() {
          _probeInFlight = null;
        });
    _probeInFlight = future;
    return future;
  }

  void _reportProbeDiagnostics(NativeFfiStatusSnapshot snap) {
    final diag = diagnostics;
    if (diag == null) return;
    final ready = <String>[
      if (snap.isSherpaFfiReady) 'sherpa',
      if (snap.isCrispAsrFfiReady) 'crispasr',
    ];
    final summary = ready.isEmpty
        ? 'No in-process FFI engines ready (caps=0x${snap.capabilitiesMask.toRadixString(16)})'
        : 'Ready: ${ready.join(', ')} (caps=0x${snap.capabilitiesMask.toRadixString(16)})';
    final errors = <String, String>{};
    for (final engine in snap.all) {
      if (!engine.libraryLoaded && engine.lastError != null) {
        errors[engine.engineName] = engine.lastError!;
      }
    }
    diag.updateTelemetry(
      (cur) => cur.copyWith(ffiSummary: summary, ffiErrors: errors),
    );
    diag.info(
      'ffi',
      summary,
      data: {
        'sherpaReady': snap.isSherpaFfiReady,
        'crispAsrReady': snap.isCrispAsrFfiReady,
        'capabilitiesMask': '0x${snap.capabilitiesMask.toRadixString(16)}',
        'errorCount': errors.length,
      },
    );
    for (final entry in errors.entries) {
      diag.warn(
        'ffi',
        'Native library load error for ${entry.key}: ${entry.value}',
      );
    }
  }

  /// Probes the 2 ABI-stable isolated shims (`voxbar_sherpa` for Sherpa-ONNX
  /// ASR and `voxbar_crispasr` for CrispASR GGUF) plus standalone
  /// `libcrispasr` and `sherpa-onnx`, verifying real runtime capability bits
  /// (`voxbar_shim_capabilities`).
  NativeFfiStatusSnapshot probeAllEngines({String? modelsDirectory}) {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final searchDirs = <String>[
      ...additionalSearchPaths,
      if (modelsDirectory != null && modelsDirectory.isNotEmpty) ...[
        modelsDirectory,
        p.join(modelsDirectory, 'runtimes'),
        p.join(modelsDirectory, 'lib'),
      ],
      exeDir,
      p.join(exeDir, 'lib'),
      p.join(exeDir, 'lib', 'crispasr'),
      if (Platform.isIOS) p.join(exeDir, 'Frameworks'),
      if (Platform.isMacOS) p.normalize(p.join(exeDir, '..', 'Frameworks')),
    ];

    final sherpaShimRaw = _probeLibrary(
      engineKey: voxbarSherpaKey,
      engineName: 'VoxBar Sherpa-ONNX ASR Shim (voxbar_sherpa)',
      candidateNames: _platformLibraryNames('voxbar_sherpa'),
      requiredSymbols: const ['voxbar_free_string', 'voxbar_shim_capabilities'],
      optionalSymbols: const [
        'voxbar_release_cached_models',
        'voxbar_sherpa_transcribe_pcm16',
        'voxbar_vad_open',
        'voxbar_speaker_embed',
        'voxbar_diar_open',
      ],
      searchDirs: searchDirs,
      allowProcessFallback: false,
    );
    final sherpaCaps = _queryShimCapabilitiesForKey(voxbarSherpaKey);
    _shimCapabilities[voxbarSherpaKey] = sherpaCaps;
    final sherpaShim = FfiEngineAvailability(
      engineName: sherpaShimRaw.engineName,
      libraryLoaded: sherpaShimRaw.libraryLoaded && sherpaCaps != 0,
      libraryPath: sherpaShimRaw.libraryPath,
      verifiedSymbols: sherpaShimRaw.verifiedSymbols,
      platform: sherpaShimRaw.platform,
      lastError: sherpaShimRaw.lastError,
      message: !sherpaShimRaw.libraryLoaded
          ? sherpaShimRaw.message
          : sherpaCaps == 0
          ? 'Loaded ${sherpaShimRaw.libraryPath}, but voxbar_shim_capabilities() == 0 (stub build without compiled sherpa-onnx backend).'
          : 'In-process Sherpa-ONNX ASR FFI ready (${sherpaShimRaw.libraryPath}, capabilities=0x${sherpaCaps.toRadixString(16)}).',
    );

    final crispShimRaw = _probeLibrary(
      engineKey: voxbarCrispAsrKey,
      engineName: 'VoxBar CrispASR Shim (voxbar_crispasr)',
      candidateNames: _platformLibraryNames('voxbar_crispasr'),
      requiredSymbols: const ['voxbar_free_string', 'voxbar_shim_capabilities'],
      optionalSymbols: const [
        'voxbar_release_cached_models',
        'voxbar_crispasr_transcribe_pcm16',
        'voxbar_crispasr_set_hotwords',
      ],
      searchDirs: searchDirs,
      allowProcessFallback: false,
    );
    final crispCaps = _queryShimCapabilitiesForKey(voxbarCrispAsrKey);
    _shimCapabilities[voxbarCrispAsrKey] = crispCaps;
    final crispShim = FfiEngineAvailability(
      engineName: crispShimRaw.engineName,
      libraryLoaded: crispShimRaw.libraryLoaded && crispCaps != 0,
      libraryPath: crispShimRaw.libraryPath,
      verifiedSymbols: crispShimRaw.verifiedSymbols,
      platform: crispShimRaw.platform,
      lastError: crispShimRaw.lastError,
      message: !crispShimRaw.libraryLoaded
          ? crispShimRaw.message
          : crispCaps == 0
          ? 'Loaded ${crispShimRaw.libraryPath}, but voxbar_shim_capabilities() == 0 (stub build without compiled CrispASR backend).'
          : 'In-process CrispASR FFI ready (${crispShimRaw.libraryPath}, capabilities=0x${crispCaps.toRadixString(16)}).',
    );

    final crispAsr = _probeLibrary(
      engineKey: crispAsrEngineKey,
      engineName: crispAsrEngineKey,
      candidateNames: _platformLibraryNames('crispasr'),
      requiredSymbols: const [
        'crispasr_session_open',
        'crispasr_session_transcribe',
        'crispasr_session_result_n_segments',
        'crispasr_session_result_segment_text',
        'crispasr_session_result_free',
        'crispasr_session_close',
      ],
      optionalSymbols: const [
        'crispasr_session_transcribe_lang',
        'crispasr_detect_backend_from_gguf',
        'crispasr_c_api_version',
      ],
      searchDirs: searchDirs,
    );

    final sherpa = _probeLibrary(
      engineKey: 'sherpa-onnx (In-Process ASR)',
      engineName: 'sherpa-onnx (In-Process ASR)',
      candidateNames: _platformLibraryNames('sherpa-onnx-c-api'),
      requiredSymbols: const [
        'SherpaOnnxCreateOfflineRecognizer',
        'SherpaOnnxDecodeOfflineStream',
      ],
      optionalSymbols: const [
        'SherpaOnnxCreateOfflineStream',
        'SherpaOnnxAcceptWaveformOffline',
        'SherpaOnnxGetOfflineStreamResult',
        'SherpaOnnxDestroyOfflineRecognizer',
      ],
      searchDirs: searchDirs,
    );

    final combinedCaps = sherpaCaps | crispCaps;
    final snap = NativeFfiStatusSnapshot(
      voxbarSherpaShim: sherpaShim,
      voxbarCrispAsrShim: crispShim,
      crispAsr: crispAsr,
      sherpaOnnx: sherpa,
      capabilitiesMask: combinedCaps,
      isSherpaFfiReady: isSherpaFfiReady,
      isCrispAsrFfiReady: isCrispAsrFfiReady,
      checkedAt: DateTime.now(),
    );
    _lastSnapshot = snap;
    _reportProbeDiagnostics(snap);
    return snap;
  }

  /// Background isolate for ASR shims (sherpa-onnx / CrispASR).
  NativeEngineWorker get _asrWorker =>
      _asrWorkerInstance ??= NativeEngineWorker('asr')
        ..crashNotesLib = _crashNotesLib;
  NativeEngineWorker? _asrWorkerInstance;

  /// Speaker embeddings and streaming diarization, so long diarization steps
  /// never delay transcription.
  NativeEngineWorker get _speakerWorker =>
      _speakerWorkerInstance ??= NativeEngineWorker('speaker')
        ..crashNotesLib = _crashNotesLib;
  NativeEngineWorker? _speakerWorkerInstance;

  /// The speech shim keeping the crash notes, once the guard is installed.
  String? _crashNotesLib;

  /// Has the speech shim record native crashes in [path] (read on the next
  /// launch: [CrashReporter.takeNativeCrash]); false without a shim that
  /// can.
  bool installCrashGuard(String path) {
    final shim = _speechShimPath;
    if (shim == null) return false;
    try {
      final lib = DynamicLibrary.open(shim);
      if (!lib.providesSymbol('voxbar_crash_guard_install')) return false;
      final install = lib
          .lookupFunction<
            Int32 Function(Pointer<Utf8>),
            int Function(Pointer<Utf8>)
          >('voxbar_crash_guard_install');
      final ptr = path.toNativeUtf8();
      try {
        if (install(ptr) != 1) return false;
      } finally {
        malloc.free(ptr);
      }
    } catch (_) {
      return false;
    }
    _crashNotesLib = shim;
    _asrWorkerInstance?.crashNotesLib = shim;
    _speakerWorkerInstance?.crashNotesLib = shim;
    return true;
  }

  final Map<String, String> _lastEngineErrors = {};

  /// Most recent native failure reason per engine (`crispasr`, `sherpa`),
  /// as reported by `voxbar_last_error()`.
  Map<String, String> get lastEngineErrors =>
      Map.unmodifiable(_lastEngineErrors);

  /// True while the ASR worker is running or has queued jobs.
  bool get isAsrBusy => _asrWorkerInstance?.isBusy ?? false;

  /// Sortformer step in low-power mode, in 80 ms frames (the models' own
  /// is 124).
  static const int lowPowerDiarizerChunk = 248;

  /// Threads for one speech-model run (VOXBAR_ASR_THREADS overrides). More
  /// threads mostly add contention: in live transcription on a 4-core /
  /// 8-thread machine, SenseVoice with 2 threads used 56% less CPU than with
  /// 6 at the same end-of-speech-to-text latency, and the rest of the cores
  /// stay free for the UI and audio.
  static int get recommendedThreads =>
      int.tryParse(Platform.environment['VOXBAR_ASR_THREADS'] ?? '') ??
      (Platform.numberOfProcessors >= 4 ? 2 : 1);

  /// The words and names the recognizer favours from its next decode
  /// (Cohere Transcribe: contextual biasing in its decoder; SenseVoice has
  /// none). An empty list clears them. Returns whether the engine took them.
  Future<bool> setAsrHotwords(List<String> words, {double boost = 2}) async {
    final shimPath = _resolveShimPathForCapability(
      capCrispAsr,
      'voxbar_crispasr_set_hotwords',
      preferredKeys: const [voxbarCrispAsrKey],
    );
    if (shimPath == null) return false;
    try {
      final reply = await _asrWorker.submit('crispHotwords', {
        'lib': shimPath,
        'hotwords': words.join(','),
        'boost': boost,
      }, priority: EngineJobPriority.urgent);
      final ok = (reply as Map)['ok'] == true;
      if (!ok) _recordEngineError('crispasr', '${reply['error']}');
      return ok;
    } catch (e) {
      _recordEngineError('crispasr', '$e');
      return false;
    }
  }

  /// Loads an ASR model into its engine cache by decoding half a second of
  /// silence on the ASR worker, so the first real segment is not delayed by
  /// the model load. Returns `false` when the engine reported an error.
  Future<bool> warmupAsrModel({
    required String runtimeEngine,
    required String modelPath,
  }) async {
    final silence = Int16List(8000);
    final String errorKey;
    if (runtimeEngine == 'crispasr') {
      errorKey = 'crispasr';
      await transcribeCrispAsrPcm16(
        modelPath: modelPath,
        pcm16: silence,
        priority: EngineJobPriority.background,
      );
    } else {
      errorKey = 'sherpa';
      await transcribeSherpaOnnxPcm16(
        modelDirOrFile: modelPath,
        pcm16: silence,
        priority: EngineJobPriority.background,
      );
    }
    return _lastEngineErrors[errorKey] == null;
  }

  /// Decode time / audio time of a loaded ASR model on this device, from
  /// two seconds of faint noise (run after [warmupAsrModel], so loading
  /// isn't counted); null when the decode failed. A phone and a desktop
  /// differ several-fold, so live segmenting starts from this instead of a
  /// guess and real decodes refine it.
  Future<double?> measureAsrSpeed({
    required String runtimeEngine,
    required String modelPath,
  }) async {
    final rng = math.Random(7);
    final noise = Int16List.fromList([
      for (var i = 0; i < 32000; i++) rng.nextInt(200) - 100,
    ]);
    final clock = Stopwatch()..start();
    final out = runtimeEngine == 'crispasr'
        ? await transcribeCrispAsrPcm16(
            modelPath: modelPath,
            pcm16: noise,
            priority: EngineJobPriority.background,
          )
        : await transcribeSherpaOnnxPcm16(
            modelDirOrFile: modelPath,
            pcm16: noise,
            priority: EngineJobPriority.background,
          );
    if (out == null) return null;
    return clock.elapsedMilliseconds / 2000;
  }

  // ---- Idle tracking (unloading cached models) ----

  DateTime? _asrLastUsedAt;

  /// When the ASR worker last used a model it may still hold in memory;
  /// `null` once released (or never loaded).
  DateTime? get asrLastUsedAt => _asrLastUsedAt;

  /// Frees models that have sat unused for at least [idleFor]. The ASR model
  /// is kept while [keepAsr] is set (e.g. during a recording) or while the
  /// ASR worker is busy. Returns the engine families that were released.
  Future<Set<String>> releaseIdleModels({
    required Duration idleFor,
    bool keepAsr = false,
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    final released = <String>{};
    final asrAt = _asrLastUsedAt;
    if (!keepAsr &&
        asrAt != null &&
        !isAsrBusy &&
        at.difference(asrAt) >= idleFor) {
      if (await _release()) released.add('asr');
      _asrLastUsedAt = null;
    }
    return released;
  }

  Future<bool> _validAsrInput(
    String engine,
    Int16List pcm16,
    String modelPath,
    int sampleRate,
  ) async {
    if (pcm16.isEmpty ||
        pcm16.length > maxPcmSamplesPerCall ||
        sampleRate <= 0 ||
        sampleRate > 192000) {
      return false;
    }
    if (modelPath.trim().isEmpty ||
        await FileSystemEntity.type(modelPath) ==
            FileSystemEntityType.notFound) {
      _recordEngineError(engine, 'model not found: $modelPath');
      return false;
    }
    return true;
  }

  Future<FfiTranscriptionOutput?> _runAsr({
    required String engine,
    required String engineLabel,
    required String op,
    required Map<String, Object?> args,
    required Int16List pcm16,
    required String resultLanguage,
    required EngineJobPriority priority,
    required bool skipIfBusy,
  }) async {
    final Object? raw;
    try {
      raw = await _asrWorker.submit(
        op,
        {...args, 'pcm': _packPcm16(pcm16), 'sampleCount': pcm16.length},
        priority: priority,
        skipIfBusy: skipIfBusy,
      );
    } on EngineBusyException {
      rethrow;
    } catch (e) {
      _recordEngineError(engine, '$e');
      return null;
    }
    _asrLastUsedAt = DateTime.now();
    final reply = EngineCallResult.fromMessage(raw);
    if (!reply.ok) {
      _recordEngineError(engine, reply.error);
      return null;
    }
    _lastEngineErrors.remove(engine);
    final text = stripNonSpeechAnnotations(reply.text ?? '');
    if (text.isEmpty) return null;
    return FfiTranscriptionOutput(
      text: text,
      engine: engineLabel,
      latencyMs: reply.latencyMs,
      language: resultLanguage,
    );
  }

  void _recordEngineError(String engine, String? error) {
    final message = (error == null || error.trim().isEmpty)
        ? 'native call failed'
        : error.trim();
    final previous = _lastEngineErrors[engine];
    _lastEngineErrors[engine] = message;
    if (previous != message) {
      diagnostics?.warn('ffi', '$engine inference failed: $message');
      diagnostics?.updateTelemetry(
        (cur) => cur.copyWith(ffiErrors: {...cur.ffiErrors, engine: message}),
      );
    }
  }

  static final RegExp _nonSpeechTag = RegExp(
    r'[\[\(（【]\s*(?:blank[_ ]audio|music|silence|noise|sound|inaudible|'
    r'applause|laughter|音乐|静音|噪音|掌声|笑声)\s*[\]\)）】]',
    caseSensitive: false,
  );

  /// Removes non-speech annotations such as `[BLANK_AUDIO]` or
  /// `(music)` so silence never becomes transcript text.
  static String stripNonSpeechAnnotations(String text) => text
      .replaceAll(_nonSpeechTag, ' ')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim()
      // Short-context decodes sometimes open with a stray bracket.
      .replaceFirst(_strayLeadingBracket, '');

  static final RegExp _strayLeadingBracket = RegExp(r'^[(（\[]\s+(?=\S)');

  /// Maximum PCM16 samples accepted in one FFI call (~30 minutes at 16 kHz)
  /// to avoid OOM native heap allocations on mobile devices.
  static const int maxPcmSamplesPerCall = 16000 * 60 * 30;

  /// Releases in-process cached CrispASR and Sherpa-ONNX model contexts.
  /// Runs on the ASR worker ahead of any queued job; a no-op when the worker
  /// was never started (nothing can be loaded there).
  Future<bool> releaseCachedModels() async {
    final released = await _release();
    _asrLastUsedAt = null;
    return released;
  }

  Future<bool> _release() async {
    final asrLibs = [
      for (final key in const [voxbarSherpaKey, voxbarCrispAsrKey])
        ?_loadedLibPaths[key],
    ];
    final asrWorker = _asrWorkerInstance;
    if (asrWorker == null || !asrWorker.isSpawned || asrLibs.isEmpty) {
      return false;
    }
    try {
      final reply = await asrWorker.submit('release', {
        'libs': asrLibs,
      }, priority: EngineJobPriority.urgent);
      return reply is Map && reply['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Frees cached native models (they live in the shim DLLs, not in the
  /// isolates) and then stops the background engine isolates.
  void dispose() {
    final asr = _asrWorkerInstance;
    _speakerWorkerInstance?.dispose();
    if (asr == null) return;
    unawaited(
      releaseCachedModels()
          .timeout(const Duration(seconds: 3), onTimeout: () => false)
          .catchError((Object _) => false)
          .whenComplete(() {
            asr.dispose();
          }),
    );
  }

  // ---- Speech models: Silero VAD, WeSpeaker, Sortformer/Nemotron ----

  String? get _speechShimPath => _hasSymbol(voxbarSherpaKey, 'voxbar_diar_open')
      ? _loadedLibPaths[voxbarSherpaKey]
      : null;

  /// The loaded speech shim (VAD, speaker and diarization models), for
  /// isolates that open their own handles ([SileroVad.openAt]).
  String? get speechShimPath => _speechShimPath;

  /// Whether the loaded sherpa shim runs VAD, speaker embeddings and
  /// diarization models.
  bool get isSpeechModelsReady => _speechShimPath != null;

  /// Opens a streaming Silero VAD on the calling isolate (a 32 ms window
  /// costs well under a millisecond). Returns null when unavailable.
  SileroVad? openSileroVad(String modelPath, {int threads = 1}) {
    final path = _speechShimPath;
    if (path == null) return null;
    try {
      preloadShimDependencies(path);
      return SileroVad._open(DynamicLibrary.open(path), modelPath, threads);
    } catch (e) {
      _recordEngineError('vad', '$e');
      return null;
    }
  }

  /// L2-normalized speaker embedding (WeSpeaker) of 16 kHz mono [samples].
  Future<Float32List?> speakerEmbedding({
    required String modelPath,
    required Float32List samples,
  }) async {
    final path = _speechShimPath;
    if (path == null || samples.length < 400) return null;
    try {
      final reply = await _speakerWorker.submit('speakerEmbed', {
        'lib': path,
        'model': modelPath,
        'threads': _normalizeThreads(2),
        'efficient': true,
        'pcm': TransferableTypedData.fromList([samples]),
      });
      final map = (reply as Map).cast<String, Object?>();
      if (map['ok'] != true) {
        _recordEngineError('speaker', '${map['error']}');
        return null;
      }
      return map['embedding'] as Float32List;
    } catch (e) {
      _recordEngineError('speaker', '$e');
      return null;
    }
  }

  /// Opens a streaming diarizer: a Sortformer .onnx file or a Nemotron 3
  /// folder. Returns `(stream id, max speakers)`. [lowPower] runs it on one
  /// thread with Sortformer steps twice as long ([lowPowerDiarizerChunk]):
  /// about 40% less CPU, speakers about 10 s later.
  Future<(int, int)?> openDiarizer(
    String modelPath, {
    bool lowPower = false,
  }) async {
    final path = _speechShimPath;
    if (path == null) return null;
    try {
      final reply = await _speakerWorker.submit('diarOpen', {
        'lib': path,
        'model': modelPath,
        'threads': lowPower ? 1 : _normalizeThreads(recommendedThreads),
        'chunkFrames': lowPower ? lowPowerDiarizerChunk : 0,
        'efficient': true,
      });
      final map = (reply as Map).cast<String, Object?>();
      if (map['ok'] != true) {
        _recordEngineError('diarizer', '${map['error']}');
        return null;
      }
      return (map['id'] as int, map['speakers'] as int);
    } catch (e) {
      _recordEngineError('diarizer', '$e');
      return null;
    }
  }

  /// Feeds 16 kHz mono samples (or ends the stream when [samples] is null).
  /// Returns the speaker probabilities that became final: [frames, speakers]
  /// at 80 ms per frame, consecutive from the start of the stream.
  Future<Float32List?> feedDiarizer(
    int id,
    int speakers,
    Float32List? samples,
  ) async {
    try {
      final reply = await _speakerWorker.submit(
        samples == null ? 'diarFlush' : 'diarFeed',
        {
          'id': id,
          'speakers': speakers,
          'efficient': true,
          if (samples != null) 'pcm': TransferableTypedData.fromList([samples]),
        },
      );
      final map = (reply as Map).cast<String, Object?>();
      if (map['ok'] != true) {
        _recordEngineError('diarizer', '${map['error']}');
        return null;
      }
      return map['frames'] as Float32List;
    } catch (e) {
      _recordEngineError('diarizer', '$e');
      return null;
    }
  }

  Future<void> closeDiarizer(int id) async {
    try {
      await _speakerWorker.submit('diarClose', {'id': id});
    } catch (_) {}
  }

  int _queryShimCapabilitiesForKey(String key) {
    final shim = _loadedLibs[key];
    if (shim == null || !shim.providesSymbol('voxbar_shim_capabilities')) {
      return 0;
    }
    try {
      final fn = shim
          .lookupFunction<
            _VoxBarShimCapabilitiesNative,
            _VoxBarShimCapabilitiesDart
          >('voxbar_shim_capabilities');
      return fn();
    } catch (_) {
      return 0;
    }
  }

  int _normalizeThreads(int requested) {
    final maxCores = Platform.numberOfProcessors.clamp(1, 16);
    return requested.clamp(1, maxCores);
  }

  TransferableTypedData _packPcm16(Int16List pcm16) {
    return TransferableTypedData.fromList([
      Uint8List.view(pcm16.buffer, pcm16.offsetInBytes, pcm16.lengthInBytes),
    ]);
  }

  /// Normalizes a BCP-47 locale tag (e.g. `zh-CN`, `en_US`) into the short
  /// ISO-639-1 code expected by CrispASR / Cohere Transcribe 2.0 Nano, or
  /// returns `''` for auto-detect.
  static String normalizeAsrLanguageCode(String language) {
    final cleaned = language.trim().toLowerCase().replaceAll('_', '-');
    if (cleaned.isEmpty || cleaned == 'auto') return '';
    return cleaned.split('-').first;
  }

  /// Executes in-process CrispASR (Cohere Transcribe 2.0 Nano GGUF and other
  /// CrispASR multi-backend GGUF ASR models) speech-to-text over mono PCM16
  /// on the ASR worker isolate.
  ///
  /// Uses `voxbar_crispasr_transcribe_pcm16` from `libvoxbar_crispasr` when present,
  /// otherwise invokes `libcrispasr`'s `crispasr_session_*` C ABI directly.
  Future<FfiTranscriptionOutput?> transcribeCrispAsrPcm16({
    required String modelPath,
    required Int16List pcm16,
    int sampleRate = 16000,
    String language = 'auto',
    int? threads,
    EngineJobPriority priority = EngineJobPriority.normal,
    bool skipIfBusy = false,
    bool efficient = false,
  }) async {
    if (!await _validAsrInput('crispasr', pcm16, modelPath, sampleRate)) {
      return null;
    }
    final normLang = normalizeAsrLanguageCode(language);
    final resultLanguage = normLang.isEmpty ? 'auto' : normLang;
    final effectiveThreads = _normalizeThreads(threads ?? recommendedThreads);

    final shimPath = _resolveShimPathForCapability(
      capCrispAsr,
      'voxbar_crispasr_transcribe_pcm16',
      preferredKeys: const [voxbarCrispAsrKey],
    );
    if (shimPath != null) {
      return _runAsr(
        engine: 'crispasr',
        engineLabel: 'ffi-crispasr',
        op: 'crispShim',
        args: {
          'lib': shimPath,
          'model': modelPath,
          'language': normLang,
          'threads': effectiveThreads,
          'sampleRate': sampleRate,
          'efficient': efficient,
        },
        pcm16: pcm16,
        resultLanguage: resultLanguage,
        priority: priority,
        skipIfBusy: skipIfBusy,
      );
    }

    // Direct libcrispasr session C ABI (crispasr_session.h)
    final crispPath = _loadedLibPaths[crispAsrEngineKey];
    if (crispPath != null &&
        _hasSymbol(crispAsrEngineKey, 'crispasr_session_open') &&
        _hasSymbol(crispAsrEngineKey, 'crispasr_session_transcribe') &&
        _hasSymbol(crispAsrEngineKey, 'crispasr_session_result_n_segments') &&
        _hasSymbol(crispAsrEngineKey, 'crispasr_session_result_segment_text') &&
        _hasSymbol(crispAsrEngineKey, 'crispasr_session_result_free') &&
        _hasSymbol(crispAsrEngineKey, 'crispasr_session_close')) {
      return _runAsr(
        engine: 'crispasr',
        engineLabel: 'ffi-libcrispasr-direct',
        op: 'crispDirect',
        args: {
          'lib': crispPath,
          'model': modelPath,
          'language': normLang,
          'threads': effectiveThreads,
          'sampleRate': sampleRate,
          'efficient': efficient,
        },
        pcm16: pcm16,
        resultLanguage: resultLanguage,
        priority: priority,
        skipIfBusy: skipIfBusy,
      );
    }
    _recordEngineError('crispasr', 'no CrispASR shim or libcrispasr loaded');
    return null;
  }

  /// Executes in-process Sherpa-ONNX (SenseVoice / GigaAM) speech-to-text
  /// over mono PCM16 audio samples on the ASR worker isolate.
  Future<FfiTranscriptionOutput?> transcribeSherpaOnnxPcm16({
    required String modelDirOrFile,
    required Int16List pcm16,
    int sampleRate = 16000,
    String language = 'auto',
    int? threads,
    EngineJobPriority priority = EngineJobPriority.normal,
    bool skipIfBusy = false,
    bool efficient = false,
  }) async {
    if (!await _validAsrInput('sherpa', pcm16, modelDirOrFile, sampleRate)) {
      return null;
    }
    final shimPath = _resolveShimPathForCapability(
      capSherpa,
      'voxbar_sherpa_transcribe_pcm16',
      preferredKeys: const [voxbarSherpaKey],
    );
    if (shimPath == null) {
      _recordEngineError('sherpa', 'voxbar_sherpa shim not loaded');
      return null;
    }
    return _runAsr(
      engine: 'sherpa',
      engineLabel: 'ffi-sherpa-onnx',
      op: 'sherpa',
      args: {
        'lib': shimPath,
        'model': modelDirOrFile,
        'language': language.isEmpty || language == 'auto' ? 'auto' : language,
        'sampleRate': sampleRate,
        'threads': _normalizeThreads(threads ?? recommendedThreads),
        'efficient': efficient,
      },
      pcm16: pcm16,
      resultLanguage: language,
      priority: priority,
      skipIfBusy: skipIfBusy,
    );
  }

  List<String> _platformLibraryNames(String base) {
    if (Platform.isWindows) {
      return ['$base.dll', 'lib$base.dll'];
    }
    if (Platform.isMacOS || Platform.isIOS) {
      return ['lib$base.dylib', '$base.framework/$base'];
    }
    return ['lib$base.so', 'lib$base.so.0', 'lib$base.so.1'];
  }

  FfiEngineAvailability _probeLibrary({
    required String engineKey,
    required String engineName,
    required List<String> candidateNames,
    required List<String> requiredSymbols,
    required List<String> optionalSymbols,
    required List<String> searchDirs,
    bool allowProcessFallback = true,
  }) {
    DynamicLibrary? loaded;
    String? loadedPath;
    String? fileOpenError;
    String? fallbackOpenError;

    // Always probe explicit bundle/runtime directories first so isolated shims
    // (voxbar_sherpa, voxbar_crispasr) open their own
    // dynamic libraries rather than resolving globally exported symbols from an
    // already-loaded sibling dylib via DynamicLibrary.process() on iOS.
    for (final dir in searchDirs) {
      if (dir.isEmpty) continue;
      for (final name in candidateNames) {
        final fullPath = p.join(dir, name);
        if (!File(fullPath).existsSync()) continue;
        try {
          preloadShimDependencies(fullPath);
          loaded = DynamicLibrary.open(fullPath);
          loadedPath = fullPath;
          break;
        } catch (e) {
          fileOpenError = 'DynamicLibrary.open($fullPath) failed: $e';
        }
      }
      if (loaded != null) break;
    }

    if (loaded == null) {
      for (final name in candidateNames) {
        try {
          loaded = DynamicLibrary.open(name);
          loadedPath = name;
          break;
        } catch (e) {
          fallbackOpenError ??= 'DynamicLibrary.open($name) failed: $e';
        }
      }
    }

    if (loaded == null && Platform.isIOS && allowProcessFallback) {
      try {
        final procLib = DynamicLibrary.process();
        if (requiredSymbols.every(procLib.providesSymbol)) {
          loaded = procLib;
          loadedPath = 'process-static-link';
        }
      } catch (_) {}
    }

    if (loaded == null) {
      final errDetail = fileOpenError ?? fallbackOpenError;
      return FfiEngineAvailability(
        engineName: engineName,
        libraryLoaded: false,
        libraryPath: null,
        verifiedSymbols: const [],
        platform: Platform.operatingSystem,
        lastError: fileOpenError,
        message: fileOpenError != null
            ? 'Found native library on disk but failed to load: $fileOpenError'
            : 'Native FFI library (${candidateNames.first}) not bundled yet. '
                  'Run scripts/build_native_runtimes.sh or place the compiled ${Platform.operatingSystem} library in runtimes/ or android/app/src/main/jniLibs/ to enable in-process execution; VoxBar automatically falls back to loopback daemon or built-in offline engine.'
                  '${errDetail != null ? ' ($errDetail)' : ''}',
      );
    }

    final verified = <String>[
      for (final sym in [...requiredSymbols, ...optionalSymbols])
        if (loaded.providesSymbol(sym)) sym,
    ];
    final hasRequired = requiredSymbols.every(loaded.providesSymbol);
    if (hasRequired && loadedPath != null) {
      _loadedLibs[engineKey] = loaded;
      _loadedLibPaths[engineKey] = loadedPath;
      _verifiedSymbols[engineKey] = verified.toSet();
    }

    return FfiEngineAvailability(
      engineName: engineName,
      libraryLoaded: hasRequired,
      libraryPath: loadedPath,
      verifiedSymbols: verified,
      platform: Platform.operatingSystem,
      message: hasRequired
          ? 'In-process FFI ready ($loadedPath, ${verified.length} symbols verified).'
          : 'Loaded $loadedPath but missing required C symbols: ${requiredSymbols.where((s) => !loaded!.providesSymbol(s)).join(', ')}.',
    );
  }
}

(
  NativeFfiStatusSnapshot,
  Map<String, String>,
  Map<String, Set<String>>,
  Map<String, int>,
)
_probeAllEnginesInIsolate({
  required List<String> additionalSearchPaths,
  String? modelsDirectory,
}) {
  final probe = NativeFfiEngineService(
    additionalSearchPaths: additionalSearchPaths,
  );
  final snapshot = probe.probeAllEngines(modelsDirectory: modelsDirectory);
  return (
    snapshot,
    Map<String, String>.from(probe._loadedLibPaths),
    {
      for (final entry in probe._verifiedSymbols.entries)
        entry.key: Set<String>.from(entry.value),
    },
    Map<String, int>.from(probe._shimCapabilities),
  );
}

typedef _VadOpenNative = Pointer<Void> Function(Pointer<Utf8>, Int32);
typedef _VadOpenDart = Pointer<Void> Function(Pointer<Utf8>, int);
typedef _VadAcceptNative = Int32 Function(
  Pointer<Void>,
  Pointer<Float>,
  Int32,
  Pointer<Float>,
  Int32,
);
typedef _VadAcceptDart = int Function(
  Pointer<Void>,
  Pointer<Float>,
  int,
  Pointer<Float>,
  int,
);
typedef _VadHandleNative = Void Function(Pointer<Void>);
typedef _VadHandleDart = void Function(Pointer<Void>);

/// Streaming Silero VAD over 16 kHz mono audio: one speech probability per
/// completed 32 ms window. Not thread-safe; use from one isolate.
class SileroVad {
  SileroVad._(this._handle, this._accept, this._close);

  /// Opens one on the calling isolate from the speech shim at [shimPath]
  /// (see [NativeFfiEngineService.speechShimPath]); null when it fails.
  static SileroVad? openAt(
    String shimPath,
    String modelPath, {
    int threads = 1,
  }) {
    try {
      preloadShimDependencies(shimPath);
      return _open(DynamicLibrary.open(shimPath), modelPath, threads);
    } catch (_) {
      return null;
    }
  }

  static SileroVad? _open(DynamicLibrary lib, String modelPath, int threads) {
    final open = lib.lookupFunction<_VadOpenNative, _VadOpenDart>(
      'voxbar_vad_open',
    );
    final path = modelPath.toNativeUtf8();
    try {
      final handle = open(path, threads);
      if (handle == nullptr) return null;
      return SileroVad._(
        handle,
        lib.lookupFunction<_VadAcceptNative, _VadAcceptDart>(
          'voxbar_vad_accept',
        ),
        lib.lookupFunction<_VadHandleNative, _VadHandleDart>(
          'voxbar_vad_close',
        ),
      );
    } finally {
      calloc.free(path);
    }
  }

  static const int windowSamples = 512;

  Pointer<Void> _handle;
  final _VadAcceptDart _accept;
  final _VadHandleDart _close;
  Pointer<Float> _in = nullptr;
  Pointer<Float> _out = nullptr;
  int _capacity = 0;

  /// Probabilities of the windows that [samples] completes (leftover samples
  /// carry over to the next call).
  Float32List accept(Float32List samples) {
    if (_handle == nullptr || samples.isEmpty) return Float32List(0);
    if (samples.length > _capacity) {
      if (_in != nullptr) calloc.free(_in);
      if (_out != nullptr) calloc.free(_out);
      _capacity = samples.length;
      _in = calloc<Float>(_capacity);
      _out = calloc<Float>(_capacity ~/ windowSamples + 2);
    }
    _in.asTypedList(samples.length).setAll(0, samples);
    final n = _accept(
      _handle,
      _in,
      samples.length,
      _out,
      _capacity ~/ windowSamples + 2,
    );
    return n > 0 ? Float32List.fromList(_out.asTypedList(n)) : Float32List(0);
  }

  void close() {
    if (_handle == nullptr) return;
    _close(_handle);
    _handle = nullptr;
    if (_in != nullptr) calloc.free(_in);
    if (_out != nullptr) calloc.free(_out);
    _in = _out = nullptr;
    _capacity = 0;
  }
}

/// Streaming speech denoising (DPDFNet) of 16 kHz mono audio. Its output
/// trails the input by the model's delay (40 ms) and comes in chunks of its
/// own. Not thread-safe; use from one isolate.
class SpeechDenoiser {
  SpeechDenoiser._(this._handle, this._process, this._reset, this._close);

  /// Opens one on the calling isolate from the speech shim at [shimPath];
  /// null when it fails (or the shim predates denoising).
  static SpeechDenoiser? openAt(
    String shimPath,
    String modelPath, {
    int threads = 1,
  }) {
    try {
      preloadShimDependencies(shimPath);
      final lib = DynamicLibrary.open(shimPath);
      final open = lib.lookupFunction<_VadOpenNative, _VadOpenDart>(
        'voxbar_denoise_open',
      );
      final path = modelPath.toNativeUtf8();
      try {
        final handle = open(path, threads);
        if (handle == nullptr) return null;
        return SpeechDenoiser._(
          handle,
          lib.lookupFunction<_VadAcceptNative, _VadAcceptDart>(
            'voxbar_denoise_process',
          ),
          lib.lookupFunction<_VadHandleNative, _VadHandleDart>(
            'voxbar_denoise_reset',
          ),
          lib.lookupFunction<_VadHandleNative, _VadHandleDart>(
            'voxbar_denoise_close',
          ),
        );
      } finally {
        calloc.free(path);
      }
    } catch (_) {
      return null;
    }
  }

  Pointer<Void> _handle;
  final _VadAcceptDart _process;
  final _VadHandleDart _reset;
  final _VadHandleDart _close;
  Pointer<Float> _in = nullptr;
  Pointer<Float> _out = nullptr;
  int _capacity = 0;

  /// The denoised audio that [samples] completes (possibly none yet).
  Float32List process(Float32List samples) {
    if (_handle == nullptr || samples.isEmpty) return Float32List(0);
    // Room for what the model held back as well.
    final outCap = samples.length + 4096;
    if (outCap > _capacity) {
      if (_in != nullptr) calloc.free(_in);
      if (_out != nullptr) calloc.free(_out);
      _capacity = outCap;
      _in = calloc<Float>(_capacity);
      _out = calloc<Float>(_capacity);
    }
    _in.asTypedList(samples.length).setAll(0, samples);
    final n = _process(_handle, _in, samples.length, _out, _capacity);
    return n > 0 ? Float32List.fromList(_out.asTypedList(n)) : Float32List(0);
  }

  /// Forgets the audio so far.
  void reset() {
    if (_handle != nullptr) _reset(_handle);
  }

  void close() {
    if (_handle == nullptr) return;
    _close(_handle);
    _handle = nullptr;
    if (_in != nullptr) calloc.free(_in);
    if (_out != nullptr) calloc.free(_out);
    _in = _out = nullptr;
    _capacity = 0;
  }
}

typedef _AecOpenNative = Pointer<Void> Function(Int32, Int32, Int32);
typedef _AecOpenDart = Pointer<Void> Function(int, int, int);
typedef _AecProcessNative = Int32 Function(
  Pointer<Void>,
  Pointer<Int16>,
  Pointer<Int16>,
  Pointer<Int16>,
  Int32,
);
typedef _AecProcessDart = int Function(
  Pointer<Void>,
  Pointer<Int16>,
  Pointer<Int16>,
  Pointer<Int16>,
  int,
);

typedef _AecPeakNative = Int32 Function(Pointer<Void>, Pointer<Float>);
typedef _AecPeakDart = int Function(Pointer<Void>, Pointer<Float>);

/// Removes the echo of a reference (the system audio, what the speakers
/// play) from microphone audio with speexdsp's adaptive filter, over 16-bit
/// mono at one sample rate. Not thread-safe; use from one isolate.
class AcousticEchoCanceller {
  AcousticEchoCanceller._(
    this._handle,
    this.frameSamples,
    this._process,
    this._peak,
    this._reset,
    this._close,
  );

  /// Opens one on the calling isolate from the speech shim at [shimPath];
  /// null when it fails (or the shim predates echo cancellation).
  /// [frameSamples] per step, [filterSamples] of echo tail.
  static AcousticEchoCanceller? openAt(
    String shimPath, {
    int frameSamples = 160,
    int filterSamples = 4000,
    int sampleRate = 16000,
  }) {
    try {
      preloadShimDependencies(shimPath);
      final lib = DynamicLibrary.open(shimPath);
      final open = lib.lookupFunction<_AecOpenNative, _AecOpenDart>(
        'voxbar_aec_open',
      );
      final handle = open(frameSamples, filterSamples, sampleRate);
      if (handle == nullptr) return null;
      return AcousticEchoCanceller._(
        handle,
        frameSamples,
        lib.lookupFunction<_AecProcessNative, _AecProcessDart>(
          'voxbar_aec_process',
        ),
        lib.lookupFunction<_AecPeakNative, _AecPeakDart>('voxbar_aec_peak'),
        lib.lookupFunction<_VadHandleNative, _VadHandleDart>(
          'voxbar_aec_reset',
        ),
        lib.lookupFunction<_VadHandleNative, _VadHandleDart>(
          'voxbar_aec_close',
        ),
      );
    } catch (_) {
      return null;
    }
  }

  final int frameSamples;
  Pointer<Void> _handle;
  final _AecProcessDart _process;
  final _AecPeakDart _peak;
  final _VadHandleDart _reset;
  final _VadHandleDart _close;
  Pointer<Int16> _mic = nullptr;
  Pointer<Int16> _ref = nullptr;
  Pointer<Int16> _out = nullptr;
  int _capacity = 0;

  /// [mic] without the echo of [ref] (same length, a multiple of
  /// [frameSamples]).
  Int16List process(Int16List mic, Int16List ref) {
    if (_handle == nullptr || mic.isEmpty) return Int16List.fromList(mic);
    if (mic.length > _capacity) {
      for (final p in [_mic, _ref, _out]) {
        if (p != nullptr) calloc.free(p);
      }
      _capacity = mic.length;
      _mic = calloc<Int16>(_capacity);
      _ref = calloc<Int16>(_capacity);
      _out = calloc<Int16>(_capacity);
    }
    _mic.asTypedList(mic.length).setAll(0, mic);
    _ref.asTypedList(mic.length).setAll(0, ref);
    final frames = _process(_handle, _mic, _ref, _out, mic.length);
    if (frames < 0) return Int16List.fromList(mic);
    return Int16List.fromList(_out.asTypedList(mic.length));
  }

  /// Where the learned echo path is strongest (samples behind the
  /// reference) and the share of its energy there (near 0: nothing
  /// learned); null on failure.
  (int, double)? peak() {
    if (_handle == nullptr) return null;
    final share = calloc<Float>();
    try {
      final at = _peak(_handle, share);
      return at < 0 ? null : (at, share.value);
    } finally {
      calloc.free(share);
    }
  }

  /// Forgets the learned echo path.
  void reset() {
    if (_handle != nullptr) _reset(_handle);
  }

  void close() {
    if (_handle == nullptr) return;
    _close(_handle);
    _handle = nullptr;
    for (final p in [_mic, _ref, _out]) {
      if (p != nullptr) calloc.free(p);
    }
    _mic = _ref = _out = nullptr;
    _capacity = 0;
  }
}

typedef _DecodeNative = Int32 Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _DecodeDart = int Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _ErrorNative = Pointer<Utf8> Function();

/// Decodes [input]'s audio (m4a, mp3, mp4...) to a 16 kHz mono WAV at
/// [output] with the speech shim at [shimPath], which uses the platform's
/// own codecs. Returns the duration in ms, -2 where the shim has no decoder
/// (Linux; or an older shim), or -1 with the reason. Blocking: run it off
/// the UI isolate.
(int, String?) decodeAudioFileWithShim(
  String shimPath,
  String input,
  String output,
) {
  CrashNotes.note(
    shimPath,
    CrashNotes.decode,
    'importing ${input.split('.').last} audio',
  );
  try {
    return _decodeAudioFile(shimPath, input, output);
  } finally {
    CrashNotes.note(shimPath, CrashNotes.decode, '');
  }
}

(int, String?) _decodeAudioFile(String shimPath, String input, String output) {
  final DynamicLibrary lib;
  try {
    preloadShimDependencies(shimPath);
    lib = DynamicLibrary.open(shimPath);
  } catch (e) {
    return (-2, '$e');
  }
  if (!lib.providesSymbol('voxbar_decode_audio_file')) return (-2, null);
  final decode = lib.lookupFunction<_DecodeNative, _DecodeDart>(
    'voxbar_decode_audio_file',
  );
  final inPtr = input.toNativeUtf8();
  final outPtr = output.toNativeUtf8();
  try {
    final ms = decode(inPtr, outPtr);
    String? error;
    if (ms < 0 && lib.providesSymbol('voxbar_last_error')) {
      final p = lib.lookupFunction<_ErrorNative, _ErrorNative>(
        'voxbar_last_error',
      )();
      if (p != nullptr) error = p.toDartString();
    }
    return (ms, error);
  } finally {
    malloc.free(inPtr);
    malloc.free(outPtr);
  }
}
