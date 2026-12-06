import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;

typedef _LlamaBackendInitNative = Void Function();
typedef _LlamaBackendInitDart = void Function();

typedef _WhisperPrintSystemInfoNative = Pointer<Uint8> Function();
typedef _WhisperPrintSystemInfoDart = Pointer<Uint8> Function();

class FfiEngineAvailability {
  const FfiEngineAvailability({
    required this.engineName,
    required this.libraryLoaded,
    required this.libraryPath,
    required this.verifiedSymbols,
    required this.platform,
    required this.message,
  });

  final String engineName;
  final bool libraryLoaded;
  final String? libraryPath;
  final List<String> verifiedSymbols;
  final String platform;
  final String message;

  Map<String, dynamic> toJson() => {
        'engineName': engineName,
        'libraryLoaded': libraryLoaded,
        'libraryPath': libraryPath,
        'verifiedSymbols': verifiedSymbols,
        'platform': platform,
        'message': message,
      };
}

class MobileFfiStatusSnapshot {
  const MobileFfiStatusSnapshot({
    required this.llama,
    required this.whisper,
    required this.sherpaOnnx,
    required this.checkedAt,
  });

  final FfiEngineAvailability llama;
  final FfiEngineAvailability whisper;
  final FfiEngineAvailability sherpaOnnx;
  final DateTime checkedAt;

  bool get anyInProcessEngineReady =>
      llama.libraryLoaded || whisper.libraryLoaded || sherpaOnnx.libraryLoaded;

  List<FfiEngineAvailability> get all => [llama, whisper, sherpaOnnx];
}

/// In-process Dart FFI binding & discovery layer for mobile (Android `.so` /
/// iOS `.framework` / StaticLink) and desktop (`libllama.so`, `llama.dll`,
/// `libwhisper.so`, `libsherpa-onnx-c-api.so`) native AI runtimes.
///
/// On iOS & Android where spawning external subprocesses (`llama-server` /
/// `whisper-cli`) is restricted by OS sandboxes, VoxBar probes bundled native
/// shared libraries via `dart:ffi` and gracefully degrades to loopback HTTP
/// runtimes or the built-in offline engine when native libraries are not yet
/// packaged.
class MobileFfiEngineService {
  MobileFfiEngineService({this.additionalSearchPaths = const []});

  final List<String> additionalSearchPaths;
  final Map<String, DynamicLibrary> _loadedLibs = {};

  MobileFfiStatusSnapshot? _lastSnapshot;
  MobileFfiStatusSnapshot? get lastSnapshot => _lastSnapshot;

  /// Probes all three native C-API engines (`llama.cpp`, `whisper.cpp`,
  /// `sherpa-onnx`) and verifies expected C entrypoints via `DynamicLibrary.providesSymbol`.
  MobileFfiStatusSnapshot probeAllEngines({String? modelsDirectory}) {
    final searchDirs = <String>[
      ...additionalSearchPaths,
      if (modelsDirectory != null && modelsDirectory.isNotEmpty) ...[
        modelsDirectory,
        p.join(modelsDirectory, 'runtimes'),
        p.join(modelsDirectory, 'lib'),
      ],
      p.dirname(Platform.resolvedExecutable),
      p.join(p.dirname(Platform.resolvedExecutable), 'lib'),
    ];

    final llama = _probeLibrary(
      engineName: 'llama.cpp (In-Process LLM)',
      candidateNames: _platformLibraryNames('llama'),
      requiredSymbols: const ['llama_backend_init', 'llama_model_load_from_file'],
      optionalSymbols: const ['llama_new_context_with_model', 'llama_decode'],
      searchDirs: searchDirs,
    );

    final whisper = _probeLibrary(
      engineName: 'whisper.cpp (In-Process STT)',
      candidateNames: _platformLibraryNames('whisper'),
      requiredSymbols: const ['whisper_init_from_file_with_params', 'whisper_full'],
      optionalSymbols: const ['whisper_full_n_segments', 'whisper_print_system_info'],
      searchDirs: searchDirs,
    );

    final sherpa = _probeLibrary(
      engineName: 'sherpa-onnx (In-Process Parakeet/ASR)',
      candidateNames: _platformLibraryNames('sherpa-onnx-c-api'),
      requiredSymbols: const [
        'SherpaOnnxCreateOfflineRecognizer',
        'SherpaOnnxDecodeOfflineStream',
      ],
      optionalSymbols: const [
        'SherpaOnnxCreateOnlineRecognizer',
        'SherpaOnnxDestroyOfflineRecognizer',
      ],
      searchDirs: searchDirs,
    );

    final snap = MobileFfiStatusSnapshot(
      llama: llama,
      whisper: whisper,
      sherpaOnnx: sherpa,
      checkedAt: DateTime.now(),
    );
    _lastSnapshot = snap;
    return snap;
  }

  /// Initializes the `llama.cpp` native backend if `libllama` is loaded.
  bool tryInitLlamaBackend() {
    final lib = _loadedLibs['llama.cpp (In-Process LLM)'];
    if (lib == null || !lib.providesSymbol('llama_backend_init')) {
      return false;
    }
    try {
      final initFn = lib.lookupFunction<_LlamaBackendInitNative, _LlamaBackendInitDart>(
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
      final bytes = <int>[];
      for (var i = 0; i < 512; i++) {
        final b = ptr[i];
        if (b == 0) break;
        bytes.add(b);
      }
      return String.fromCharCodes(bytes);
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
    required String engineName,
    required List<String> candidateNames,
    required List<String> requiredSymbols,
    required List<String> optionalSymbols,
    required List<String> searchDirs,
  }) {
    DynamicLibrary? loaded;
    String? loadedPath;

    // On iOS, statically linked frameworks are exposed through DynamicLibrary.process().
    if (Platform.isIOS) {
      try {
        final procLib = DynamicLibrary.process();
        if (requiredSymbols.every(procLib.providesSymbol)) {
          loaded = procLib;
          loadedPath = 'process-static-link';
        }
      } catch (_) {}
    }

    // Check explicit filesystem candidate paths first.
    if (loaded == null) {
      for (final dir in searchDirs) {
        if (dir.isEmpty) continue;
        for (final name in candidateNames) {
          final fullPath = p.join(dir, name);
          if (!File(fullPath).existsSync()) continue;
          try {
            loaded = DynamicLibrary.open(fullPath);
            loadedPath = fullPath;
            break;
          } catch (_) {}
        }
        if (loaded != null) break;
      }
    }

    // Try system dynamic loader search path (LD_LIBRARY_PATH / jniLibs / PATH).
    if (loaded == null) {
      for (final name in candidateNames) {
        try {
          loaded = DynamicLibrary.open(name);
          loadedPath = name;
          break;
        } catch (_) {}
      }
    }

    if (loaded == null) {
      return FfiEngineAvailability(
        engineName: engineName,
        libraryLoaded: false,
        libraryPath: null,
        verifiedSymbols: const [],
        platform: Platform.operatingSystem,
        message:
            'Native FFI library (${candidateNames.first}) not bundled yet. '
            'Place the compiled ${Platform.operatingSystem} shared library in the runtimes/ or jniLibs/ folder to enable in-process execution; VoxBar automatically falls back to loopback daemon or built-in offline engine.',
      );
    }

    final verified = <String>[
      for (final sym in [...requiredSymbols, ...optionalSymbols])
        if (loaded.providesSymbol(sym)) sym,
    ];
    final hasRequired = requiredSymbols.every(loaded.providesSymbol);
    if (hasRequired) {
      _loadedLibs[engineName] = loaded;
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
