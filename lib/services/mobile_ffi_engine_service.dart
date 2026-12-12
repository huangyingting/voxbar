import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'diagnostics_service.dart';

typedef _LlamaBackendInitNative = Void Function();
typedef _LlamaBackendInitDart = void Function();

typedef _WhisperPrintSystemInfoNative = Pointer<Utf8> Function();
typedef _WhisperPrintSystemInfoDart = Pointer<Utf8> Function();

// ABI-stable VoxBar C shim entrypoints (built via native/voxbar_ffi_shim.c)
typedef _VoxBarWhisperTranscribeNative = Pointer<Utf8> Function(
  Pointer<Utf8> modelPath,
  Pointer<Float> pcmFloat,
  Int32 sampleCount,
  Pointer<Utf8> language,
  Int32 threads,
);
typedef _VoxBarWhisperTranscribeDart = Pointer<Utf8> Function(
  Pointer<Utf8> modelPath,
  Pointer<Float> pcmFloat,
  int sampleCount,
  Pointer<Utf8> language,
  int threads,
);

typedef _VoxBarSherpaTranscribeNative = Pointer<Utf8> Function(
  Pointer<Utf8> modelDir,
  Pointer<Float> pcmFloat,
  Int32 sampleCount,
  Int32 sampleRate,
  Pointer<Utf8> language,
);
typedef _VoxBarSherpaTranscribeDart = Pointer<Utf8> Function(
  Pointer<Utf8> modelDir,
  Pointer<Float> pcmFloat,
  int sampleCount,
  int sampleRate,
  Pointer<Utf8> language,
);

typedef _VoxBarCrispAsrTranscribeNative = Pointer<Utf8> Function(
  Pointer<Utf8> modelPath,
  Pointer<Float> pcmFloat,
  Int32 sampleCount,
  Int32 sampleRate,
  Pointer<Utf8> language,
  Int32 threads,
);
typedef _VoxBarCrispAsrTranscribeDart = Pointer<Utf8> Function(
  Pointer<Utf8> modelPath,
  Pointer<Float> pcmFloat,
  int sampleCount,
  int sampleRate,
  Pointer<Utf8> language,
  int threads,
);

typedef _VoxBarLlamaGenerateNative = Pointer<Utf8> Function(
  Pointer<Utf8> modelPath,
  Pointer<Utf8> systemPrompt,
  Pointer<Utf8> userPrompt,
  Int32 maxTokens,
  Int32 threads,
);
typedef _VoxBarLlamaGenerateDart = Pointer<Utf8> Function(
  Pointer<Utf8> modelPath,
  Pointer<Utf8> systemPrompt,
  Pointer<Utf8> userPrompt,
  int maxTokens,
  int threads,
);

typedef _VoxBarFreeStringNative = Void Function(Pointer<Utf8> ptr);
typedef _VoxBarFreeStringDart = void Function(Pointer<Utf8> ptr);

typedef _VoxBarShimCapabilitiesNative = Int32 Function();
typedef _VoxBarShimCapabilitiesDart = int Function();

typedef _VoxBarReleaseCachedModelsNative = Void Function();
typedef _VoxBarReleaseCachedModelsDart = void Function();

typedef _VoxBarWarmupNative = Int32 Function(Pointer<Utf8> modelPath);
typedef _VoxBarWarmupDart = int Function(Pointer<Utf8> modelPath);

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

// Direct libcrispasr session C-API (crispasr_session.h) for Cohere Transcribe 2.0 Nano
// and multi-backend GGUF ASR models without requiring the voxbar_ai wrapper.
typedef _CrispAsrSessionOpenNative = Pointer<Void> Function(
  Pointer<Utf8> modelPath,
  Int32 nThreads,
);
typedef _CrispAsrSessionOpenDart = Pointer<Void> Function(
  Pointer<Utf8> modelPath,
  int nThreads,
);
typedef _CrispAsrSessionTranscribeNative = Pointer<Void> Function(
  Pointer<Void> session,
  Pointer<Float> pcm,
  Int32 nSamples,
);
typedef _CrispAsrSessionTranscribeDart = Pointer<Void> Function(
  Pointer<Void> session,
  Pointer<Float> pcm,
  int nSamples,
);
typedef _CrispAsrSessionTranscribeLangNative = Pointer<Void> Function(
  Pointer<Void> session,
  Pointer<Float> pcm,
  Int32 nSamples,
  Pointer<Utf8> language,
);
typedef _CrispAsrSessionTranscribeLangDart = Pointer<Void> Function(
  Pointer<Void> session,
  Pointer<Float> pcm,
  int nSamples,
  Pointer<Utf8> language,
);
typedef _CrispAsrResultNSegmentsNative = Int32 Function(Pointer<Void> result);
typedef _CrispAsrResultNSegmentsDart = int Function(Pointer<Void> result);
typedef _CrispAsrResultSegmentTextNative = Pointer<Utf8> Function(
  Pointer<Void> result,
  Int32 index,
);
typedef _CrispAsrResultSegmentTextDart = Pointer<Utf8> Function(
  Pointer<Void> result,
  int index,
);
typedef _CrispAsrResultFreeNative = Void Function(Pointer<Void> result);
typedef _CrispAsrResultFreeDart = void Function(Pointer<Void> result);
typedef _CrispAsrSessionCloseNative = Void Function(Pointer<Void> session);
typedef _CrispAsrSessionCloseDart = void Function(Pointer<Void> session);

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

