import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import '../data/app_catalogs.dart';
import '../models/domain_models.dart';
import 'native_ffi_engine_service.dart';

/// Recommended execution location for a capability (ASR or LLM).
enum ModelRunLocation { local, cloud }

/// Hardware & runtime fit tier for an individual local model in the catalog.
enum ModelFitTier {
  /// Ideal balance of speed, quality, and RAM headroom for this machine.
  recommended,

  /// Runs smoothly on this device with comfortable memory headroom.
  good,

  /// Can run locally, but may feel slow or use most available RAM.
  tight,

  /// Exceeds comfortable RAM or CPU compute budget; Cloud LLM is recommended,
  /// though the user can still manually override if desired.
  tooHeavy,

  /// Native in-process FFI engine (or local server) for this runtime family is
  /// currently unavailable on this host.
  engineMissing,
}

/// Per-model compatibility assessment produced by [DeviceBenchmarkService].
class ModelFitAssessment {
  const ModelFitAssessment({
    required this.modelId,
    required this.kind,
    required this.tier,
    required this.estimatedRamMb,
    required this.engineAvailable,
    required this.summaryEn,
    required this.summaryZh,
  });

  final String modelId;
  final LocalModelKind kind;
  final ModelFitTier tier;
  final int estimatedRamMb;
  final bool engineAvailable;
  final String summaryEn;
  final String summaryZh;

  /// True when the user can run this model locally (even if tight/tooHeavy
  /// with a warning). Only false when the native runtime engine itself is absent.
  bool get canRunLocally => engineAvailable;

  String label({required bool isZh}) => switch (tier) {
    ModelFitTier.recommended => isZh ? '本机推荐' : 'Recommended',
    ModelFitTier.good => isZh ? '流畅运行' : 'Good Fit',
    ModelFitTier.tight => isZh ? '勉强可跑' : 'Tight Fit',
    ModelFitTier.tooHeavy => isZh ? '负载过高 · 建议云端' : 'Heavy · Cloud Suggested',
    ModelFitTier.engineMissing => isZh ? '缺少推理引擎' : 'Engine Unavailable',
  };
}

/// Snapshot of which local runtime engines are currently available on the host.
class LocalEngineAvailability {
  const LocalEngineAvailability({
    required this.onnxAsrReady,
    required this.llamaReady,
    bool? crispAsrReady,
    this.summary = '',
  }) : crispAsrReady = crispAsrReady ?? onnxAsrReady;

  factory LocalEngineAvailability.fromStatus({
    NativeFfiStatusSnapshot? ffiStatus,
    Map<String, LocalRuntimeStatus> runtimeStatuses = const {},
  }) {
    // sherpa-onnx (in-process or the ONNX worker) and CrispASR (in-process
    // or `crispasr --server`) run different model formats.
    final onnx =
        (ffiStatus?.isSherpaFfiReady ?? false) ||
        (runtimeStatuses['onnx']?.running ?? false);
    final crisp =
        (ffiStatus?.isCrispAsrFfiReady ?? false) ||
        (runtimeStatuses['asr']?.running ?? false);
    final llama =
        (ffiStatus?.isLlamaFfiReady ?? false) ||
        (runtimeStatuses['llm']?.running ?? false);
    final parts = <String>[
      if (onnx) 'ONNX ASR',
      if (crisp) 'CrispASR',
      if (llama) 'Llama FFI',
    ];
    return LocalEngineAvailability(
      onnxAsrReady: onnx,
      crispAsrReady: crisp,
      llamaReady: llama,
      summary: parts.isEmpty ? 'No local engine active' : parts.join(' · '),
    );
  }

  final bool onnxAsrReady;
  final bool crispAsrReady;
  final bool llamaReady;
  final String summary;

  bool get anyAsrReady => onnxAsrReady || crispAsrReady;

  bool supportsEngine(String runtimeEngine) {
    final e = runtimeEngine.toLowerCase();
    if (e.contains('crisp')) return crispAsrReady;
    if (e.contains('onnx') || e.contains('sherpa')) return onnxAsrReady;
    if (e.contains('llama')) return llamaReady;
    return false;
  }
}

