import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/app_catalogs.dart';
import '../models/domain_models.dart';

class _ManagedRuntimeProcess {
  _ManagedRuntimeProcess({
    required this.role,
    required this.process,
    required this.endpointUrl,
    required this.modelId,
    required this.modelPath,
    required this.binaryPath,
  });

  final String role;
  final Process process;
  final String endpointUrl;
  final String modelId;
  final String modelPath;
  final String binaryPath;
  final List<String> logs = <String>[];
  bool exited = false;
  int? exitCode;

  void appendLog(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    logs.add(trimmed);
    if (logs.length > 40) {
      logs.removeRange(0, logs.length - 40);
    }
  }
}

/// Manages local loopback inference daemons (TalkBar 0.3.7 parity) on desktop
/// platforms (Windows, macOS, Linux):
/// - `llm`: `llama-server` on `settings.llamaServerUrl` (default :8081)
/// - `whisper`: `whisper-server` on `settings.whisperServerUrl` (default :8082)
/// - `embedding`: `llama-server --embeddings` (BGE-M3) on `settings.embeddingServerUrl` (:8083)
/// - `onnx`: `voxbar_onnx_worker.py` (Silero VAD, Sortformer/WeSpeaker/Nemotron,
///   Parakeet/Orukeet/GigaAM/Canary) on `settings.onnxWorkerUrl` (:8084)
class LocalRuntimeService {
  LocalRuntimeService({
    http.Client? httpClient,
    this.customRuntimesDir,
  }) : _http = httpClient ?? http.Client();

  final http.Client _http;
  final String? customRuntimesDir;
  final Map<String, _ManagedRuntimeProcess> _processes = {};
  final Map<String, Future<LocalRuntimeStatus>> _startingRoles = {};

  static const List<String> allRoles = ['llm', 'whisper', 'embedding', 'onnx'];

  static bool isLoopbackHost(String host) {
    final norm = host.trim().toLowerCase();
    return norm.isEmpty ||
        norm == '127.0.0.1' ||
        norm == 'localhost' ||
        norm == '::1' ||
        norm == '[::1]';
  }

  String _resolveBindHost(Uri uri, WorkspaceSettings settings) {
    final host = uri.host.isEmpty ? '127.0.0.1' : uri.host;
    if (settings.privateAiMode && !isLoopbackHost(host)) {
      return '127.0.0.1';
    }
    return host;
  }

  int _clampPort(Uri uri, int fallback) {
    if (!uri.hasPort) return fallback;
    final port = uri.port;
    return (port >= 1024 && port <= 65535) ? port : fallback;
  }

  bool get supportsProcessManagement =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  void dispose() {
    unawaited(stopAll());
    _http.close();
  }

  Future<String?> runtimesBinDirectory() async {
    if (customRuntimesDir != null) return customRuntimesDir;
    try {
      final support = await getApplicationSupportDirectory();
      return p.join(support.path, 'runtimes', 'bin');
    } catch (_) {
      return null;
    }
  }

  /// Resolves an executable binary on desktop platforms from:
  /// 1. Explicit user-configured path
  /// 2. VoxBar local `runtimes/bin/` directory
  /// 3. System `PATH`
  Future<String?> findExecutable({
    required String configuredPath,
    required List<String> candidateNames,
  }) async {
    if (!supportsProcessManagement) return null;

    final trimmed = configuredPath.trim();
    if (trimmed.isNotEmpty && File(trimmed).existsSync()) {
      return trimmed;
    }

    final ext = Platform.isWindows ? '.exe' : '';
    final names = <String>[
      for (final n in candidateNames)
        if (Platform.isWindows && !n.toLowerCase().endsWith('.exe'))
          '$n$ext'
        else
          n,
    ];

    final binDir = await runtimesBinDirectory();
    if (binDir != null) {
      for (final name in names) {
        final candidate = p.join(binDir, name);
        if (File(candidate).existsSync()) return candidate;
      }
    }

    final pathEnv = Platform.environment['PATH'] ?? '';
    final sep = Platform.isWindows ? ';' : ':';
    for (final dir in pathEnv.split(sep)) {
      if (dir.trim().isEmpty) continue;
      for (final name in names) {
        final candidate = p.join(dir, name);
        if (File(candidate).existsSync()) return candidate;
      }
    }
    return null;
  }