class MobileFfiStatusSnapshot {
  const MobileFfiStatusSnapshot({
    required this.llama,
    required this.whisper,
    required this.crispAsr,
    required this.sherpaOnnx,
    required this.checkedAt,
    this.voxbarShim,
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
  final FfiEngineAvailability? voxbarShim;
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
        ?voxbarShim,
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
/// (Android `.so` / iOS `.xcframework` / StaticLink) and desktop (`libllama.so`,
/// `llama.dll`, `libwhisper.so`, `libcrispasr.so`, `libsherpa-onnx-c-api.so`,
/// `libvoxbar_ai.so`) native AI runtimes.
///
/// Supports both:
/// 1. The ABI-stable `libvoxbar_ai` C shim (`native/voxbar_ffi_shim.c`), which
///    exposes `voxbar_whisper_transcribe_pcm16`, `voxbar_crispasr_transcribe_pcm16`,
///    `voxbar_sherpa_transcribe_pcm16`, and `voxbar_llama_generate` so upstream
///    struct layout updates never break Dart FFI across Android/iOS/Windows builds.
/// 2. Direct symbol probing & invocation against standalone `libllama`,
///    `libwhisper`, `libcrispasr`, and `libsherpa-onnx-c-api` shared libraries.
class MobileFfiEngineService {
  MobileFfiEngineService({
    this.additionalSearchPaths = const [],
    this.diagnostics,
  });

  final DiagnosticsService? diagnostics;

  static const String crispAsrEngineKey =
      'CrispASR (In-Process Cohere/Multi-ASR)';
  static const String voxbarAiKey = 'voxbar_ai';
  static const String voxbarLlmKey = 'voxbar_llm';
  static const String voxbarSherpaKey = 'voxbar_sherpa';
  static const String voxbarCrispAsrKey = 'voxbar_crispasr';

  static const List<String> _allShimKeys = [
    voxbarAiKey,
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
  Future<MobileFfiStatusSnapshot>? _probeInFlight;

  MobileFfiStatusSnapshot? _lastSnapshot;
  MobileFfiStatusSnapshot? get lastSnapshot => _lastSnapshot;
  MobileFfiStatusSnapshot? get lastStatus => _lastSnapshot;

  int _capsFor(String key) => _shimCapabilities[key] ?? 0;

  int get _combinedShimCaps =>
      _capsFor(voxbarAiKey) |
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
              crispAsrEngineKey, 'crispasr_session_result_segment_text') &&
          _hasSymbol(crispAsrEngineKey, 'crispasr_session_result_free') &&
          _hasSymbol(crispAsrEngineKey, 'crispasr_session_close'));

  bool get isSherpaFfiReady =>
      (_combinedShimCaps & capSherpa) != 0 ||
      _hasSymbol('sherpa-onnx (In-Process Parakeet/ASR)',
          'SherpaOnnxDecodeOfflineStream');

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
    List<String> preferredKeys = const [voxbarAiKey, voxbarLlmKey],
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
        MobileFfiStatusSnapshot,
        Map<String, String>,
        Map<String, Set<String>>,
        Map<String, int>,
      )> _spawnProbeAllEngines(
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
  Future<MobileFfiStatusSnapshot> probeAllEnginesAsync({
    String? modelsDirectory,
  }) {
    final inflight = _probeInFlight;
    if (inflight != null) return inflight;
    final searchPathsCopy = List<String>.from(additionalSearchPaths);
    final future = _spawnProbeAllEngines(
      searchPathsCopy,
      modelsDirectory,
    ).then((result) {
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
    }).whenComplete(() {
      _probeInFlight = null;
    });
    _probeInFlight = future;
    return future;
  }

  void _reportProbeDiagnostics(MobileFfiStatusSnapshot snap) {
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
      (cur) => cur.copyWith(
        ffiSummary: summary,
        ffiErrors: errors,
      ),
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

  /// Probes all 4 ABI-stable isolated shims (`voxbar_ai` for Whisper,
  /// `voxbar_llm` for Llama GGUF, `voxbar_sherpa` for Sherpa-ONNX ASR, and
  /// `voxbar_crispasr` for CrispASR GGUF) plus standalone `llama.cpp`,
  /// `whisper.cpp`, `libcrispasr`, and `sherpa-onnx`, verifying real runtime
  /// capability bits (`voxbar_shim_capabilities`).
  MobileFfiStatusSnapshot probeAllEngines({String? modelsDirectory}) {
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

    final shimRaw = _probeLibrary(
      engineKey: voxbarAiKey,
      engineName: 'VoxBar Unified ASR Shim (voxbar_ai)',
      candidateNames: _platformLibraryNames('voxbar_ai'),
      requiredSymbols: const ['voxbar_free_string', 'voxbar_shim_capabilities'],
      optionalSymbols: const [
        'voxbar_release_cached_models',
        'voxbar_whisper_transcribe_pcm16',
        'voxbar_whisper_warmup',
        'voxbar_crispasr_transcribe_pcm16',
        'voxbar_sherpa_transcribe_pcm16',
        'voxbar_llama_generate',
        'voxbar_llama_warmup',
      ],
      searchDirs: searchDirs,
    );
    final aiCaps = _queryShimCapabilitiesForKey(voxbarAiKey);
    _shimCapabilities[voxbarAiKey] = aiCaps;
    final shim = FfiEngineAvailability(
      engineName: shimRaw.engineName,
      libraryLoaded: shimRaw.libraryLoaded && aiCaps != 0,
      libraryPath: shimRaw.libraryPath,
      verifiedSymbols: shimRaw.verifiedSymbols,
      platform: shimRaw.platform,
      lastError: shimRaw.lastError,
      message: !shimRaw.libraryLoaded
          ? shimRaw.message
          : aiCaps == 0
              ? 'Loaded ${shimRaw.libraryPath}, but voxbar_shim_capabilities() == 0 (stub build without compiled Whisper/ASR backend).'
              : 'In-process ASR FFI ready (${shimRaw.libraryPath}, capabilities=0x${aiCaps.toRadixString(16)}).',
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
      requiredSymbols: const ['llama_backend_init', 'llama_model_load_from_file'],
      optionalSymbols: const ['llama_new_context_with_model', 'llama_decode'],
      searchDirs: searchDirs,
    );

    final whisper = _probeLibrary(
      engineKey: 'whisper.cpp (In-Process STT)',
      engineName: 'whisper.cpp (In-Process STT)',
      candidateNames: _platformLibraryNames('whisper'),
      requiredSymbols: const ['whisper_init_from_file_with_params', 'whisper_full'],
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

    final combinedCaps = aiCaps | llmCaps | sherpaCaps | crispCaps;
    final snap = MobileFfiStatusSnapshot(
      voxbarShim: shim,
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

  /// Executes in-process Whisper speech-to-text over mono PCM16 audio samples
  /// on a background Dart isolate so the UI thread never stutters.
  /// Returns `null` if the native library or model file is unavailable.
  Future<FfiTranscriptionOutput?> transcribeWhisperPcm16({
    required String modelPath,
    required Int16List pcm16,
    int sampleRate = 16000,
    String language = 'auto',
    int threads = 4,
  }) async {
    if (pcm16.isEmpty ||
        pcm16.length > maxPcmSamplesPerCall ||
        modelPath.trim().isEmpty ||
        !File(modelPath).existsSync()) {
      return null;
    }
    final effectiveThreads = _normalizeThreads(threads);
    final shimPath = _resolveShimPathForCapability(
      capWhisper,
      'voxbar_whisper_transcribe_pcm16',
      preferredKeys: const [voxbarAiKey, voxbarLlmKey],
    );
    if (shimPath != null) {
      final transferable = _packPcm16(pcm16);
      final sampleCount = pcm16.length;
      final effectiveLang =
          language.isEmpty || language == 'auto' ? 'auto' : language;
      return _spawnWhisperShim(
        libPath: shimPath,
        modelPath: modelPath,
        pcmTransfer: transferable,
        sampleCount: sampleCount,
        language: effectiveLang,
        originalLanguage: language,
        threads: effectiveThreads,
      );
    }
    return null;
  }

  /// Preloads a Whisper GGML model into the in-process native cache on a
  /// background isolate so the first speech turn transcribes with low latency.
  Future<bool> warmupWhisperModel(String modelPath) async {
    if (modelPath.trim().isEmpty || !File(modelPath).existsSync()) return false;
    final shimPath = _resolveShimPathForCapability(
      capWhisper,
      'voxbar_whisper_warmup',
      preferredKeys: const [voxbarAiKey, voxbarLlmKey],
    );
    if (shimPath == null) return false;
    try {
      return await _spawnWarmup(
        libPath: shimPath,
        symbolName: 'voxbar_whisper_warmup',
        modelPath: modelPath,
      );
    } catch (_) {
      return false;
    }
  }

  /// Preloads a Llama GGUF model into the in-process native cache on a
  /// background isolate so the first AI summary/chat responds promptly.
  Future<bool> warmupLlamaModel(String modelPath) async {
    if (modelPath.trim().isEmpty || !File(modelPath).existsSync()) return false;
    final shimPath = _resolveShimPathForCapability(
      capLlama,
      'voxbar_llama_warmup',
      preferredKeys: const [voxbarLlmKey, voxbarAiKey],
    );
    if (shimPath == null) return false;
    try {
      return await _spawnWarmup(
        libPath: shimPath,
        symbolName: 'voxbar_llama_warmup',
        modelPath: modelPath,
      );
    } catch (_) {
      return false;
    }
  }

  static Future<FfiTranscriptionOutput?> _spawnWhisperShim({
    required String libPath,
    required String modelPath,
    required TransferableTypedData pcmTransfer,
    required int sampleCount,
    required String language,
    required String originalLanguage,
    required int threads,
  }) {
    return Isolate.run(
      () => _runWhisperShimInIsolate(
        libPath: libPath,
        modelPath: modelPath,
        pcmTransfer: pcmTransfer,
        sampleCount: sampleCount,
        language: language,
        originalLanguage: originalLanguage,
        threads: threads,
      ),
    );
  }

  static Future<bool> _spawnWarmup({
    required String libPath,
    required String symbolName,
    required String modelPath,
  }) {
    return Isolate.run(
      () => _runWarmupInIsolate(
        libPath: libPath,
        symbolName: symbolName,
        modelPath: modelPath,
      ),
    );
  }

  static Future<bool> _spawnReleaseCachedModels(String shimPath) {
    return Isolate.run(() => _runReleaseCachedModelsInIsolate(shimPath));
  }

  static Future<FfiTranscriptionOutput?> _spawnCrispAsrShim({
    required String libPath,
    required String modelPath,
    required TransferableTypedData pcmTransfer,
    required int sampleCount,
    required int sampleRate,
    required String normLang,
    required int threads,
  }) {
    return Isolate.run(
      () => _runCrispAsrShimInIsolate(
        libPath: libPath,
        modelPath: modelPath,
        pcmTransfer: pcmTransfer,
        sampleCount: sampleCount,
        sampleRate: sampleRate,
        normLang: normLang,
        threads: threads,
      ),
    );
  }

  static Future<FfiTranscriptionOutput?> _spawnCrispAsrDirect({
    required String libPath,
    required String modelPath,
    required TransferableTypedData pcmTransfer,
    required int sampleCount,
    required int sampleRate,
    required String normLang,
    required int threads,
  }) {
    return Isolate.run(
      () => _runCrispAsrDirectInIsolate(
        libPath: libPath,
        modelPath: modelPath,
        pcmTransfer: pcmTransfer,
        sampleCount: sampleCount,
        sampleRate: sampleRate,
        normLang: normLang,
        threads: threads,
      ),
    );
  }

  static Future<FfiTranscriptionOutput?> _spawnSherpaShim({
    required String libPath,
    required String modelDirOrFile,
    required TransferableTypedData pcmTransfer,
    required int sampleCount,
    required int sampleRate,
    required String language,
    required String originalLanguage,
  }) {
    return Isolate.run(
      () => _runSherpaShimInIsolate(
        libPath: libPath,
        modelDirOrFile: modelDirOrFile,
        pcmTransfer: pcmTransfer,
        sampleCount: sampleCount,
        sampleRate: sampleRate,
        language: language,
        originalLanguage: originalLanguage,
      ),
    );
  }

  static Future<FfiLlmGenerationOutput?> _spawnLlamaShim({
    required String libPath,
    required String modelPath,
    required String systemPrompt,
    required String userPrompt,
    required int maxTokens,
    required int threads,
  }) {
    return Isolate.run(
      () => _runLlamaShimInIsolate(
        libPath: libPath,
        modelPath: modelPath,
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        maxTokens: maxTokens,
        threads: threads,
      ),
    );
  }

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
  /// model contexts held inside `libvoxbar_ai`, `libvoxbar_llm`,
  /// `libvoxbar_sherpa`, and `libvoxbar_crispasr` on a background isolate.
  Future<bool> releaseCachedModels() async {
    var releasedAny = false;
    for (final key in _allShimKeys) {
      final shimPath = _loadedLibPaths[key];
      if (shimPath == null ||
          !_hasSymbol(key, 'voxbar_release_cached_models')) {
        continue;
      }
      try {
        final ok = await _spawnReleaseCachedModels(shimPath);
        if (ok) releasedAny = true;
      } catch (_) {}
    }
    return releasedAny;
  }

  int _queryShimCapabilitiesForKey(String key) {
    final shim = _loadedLibs[key];
    if (shim == null || !shim.providesSymbol('voxbar_shim_capabilities')) {
      return 0;
    }
    try {
      final fn = shim.lookupFunction<_VoxBarShimCapabilitiesNative,
          _VoxBarShimCapabilitiesDart>('voxbar_shim_capabilities');
      return fn();
    } catch (_) {
      return 0;
    }
  }

  /// Queries combined `voxbar_shim_capabilities()` bitmask across `voxbar_ai`,
  /// `voxbar_llm`, `voxbar_sherpa`, and `voxbar_crispasr` (bit 0 = Whisper,
  /// bit 1 = Sherpa-ONNX, bit 2 = Llama.cpp, bit 3 = CrispASR).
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
  /// on a background Dart isolate.
  ///
  /// Uses `voxbar_crispasr_transcribe_pcm16` from `libvoxbar_ai` when present,
  /// otherwise invokes `libcrispasr`'s `crispasr_session_*` C ABI directly.
  Future<FfiTranscriptionOutput?> transcribeCrispAsrPcm16({
    required String modelPath,
    required Int16List pcm16,
    int sampleRate = 16000,
    String language = 'auto',
    int threads = 4,
  }) async {
    if (pcm16.isEmpty ||
        pcm16.length > maxPcmSamplesPerCall ||
        sampleRate <= 0 ||
        sampleRate > 192000 ||
        modelPath.trim().isEmpty ||
        !File(modelPath).existsSync()) {
      return null;
    }
    final normLang = normalizeAsrLanguageCode(language);
    final effectiveThreads = _normalizeThreads(threads);

    final shimPath = _resolveShimPathForCapability(
      capCrispAsr,
      'voxbar_crispasr_transcribe_pcm16',
      preferredKeys: const [voxbarCrispAsrKey, voxbarAiKey, voxbarLlmKey],
    );
    if (shimPath != null) {
      final transferable = _packPcm16(pcm16);
      final sampleCount = pcm16.length;
      return _spawnCrispAsrShim(
        libPath: shimPath,
        modelPath: modelPath,
        pcmTransfer: transferable,
        sampleCount: sampleCount,
        sampleRate: sampleRate,
        normLang: normLang,
        threads: effectiveThreads,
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
      final transferable = _packPcm16(pcm16);
      final sampleCount = pcm16.length;
      return _spawnCrispAsrDirect(
        libPath: crispPath,
        modelPath: modelPath,
        pcmTransfer: transferable,
        sampleCount: sampleCount,
        sampleRate: sampleRate,
        normLang: normLang,
        threads: effectiveThreads,
      );
    }
    return null;
  }

  /// Executes in-process Sherpa-ONNX (SenseVoice / Paraformer / Parakeet /
  /// Cohere Transcribe 2.0 Nano) speech-to-text over mono PCM16 audio samples
  /// on a background Dart isolate.
  Future<FfiTranscriptionOutput?> transcribeSherpaOnnxPcm16({
    required String modelDirOrFile,
    required Int16List pcm16,
    int sampleRate = 16000,
    String language = 'auto',
  }) async {
    if (pcm16.isEmpty ||
        pcm16.length > maxPcmSamplesPerCall ||
        sampleRate <= 0 ||
        sampleRate > 192000 ||
        modelDirOrFile.trim().isEmpty) {
      return null;
    }
    if (!File(modelDirOrFile).existsSync() &&
        !Directory(modelDirOrFile).existsSync()) {
      return null;
    }
    final shimPath = _resolveShimPathForCapability(
      capSherpa,
      'voxbar_sherpa_transcribe_pcm16',
      preferredKeys: const [voxbarSherpaKey, voxbarAiKey, voxbarLlmKey],
    );
    if (shimPath != null) {
      final transferable = _packPcm16(pcm16);
      final sampleCount = pcm16.length;
      final effectiveLang =
          language.isEmpty || language == 'auto' ? 'auto' : language;
      return _spawnSherpaShim(
        libPath: shimPath,
        modelDirOrFile: modelDirOrFile,
        pcmTransfer: transferable,
        sampleCount: sampleCount,
        sampleRate: sampleRate,
        language: effectiveLang,
        originalLanguage: language,
      );
    }
    return null;
  }

  /// Executes in-process `llama.cpp` GGUF text generation via `voxbar_llm`
  /// (preferred) or `voxbar_ai` on a background Dart isolate for unified
  /// cross-platform offline summarization & Q&A.
  Future<FfiLlmGenerationOutput?> generateLlamaCompletion({
    required String modelPath,
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 512,
    int threads = 4,
  }) async {
    if (modelPath.trim().isEmpty || !File(modelPath).existsSync()) return null;
    final shimPath = _resolveShimPathForCapability(
      capLlama,
      'voxbar_llama_generate',
      preferredKeys: const [voxbarLlmKey, voxbarAiKey],
    );
    if (shimPath == null) return null;
    final effectiveTokens = maxTokens.clamp(32, 4096);
    final effectiveThreads = _normalizeThreads(threads);
    return _spawnLlamaShim(
      libPath: shimPath,
      modelPath: modelPath,
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
      maxTokens: effectiveTokens,
      threads: effectiveThreads,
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
    final createStream = lib.lookupFunction<_SherpaCreateOfflineStreamNative,
        _SherpaCreateOfflineStreamDart>('SherpaOnnxCreateOfflineStream');
    final acceptWave = lib.lookupFunction<_SherpaAcceptWaveformNative,
        _SherpaAcceptWaveformDart>('SherpaOnnxAcceptWaveformOffline');
    final decode = lib.lookupFunction<_SherpaDecodeOfflineStreamNative,
        _SherpaDecodeOfflineStreamDart>('SherpaOnnxDecodeOfflineStream');
    final destroy = lib.lookupFunction<_SherpaDestroyOfflineStreamNative,
        _SherpaDestroyOfflineStreamDart>('SherpaOnnxDestroyOfflineStream');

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
      final initFn =
          lib.lookupFunction<_LlamaBackendInitNative, _LlamaBackendInitDart>(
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
      final fn = lib.lookupFunction<_WhisperPrintSystemInfoNative,
          _WhisperPrintSystemInfoDart>('whisper_print_system_info');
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
    // (voxbar_ai, voxbar_llm, voxbar_sherpa, voxbar_crispasr) open their own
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
                'Run scripts/build_mobile_runtimes.sh or place the compiled ${Platform.operatingSystem} library in runtimes/ or android/app/src/main/jniLibs/ to enable in-process execution; VoxBar automatically falls back to loopback daemon or built-in offline engine.'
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
  MobileFfiStatusSnapshot,
  Map<String, String>,
  Map<String, Set<String>>,
  Map<String, int>,
) _probeAllEnginesInIsolate({
  required List<String> additionalSearchPaths,
  String? modelsDirectory,
}) {
  final probe = MobileFfiEngineService(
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

DynamicLibrary _openLibraryInIsolate(String libraryPath) {
  if (libraryPath == 'process-static-link') {
    return DynamicLibrary.process();
  }
  return DynamicLibrary.open(libraryPath);
}

bool _runReleaseCachedModelsInIsolate(String libPath) {
  try {
    final shim = _openLibraryInIsolate(libPath);
    if (!shim.providesSymbol('voxbar_release_cached_models')) {
      return false;
    }
    final fn = shim.lookupFunction<_VoxBarReleaseCachedModelsNative,
        _VoxBarReleaseCachedModelsDart>('voxbar_release_cached_models');
    fn();
    return true;
  } catch (_) {
    return false;
  }
}

bool _runWarmupInIsolate({
  required String libPath,
  required String symbolName,
  required String modelPath,
}) {
  final shim = _openLibraryInIsolate(libPath);
  if (!shim.providesSymbol(symbolName)) return false;
  final modelPtr = modelPath.toNativeUtf8();
  try {
    final fn = shim.lookupFunction<_VoxBarWarmupNative, _VoxBarWarmupDart>(
      symbolName,
    );
    return fn(modelPtr) != 0;
  } catch (_) {
    return false;
  } finally {
    calloc.free(modelPtr);
  }
}

FfiTranscriptionOutput? _runWhisperShimInIsolate({
  required String libPath,
  required String modelPath,
  required TransferableTypedData pcmTransfer,
  required int sampleCount,
  required String language,
  required String originalLanguage,
  required int threads,
}) {
  final sw = Stopwatch()..start();
  final pcm16 = pcmTransfer.materialize().asInt16List(0, sampleCount);
  final shim = _openLibraryInIsolate(libPath);
  final transcribeFn = shim.lookupFunction<_VoxBarWhisperTranscribeNative,
      _VoxBarWhisperTranscribeDart>('voxbar_whisper_transcribe_pcm16');
  final freeFn = shim.lookupFunction<_VoxBarFreeStringNative,
      _VoxBarFreeStringDart>('voxbar_free_string');

  final modelPtr = modelPath.toNativeUtf8();
  final langPtr = language.toNativeUtf8();
  final floatBuf = calloc<Float>(sampleCount);
  try {
    for (var i = 0; i < sampleCount; i++) {
      floatBuf[i] = pcm16[i] / 32768.0;
    }
    final outPtr = transcribeFn(
      modelPtr,
      floatBuf,
      sampleCount,
      langPtr,
      threads,
    );
    if (outPtr == nullptr) return null;
    try {
      final text = outPtr.toDartString().trim();
      sw.stop();
      if (text.isEmpty) return null;
      return FfiTranscriptionOutput(
        text: text,
        engine: 'ffi-whisper-cpp',
        latencyMs: sw.elapsedMilliseconds,
        language: originalLanguage,
      );
    } finally {
      freeFn(outPtr);
    }
  } catch (_) {
    return null;
  } finally {
    calloc.free(modelPtr);
    calloc.free(langPtr);
    calloc.free(floatBuf);
  }
}

FfiTranscriptionOutput? _runCrispAsrShimInIsolate({
  required String libPath,
  required String modelPath,
  required TransferableTypedData pcmTransfer,
  required int sampleCount,
  required int sampleRate,
  required String normLang,
  required int threads,
}) {
  final sw = Stopwatch()..start();
  final pcm16 = pcmTransfer.materialize().asInt16List(0, sampleCount);
  final shim = _openLibraryInIsolate(libPath);
  final transcribeFn = shim.lookupFunction<_VoxBarCrispAsrTranscribeNative,
      _VoxBarCrispAsrTranscribeDart>('voxbar_crispasr_transcribe_pcm16');
  final freeFn = shim.lookupFunction<_VoxBarFreeStringNative,
      _VoxBarFreeStringDart>('voxbar_free_string');

  final modelPtr = modelPath.toNativeUtf8();
  final langPtr = (normLang.isEmpty ? 'auto' : normLang).toNativeUtf8();
  final floatBuf = calloc<Float>(sampleCount);
  try {
    for (var i = 0; i < sampleCount; i++) {
      floatBuf[i] = pcm16[i] / 32768.0;
    }
    final outPtr = transcribeFn(
      modelPtr,
      floatBuf,
      sampleCount,
      sampleRate,
      langPtr,
      threads,
    );
    if (outPtr == nullptr) return null;
    try {
      final text = outPtr.toDartString().trim();
      sw.stop();
      if (text.isEmpty) return null;
      return FfiTranscriptionOutput(
        text: text,
        engine: 'ffi-crispasr',
        latencyMs: sw.elapsedMilliseconds,
        language: normLang.isEmpty ? 'auto' : normLang,
      );
    } finally {
      freeFn(outPtr);
    }
  } catch (_) {
    return null;
  } finally {
    calloc.free(modelPtr);
    calloc.free(langPtr);
    calloc.free(floatBuf);
  }
}

FfiTranscriptionOutput? _runCrispAsrDirectInIsolate({
  required String libPath,
  required String modelPath,
  required TransferableTypedData pcmTransfer,
  required int sampleCount,
  required int sampleRate,
  required String normLang,
  required int threads,
}) {
  final sw = Stopwatch()..start();
  final pcm16 = pcmTransfer.materialize().asInt16List(0, sampleCount);
  final crispLib = _openLibraryInIsolate(libPath);
  final openFn = crispLib.lookupFunction<_CrispAsrSessionOpenNative,
      _CrispAsrSessionOpenDart>('crispasr_session_open');
  final transcribeFn = crispLib.lookupFunction<_CrispAsrSessionTranscribeNative,
      _CrispAsrSessionTranscribeDart>('crispasr_session_transcribe');
  final transcribeLangFn =
      crispLib.providesSymbol('crispasr_session_transcribe_lang')
          ? crispLib.lookupFunction<_CrispAsrSessionTranscribeLangNative,
              _CrispAsrSessionTranscribeLangDart>(
              'crispasr_session_transcribe_lang')
          : null;
  final nSegFn = crispLib.lookupFunction<_CrispAsrResultNSegmentsNative,
      _CrispAsrResultNSegmentsDart>('crispasr_session_result_n_segments');
  final segTextFn = crispLib.lookupFunction<_CrispAsrResultSegmentTextNative,
      _CrispAsrResultSegmentTextDart>('crispasr_session_result_segment_text');
  final freeResFn = crispLib.lookupFunction<_CrispAsrResultFreeNative,
      _CrispAsrResultFreeDart>('crispasr_session_result_free');
  final closeFn = crispLib.lookupFunction<_CrispAsrSessionCloseNative,
      _CrispAsrSessionCloseDart>('crispasr_session_close');

  final modelPtr = modelPath.toNativeUtf8();
  // CrispASR session ASR expects 16 kHz mono float32 PCM; linearly resample
  // if caller passed another rate.
  final int outCount = sampleRate == 16000
      ? sampleCount
      : ((sampleCount * 16000) / sampleRate)
          .round()
          .clamp(1, MobileFfiEngineService.maxPcmSamplesPerCall);
  final floatBuf = calloc<Float>(outCount);
  Pointer<Utf8>? langPtr;
  try {
    if (sampleRate == 16000) {
      for (var i = 0; i < sampleCount; i++) {
        floatBuf[i] = pcm16[i] / 32768.0;
      }
    } else {
      final ratio = sampleRate / 16000.0;
      for (var i = 0; i < outCount; i++) {
        final srcPos = i * ratio;
        final idx = srcPos.floor().clamp(0, sampleCount - 1);
        final nextIdx = (idx + 1).clamp(0, sampleCount - 1);
        final frac = srcPos - idx;
        final s = pcm16[idx] * (1.0 - frac) + pcm16[nextIdx] * frac;
        floatBuf[i] = s / 32768.0;
      }
    }

    final session = openFn(modelPtr, threads);
    if (session == nullptr) return null;
    try {
      Pointer<Void> result;
      if (normLang.isNotEmpty && transcribeLangFn != null) {
        langPtr = normLang.toNativeUtf8();
        result = transcribeLangFn(session, floatBuf, outCount, langPtr);
      } else {
        result = transcribeFn(session, floatBuf, outCount);
      }
      if (result == nullptr) return null;
      try {
        final n = nSegFn(result);
        final buf = StringBuffer();
        for (var i = 0; i < n; i++) {
          final segPtr = segTextFn(result, i);
          if (segPtr != nullptr) {
            final piece = segPtr.toDartString();
            if (piece.isNotEmpty) {
              if (buf.isNotEmpty &&
                  !buf.toString().endsWith(' ') &&
                  !piece.startsWith(' ')) {
                buf.write(' ');
              }
              buf.write(piece);
            }
          }
        }
        sw.stop();
        final text = buf.toString().trim();
        if (text.isEmpty) return null;
        return FfiTranscriptionOutput(
          text: text,
          engine: 'ffi-libcrispasr-direct',
          latencyMs: sw.elapsedMilliseconds,
          language: normLang.isEmpty ? 'auto' : normLang,
        );
      } finally {
        freeResFn(result);
      }
    } finally {
      closeFn(session);
    }
  } catch (_) {
    return null;
  } finally {
    calloc.free(modelPtr);
    if (langPtr != null) calloc.free(langPtr);
    calloc.free(floatBuf);
  }
}

FfiTranscriptionOutput? _runSherpaShimInIsolate({
  required String libPath,
  required String modelDirOrFile,
  required TransferableTypedData pcmTransfer,
  required int sampleCount,
  required int sampleRate,
  required String language,
  required String originalLanguage,
}) {
  final sw = Stopwatch()..start();
  final pcm16 = pcmTransfer.materialize().asInt16List(0, sampleCount);
  final shim = _openLibraryInIsolate(libPath);
  final transcribeFn = shim.lookupFunction<_VoxBarSherpaTranscribeNative,
      _VoxBarSherpaTranscribeDart>('voxbar_sherpa_transcribe_pcm16');
  final freeFn = shim.lookupFunction<_VoxBarFreeStringNative,
      _VoxBarFreeStringDart>('voxbar_free_string');
  final modelPtr = modelDirOrFile.toNativeUtf8();
  final langPtr = language.toNativeUtf8();
  final floatBuf = calloc<Float>(sampleCount);
  try {
    for (var i = 0; i < sampleCount; i++) {
      floatBuf[i] = pcm16[i] / 32768.0;
    }
    final outPtr = transcribeFn(
      modelPtr,
      floatBuf,
      sampleCount,
      sampleRate,
      langPtr,
    );
    if (outPtr == nullptr) return null;
    try {
      final text = outPtr.toDartString().trim();
      sw.stop();
      if (text.isEmpty) return null;
      return FfiTranscriptionOutput(
        text: text,
        engine: 'ffi-sherpa-onnx',
        latencyMs: sw.elapsedMilliseconds,
        language: originalLanguage,
      );
    } finally {
      freeFn(outPtr);
    }
  } catch (_) {
    return null;
  } finally {
    calloc.free(modelPtr);
    calloc.free(langPtr);
    calloc.free(floatBuf);
  }
}

FfiLlmGenerationOutput? _runLlamaShimInIsolate({
  required String libPath,
  required String modelPath,
  required String systemPrompt,
  required String userPrompt,
  required int maxTokens,
  required int threads,
}) {
  final sw = Stopwatch()..start();
  final shim = _openLibraryInIsolate(libPath);
  final genFn = shim.lookupFunction<_VoxBarLlamaGenerateNative,
      _VoxBarLlamaGenerateDart>('voxbar_llama_generate');
  final freeFn = shim.lookupFunction<_VoxBarFreeStringNative,
      _VoxBarFreeStringDart>('voxbar_free_string');

  final modelPtr = modelPath.toNativeUtf8();
  final sysPtr = systemPrompt.toNativeUtf8();
  final userPtr = userPrompt.toNativeUtf8();
  try {
    final outPtr = genFn(
      modelPtr,
      sysPtr,
      userPtr,
      maxTokens,
      threads,
    );
    if (outPtr == nullptr) return null;
    try {
      final text = outPtr.toDartString().trim();
      sw.stop();
      if (text.isEmpty) return null;
      return FfiLlmGenerationOutput(
        text: text,
        engine: 'ffi-llama-cpp',
        latencyMs: sw.elapsedMilliseconds,
      );
    } finally {
      freeFn(outPtr);
    }
  } catch (_) {
    return null;
  } finally {
    calloc.free(modelPtr);
    calloc.free(sysPtr);
    calloc.free(userPtr);
  }
}

