import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'diagnostics_service.dart';
import 'native_engine_worker.dart';

export 'native_engine_worker.dart' show EngineBusyException, EngineJobPriority;

typedef _LlamaBackendInitNative = Void Function();
typedef _LlamaBackendInitDart = void Function();

typedef _WhisperPrintSystemInfoNative = Pointer<Utf8> Function();
typedef _WhisperPrintSystemInfoDart = Pointer<Utf8> Function();

typedef _VoxBarShimCapabilitiesNative = Int32 Function();
typedef _VoxBarShimCapabilitiesDart = int Function();

// Direct sherpa-onnx C-API opaque stream helpers
typedef _SherpaCreateOfflineStreamNative = Pointer<Void> Function(
  Pointer<Void> recognizer,
);
typedef _SherpaCreateOfflineStreamDart = Pointer<Void> Function(
  Pointer<Void> recognizer,
);
typedef _SherpaAcceptWaveformNative = Void Function(
  Pointer<Void> stream,
  Int32 sampleRate,
  Pointer<Float> samples,
  Int32 n,
);
typedef _SherpaAcceptWaveformDart = void Function(
  Pointer<Void> stream,
  int sampleRate,
  Pointer<Float> samples,
  int n,
);
typedef _SherpaDecodeOfflineStreamNative = Void Function(
  Pointer<Void> recognizer,
  Pointer<Void> stream,
);
typedef _SherpaDecodeOfflineStreamDart = void Function(
  Pointer<Void> recognizer,
  Pointer<Void> stream,
);
typedef _SherpaDestroyOfflineStreamNative = Void Function(Pointer<Void> stream);
typedef _SherpaDestroyOfflineStreamDart = void Function(Pointer<Void> stream);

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

class FfiLlmGenerationOutput {
  const FfiLlmGenerationOutput({
    required this.text,
    required this.engine,
    required this.latencyMs,
  });

  final String text;
  final String engine;
  final int latencyMs;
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

  Map<String, dynamic> toJson() => {
    'engineName': engineName,
    'libraryLoaded': libraryLoaded,
    'libraryPath': libraryPath,
    'verifiedSymbols': verifiedSymbols,
    'platform': platform,
    'message': message,
    if (lastError != null) 'lastError': lastError,
  };
}

class NativeFfiStatusSnapshot {
  const NativeFfiStatusSnapshot({
    required this.llama,
    required this.whisper,
    required this.crispAsr,
    required this.sherpaOnnx,
    required this.checkedAt,
    this.voxbarWhisperShim,
    this.voxbarLlmShim,
    this.voxbarSherpaShim,
    this.voxbarCrispAsrShim,
    this.capabilitiesMask = 0,
    this.isWhisperFfiReady = false,
    this.isSherpaFfiReady = false,
    this.isLlamaFfiReady = false,
    this.isCrispAsrFfiReady = false,
  });

  final FfiEngineAvailability llama;
  final FfiEngineAvailability whisper;
  final FfiEngineAvailability crispAsr;
  final FfiEngineAvailability sherpaOnnx;
  final FfiEngineAvailability? voxbarWhisperShim;
  final FfiEngineAvailability? voxbarLlmShim;
  final FfiEngineAvailability? voxbarSherpaShim;
  final FfiEngineAvailability? voxbarCrispAsrShim;
  final int capabilitiesMask;
  final bool isWhisperFfiReady;
  final bool isSherpaFfiReady;
  final bool isLlamaFfiReady;
  final bool isCrispAsrFfiReady;
  final DateTime checkedAt;

  bool get anyInProcessEngineReady =>
      isWhisperFfiReady ||
      isSherpaFfiReady ||
      isLlamaFfiReady ||
      isCrispAsrFfiReady;

  List<FfiEngineAvailability> get all => [
    ?voxbarWhisperShim,
    ?voxbarLlmShim,
    ?voxbarSherpaShim,
    ?voxbarCrispAsrShim,
    llama,
    whisper,
    crispAsr,
    sherpaOnnx,
  ];
}

