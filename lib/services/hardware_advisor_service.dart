import 'dart:io';
import 'dart:math';

import '../models/domain_models.dart';

/// Probes local CPU, RAM, GPU accelerator, and executes a short deterministic
/// arithmetic benchmark to recommend optimal TalkBar 0.3.7 local models and
/// compute mode (replicates TalkBar's Hardware Benchmark Model Advisor).
class HardwareAdvisorService {
  const HardwareAdvisorService();

  Future<HardwareBenchmarkResult> runBenchmark({
    int benchmarkIterations = 250000,
    String preferredLanguage = 'auto',
    bool? isMobileOverride,
    int? ramGbOverride,
  }) async {
    final cpuCores = Platform.numberOfProcessors;
    final totalRamGb = ramGbOverride ?? await _detectRamGb();
    final gpu = await _detectGpuAccelerator();
    final opsPerSec = _runCpuBenchmark(benchmarkIterations);
    final isMobile = isMobileOverride ?? (Platform.isAndroid || Platform.isIOS);
    final preferChinese = preferredLanguage.toLowerCase().startsWith('zh');

    final hasDedicatedGpu = gpu != 'CPU only (no dedicated GPU detected)';
    final String tierLabel;
    final String recommendedComputeMode;
    final String recommendedLlmId;
    final String recommendedAsrId;
    final String recommendedDiarizerId;

    if (isMobile) {
      if (totalRamGb >= 12) {
        tierLabel = preferChinese
            ? '旗舰手机 / 12GB+ 随身模式'
            : 'Flagship Mobile / Pocket Pro';
        recommendedComputeMode = 'balanced';
        recommendedLlmId = 'qwen3.5-2b';
        recommendedAsrId =
            preferChinese ? 'sensevoice-small-int8' : 'whisperSmall';
        recommendedDiarizerId = 'wespeaker-voxceleb-resnet34-LM';
      } else {
        tierLabel = preferChinese
            ? '手机随身 / 轻量化省电模式'
            : 'Mobile Pocket / Ultra-Light';
        recommendedComputeMode = 'low_power';
        recommendedLlmId = 'qwen3-0.6b';
        recommendedAsrId =
            preferChinese ? 'sensevoice-small-int8' : 'whisperSmall';
        recommendedDiarizerId = 'wespeaker-voxceleb-resnet34-LM';
      }
    } else if (totalRamGb >= 24 && (hasDedicatedGpu || cpuCores >= 10)) {
      tierLabel = 'Workstation / High-RAM';
      recommendedComputeMode = hasDedicatedGpu ? 'gpu_accelerated' : 'balanced';
      recommendedLlmId = 'qwen3.5-9b';
      recommendedAsrId = preferChinese ? 'whisperTurbo' : 'parakeetV3';
      recommendedDiarizerId = 'ultra-sortformer-8spk';
    } else if (totalRamGb >= 12 && cpuCores >= 6) {
      tierLabel = 'Standard Laptop / Balanced';
      recommendedComputeMode = hasDedicatedGpu ? 'gpu_accelerated' : 'balanced';
      recommendedLlmId = 'qwen3.5-4b';
      recommendedAsrId = 'whisperTurbo';
      recommendedDiarizerId = 'sortformer-4spk';
    } else if (totalRamGb >= 8) {
      tierLabel = 'Compact / 8 GB RAM';
      recommendedComputeMode = 'balanced';
      recommendedLlmId = 'qwen3.5-2b';
      recommendedAsrId =
          preferChinese ? 'sensevoice-small-int8' : 'whisperSmall';
      recommendedDiarizerId = 'wespeaker-voxceleb-resnet34-LM';
    } else {
      tierLabel = 'Ultra-Light / Low-RAM';
      recommendedComputeMode = 'low_power';
      recommendedLlmId = 'qwen3-0.6b';
      recommendedAsrId =
          preferChinese ? 'sensevoice-small-int8' : 'whisperSmall';
      recommendedDiarizerId = 'wespeaker-voxceleb-resnet34-LM';
    }

    final summary = preferChinese
        ? '${Platform.operatingSystem}（$cpuCores 核，${totalRamGb}GB 内存，$gpu）'
            '基准约 ${(opsPerSec / 1000).toStringAsFixed(0)}k ops/s → '
            '$tierLabel。推荐组合：$recommendedLlmId + $recommendedAsrId + '
            'bge-m3-q4-k-m + silero-vad + $recommendedDiarizerId（$recommendedComputeMode）。'
        : '${Platform.operatingSystem} ($cpuCores cores, ${totalRamGb}GB RAM, $gpu) '
            'scored ~${(opsPerSec / 1000).toStringAsFixed(0)}k ops/s → '
            '$tierLabel tier. Recommended: $recommendedLlmId + $recommendedAsrId + '
            'bge-m3-q4-k-m + silero-vad + $recommendedDiarizerId ($recommendedComputeMode).';

    return HardwareBenchmarkResult(
      platform: Platform.operatingSystem,
      cpuCores: cpuCores,
      totalRamGb: totalRamGb,
      gpuAccelerator: gpu,
      cpuScoreOpsPerSec: opsPerSec,
      recommendedComputeMode: recommendedComputeMode,
      recommendedLlmId: recommendedLlmId,
      recommendedAsrId: recommendedAsrId,
      recommendedEmbeddingId: 'bge-m3-q4-k-m',
      recommendedVadId: 'silero-vad',
      recommendedDiarizerId: recommendedDiarizerId,
      tierLabel: tierLabel,
      summary: summary,
      measuredAt: DateTime.now(),
    );
  }