  Future<String?> findOnnxWorkerScript(WorkspaceSettings settings) async {
    final explicit = settings.onnxWorkerScriptPath.trim();
    if (explicit.isNotEmpty && File(explicit).existsSync()) {
      return explicit;
    }

    final candidates = <String>[
      p.join(Directory.current.path, 'scripts', 'voxbar_onnx_worker.py'),
      p.join(
        p.dirname(Platform.resolvedExecutable),
        'scripts',
        'voxbar_onnx_worker.py',
      ),
    ];
    final binDir = await runtimesBinDirectory();
    if (binDir != null) {
      candidates.add(p.join(p.dirname(binDir), 'voxbar_onnx_worker.py'));
    }

    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  Future<String?> findPythonExecutable() async {
    final binDir = await runtimesBinDirectory();
    if (binDir != null) {
      final venvRoot = p.join(p.dirname(binDir), 'onnx_venv');
      final venvPy = Platform.isWindows
          ? p.join(venvRoot, 'Scripts', 'python.exe')
          : p.join(venvRoot, 'bin', 'python3');
      if (File(venvPy).existsSync()) return venvPy;
    }
    return findExecutable(
      configuredPath: '',
      candidateNames:
          Platform.isWindows ? const ['python', 'python3'] : const ['python3', 'python'],
    );
  }

  Future<bool> probeHealth(String endpointUrl) async {
    try {
      final base = endpointUrl.replaceAll(RegExp(r'/+$'), '');
      final resp = await _http
          .get(Uri.parse('$base/health'))
          .timeout(const Duration(seconds: 2));
      return resp.statusCode >= 200 && resp.statusCode < 500;
    } catch (_) {
      return false;
    }
  }

  String endpointForRole(String role, WorkspaceSettings settings) =>
      switch (role) {
        'llm' => settings.llamaServerUrl,
        'whisper' => settings.whisperServerUrl,
        'embedding' => settings.embeddingServerUrl,
        'onnx' => settings.onnxWorkerUrl,
        _ => settings.llamaServerUrl,
      };

  Future<Map<String, LocalRuntimeStatus>> inspectAllStatuses(
    WorkspaceSettings settings,
  ) async {
    final entries = await Future.wait(
      allRoles.map((role) async {
        final status = await inspectRoleStatus(role, settings);
        return MapEntry(role, status);
      }),
    );
    return Map<String, LocalRuntimeStatus>.fromEntries(entries);
  }

  Future<LocalRuntimeStatus> inspectRoleStatus(
    String role,
    WorkspaceSettings settings,
  ) async {
    final endpoint = endpointForRole(role, settings);
    final managed = _processes[role];
    final alive = managed != null && !managed.exited;
    final healthy = await probeHealth(endpoint);

    String binaryPath = '';
    if (alive) {
      binaryPath = managed.binaryPath;
    } else {
      binaryPath = await _discoverBinaryForRole(role, settings) ?? '';
    }

    final activeModelId = switch (role) {
      'llm' => alive ? managed.modelId : settings.activeLocalModelId,
      'embedding' => alive ? managed.modelId : settings.activeEmbeddingModelId,
      'whisper' => alive ? managed.modelId : settings.activeAsrModelId,
      'onnx' => alive ? managed.modelId : settings.activeAsrModelId,
      _ => '',
    };

    String msg;
    if (healthy && alive) {
      msg = 'Running (PID ${managed.process.pid}) · model: $activeModelId';
    } else if (healthy) {
      msg = 'External loopback server reachable at $endpoint';
    } else if (alive) {
      msg = 'Starting (PID ${managed.process.pid}) — loading model weights...';
    } else if (!supportsProcessManagement) {
      msg = 'In-process/external endpoint only on ${Platform.operatingSystem}';
    } else if (binaryPath.isEmpty) {
      msg = _missingBinaryHint(role);
    } else {
      msg = 'Stopped · binary ready (${p.basename(binaryPath)})';
    }

    return LocalRuntimeStatus(
      role: role,
      endpointUrl: endpoint,
      running: healthy || alive,
      managedByApp: alive,
      activeModelId: activeModelId,
      activeModelPath: alive ? managed.modelPath : '',
      binaryPath: binaryPath,
      pid: alive ? managed.process.pid : null,
      message: msg,
      recentLogs: managed != null ? List<String>.from(managed.logs) : const [],
    );
  }

  /// Returns `true` when [binaryPath] points to a CrispASR executable
  /// (`crispasr`, `crispasr-server`, `crispasr.exe`, etc.), which requires
  /// `--server` to start its whisper.cpp-compatible `/inference` HTTP endpoint
  /// for Cohere Transcribe 2.0 Nano GGUF models.
  static bool isCrispAsrBinary(String binaryPath) {
    final normalized = binaryPath.trim().replaceAll('\\', '/');
    final base = p.posix.basenameWithoutExtension(normalized).toLowerCase();
    return base == 'crispasr' ||
        base.startsWith('crispasr-') ||
        base.startsWith('crispasr_');
  }

  /// Builds CLI arguments for either `whisper-server` or `crispasr --server`.
  static List<String> buildAsrServerArgs({
    required String binaryPath,
    required String modelPath,
    required String host,
    required int port,
  }) {
    if (isCrispAsrBinary(binaryPath)) {
      return <String>[
        '--server',
        '-m',
        modelPath,
        '--host',
        host,
        '--port',
        '$port',
      ];
    }
    return <String>[
      '-m',
      modelPath,
      '--host',
      host,
      '--port',
      '$port',
    ];
  }

  /// Discovers the local HTTP ASR executable for [runtimeEngine] (`crispasr`
  /// for Cohere Transcribe GGUF, or `whisper.cpp` for Whisper GGML models).
  Future<String?> discoverAsrBinary({
    required WorkspaceSettings settings,
    required String runtimeEngine,
  }) async {
    final configured = settings.whisperServerPath.trim();
    if (runtimeEngine == 'crispasr') {
      final configuredCrisp =
          configured.isNotEmpty && isCrispAsrBinary(configured)
              ? configured
              : '';
      return findExecutable(
        configuredPath: configuredCrisp,
        candidateNames: const ['crispasr', 'crispasr-server', 'crispasr_server'],
      );
    }
    return findExecutable(
      configuredPath: configured,
      candidateNames: const ['whisper-server', 'whisper_server'],
    );
  }

  Future<String?> _discoverBinaryForRole(
    String role,
    WorkspaceSettings settings,
  ) async {
    switch (role) {
      case 'llm':
      case 'embedding':
        return findExecutable(
          configuredPath: settings.llamaServerPath,
          candidateNames: const ['llama-server', 'llama_server', 'server'],
        );
      case 'whisper':
        final activeEngine =
            AppCatalogs.modelById(settings.activeAsrModelId)?.runtimeEngine ??
                'whisper.cpp';
        return discoverAsrBinary(
          settings: settings,
          runtimeEngine:
              activeEngine == 'crispasr' ? 'crispasr' : 'whisper.cpp',
        );
      case 'onnx':
        final script = await findOnnxWorkerScript(settings);
        if (script == null) return null;
        return findPythonExecutable();
      default:
        return null;
    }
  }

  String _missingBinaryHint(String role, {String? runtimeEngine}) {
    if (role == 'whisper' && runtimeEngine == 'crispasr') {
      return 'crispasr not found. Install CrispASR (https://github.com/CrispStrobe/CrispASR) on PATH or configure whisperServerPath to the crispasr binary for Cohere Transcribe 2.0 Nano GGUF.';
    }
    return switch (role) {
      'llm' || 'embedding' =>
        'llama-server not found. Run scripts/setup_local_runtimes or configure llamaServerPath.',
      'whisper' =>
        'whisper-server not found. Run scripts/setup_local_runtimes or configure whisperServerPath.',
      'onnx' =>
        'Python 3 / scripts/voxbar_onnx_worker.py not found. Run scripts/setup_local_runtimes.',
      _ => 'Runtime binary not configured.',
    };
  }

  /// Starts `llama-server` for the active local LLM GGUF model on loopback.
  Future<LocalRuntimeStatus> startLlmServer({
    required WorkspaceSettings settings,
    required LocalModelSpec model,
    required String modelPath,
  }) =>
      _serializeRoleStart('llm', () async {
        if (!supportsProcessManagement) {
          return inspectRoleStatus('llm', settings);
        }
        if (modelPath.trim().isEmpty || !File(modelPath).existsSync()) {
          return LocalRuntimeStatus(
            role: 'llm',
            endpointUrl: settings.llamaServerUrl,
            running: false,
            managedByApp: false,
            activeModelId: model.id,
            message: 'Model file not found on disk: $modelPath',
          );
        }
        final binary = await _discoverBinaryForRole('llm', settings);
        if (binary == null) {
          return LocalRuntimeStatus(
            role: 'llm',
            endpointUrl: settings.llamaServerUrl,
            running: false,
            managedByApp: false,
            activeModelId: model.id,
            message: _missingBinaryHint('llm'),
          );
        }
        await stopRole('llm');

        final uri = Uri.parse(settings.llamaServerUrl);
        final host = _resolveBindHost(uri, settings);
        final port = _clampPort(uri, 8081);
        final ctxSize = settings.localContextSize.clamp(512, 131072);
        final gpuLayers = settings.localGpuLayers.clamp(0, 999);
        final args = <String>[
          '-m',
          modelPath,
          '--host',
          host,
          '--port',
          '$port',
          '-c',
          '$ctxSize',
          '-ngl',
          '$gpuLayers',
          '--alias',
          model.id,
        ];

        return _spawnAndTrack(
          role: 'llm',
          binary: binary,
          args: args,
          endpointUrl: settings.llamaServerUrl,
          modelId: model.id,
          modelPath: modelPath,
          settings: settings,
        );
      });

  /// Starts `llama-server --embeddings` for BGE-M3 vector RAG on loopback.
  Future<LocalRuntimeStatus> startEmbeddingServer({
    required WorkspaceSettings settings,
    required LocalModelSpec model,
    required String modelPath,
  }) =>
      _serializeRoleStart('embedding', () async {
        if (!supportsProcessManagement) {
          return inspectRoleStatus('embedding', settings);
        }
        if (modelPath.trim().isEmpty || !File(modelPath).existsSync()) {
          return LocalRuntimeStatus(
            role: 'embedding',
            endpointUrl: settings.embeddingServerUrl,
            running: false,
            managedByApp: false,
            activeModelId: model.id,
            message: 'Embedding model file not found on disk: $modelPath',
          );
        }
        final binary = await _discoverBinaryForRole('embedding', settings);
        if (binary == null) {
          return LocalRuntimeStatus(
            role: 'embedding',
            endpointUrl: settings.embeddingServerUrl,
            running: false,
            managedByApp: false,
            activeModelId: model.id,
            message: _missingBinaryHint('embedding'),
          );
        }
        await stopRole('embedding');

        final uri = Uri.parse(settings.embeddingServerUrl);
        final host = _resolveBindHost(uri, settings);
        final port = _clampPort(uri, 8083);
        final gpuLayers = settings.localGpuLayers.clamp(0, 999);
        final args = <String>[
          '-m',
          modelPath,
          '--embeddings',
          '--pooling',
          'mean',
          '--host',
          host,
          '--port',
          '$port',
          '-ngl',
          '$gpuLayers',
          '--alias',
          model.id,
        ];

        return _spawnAndTrack(
          role: 'embedding',
          binary: binary,
          args: args,
          endpointUrl: settings.embeddingServerUrl,
          modelId: model.id,
          modelPath: modelPath,
          settings: settings,
        );
      });

  /// Starts `whisper-server` for local GGML Whisper transcription on loopback.
  Future<LocalRuntimeStatus> startWhisperServer({
    required WorkspaceSettings settings,
    required LocalModelSpec model,
    required String modelPath,
  }) =>
      _serializeRoleStart('whisper', () async {
        if (!supportsProcessManagement) {
          return inspectRoleStatus('whisper', settings);
        }
        if (modelPath.trim().isEmpty || !File(modelPath).existsSync()) {
          return LocalRuntimeStatus(
            role: 'whisper',
            endpointUrl: settings.whisperServerUrl,
            running: false,
            managedByApp: false,
            activeModelId: model.id,
            message: 'Whisper model file not found on disk: $modelPath',
          );
        }
        final binary = await discoverAsrBinary(
          settings: settings,
          runtimeEngine: model.runtimeEngine,
        );
        if (binary == null) {
          return LocalRuntimeStatus(
            role: 'whisper',
            endpointUrl: settings.whisperServerUrl,
            running: false,
            managedByApp: false,
            activeModelId: model.id,
            message: _missingBinaryHint(
              'whisper',
              runtimeEngine: model.runtimeEngine,
            ),
          );
        }
        await stopRole('whisper');

        final uri = Uri.parse(settings.whisperServerUrl);
        final host = _resolveBindHost(uri, settings);
        final port = _clampPort(uri, 8082);
        final args = buildAsrServerArgs(
          binaryPath: binary,
          modelPath: modelPath,
          host: host,
          port: port,
        );

        return _spawnAndTrack(
          role: 'whisper',
          binary: binary,
          args: args,
          endpointUrl: settings.whisperServerUrl,
          modelId: model.id,
          modelPath: modelPath,
          settings: settings,
        );
      });

  /// Starts `scripts/voxbar_onnx_worker.py` on loopback for Silero VAD,
  /// Sortformer/WeSpeaker/Nemotron diarization, and Parakeet/Orukeet/GigaAM/
  /// Canary ONNX ASR models.
  Future<LocalRuntimeStatus> startOnnxWorker({
    required WorkspaceSettings settings,
    required String modelsDir,
    String? asrModelPath,
    String? vadModelPath,
    String? diarizerModelPath,
  }) =>
      _serializeRoleStart('onnx', () async {
        if (!supportsProcessManagement) {
          return inspectRoleStatus('onnx', settings);
        }
        final python = await findPythonExecutable();
        final script = await findOnnxWorkerScript(settings);
        if (python == null || script == null) {
          return LocalRuntimeStatus(
            role: 'onnx',
            endpointUrl: settings.onnxWorkerUrl,
            running: false,
            managedByApp: false,
            activeModelId: settings.activeAsrModelId,
            message: _missingBinaryHint('onnx'),
          );
        }
        await stopRole('onnx');

        final uri = Uri.parse(settings.onnxWorkerUrl);
        final host = _resolveBindHost(uri, settings);
        final port = _clampPort(uri, 8084);
        final args = <String>[
          script,
          '--host',
          host,
          '--port',
          '$port',
          '--models-dir',
          modelsDir,
          if (asrModelPath != null && asrModelPath.isNotEmpty) ...[
            '--asr-model',
            asrModelPath,
            '--asr-id',
            settings.activeAsrModelId,
          ],
          if (vadModelPath != null && vadModelPath.isNotEmpty) ...[
            '--vad-model',
            vadModelPath,
          ],
          if (diarizerModelPath != null && diarizerModelPath.isNotEmpty) ...[
            '--diarizer-model',
            diarizerModelPath,
            '--diarizer-id',
            settings.activeDiarizerModelId,
          ],
        ];

        return _spawnAndTrack(
          role: 'onnx',
          binary: python,
          args: args,
          endpointUrl: settings.onnxWorkerUrl,
          modelId: settings.activeAsrModelId,
          modelPath: asrModelPath ?? modelsDir,
          settings: settings,
        );
      });

  Future<LocalRuntimeStatus> _serializeRoleStart(
    String role,
    Future<LocalRuntimeStatus> Function() action,
  ) {
    final pending = _startingRoles[role];
    if (pending != null) return pending;
    final future = action().whenComplete(() {
      _startingRoles.remove(role);
    });
    _startingRoles[role] = future;
    return future;
  }

  /// Stops and re-inspects [role], returning the refreshed status.
  Future<LocalRuntimeStatus> restartRole({
    required String role,
    required WorkspaceSettings settings,
    LocalModelSpec? model,
    String? modelPath,
    String? modelsDir,
  }) async {
    await stopRole(role);
    if (role == 'llm' && model != null && modelPath != null) {
      return startLlmServer(settings: settings, model: model, modelPath: modelPath);
    }
    if (role == 'embedding' && model != null && modelPath != null) {
      return startEmbeddingServer(settings: settings, model: model, modelPath: modelPath);
    }
    if (role == 'whisper' && model != null && modelPath != null) {
      return startWhisperServer(settings: settings, model: model, modelPath: modelPath);
    }
    if (role == 'onnx' && modelsDir != null) {
      return startOnnxWorker(settings: settings, modelsDir: modelsDir);
    }
    return inspectRoleStatus(role, settings);
  }

  Future<LocalRuntimeStatus> _spawnAndTrack({
    required String role,
    required String binary,
    required List<String> args,
    required String endpointUrl,
    required String modelId,
    required String modelPath,
    required WorkspaceSettings settings,
  }) async {
    try {
      final proc = await Process.start(binary, args);
      final managed = _ManagedRuntimeProcess(
        role: role,
        process: proc,
        endpointUrl: endpointUrl,
        modelId: modelId,
        modelPath: modelPath,
        binaryPath: binary,
      );
      _processes[role] = managed;

      proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(managed.appendLog, onError: (_) {});
      proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(managed.appendLog, onError: (_) {});
      unawaited(proc.exitCode.then((code) {
        managed.exited = true;
        managed.exitCode = code;
      }));

      // Poll briefly for quick readiness (up to 3 seconds) so UI gets immediate
      // healthy feedback for fast workers while not blocking on large GGUF loads.
      for (var i = 0; i < 6; i++) {
        if (managed.exited) break;
        if (await probeHealth(endpointUrl)) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }

      return await inspectRoleStatus(role, settings);
    } catch (e) {
      return LocalRuntimeStatus(
        role: role,
        endpointUrl: endpointUrl,
        running: false,
        managedByApp: false,
        activeModelId: modelId,
        binaryPath: binary,
        message: 'Failed to launch $role runtime: $e',
      );
    }
  }

  Future<void> stopRole(String role) async {
    final managed = _processes.remove(role);
    if (managed == null || managed.exited) return;
    try {
      if (Platform.isWindows) {
        managed.process.kill();
      } else {
        managed.process.kill(ProcessSignal.sigterm);
      }
      await managed.process.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          try {
            managed.process.kill(ProcessSignal.sigkill);
          } catch (_) {
            managed.process.kill();
          }
          return -9;
        },
      );
    } catch (_) {}
    managed.exited = true;
  }

  Future<void> stopAll() async {
    final roles = _processes.keys.toList();
    for (final role in roles) {
      await stopRole(role);
    }
  }
}