/// In-process Dart FFI binding, discovery, and execution layer for mobile
/// (Android `.so` / iOS `.dylib`) and desktop (`libvoxbar_whisper.so` /
/// `voxbar_whisper.dll`, `libvoxbar_llm.so`, `libvoxbar_sherpa.so`,
/// `libvoxbar_crispasr.so`, plus standalone `libllama`, `libwhisper`,
/// `libcrispasr`, `libsherpa-onnx-c-api`) native AI runtimes.
///
/// Supports both:
/// 1. The 4 ABI-stable isolated C shims built from `native/voxbar_ffi_shim.c`:
///    `voxbar_whisper` (whisper.cpp), `voxbar_llm` (llama.cpp),
///    `voxbar_sherpa` (sherpa-onnx), and `voxbar_crispasr` (CrispASR),
///    so upstream struct layout updates never break Dart FFI across platforms.
/// 2. Direct symbol probing & invocation against standalone `libllama`,
///    `libwhisper`, `libcrispasr`, and `libsherpa-onnx-c-api` shared libraries.
class NativeFfiEngineService {
  NativeFfiEngineService({
    this.additionalSearchPaths = const [],
    this.diagnostics,
  });

  final DiagnosticsService? diagnostics;

  static const String crispAsrEngineKey =
      'CrispASR (In-Process Cohere/Multi-ASR)';
  static const String voxbarWhisperKey = 'voxbar_whisper';
  static const String voxbarLlmKey = 'voxbar_llm';
  static const String voxbarSherpaKey = 'voxbar_sherpa';
  static const String voxbarCrispAsrKey = 'voxbar_crispasr';

  static const List<String> _allShimKeys = [
    voxbarWhisperKey,
    voxbarLlmKey,
    voxbarSherpaKey,
    voxbarCrispAsrKey,
  ];

  static const int capWhisper = 1 << 0;
  static const int capSherpa = 1 << 1;
  static const int capLlama = 1 << 2;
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
      _capsFor(voxbarWhisperKey) |
      _capsFor(voxbarLlmKey) |
      _capsFor(voxbarSherpaKey) |
      _capsFor(voxbarCrispAsrKey);

