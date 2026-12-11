import 'package:material_ui/material_ui.dart';

import '../../services/device_benchmark_service.dart';
import '../../theme/voxbar_theme.dart';
import 'vb_primitives.dart';

/// Pure presentational badge showing a single model's benchmark fit tier
/// (Recommended / Smooth / Tight / Cloud Suggested) without hard-locking it.
class VbModelFitBadge extends StatelessWidget {
  const VbModelFitBadge({
    super.key,
    required this.fit,
    required this.isChinese,
  });

  final ModelFitAssessment fit;
  final bool isChinese;

  @override
  Widget build(BuildContext context) {
    final tone = switch (fit.tier) {
      ModelFitTier.recommended => VbTone.success,
      ModelFitTier.good => VbTone.accent,
      ModelFitTier.tight => VbTone.warning,
      ModelFitTier.tooHeavy => VbTone.danger,
      ModelFitTier.engineMissing => VbTone.neutral,
    };
    return VbStatusBadge(
      label: fit.label(isZh: isChinese),
      tone: tone,
      compact: true,
    );
  }
}

/// Pure presentational card displaying hardware microbenchmark metrics
/// (RAM, CPU cores, compute throughput) plus independent ASR / LLM
/// recommendations — highlighting Hybrid Mode (Local ASR + Cloud LLM) when
/// local ASR is fast enough but local LLM is heavy, while explicitly allowing
/// users to re-benchmark or override anytime.
class VbDeviceBenchmarkCard extends StatelessWidget {
  const VbDeviceBenchmarkCard({
    super.key,
    required this.report,
    required this.isRunning,
    required this.isChinese,
    required this.onRerun,
    required this.onApplyRecommended,
    this.onSwitchToCloudLlmTab,
  });

  final DeviceBenchmarkReport? report;
  final bool isRunning;
  final bool isChinese;
  final VoidCallback onRerun;
  final VoidCallback onApplyRecommended;
  final VoidCallback? onSwitchToCloudLlmTab;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final r = report;

    if (r == null) {
      return VbSurface(
        backgroundColor: colors.canvas,
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            if (isRunning)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(Icons.speed_rounded, size: 18, color: colors.olive),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isRunning
                    ? (isChinese
                        ? '正在评估当前设备算力与内存…'
                        : 'Benchmarking device RAM & compute…')
                    : (isChinese
                        ? '运行设备基准测试，获取最适合的本地 / 混合模型建议'
                        : 'Run hardware benchmark for tailored local/hybrid recommendations'),
                style: TextStyle(fontSize: 12.5, color: colors.inkSecondary),
              ),
            ),
            if (!isRunning)
              TextButton(
                onPressed: onRerun,
                child: Text(isChinese ? '开始评估' : 'Benchmark'),
              ),
          ],
        ),
      );
    }

    final ramText = r.totalRamMb > 0
        ? '${r.totalRamGb.toStringAsFixed(1)} GB RAM'
        : (isChinese ? '内存未知' : 'RAM N/A');
    final coresText = '${r.cpuCores} ${isChinese ? "核" : "cores"}';
    final gflopsText = '${r.computeGflops.toStringAsFixed(1)} GFLOPS';

    return VbSurface(
      tone: r.isHybridRecommended ? VbTone.info : VbTone.accent,
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                r.isHybridRecommended
                    ? Icons.hub_rounded
                    : Icons.verified_rounded,
                size: 16,
                color: r.isHybridRecommended
                    ? colors.questionBlue
                    : colors.olive,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  r.strategyTitle(isZh: isChinese),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                  ),
                ),
              ),
              IconButton(
                tooltip: isChinese ? '重新评估设备' : 'Re-run benchmark',
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                onPressed: isRunning ? null : onRerun,
                icon: isRunning
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        size: 16,
                        color: colors.inkSecondary,
                      ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              VbStatusBadge(label: ramText, compact: true),
              VbStatusBadge(label: coresText, compact: true),
              VbStatusBadge(label: gflopsText, compact: true),
              VbStatusBadge(
                label: r.recommendedAsrLocation == ModelRunLocation.local
                    ? (isChinese ? '语音: 本地' : 'ASR: Local')
                    : (isChinese ? '语音: 云端' : 'ASR: Cloud'),
                tone: r.recommendedAsrLocation == ModelRunLocation.local
                    ? VbTone.success
                    : VbTone.warning,
                compact: true,
              ),
              VbStatusBadge(
                label: r.recommendedLlmLocation == ModelRunLocation.local
                    ? (isChinese ? 'AI: 本地' : 'LLM: Local')
                    : (isChinese ? 'AI: 建议云端' : 'LLM: Cloud'),
                tone: r.recommendedLlmLocation == ModelRunLocation.local
                    ? VbTone.success
                    : VbTone.info,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            isChinese
                ? '${r.asrReasonZh}\n${r.llmReasonZh}'
                : '${r.asrReasonEn}\n${r.llmReasonEn}',
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: colors.inkSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.tonalIcon(
                onPressed: onApplyRecommended,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.auto_awesome_rounded, size: 14),
                label: Text(
                  isChinese ? '一键应用推荐方案' : 'Apply Recommended',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (r.isHybridRecommended && onSwitchToCloudLlmTab != null)
                TextButton(
                  onPressed: onSwitchToCloudLlmTab,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    isChinese ? '配置云端 AI 密钥 →' : 'Configure Cloud AI →',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