  int _runCpuBenchmark(int iterations) {
    final sw = Stopwatch()..start();
    var acc = 1.0001;
    for (var i = 1; i <= iterations; i++) {
      acc += sin(i * 0.001) * cos(i * 0.0007);
    }
    sw.stop();
    // Prevent dead-code elimination.
    if (acc.isNaN) return 1;
    final micros = max(1, sw.elapsedMicroseconds);
    return (iterations * 1000000 ~/ micros);
  }

  Future<int> _detectRamGb() async {
    try {
      if (Platform.isLinux || Platform.isAndroid) {
        final f = File('/proc/meminfo');
        if (await f.exists()) {
          final lines = await f.readAsLines();
          for (final line in lines) {
            if (line.startsWith('MemTotal:')) {
              final parts = line.split(RegExp(r'\s+'));
              if (parts.length >= 2) {
                final kb = int.tryParse(parts[1]) ?? 0;
                if (kb > 0) return max(1, (kb / (1024 * 1024)).round());
              }
            }
          }
        }
      } else if (Platform.isMacOS || Platform.isIOS) {
        if (Platform.isIOS) return 6;
        final res = await Process.run('sysctl', ['-n', 'hw.memsize']);
        if (res.exitCode == 0) {
          final bytes = int.tryParse(res.stdout.toString().trim()) ?? 0;
          if (bytes > 0) return max(1, (bytes / (1024 * 1024 * 1024)).round());
        }
      } else if (Platform.isWindows) {
        final res = await Process.run(
          'wmic',
          ['ComputerSystem', 'get', 'TotalPhysicalMemory'],
        );
        if (res.exitCode == 0) {
          final match = RegExp(r'\d{7,}').firstMatch(res.stdout.toString());
          if (match != null) {
            final bytes = int.tryParse(match.group(0)!) ?? 0;
            if (bytes > 0) {
              return max(1, (bytes / (1024 * 1024 * 1024)).round());
            }
          }
        }
      }
    } catch (_) {
      // Fall back to safe default.
    }
    return (Platform.isAndroid || Platform.isIOS) ? 6 : 16;
  }

  Future<String> _detectGpuAccelerator() async {
    try {
      if (Platform.isIOS) {
        return 'Apple Neural Engine / Metal';
      }
      if (Platform.isAndroid) {
        return 'Mobile SoC (NNAPI / Vulkan)';
      }
      if (Platform.isMacOS) {
        return 'Apple Metal (Unified Memory)';
      }
      final nvidia = await Process.run(
        'nvidia-smi',
        ['--query-gpu=name,memory.total', '--format=csv,noheader'],
      );
      if (nvidia.exitCode == 0) {
        final first = nvidia.stdout.toString().trim().split('\n').first.trim();
        if (first.isNotEmpty) return 'CUDA / $first';
      }
      if (Platform.isLinux) {
        final lspci = await Process.run('lspci', []);
        if (lspci.exitCode == 0) {
          final lines = lspci.stdout.toString().split('\n');
          for (final l in lines) {
            if (l.contains('VGA') || l.contains('3D controller')) {
              if (l.toLowerCase().contains('nvidia') ||
                  l.toLowerCase().contains('amd') ||
                  l.toLowerCase().contains('radeon') ||
                  l.toLowerCase().contains('intel arc')) {
                return l.split(':').last.trim();
              }
            }
          }
        }
      }
    } catch (_) {
      // No GPU probe binary installed.
    }
    return 'CPU only (no dedicated GPU detected)';
  }
}