  bool get isWhisperFfiReady => (_combinedShimCaps & capWhisper) != 0;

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
        'sherpa-onnx (In-Process Parakeet/ASR)',
        'SherpaOnnxDecodeOfflineStream',
      );

  bool get isLlamaFfiReady => (_combinedShimCaps & capLlama) != 0;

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
      if (snap.isWhisperFfiReady) 'whisper',
      if (snap.isSherpaFfiReady) 'sherpa',
      if (snap.isCrispAsrFfiReady) 'crispasr',
      if (snap.isLlamaFfiReady) 'llama',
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
        'whisperReady': snap.isWhisperFfiReady,
        'sherpaReady': snap.isSherpaFfiReady,
        'crispAsrReady': snap.isCrispAsrFfiReady,
        'llamaReady': snap.isLlamaFfiReady,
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

  /// Probes all 4 ABI-stable isolated shims (`voxbar_whisper` for Whisper,
  /// `voxbar_llm` for Llama GGUF, `voxbar_sherpa` for Sherpa-ONNX ASR, and
  /// `voxbar_crispasr` for CrispASR GGUF) plus standalone `llama.cpp`,
  /// `whisper.cpp`, `libcrispasr`, and `sherpa-onnx`, verifying real runtime
  /// capability bits (`voxbar_shim_capabilities`).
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

    final whisperShimRaw = _probeLibrary(
      engineKey: voxbarWhisperKey,
      engineName: 'VoxBar Whisper Shim (voxbar_whisper)',
      candidateNames: _platformLibraryNames('voxbar_whisper'),
      requiredSymbols: const ['voxbar_free_string', 'voxbar_shim_capabilities'],
      optionalSymbols: const [
        'voxbar_release_cached_models',
        'voxbar_whisper_transcribe_pcm16',
        'voxbar_whisper_warmup',
      ],
      searchDirs: searchDirs,
    );
    final whisperCaps = _queryShimCapabilitiesForKey(voxbarWhisperKey);
    _shimCapabilities[voxbarWhisperKey] = whisperCaps;
    final whisperShim = FfiEngineAvailability(
      engineName: whisperShimRaw.engineName,
      libraryLoaded: whisperShimRaw.libraryLoaded && whisperCaps != 0,
      libraryPath: whisperShimRaw.libraryPath,
      verifiedSymbols: whisperShimRaw.verifiedSymbols,
      platform: whisperShimRaw.platform,
      lastError: whisperShimRaw.lastError,
      message: !whisperShimRaw.libraryLoaded
          ? whisperShimRaw.message
          : whisperCaps == 0
          ? 'Loaded ${whisperShimRaw.libraryPath}, but voxbar_shim_capabilities() == 0 (stub build without compiled Whisper backend).'
          : 'In-process Whisper FFI ready (${whisperShimRaw.libraryPath}, capabilities=0x${whisperCaps.toRadixString(16)}).',
    );

    final llmShimRaw = _probeLibrary(
      engineKey: voxbarLlmKey,
      engineName: 'VoxBar Unified LLM Shim (voxbar_llm)',
      candidateNames: _platformLibraryNames('voxbar_llm'),
      requiredSymbols: const ['voxbar_free_string', 'voxbar_shim_capabilities'],
      optionalSymbols: const [
        'voxbar_release_cached_models',
        'voxbar_llama_generate',
        'voxbar_llama_warmup',
      ],
      searchDirs: searchDirs,
      allowProcessFallback: false,
    );
    final llmCaps = _queryShimCapabilitiesForKey(voxbarLlmKey);
    _shimCapabilities[voxbarLlmKey] = llmCaps;
    final llmShim = FfiEngineAvailability(
      engineName: llmShimRaw.engineName,
      libraryLoaded: llmShimRaw.libraryLoaded && llmCaps != 0,
      libraryPath: llmShimRaw.libraryPath,
      verifiedSymbols: llmShimRaw.verifiedSymbols,
      platform: llmShimRaw.platform,
      lastError: llmShimRaw.lastError,
      message: !llmShimRaw.libraryLoaded
          ? llmShimRaw.message
          : llmCaps == 0
          ? 'Loaded ${llmShimRaw.libraryPath}, but voxbar_shim_capabilities() == 0 (stub build without compiled llama.cpp backend).'
          : 'In-process LLM FFI ready (${llmShimRaw.libraryPath}, capabilities=0x${llmCaps.toRadixString(16)}).',
    );

    final sherpaShimRaw = _probeLibrary(
      engineKey: voxbarSherpaKey,
      engineName: 'VoxBar Sherpa-ONNX ASR Shim (voxbar_sherpa)',
      candidateNames: _platformLibraryNames('voxbar_sherpa'),
      requiredSymbols: const ['voxbar_free_string', 'voxbar_shim_capabilities'],
      optionalSymbols: const [
        'voxbar_release_cached_models',
        'voxbar_sherpa_transcribe_pcm16',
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

    final llama = _probeLibrary(
      engineKey: 'llama.cpp (In-Process LLM)',
      engineName: 'llama.cpp (In-Process LLM)',
      candidateNames: _platformLibraryNames('llama'),
      requiredSymbols: const [
        'llama_backend_init',
        'llama_model_load_from_file',
      ],
      optionalSymbols: const ['llama_new_context_with_model', 'llama_decode'],
      searchDirs: searchDirs,
    );

    final whisper = _probeLibrary(
      engineKey: 'whisper.cpp (In-Process STT)',
      engineName: 'whisper.cpp (In-Process STT)',
      candidateNames: _platformLibraryNames('whisper'),
      requiredSymbols: const [
        'whisper_init_from_file_with_params',
        'whisper_full',
      ],
      optionalSymbols: const [
        'whisper_init_from_file',
        'whisper_full_n_segments',
        'whisper_full_get_segment_text',
        'whisper_print_system_info',
      ],
      searchDirs: searchDirs,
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
      engineKey: 'sherpa-onnx (In-Process Parakeet/ASR)',
      engineName: 'sherpa-onnx (In-Process Parakeet/ASR)',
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

    final combinedCaps = whisperCaps | llmCaps | sherpaCaps | crispCaps;
    final snap = NativeFfiStatusSnapshot(
      voxbarWhisperShim: whisperShim,
      voxbarLlmShim: llmShim,
      voxbarSherpaShim: sherpaShim,
      voxbarCrispAsrShim: crispShim,
      llama: llama,
      whisper: whisper,
      crispAsr: crispAsr,
      sherpaOnnx: sherpa,
      capabilitiesMask: combinedCaps,
      isWhisperFfiReady: isWhisperFfiReady,
      isSherpaFfiReady: isSherpaFfiReady,
      isLlamaFfiReady: isLlamaFfiReady,
      isCrispAsrFfiReady: isCrispAsrFfiReady,
      checkedAt: DateTime.now(),
    );
    _lastSnapshot = snap;
    _reportProbeDiagnostics(snap);
    return snap;
  }

  /// Background isolate for ASR shims (whisper / sherpa-onnx / CrispASR).
  NativeEngineWorker get _asrWorker =>
      _asrWorkerInstance ??= NativeEngineWorker('asr');
  NativeEngineWorker? _asrWorkerInstance;

  /// Background isolate for the llama.cpp shim. Kept separate from ASR so a
  /// long local generation never stalls live transcription.
  NativeEngineWorker get _llmWorker =>
      _llmWorkerInstance ??= NativeEngineWorker('llm');
  NativeEngineWorker? _llmWorkerInstance;

  final Map<String, String> _lastEngineErrors = {};

  /// Most recent native failure reason per engine (`whisper`, `sherpa`,
  /// `crispasr`, `llama`), as reported by `voxbar_last_error()`.
  Map<String, String> get lastEngineErrors =>
      Map.unmodifiable(_lastEngineErrors);

  /// True while the ASR worker is running or has queued jobs.
  bool get isAsrBusy => _asrWorkerInstance?.isBusy ?? false;

  /// Inference thread count that leaves headroom for the UI, raster, and
  /// audio threads (whisper/llama otherwise saturate every core and the
  /// window stops responding on 4-core laptops).
  static int get recommendedThreads =>
      (Platform.numberOfProcessors - 2).clamp(1, 8);

  /// Executes in-process Whisper speech-to-text over mono PCM16 audio samples
  /// on the dedicated ASR worker isolate. Returns `null` if the native library
  /// or model file is unavailable or decoding failed (see [lastEngineErrors]).
  ///
  /// With [skipIfBusy] the call throws [EngineBusyException] instead of
  /// queueing when the ASR worker already has work (used for interim captions).
  Future<FfiTranscriptionOutput?> transcribeWhisperPcm16({
    required String modelPath,
    required Int16List pcm16,
    int sampleRate = 16000,
    String language = 'auto',
    int? threads,
    EngineJobPriority priority = EngineJobPriority.normal,
    bool skipIfBusy = false,
  }) async {
    if (!await _validAsrInput('whisper', pcm16, modelPath, sampleRate)) {
      return null;
    }
    final shimPath = _resolveShimPathForCapability(
      capWhisper,
      'voxbar_whisper_transcribe_pcm16',
      preferredKeys: const [voxbarWhisperKey],
    );
    if (shimPath == null) {
      _recordEngineError('whisper', 'voxbar_whisper shim not loaded');
      return null;
    }
    return _runAsr(
      engine: 'whisper',
      engineLabel: 'ffi-whisper-cpp',
      op: 'whisper',
      args: {
        'lib': shimPath,
        'model': modelPath,
        'language': language.isEmpty || language == 'auto' ? 'auto' : language,
        'threads': _normalizeThreads(threads ?? recommendedThreads),
        'sampleRate': sampleRate,
      },
      pcm16: pcm16,
      resultLanguage: language,
      priority: priority,
      skipIfBusy: skipIfBusy,
    );
  }

  /// Preloads a Whisper GGML model into the in-process native cache on the
  /// ASR worker so the first speech turn transcribes with low latency.
  Future<bool> warmupWhisperModel(String modelPath) async {
    final shimPath = _resolveShimPathForCapability(
      capWhisper,
      'voxbar_whisper_warmup',
      preferredKeys: const [voxbarWhisperKey],
    );
    if (shimPath == null) return false;
    return _warmup(
      _asrWorker,
      'whisper',
      shimPath,
      'voxbar_whisper_warmup',
      modelPath,
    );
  }

  /// Preloads a Llama GGUF model into the in-process native cache on the LLM
  /// worker so the first AI summary/chat responds promptly.
  Future<bool> warmupLlamaModel(String modelPath) async {
    final shimPath = _resolveShimPathForCapability(
      capLlama,
      'voxbar_llama_warmup',
      preferredKeys: const [voxbarLlmKey],
    );
    if (shimPath == null) return false;
    return _warmup(
      _llmWorker,
      'llama',
      shimPath,
      'voxbar_llama_warmup',
      modelPath,
    );
  }

  Future<bool> _warmup(
    NativeEngineWorker worker,
    String engine,
    String shimPath,
    String symbol,
    String modelPath,
  ) async {
    if (modelPath.trim().isEmpty || !await File(modelPath).exists()) {
      return false;
    }
    try {
      final reply = EngineCallResult.fromMessage(
        await worker.submit('warmup', {
          'lib': shimPath,
          'symbol': symbol,
          'model': modelPath,
        }),
      );
      if (!reply.ok) _recordEngineError(engine, reply.error);
      return reply.ok;
    } catch (e) {
      _recordEngineError(engine, '$e');
      return false;
    }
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

  /// Removes whisper non-speech annotations such as `[BLANK_AUDIO]` or
  /// `(music)` so silence never becomes transcript text.
  static String stripNonSpeechAnnotations(String text) => text
      .replaceAll(_nonSpeechTag, ' ')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();

  /// Maximum PCM16 samples accepted in one FFI call (~30 minutes at 16 kHz)
  /// to avoid OOM native heap allocations on mobile devices.
  static const int maxPcmSamplesPerCall = 16000 * 60 * 30;

  /// Clears cached dynamic library references (useful for re-probing after
  /// installing native runtime libraries or tearing down tests).
  void clearLoadedHandles() {
    _loadedLibs.clear();
    _loadedLibPaths.clear();
    _verifiedSymbols.clear();
    _shimCapabilities.clear();
  }

  /// Releases in-process cached Whisper, CrispASR, Sherpa-ONNX, and Llama.cpp
  /// model contexts. Runs on the owning worker ahead of any queued job; a
  /// no-op for workers that were never started (nothing can be loaded there).
  Future<bool> releaseCachedModels() async {
    final requests = <Future<Object?>>[];
    final asrLibs = [
      for (final key in const [
        voxbarWhisperKey,
        voxbarSherpaKey,
        voxbarCrispAsrKey,
      ])
        ?_loadedLibPaths[key],
    ];
    final llmLibs = [?_loadedLibPaths[voxbarLlmKey]];
    final asr = _asrWorkerInstance;
    if (asr != null && asr.isSpawned && asrLibs.isNotEmpty) {
      requests.add(
        asr.submit('release', {
          'libs': asrLibs,
        }, priority: EngineJobPriority.urgent),
      );
    }
    final llm = _llmWorkerInstance;
    if (llm != null && llm.isSpawned && llmLibs.isNotEmpty) {
      requests.add(
        llm.submit('release', {
          'libs': llmLibs,
        }, priority: EngineJobPriority.urgent),
      );
    }
    var releasedAny = false;
    for (final request in requests) {
      try {
        final reply = await request;
        if (reply is Map && reply['ok'] == true) releasedAny = true;
      } catch (_) {}
    }
    return releasedAny;
  }

  /// Frees cached native models (they live in the shim DLLs, not in the
  /// isolates) and then stops the background engine isolates.
  void dispose() {
    final asr = _asrWorkerInstance;
    final llm = _llmWorkerInstance;
    if (asr == null && llm == null) return;
    unawaited(
      releaseCachedModels()
          .timeout(const Duration(seconds: 3), onTimeout: () => false)
          .catchError((Object _) => false)
          .whenComplete(() {
            asr?.dispose();
            llm?.dispose();
          }),
    );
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

  /// Queries combined `voxbar_shim_capabilities()` bitmask across
  /// `voxbar_whisper`, `voxbar_llm`, `voxbar_sherpa`, and `voxbar_crispasr`
  /// (bit 0 = Whisper, bit 1 = Sherpa-ONNX, bit 2 = Llama.cpp, bit 3 = CrispASR).
  int probeShimCapabilities() {
    var combined = 0;
    for (final key in _allShimKeys) {
      final caps = _queryShimCapabilitiesForKey(key);
      _shimCapabilities[key] = caps;
      combined |= caps;
    }
    return combined;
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

  /// Executes in-process Sherpa-ONNX (SenseVoice / Paraformer / Parakeet /
  /// Cohere Transcribe 2.0 Nano) speech-to-text over mono PCM16 audio samples
  /// on the ASR worker isolate.
  Future<FfiTranscriptionOutput?> transcribeSherpaOnnxPcm16({
    required String modelDirOrFile,
    required Int16List pcm16,
    int sampleRate = 16000,
    String language = 'auto',
    EngineJobPriority priority = EngineJobPriority.normal,
    bool skipIfBusy = false,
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
      },
      pcm16: pcm16,
      resultLanguage: language,
      priority: priority,
      skipIfBusy: skipIfBusy,
    );
  }

  /// Executes in-process `llama.cpp` GGUF text generation via `voxbar_llm`
  /// on the dedicated LLM worker isolate for unified cross-platform offline
  /// summarization & Q&A.
  Future<FfiLlmGenerationOutput?> generateLlamaCompletion({
    required String modelPath,
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 512,
    int? threads,
  }) async {
    if (modelPath.trim().isEmpty || !await File(modelPath).exists()) {
      return null;
    }
    final shimPath = _resolveShimPathForCapability(
      capLlama,
      'voxbar_llama_generate',
      preferredKeys: const [voxbarLlmKey],
    );
    if (shimPath == null) return null;
    final EngineCallResult reply;
    try {
      reply = EngineCallResult.fromMessage(
        await _llmWorker.submit('llama', {
          'lib': shimPath,
          'model': modelPath,
          'system': systemPrompt,
          'user': userPrompt,
          'maxTokens': maxTokens.clamp(32, 4096),
          'threads': _normalizeThreads(threads ?? recommendedThreads),
        }),
      );
    } catch (e) {
      _recordEngineError('llama', '$e');
      return null;
    }
    if (!reply.ok) {
      _recordEngineError('llama', reply.error);
      return null;
    }
    _lastEngineErrors.remove('llama');
    final text = reply.text ?? '';
    if (text.isEmpty) return null;
    return FfiLlmGenerationOutput(
      text: text,
      engine: 'ffi-llama-cpp',
      latencyMs: reply.latencyMs,
    );
  }

  /// Low-level helper to feed PCM16 audio into an existing opaque Sherpa-ONNX
  /// offline recognizer handle if created externally.
  bool feedSherpaOfflineStream({
    required Pointer<Void> recognizerHandle,
    required Int16List pcm16,
    int sampleRate = 16000,
  }) {
    final lib = _loadedLibs['sherpa-onnx (In-Process Parakeet/ASR)'];
    if (lib == null ||
        recognizerHandle == nullptr ||
        !lib.providesSymbol('SherpaOnnxCreateOfflineStream') ||
        !lib.providesSymbol('SherpaOnnxAcceptWaveformOffline') ||
        !lib.providesSymbol('SherpaOnnxDecodeOfflineStream') ||
        !lib.providesSymbol('SherpaOnnxDestroyOfflineStream')) {
      return false;
    }
    final createStream = lib
        .lookupFunction<
          _SherpaCreateOfflineStreamNative,
          _SherpaCreateOfflineStreamDart
        >('SherpaOnnxCreateOfflineStream');
    final acceptWave = lib
        .lookupFunction<_SherpaAcceptWaveformNative, _SherpaAcceptWaveformDart>(
          'SherpaOnnxAcceptWaveformOffline',
        );
    final decode = lib
        .lookupFunction<
          _SherpaDecodeOfflineStreamNative,
          _SherpaDecodeOfflineStreamDart
        >('SherpaOnnxDecodeOfflineStream');
    final destroy = lib
        .lookupFunction<
          _SherpaDestroyOfflineStreamNative,
          _SherpaDestroyOfflineStreamDart
        >('SherpaOnnxDestroyOfflineStream');

    final stream = createStream(recognizerHandle);
    if (stream == nullptr) return false;
    final buf = calloc<Float>(pcm16.length);
    try {
      for (var i = 0; i < pcm16.length; i++) {
        buf[i] = pcm16[i] / 32768.0;
      }
      acceptWave(stream, sampleRate, buf, pcm16.length);
      decode(recognizerHandle, stream);
      return true;
    } finally {
      calloc.free(buf);
      destroy(stream);
    }
  }

  /// Initializes the `llama.cpp` native backend if `libllama` is loaded.
  bool tryInitLlamaBackend() {
    final lib = _loadedLibs['llama.cpp (In-Process LLM)'];
    if (lib == null || !lib.providesSymbol('llama_backend_init')) {
      return false;
    }
    try {
      final initFn = lib
          .lookupFunction<_LlamaBackendInitNative, _LlamaBackendInitDart>(
            'llama_backend_init',
          );
      initFn();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Queries `whisper_print_system_info()` if `libwhisper` is loaded.
  String? tryReadWhisperSystemInfo() {
    final lib = _loadedLibs['whisper.cpp (In-Process STT)'];
    if (lib == null || !lib.providesSymbol('whisper_print_system_info')) {
      return null;
    }
    try {
      final fn = lib
          .lookupFunction<
            _WhisperPrintSystemInfoNative,
            _WhisperPrintSystemInfoDart
          >('whisper_print_system_info');
      final ptr = fn();
      if (ptr == nullptr) return null;
      return ptr.toDartString();
    } catch (_) {
      return null;
    }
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
    // (voxbar_whisper, voxbar_llm, voxbar_sherpa, voxbar_crispasr) open their own
    // dynamic libraries rather than resolving globally exported symbols from an
    // already-loaded sibling dylib via DynamicLibrary.process() on iOS.
    for (final dir in searchDirs) {
      if (dir.isEmpty) continue;
      for (final name in candidateNames) {
        final fullPath = p.join(dir, name);
        if (!File(fullPath).existsSync()) continue;
        try {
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