/// Raw hardware probe measurements collected off the UI thread.
class HardwareProbeSnapshot {
  const HardwareProbeSnapshot({
    required this.platform,
    required this.cpuCores,
    required this.totalRamMb,
    required this.availableRamMb,
    required this.computeGflops,
    required this.computeScore,
    required this.benchmarkDurationMs,
  });

  final String platform;
  final int cpuCores;
  final int totalRamMb;
  final int availableRamMb;
  final double computeGflops;
  final int computeScore;
  final int benchmarkDurationMs;

  Map<String, Object?> toJson() => {
    'platform': platform,
    'cpuCores': cpuCores,
    'totalRamMb': totalRamMb,
    'availableRamMb': availableRamMb,
    'computeGflops': computeGflops,
    'computeScore': computeScore,
    'benchmarkDurationMs': benchmarkDurationMs,
  };

  static HardwareProbeSnapshot? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return HardwareProbeSnapshot(
        platform: json['platform'] as String,
        cpuCores: (json['cpuCores'] as num).toInt(),
        totalRamMb: (json['totalRamMb'] as num).toInt(),
        availableRamMb: (json['availableRamMb'] as num).toInt(),
        computeGflops: (json['computeGflops'] as num).toDouble(),
        computeScore: (json['computeScore'] as num).toInt(),
        benchmarkDurationMs: (json['benchmarkDurationMs'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Complete benchmark report & hybrid model recommendation for the current device.
///
/// ASR and LLM are evaluated **independently**:
/// - A modest machine (e.g. 6–8 GB RAM or low CPU score) often runs local
///   local ASR smoothly while struggling with multi-GB local LLMs.
/// - In that case [isHybridRecommended] is `true` (Local ASR + Cloud LLM).
/// - LLM is **never permanently locked to remote**: users can re-benchmark at
///   any time or manually override with any local model (with a clear fit warning).
class DeviceBenchmarkReport {
  const DeviceBenchmarkReport({
    required this.timestamp,
    required this.platform,
    required this.cpuCores,
    required this.totalRamMb,
    required this.availableRamMb,
    required this.computeGflops,
    required this.computeScore,
    required this.benchmarkDurationMs,
    required this.engines,
    required this.recommendedAsrLocation,
    required this.recommendedAsrModelId,
    required this.recommendedCloudSttMode,
    required this.recommendedLlmLocation,
    required this.recommendedLlmModelId,
    required this.recommendedCloudLlmPresetId,
    required this.asrReasonEn,
    required this.asrReasonZh,
    required this.llmReasonEn,
    required this.llmReasonZh,
    required this.modelFits,
  });

  final DateTime timestamp;
  final String platform;
  final int cpuCores;
  final int totalRamMb;
  final int availableRamMb;
  final double computeGflops;
  final int computeScore;
  final int benchmarkDurationMs;

  /// The hardware measurements this report was evaluated from.
  HardwareProbeSnapshot get probe => HardwareProbeSnapshot(
    platform: platform,
    cpuCores: cpuCores,
    totalRamMb: totalRamMb,
    availableRamMb: availableRamMb,
    computeGflops: computeGflops,
    computeScore: computeScore,
    benchmarkDurationMs: benchmarkDurationMs,
  );
  final LocalEngineAvailability engines;

  final ModelRunLocation recommendedAsrLocation;
  final String recommendedAsrModelId;
  final String recommendedCloudSttMode;

  final ModelRunLocation recommendedLlmLocation;
  final String? recommendedLlmModelId;
  final String recommendedCloudLlmPresetId;

  final String asrReasonEn;
  final String asrReasonZh;
  final String llmReasonEn;
  final String llmReasonZh;

  final Map<String, ModelFitAssessment> modelFits;

  /// True when local ASR is viable, while LLM is better served by a cloud model.
  bool get isHybridRecommended =>
      recommendedAsrLocation == ModelRunLocation.local &&
      recommendedLlmLocation == ModelRunLocation.cloud;

  /// True when both ASR and LLM are recommended to run locally on-device.
  bool get isFullLocalRecommended =>
      recommendedAsrLocation == ModelRunLocation.local &&
      recommendedLlmLocation == ModelRunLocation.local;

  /// Local LLM is NEVER permanently locked to remote — users can always
  /// re-benchmark or manually pick a lightweight local LLM.
  bool get isLlmLockedRemoteForever => false;

  double get totalRamGb => totalRamMb / 1024.0;

  ModelFitAssessment? fitFor(String modelId) => modelFits[modelId];

  String strategyTitle({required bool isZh}) {
    if (isFullLocalRecommended) {
      return isZh
          ? '推荐：全本地端侧模式（语音 + AI 均可本地流畅运行）'
          : 'Recommended: Full On-Device (Local ASR + Local LLM)';
    }
    if (isHybridRecommended) {
      return isZh
          ? '推荐：混合模式（本地语音转写 + 云端大模型总结）'
          : 'Recommended: Hybrid Mode (Local ASR + Cloud LLM)';
    }
    if (recommendedAsrLocation == ModelRunLocation.cloud &&
        recommendedLlmLocation == ModelRunLocation.local) {
      return isZh
          ? '推荐：混合模式（云端语音转写 + 本地 AI）'
          : 'Recommended: Hybrid Mode (Cloud STT + Local LLM)';
    }
    return isZh
        ? '推荐：云端加速模式（仍可随时手动切换回本地模型）'
        : 'Recommended: Cloud Mode (Local Override Always Available)';
  }
}

// Win32 MEMORYSTATUSEX for zero-dependency RAM inspection on Windows via dart:ffi.
final class _MemoryStatusEx extends ffi.Struct {
  @ffi.Uint32()
  external int dwLength;

  @ffi.Uint32()
  external int dwMemoryLoad;

  @ffi.Uint64()
  external int ullTotalPhys;

  @ffi.Uint64()
  external int ullAvailPhys;

  @ffi.Uint64()
  external int ullTotalPageFile;

  @ffi.Uint64()
  external int ullAvailPageFile;

  @ffi.Uint64()
  external int ullTotalVirtual;

  @ffi.Uint64()
  external int ullAvailVirtual;

  @ffi.Uint64()
  external int ullAvailExtendedVirtual;
}

typedef _GlobalMemoryStatusExNative = ffi.Int32 Function(
  ffi.Pointer<_MemoryStatusEx>,
);
typedef _GlobalMemoryStatusExDart = int Function(ffi.Pointer<_MemoryStatusEx>);

/// Cross-platform hardware microbenchmark and independent ASR / LLM advisor.
///
/// Runs all memory probes and float32 compute measurements off the UI thread
/// (`Isolate.run`), without requiring any external `.exe` or helper binary.
class DeviceBenchmarkService {
  DeviceBenchmarkService({this.probeOverride});

  /// Optional test hook to inject deterministic hardware metrics.
  final Future<HardwareProbeSnapshot> Function()? probeOverride;

  /// Probes `(totalRamMb, availableRamMb)` directly via Win32
  /// `GlobalMemoryStatusEx` without spawning PowerShell or `wmic`.
  /// Returns `null` on non-Windows platforms or if the Win32 call fails.
  static (int, int)? detectWindowsMemoryMb() => _probeWindowsMemoryMb();

  /// Measures current machine RAM, CPU cores, and float32 compute throughput
  /// (or reuses [cachedProbe]), then evaluates every model in [catalog]
  /// independently for ASR and LLM. The probe is the only costly part, so
  /// callers cache [DeviceBenchmarkReport.probe] across launches.
  Future<DeviceBenchmarkReport> runBenchmark({
    required LocalEngineAvailability engines,
    List<LocalModelSpec> catalog = AppCatalogs.localModels,
    String uiLocale = 'en',
    HardwareProbeSnapshot? cachedProbe,
  }) async {
    final HardwareProbeSnapshot probe;
    if (cachedProbe != null) {
      probe = cachedProbe;
    } else if (probeOverride != null) {
      probe = await probeOverride!();
    } else {
      probe = await Isolate.run(_probeHardwareInIsolate);
    }

    return evaluateHardware(
      probe: probe,
      engines: engines,
      catalog: catalog,
      uiLocale: uiLocale,
    );
  }

  /// Pure deterministic policy engine mapping hardware + engine readiness into
  /// independent ASR / LLM recommendations and per-model fit assessments.
  static DeviceBenchmarkReport evaluateHardware({
    required HardwareProbeSnapshot probe,
    required LocalEngineAvailability engines,
    List<LocalModelSpec> catalog = AppCatalogs.localModels,
    String uiLocale = 'en',
    DateTime? now,
  }) {
    final isZh = uiLocale.toLowerCase().startsWith('zh');
    final totalMb = probe.totalRamMb;
    final availMb = probe.availableRamMb;
    final score = probe.computeScore;

    // 1. Evaluate every model in the catalog individually.
    final fits = <String, ModelFitAssessment>{};
    for (final model in catalog) {
      fits[model.id] = assessModelFit(
        model: model,
        probe: probe,
        engines: engines,
      );
    }

    // 2. Choose ASR recommendation independently.
    ModelRunLocation asrLocation;
    String asrModelId;
    String asrReasonEn;
    String asrReasonZh;

    // Prefer an ASR model whose runtime engine is actually ready on this host.
    // Measured on a 4-core laptop-class CPU: Cohere Transcribe Q5_K (CrispASR)
    // decodes ~3-4× faster than real time with punctuation in 14 languages
    // and ~370 MB RAM; SenseVoice is ~30× faster than real time for
    // zh/en/ja/ko/yue.
    // Weak machines (low compute score or RAM) get SenseVoice even when
    // Cohere's engine is present: it is ~7× faster at similar zh/en accuracy.
    // The full Cohere Transcribe 2.0 (2B) was the most accurate model but
    // ~3.5× slower than Nano, so only fast desktops get it by default.
    final roomy = totalMb >= 6144 && score >= 30;
    final powerful = totalMb >= 16384 && availMb >= 6144 && score >= 65;
    final preferredAsrCandidates = <String>[
      if (engines.crispAsrReady && powerful) 'cohere-transcribe-2-q5_k',
      if (engines.crispAsrReady && roomy) 'cohere-transcribe-2-nano-q5_k',
      if (engines.onnxAsrReady) 'sensevoice-small-int8',
      if (engines.crispAsrReady) 'cohere-transcribe-2-nano-q5_k',
    ];

    String? bestLocalAsr;
    ModelFitAssessment? bestAsrFit;
    for (final candidateId in preferredAsrCandidates) {
      final fit = fits[candidateId];
      if (fit == null) continue;
      if (fit.engineAvailable &&
          (fit.tier == ModelFitTier.recommended ||
              fit.tier == ModelFitTier.good)) {
        bestLocalAsr = candidateId;
        bestAsrFit = fit;
        break;
      }
    }

    if (bestLocalAsr != null && bestAsrFit != null) {
      asrLocation = ModelRunLocation.local;
      asrModelId = bestLocalAsr;
      final spec = AppCatalogs.modelById(bestLocalAsr);
      final name = spec?.name ?? bestLocalAsr;
      asrReasonEn =
          'Local ASR runs smoothly on this device ($name needs ~${bestAsrFit.estimatedRamMb} MB RAM).';
      asrReasonZh =
          '本机可流畅运行本地语音转写（$name 约需 ${bestAsrFit.estimatedRamMb} MB 内存，完全离线免费）。';
    } else if (!engines.anyAsrReady) {
      asrLocation = ModelRunLocation.cloud;
      asrModelId = isZh
          ? 'sensevoice-small-int8'
          : 'cohere-transcribe-2-nano-q5_k';
      asrReasonEn = 'No local ASR native engine detected; use Cloud STT (OpenAI / Azure) or install a bundled release.';
      asrReasonZh = '当前未检测到本地语音推理库，建议使用云端语音（OpenAI / Azure），或升级内置 FFI 发行版。';
    } else {
      asrLocation = ModelRunLocation.cloud;
      asrModelId = 'sensevoice-small-int8';
      asrReasonEn =
          'Available memory (${(availMb / 1024).toStringAsFixed(1)} GB free) is tight for real-time local ASR; Cloud STT is smoother, or try the light SenseVoice model manually.';
      asrReasonZh =
          '当前可用内存偏紧（约 ${(availMb / 1024).toStringAsFixed(1)} GB），云端语音会更流畅；你仍可手动选择轻量的 SenseVoice 本地运行。';
    }

    // 3. Choose LLM recommendation independently (explicit Hybrid Mode support).
    ModelRunLocation llmLocation;
    String? llmModelId;
    String llmReasonEn;
    String llmReasonZh;

    // Ordered from most capable to lightest among catalog LLMs.
    final llmPreferenceOrder = <String>[
      if (totalMb >= 24576 && availMb >= 10240 && score >= 65) 'qwen3.5-9b',
      if (totalMb >= 16384 && availMb >= 6144 && score >= 45) 'qwen3.5-4b',
      if (totalMb >= 8192 && availMb >= 3200 && score >= 28) 'qwen3.5-2b',
      if (totalMb >= 4096 && availMb >= 1600 && score >= 16) 'qwen3-0.6b',
    ];

    String? bestLocalLlm;
    ModelFitAssessment? bestLlmFit;
    for (final candidateId in llmPreferenceOrder) {
      final fit = fits[candidateId];
      if (fit == null) continue;
      if (fit.engineAvailable &&
          (fit.tier == ModelFitTier.recommended ||
              fit.tier == ModelFitTier.good)) {
        bestLocalLlm = candidateId;
        bestLlmFit = fit;
        break;
      }
    }

    if (bestLocalLlm != null && bestLlmFit != null) {
      llmLocation = ModelRunLocation.local;
      llmModelId = bestLocalLlm;
      final spec = AppCatalogs.modelById(bestLocalLlm);
      final name = spec?.name ?? bestLocalLlm;
      llmReasonEn =
          'This device has enough RAM & CPU throughput for local $name (~${bestLlmFit.estimatedRamMb} MB). You can still switch to Cloud AI anytime.';
      llmReasonZh =
          '本机内存与算力足以运行本地大模型 $name（约需 ${bestLlmFit.estimatedRamMb} MB），也可随时切换为云端 AI 获得更强总结质量。';
    } else if (!engines.llamaReady) {
      llmLocation = ModelRunLocation.cloud;
      llmModelId = 'qwen3-0.6b';
      llmReasonEn = 'Local LLM engine is not loaded; use Cloud AI (OpenAI / Azure OpenAI / DeepSeek) while keeping ASR local. Not locked — local LLM unlocks automatically once available.';
      llmReasonZh =
          '当前未加载本地 LLM 引擎，推荐「本地语音 + 云端 AI」混合模式；这并非永久限制，安装内置库或启动本地服务后可随时切回本地。';
    } else {
      llmLocation = ModelRunLocation.cloud;
      llmModelId = 'qwen3-0.6b';
      llmReasonEn =
          'Hardware is below comfortable local LLM budget (${(availMb / 1024).toStringAsFixed(1)} GB free, score $score/100). Hybrid mode (Local ASR + Cloud LLM) is recommended, but you can still manually run Qwen3 0.6B locally or re-benchmark anytime.';
      llmReasonZh =
          '当前设备运行本地大模型会偏慢或内存吃紧（可用 ${(availMb / 1024).toStringAsFixed(1)} GB，算力 $score/100），推荐「本地语音 + 云端 LLM」混合模式；不会永久锁死远程，你仍可随时手动尝试本地 Qwen3 0.6B 或重新测速。';
    }

    // Mark the chosen local recommendations with `recommended` tier when viable.
    final refinedFits = Map<String, ModelFitAssessment>.from(fits);
    if (asrLocation == ModelRunLocation.local &&
        refinedFits.containsKey(asrModelId)) {
      final cur = refinedFits[asrModelId]!;
      refinedFits[asrModelId] = ModelFitAssessment(
        modelId: cur.modelId,
        kind: cur.kind,
        tier: ModelFitTier.recommended,
        estimatedRamMb: cur.estimatedRamMb,
        engineAvailable: cur.engineAvailable,
        summaryEn: 'Best local ASR match for this machine.',
        summaryZh: '最适合本机配置的本地语音模型。',
      );
    }
    if (llmLocation == ModelRunLocation.local &&
        refinedFits.containsKey(llmModelId)) {
      final cur = refinedFits[llmModelId]!;
      refinedFits[llmModelId] = ModelFitAssessment(
        modelId: cur.modelId,
        kind: cur.kind,
        tier: ModelFitTier.recommended,
        estimatedRamMb: cur.estimatedRamMb,
        engineAvailable: cur.engineAvailable,
        summaryEn:
            'Best local LLM balance of speed & quality for this machine.',
        summaryZh: '最适合本机内存与算力的本地大模型。',
      );
    }

    return DeviceBenchmarkReport(
      timestamp: now ?? DateTime.now(),
      platform: probe.platform,
      cpuCores: probe.cpuCores,
      totalRamMb: probe.totalRamMb,
      availableRamMb: probe.availableRamMb,
      computeGflops: probe.computeGflops,
      computeScore: probe.computeScore,
      benchmarkDurationMs: probe.benchmarkDurationMs,
      engines: engines,
      recommendedAsrLocation: asrLocation,
      recommendedAsrModelId: asrModelId,
      recommendedCloudSttMode: isZh ? 'azure' : 'openai',
      recommendedLlmLocation: llmLocation,
      recommendedLlmModelId: llmModelId,
      recommendedCloudLlmPresetId: 'openai-byok',
      asrReasonEn: asrReasonEn,
      asrReasonZh: asrReasonZh,
      llmReasonEn: llmReasonEn,
      llmReasonZh: llmReasonZh,
      modelFits: refinedFits,
    );
  }

  /// Estimates memory footprint and computes the fit tier for a single model.
  static ModelFitAssessment assessModelFit({
    required LocalModelSpec model,
    required HardwareProbeSnapshot probe,
    required LocalEngineAvailability engines,
  }) {
    final sizeMb = max(32, (model.sizeBytes / (1024 * 1024)).round());
    final estimatedRamMb = switch (model.kind) {
      LocalModelKind.llm => (sizeMb * 1.45).round() + 600,
      LocalModelKind.asr => (sizeMb * 1.35).round() + 260,
      LocalModelKind.embedding => (sizeMb * 1.30).round() + 220,
      LocalModelKind.vad ||
      LocalModelKind.diarizer ||
      LocalModelKind.speaker => sizeMb + 128,
    };

    // VAD, diarizer and speaker models run in the sherpa-onnx shim; check the
    // engine for ASR, LLM, and embedding models.
    final engineAvailable = switch (model.kind) {
      LocalModelKind.vad ||
      LocalModelKind.diarizer ||
      LocalModelKind.speaker => true,
      _ => engines.supportsEngine(model.runtimeEngine),
    };

    if (!engineAvailable) {
      return ModelFitAssessment(
        modelId: model.id,
        kind: model.kind,
        tier: ModelFitTier.engineMissing,
        estimatedRamMb: estimatedRamMb,
        engineAvailable: false,
        summaryEn:
            'Runtime engine (${model.runtimeEngine}) is not loaded on this host.',
        summaryZh: '本机尚未加载 ${model.runtimeEngine} 推理引擎。',
      );
    }

    final reqRamMb = max(model.ramRequirementGb * 1024, estimatedRamMb);
    final totalOk = probe.totalRamMb >= reqRamMb;
    final availComfortable = probe.availableRamMb >= (estimatedRamMb * 1.15);
    final availTight = probe.availableRamMb >= (estimatedRamMb * 0.78);

    // LLMs are significantly more CPU-compute sensitive than ASR models.
    final computeOk = model.kind == LocalModelKind.llm
        ? (sizeMb >= 4000
              ? probe.computeScore >= 55
              : sizeMb >= 2000
              ? probe.computeScore >= 38
              : sizeMb >= 1000
              ? probe.computeScore >= 24
              : probe.computeScore >= 14)
        : probe.computeScore >= 8;

    if (totalOk && availComfortable && computeOk) {
      return ModelFitAssessment(
        modelId: model.id,
        kind: model.kind,
        tier: ModelFitTier.good,
        estimatedRamMb: estimatedRamMb,
        engineAvailable: true,
        summaryEn:
            'Fits comfortably (~$estimatedRamMb MB RAM, compute ${probe.computeScore}/100).',
        summaryZh:
            '可流畅运行（约需 $estimatedRamMb MB 内存，算力 ${probe.computeScore}/100）。',
      );
    }

    if ((probe.totalRamMb >= (estimatedRamMb * 1.15)) && availTight) {
      return ModelFitAssessment(
        modelId: model.id,
        kind: model.kind,
        tier: ModelFitTier.tight,
        estimatedRamMb: estimatedRamMb,
        engineAvailable: true,
        summaryEn:
            'Usable but tight (~$estimatedRamMb MB RAM); response speed may be slower.',
        summaryZh: '可以运行但资源偏紧（约需 $estimatedRamMb MB 内存），响应速度可能较慢。',
      );
    }

    return ModelFitAssessment(
      modelId: model.id,
      kind: model.kind,
      tier: ModelFitTier.tooHeavy,
      estimatedRamMb: estimatedRamMb,
      engineAvailable: true,
      summaryEn:
          'Needs ~$estimatedRamMb MB RAM; Cloud AI or a smaller model is recommended (manual override allowed).',
      summaryZh: '约需 $estimatedRamMb MB 内存，超出本机舒适区间，建议使用更小模型或云端 AI（仍可手动强行启用）。',
    );
  }
}

/// Top-level isolate entry point so hardware probing + float32 compute
/// benchmark never block the Flutter UI thread.
HardwareProbeSnapshot _probeHardwareInIsolate() {
  final sw = Stopwatch()..start();
  final cores = max(1, Platform.numberOfProcessors);
  final mem = _detectMemoryMb(cores);
  final gflops = _runFloat32ComputeLoop();
  sw.stop();

  // Combine single-thread float32 throughput + core count into a 0..100 score.
  // Typical Dart VM float32 dot-product loop: ~0.15-0.4 GFLOP/s on low-end
  // mobile/VM, ~0.8-2.5 GFLOP/s on modern x64/ARM64 laptops/desktops.
  final singleThreadPart = (gflops * 35.0).clamp(0.0, 65.0);
  final corePart = (min(cores, 16) * 2.2).clamp(2.0, 35.0);
  final score = (singleThreadPart + corePart).round().clamp(5, 100);

  return HardwareProbeSnapshot(
    platform: Platform.operatingSystem,
    cpuCores: cores,
    totalRamMb: mem.$1,
    availableRamMb: mem.$2,
    computeGflops: double.parse(gflops.toStringAsFixed(2)),
    computeScore: score,
    benchmarkDurationMs: max(1, sw.elapsedMilliseconds),
  );
}

/// Executes a deterministic float32 matrix/vector dot-product microbenchmark
/// (~16M FLOPs, taking ~15-60ms on desktop/mobile) and returns GFLOP/s.
double _runFloat32ComputeLoop() {
  const n = 2048;
  const rounds = 2000;
  final a = Float32List(n);
  final b = Float32List(n);
  for (var i = 0; i < n; i++) {
    a[i] = ((i % 97) - 48) * 0.013;
    b[i] = ((i % 89) - 44) * 0.017;
  }

  final sw = Stopwatch()..start();
  var sink = 0.0;
  for (var r = 0; r < rounds; r++) {
    var acc0 = 0.0;
    var acc1 = 0.0;
    var acc2 = 0.0;
    var acc3 = 0.0;
    for (var i = 0; i < n; i += 4) {
      acc0 += a[i] * b[i];
      acc1 += a[i + 1] * b[i + 1];
      acc2 += a[i + 2] * b[i + 2];
      acc3 += a[i + 3] * b[i + 3];
    }
    sink += (acc0 + acc1 + acc2 + acc3) * 1e-6;
  }
  sw.stop();
  // Prevent dead-code elimination.
  if (sink.isNaN) return 0.05;

  final totalFlops = 2.0 * n * rounds; // mul + add per element
  final seconds = max(0.001, sw.elapsedMicroseconds / 1e6);
  return totalFlops / (seconds * 1e9);
}

(int, int)? _probeWindowsMemoryMb() {
  if (!Platform.isWindows) return null;
  try {
    final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
    final fn = kernel32
        .lookupFunction<_GlobalMemoryStatusExNative, _GlobalMemoryStatusExDart>(
          'GlobalMemoryStatusEx',
        );
    final size = ffi.sizeOf<_MemoryStatusEx>();
    final ptr = _callocBytes(size).cast<_MemoryStatusEx>();
    try {
      ptr.ref.dwLength = size;
      if (fn(ptr) != 0) {
        final totalMb = (ptr.ref.ullTotalPhys ~/ (1024 * 1024)).clamp(
          512,
          1048576,
        );
        final availMb = (ptr.ref.ullAvailPhys ~/ (1024 * 1024)).clamp(
          256,
          totalMb,
        );
        return (totalMb, availMb);
      }
    } finally {
      _freeBytes(ptr.cast<ffi.Uint8>());
    }
  } catch (_) {
    return null;
  }
  return null;
}

/// Returns `(totalRamMb, availableRamMb)` without spawning external tools on
/// Windows, Linux, or Android.
(int, int) _detectMemoryMb(int cores) {
  try {
    if (Platform.isWindows) {
      final winMem = _probeWindowsMemoryMb();
      if (winMem != null) return winMem;
    }

    if (Platform.isLinux || Platform.isAndroid) {
      final file = File('/proc/meminfo');
      if (file.existsSync()) {
        int? totalKb;
        int? availKb;
        int? freeKb;
        for (final line in file.readAsLinesSync()) {
          if (line.startsWith('MemTotal:')) {
            totalKb = _parseMemInfoKb(line);
          } else if (line.startsWith('MemAvailable:')) {
            availKb = _parseMemInfoKb(line);
          } else if (line.startsWith('MemFree:')) {
            freeKb = _parseMemInfoKb(line);
          }
        }
        if (totalKb != null && totalKb > 0) {
          final totalMb = (totalKb ~/ 1024).clamp(512, 1048576);
          final effectiveAvailKb = availKb ?? freeKb ?? (totalKb ~/ 2);
          final availMb = (effectiveAvailKb ~/ 1024).clamp(256, totalMb);
          return (totalMb, availMb);
        }
      }
    }

    if (Platform.isMacOS) {
      final res = Process.runSync('sysctl', const ['-n', 'hw.memsize']);
      if (res.exitCode == 0) {
        final bytes = int.tryParse(res.stdout.toString().trim());
        if (bytes != null && bytes > 0) {
          final totalMb = (bytes ~/ (1024 * 1024)).clamp(1024, 1048576);
          return (totalMb, (totalMb * 0.55).round());
        }
      }
    }
  } catch (_) {
    // Fall back to conservative platform estimate below.
  }

  // Conservative fallback (e.g., sandboxed iOS where sysctl/procfs is unavailable).
  if (Platform.isIOS) {
    final totalMb = cores >= 6 ? 6144 : 4096;
    return (totalMb, (totalMb * 0.45).round());
  }
  final fallbackTotal = cores >= 12
      ? 16384
      : cores >= 6
      ? 8192
      : 4096;
  return (fallbackTotal, (fallbackTotal * 0.50).round());
}

int? _parseMemInfoKb(String line) {
  final match = RegExp(r'(\d+)').firstMatch(line);
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}

// Tiny zero-dependency heap allocator via C runtime (msvcrt on Windows) so
// `device_benchmark_service.dart` doesn't need extra native helper files.
ffi.Pointer<ffi.Uint8> _callocBytes(int count) {
  final crt = ffi.DynamicLibrary.open('msvcrt.dll');
  final callocFn = crt
      .lookupFunction<
        ffi.Pointer<ffi.Uint8> Function(ffi.IntPtr, ffi.IntPtr),
        ffi.Pointer<ffi.Uint8> Function(int, int)
      >('calloc');
  return callocFn(1, count);
}

void _freeBytes(ffi.Pointer<ffi.Uint8> ptr) {
  if (ptr.address == 0) return;
  final crt = ffi.DynamicLibrary.open('msvcrt.dll');
  final freeFn = crt
      .lookupFunction<
        ffi.Void Function(ffi.Pointer<ffi.Uint8>),
        void Function(ffi.Pointer<ffi.Uint8>)
      >('free');
  freeFn(ptr);
}
