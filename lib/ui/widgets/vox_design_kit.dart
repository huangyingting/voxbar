import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../services/ai_router_service.dart';
import '../../services/meeting_analytics_service.dart';
import '../../services/meeting_detector_service.dart';
import '../../services/wav_waveform_service.dart';
import '../../theme/voxbar_theme.dart';

/// Signature VoxBar elevated editorial card with crisp hairline border and subtle depth.
class VoxStudioCard extends StatelessWidget {
  const VoxStudioCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderColor,
    this.backgroundColor,
    this.radius = 16,
    this.gradient,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  final Color? backgroundColor;
  final double radius;
  final Gradient? gradient;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final inner = Padding(padding: padding, child: child);
    return Container(
      decoration: BoxDecoration(
        color: gradient == null ? (backgroundColor ?? c.surface) : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? c.border),
        boxShadow: [
          BoxShadow(
            color: c.cardShadow,
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? inner
            : InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(radius),
                child: inner,
              ),
      ),
    );
  }
}

/// Editorial tonal hero surface used at the top of primary workspaces.
class VoxHeroBanner extends StatelessWidget {
  const VoxHeroBanner({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    this.badge,
    this.actions = const [],
    this.footer,
  });

  final String eyebrow;
  final String title;
  final String subtitle;
  final Widget? badge;
  final List<Widget> actions;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c.heroStart, c.heroEnd],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.border),
        boxShadow: [
          BoxShadow(
            color: c.cardShadow,
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: c.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: c.accent.withAlpha(65)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 13,
                        color: c.accent,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          eyebrow,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.accent,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (badge != null) ...[const SizedBox(width: 8), badge!],
            ],
          ),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              color: c.inkSecondary,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 8, children: actions),
          ],
          if (footer != null) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: c.border.withAlpha(180)),
            const SizedBox(height: 12),
            footer!,
          ],
        ],
      ),
    );
  }
}

/// Compact pill status indicator with colored dot or icon.
class VoxStatusPill extends StatelessWidget {
  const VoxStatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.showDot = false,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withAlpha(70)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ] else if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact KPI tile with tabular numerals.
class VoxKpiTile extends StatelessWidget {
  const VoxKpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.color,
    this.subtitle,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color? color;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final tone = color ?? c.accent;
    return VoxStudioCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      radius: 14,
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: tone.withAlpha(26),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: tone),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: c.ink,
                    letterSpacing: -0.4,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: c.inkSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: c.inkMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Editorial section heading with optional icon and trailing widget.
class VoxSectionHeader extends StatelessWidget {
  const VoxSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Row(
      children: [
        if (icon != null) ...[
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: c.accentSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 15, color: c.accent),
          ),
          const SizedBox(width: 9),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                Text(
                  subtitle!,
                  style: TextStyle(fontSize: 12, color: c.inkSecondary),
                ),
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// Interactive audio waveform bar scrubber with optional A/B highlight clip export.
class VoxWaveformScrubber extends StatefulWidget {
  const VoxWaveformScrubber({
    super.key,
    required this.waveform,
    required this.positionSeconds,
    required this.totalSeconds,
    required this.onSeek,
    this.onExportClip,
    this.canExportClip = false,
    this.isZh = false,
  });

  final WavWaveformData? waveform;
  final double positionSeconds;
  final double totalSeconds;
  final ValueChanged<double> onSeek;
  final Future<void> Function(double startSeconds, double endSeconds)?
  onExportClip;
  final bool canExportClip;
  final bool isZh;

  @override
  State<VoxWaveformScrubber> createState() => _VoxWaveformScrubberState();
}

class _VoxWaveformScrubberState extends State<VoxWaveformScrubber> {
  bool _clipMode = false;
  bool _exporting = false;
  double _clipStart = 0;
  double _clipEnd = 10;

  double get _effectiveDuration {
    final wfDur = widget.waveform?.durationSeconds ?? 0;
    return max(1.0, max(widget.totalSeconds, wfDur));
  }

  void _toggleClipMode() {
    final dur = _effectiveDuration;
    setState(() {
      _clipMode = !_clipMode;
      if (_clipMode) {
        _clipStart = widget.positionSeconds.clamp(0.0, max(0.0, dur - 1.0));
        _clipEnd = min(dur, _clipStart + min(30.0, max(2.0, dur * 0.25)));
        if (_clipEnd <= _clipStart) {
          _clipStart = 0;
          _clipEnd = dur;
        }
      }
    });
  }

  String _fmt(double s) {
    final total = s.round().clamp(0, 86400);
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final sec = (total % 60).toString().padLeft(2, '0');
    return '$m:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final dur = _effectiveDuration;
    final peaks =
        widget.waveform?.peaks ??
        List<double>.generate(
          64,
          (i) => 0.18 + 0.55 * sin((i + 1) * 0.43).abs(),
        );
    final progress = (widget.positionSeconds / dur).clamp(0.0, 1.0);
    final selStartFrac = (_clipStart / dur).clamp(0.0, 1.0);
    final selEndFrac = (_clipEnd / dur).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = max(1.0, constraints.maxWidth);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                final frac = (d.localPosition.dx / width).clamp(0.0, 1.0);
                widget.onSeek(frac * dur);
              },
              onHorizontalDragUpdate: (d) {
                final frac = (d.localPosition.dx / width).clamp(0.0, 1.0);
                widget.onSeek(frac * dur);
              },
              child: Container(
                height: 54,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.border),
                ),
                child: CustomPaint(
                  size: Size(width, 42),
                  painter: _WaveformBarsPainter(
                    peaks: peaks,
                    progress: progress,
                    accentColor: c.accent,
                    inactiveColor: c.inkMuted.withAlpha(90),
                    clipActive: _clipMode,
                    clipStart: selStartFrac,
                    clipEnd: selEndFrac,
                    clipColor: c.questionBlue,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${_fmt(widget.positionSeconds)} / ${_fmt(dur)}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: c.inkSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (widget.waveform != null) ...[
                    const SizedBox(width: 8),
                    VoxStatusPill(
                      label: widget.waveform!.isRealAudio
                          ? (widget.isZh
                                ? '真实波形 · ${(widget.waveform!.sampleRate / 1000).toStringAsFixed(1)}kHz'
                                : 'Real WAV · ${(widget.waveform!.sampleRate / 1000).toStringAsFixed(1)}kHz')
                          : (widget.isZh ? '转写能量波形' : 'Turn-Mapped Waveform'),
                      color: widget.waveform!.isRealAudio
                          ? c.decisionGreen
                          : c.inkMuted,
                    ),
                  ],
                ],
              ),
              if (widget.canExportClip && widget.onExportClip != null)
                TextButton.icon(
                  onPressed: _toggleClipMode,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                  icon: Icon(
                    _clipMode ? Icons.close_rounded : Icons.content_cut_rounded,
                    size: 15,
                  ),
                  label: Text(
                    _clipMode
                        ? (widget.isZh ? '取消裁剪' : 'Cancel Clip')
                        : (widget.isZh ? '裁剪精彩片段' : 'Highlight Clip'),
                  ),
                ),
            ],
          ),
        ),
        if (_clipMode && widget.onExportClip != null) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: c.questionBlue.withAlpha(18),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: c.questionBlue.withAlpha(70)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.content_cut_rounded,
                            size: 15,
                            color: c.questionBlue,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              widget.isZh
                                  ? '裁剪区间：${_fmt(_clipStart)} — ${_fmt(_clipEnd)} (${(_clipEnd - _clipStart).toStringAsFixed(1)}s)'
                                  : 'Clip range: ${_fmt(_clipStart)} — ${_fmt(_clipEnd)} (${(_clipEnd - _clipStart).toStringAsFixed(1)}s)',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                      FilledButton.icon(
                        onPressed: _exporting
                            ? null
                            : () async {
                                setState(() => _exporting = true);
                                try {
                                  await widget.onExportClip!(
                                    _clipStart,
                                    _clipEnd,
                                  );
                                } finally {
                                  if (mounted) {
                                    setState(() => _exporting = false);
                                  }
                                }
                              },
                        icon: _exporting
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download_rounded, size: 15),
                        label: Text(widget.isZh ? '导出 WAV 片段' : 'Export WAV'),
                      ),
                    ],
                  ),
                ),
                RangeSlider(
                  min: 0,
                  max: dur,
                  values: RangeValues(
                    _clipStart.clamp(0.0, dur),
                    _clipEnd.clamp(_clipStart.clamp(0.0, dur), dur),
                  ),
                  activeColor: c.questionBlue,
                  onChanged: (rv) {
                    setState(() {
                      _clipStart = rv.start;
                      _clipEnd = max(rv.start + 0.5, rv.end).clamp(0.0, dur);
                    });
                  },
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _WaveformBarsPainter extends CustomPainter {
  const _WaveformBarsPainter({
    required this.peaks,
    required this.progress,
    required this.accentColor,
    required this.inactiveColor,
    required this.clipActive,
    required this.clipStart,
    required this.clipEnd,
    required this.clipColor,
  });

  final List<double> peaks;
  final double progress;
  final Color accentColor;
  final Color inactiveColor;
  final bool clipActive;
  final double clipStart;
  final double clipEnd;
  final Color clipColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;

    if (clipActive && clipEnd > clipStart) {
      final selRect = Rect.fromLTWH(
        clipStart * size.width,
        0,
        (clipEnd - clipStart) * size.width,
        size.height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(selRect, const Radius.circular(6)),
        Paint()..color = clipColor.withAlpha(36),
      );
    }

    final count = peaks.length;
    final slotW = size.width / count;
    final barW = max(2.0, slotW * 0.62);
    final midY = size.height / 2;

    for (var i = 0; i < count; i++) {
      final frac = (i + 0.5) / count;
      final amp = peaks[i].clamp(0.08, 1.0);
      final barH = max(4.0, amp * size.height * 0.9);
      final x = i * slotW + (slotW - barW) / 2;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, midY - barH / 2, barW, barH),
        const Radius.circular(999),
      );
      final inClip = clipActive && frac >= clipStart && frac <= clipEnd;
      final color = inClip
          ? clipColor
          : (frac <= progress ? accentColor : inactiveColor);
      canvas.drawRRect(rect, Paint()..color = color);
    }

    // Playhead indicator
    final px = (progress * size.width).clamp(1.0, size.width - 1.0);
    canvas.drawLine(
      Offset(px, 0),
      Offset(px, size.height),
      Paint()
        ..color = accentColor
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _WaveformBarsPainter old) {
    return old.progress != progress ||
        old.clipActive != clipActive ||
        old.clipStart != clipStart ||
        old.clipEnd != clipEnd ||
        old.peaks != peaks;
  }
}

/// Speaker talk-ratio, pace, and meeting balance analytics card.
class VoxSpeakerBalanceCard extends StatelessWidget {
  const VoxSpeakerBalanceCard({
    super.key,
    required this.analytics,
    required this.s,
  });

  final SessionAnalytics analytics;
  final VoxStrings s;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final isZh = s.isChinese;
    return VoxStudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VoxSectionHeader(
            icon: Icons.insights_rounded,
            title: s.meetingAnalyticsTitle,
            subtitle: isZh
                ? '共 ${analytics.totalTurns} 轮发言 · 语速 ${analytics.overallUnitsPerMinute.round()} 字词/分 · 提问 ${analytics.questionCount} 次'
                : '${analytics.totalTurns} turns · ${analytics.overallUnitsPerMinute.round()} units/min · ${analytics.questionCount} questions',
            trailing: VoxStatusPill(
              label: isZh
                  ? '均衡度 ${analytics.balanceScore}%'
                  : 'Balance ${analytics.balanceScore}%',
              color: analytics.balanceScore >= 60
                  ? c.decisionGreen
                  : c.followUpAmber,
            ),
          ),
          if (analytics.speakers.isNotEmpty) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 10,
                child: Row(
                  children: [
                    for (final sp in analytics.speakers)
                      Expanded(
                        flex: max(1, (sp.talkRatio * 1000).round()),
                        child: Container(
                          color: parseHexColor(sp.colorHex, fallback: c.accent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (final sp in analytics.speakers)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: c.elevated,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: c.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: parseHexColor(
                              sp.colorHex,
                              fallback: c.accent,
                            ),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          sp.speakerName,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${(sp.talkRatio * 100).round()}% · ${sp.unitsPerMinute.round()}${isZh ? "字/分" : " wpm"}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.inkSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              VoxStatusPill(
                icon: Icons.help_outline_rounded,
                label: isZh
                    ? '提问 ${analytics.questionCount}'
                    : '${analytics.questionCount} Questions',
                color: c.questionBlue,
              ),
              VoxStatusPill(
                icon: Icons.verified_outlined,
                label: isZh
                    ? '决策 ${analytics.decisionCount}'
                    : '${analytics.decisionCount} Decisions',
                color: c.decisionGreen,
              ),
              VoxStatusPill(
                icon: Icons.check_circle_outline_rounded,
                label: isZh
                    ? '待办 ${analytics.completedActionItems}/${analytics.actionItemCount}'
                    : 'Tasks ${analytics.completedActionItems}/${analytics.actionItemCount}',
                color: c.taskRose,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 7-Day voice efficiency & topic insights card for Home dashboard.
class VoxWeeklyInsightsCard extends StatelessWidget {
  const VoxWeeklyInsightsCard({
    super.key,
    required this.analytics,
    required this.s,
  });

  final WorkspaceAnalytics analytics;
  final VoxStrings s;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final isZh = s.isChinese;
    final maxMin = analytics.dailyLoadLast7Days.fold<double>(
      1.0,
      (prev, d) => max(prev, d.minutes),
    );
    final completionPct = (analytics.taskCompletionRate * 100).round();

    return VoxStudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VoxSectionHeader(
            icon: Icons.bar_chart_rounded,
            title: s.weeklyInsightsTitle,
            subtitle: isZh
                ? '本周累计 ${analytics.thisWeekMinutes.toStringAsFixed(0)} 分钟 · 平均 ${analytics.averageSessionMinutes.toStringAsFixed(0)} 分钟/场 · 任务完成率 $completionPct%'
                : '${analytics.thisWeekMinutes.toStringAsFixed(0)} min this week · avg ${analytics.averageSessionMinutes.toStringAsFixed(0)}m/session · $completionPct% tasks done',
            trailing: analytics.activeStreakDays > 0
                ? VoxStatusPill(
                    icon: Icons.local_fire_department_rounded,
                    label: isZh
                        ? '连续 ${analytics.activeStreakDays} 天'
                        : '${analytics.activeStreakDays}d streak',
                    color: c.accent,
                  )
                : null,
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 78,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final point in analytics.dailyLoadLast7Days)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (point.minutes > 0)
                            Text(
                              '${point.minutes.round()}m',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: c.inkSecondary,
                              ),
                            ),
                          const SizedBox(height: 3),
                          Flexible(
                            child: FractionallySizedBox(
                              heightFactor: point.minutes <= 0
                                  ? 0.12
                                  : (point.minutes / maxMin).clamp(0.18, 1.0),
                              child: Container(
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: point.minutes > 0
                                      ? c.accent
                                      : c.border.withAlpha(140),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '${point.day.month}/${point.day.day}',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: c.inkMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (analytics.topTopics.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final topic in analytics.topTopics.take(6))
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.pillSurface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: c.border),
                    ),
                    child: Text(
                      '#${topic.$1} (${topic.$2})',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: c.inkSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Top banner shown when a desktop meeting app (Zoom/Teams/Tencent/Feishu/DingTalk) is detected.
class VoxMeetingDetectorBanner extends StatelessWidget {
  const VoxMeetingDetectorBanner({
    super.key,
    required this.detected,
    required this.s,
    required this.onRecord,
    required this.onDismiss,
  });

  final DetectedMeetingApp detected;
  final VoxStrings s;
  final VoidCallback onRecord;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final name = s.isChinese ? detected.nameZh : detected.nameEn;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [c.accentSoft, c.surface]),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.accent.withAlpha(110)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: c.accent.withAlpha(32),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.videocam_rounded, size: 18, color: c.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.isChinese
                      ? '检测到正在运行：$name'
                      : 'Detected running meeting: $name',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: c.ink,
                  ),
                ),
                Text(
                  s.isChinese ? '一键开始双声道录制、双语字幕与实时会议教练' : 'Start 1-click recording with live subtitles and AI coach',
                  style: TextStyle(fontSize: 11.5, color: c.inkSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: onRecord,
            icon: const Icon(Icons.fiber_manual_record_rounded, size: 14),
            label: Text(s.meetingDetectedAction),
            style: FilledButton.styleFrom(
              backgroundColor: c.liveRed,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 18),
            tooltip: s.isChinese ? '忽略本次' : 'Dismiss',
          ),
        ],
      ),
    );
  }
}

/// Live progress card for multi-file batch audio transcription queue.
class VoxBatchImportQueueCard extends StatelessWidget {
  const VoxBatchImportQueueCard({
    super.key,
    required this.items,
    required this.isRunning,
    required this.s,
    required this.onCancel,
    required this.onClearFinished,
    required this.onOpenSession,
  });

  final List<BatchImportItem> items;
  final bool isRunning;
  final VoxStrings s;
  final VoidCallback onCancel;
  final VoidCallback onClearFinished;
  final ValueChanged<String> onOpenSession;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final doneCount = items
        .where((e) => e.status == BatchImportStatus.completed)
        .length;
    final progress = items.isEmpty ? 0.0 : doneCount / items.length;
    return VoxStudioCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VoxSectionHeader(
            icon: Icons.queue_music_rounded,
            title: s.batchImportQueueTitle,
            subtitle: s.isChinese
                ? '已完成 $doneCount / ${items.length} 个音频文件'
                : '$doneCount / ${items.length} audio files completed',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isRunning)
                  TextButton(
                    onPressed: onCancel,
                    child: Text(s.isChinese ? '停止队列' : 'Stop'),
                  )
                else
                  TextButton(
                    onPressed: onClearFinished,
                    child: Text(s.isChinese ? '清空已完成' : 'Clear'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: isRunning && progress == 0 ? null : progress,
              minHeight: 6,
              backgroundColor: c.elevated,
              color: c.accent,
            ),
          ),
          const SizedBox(height: 10),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  _batchIcon(item.status, c),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                  ),
                  if (item.error != null)
                    Flexible(
                      child: Text(
                        item.error!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: c.liveRed),
                      ),
                    ),
                  if (item.sessionId != null)
                    TextButton(
                      onPressed: () => onOpenSession(item.sessionId!),
                      child: Text(s.isChinese ? '查看' : 'Open'),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _batchIcon(BatchImportStatus status, VoxbarColors c) {
    return switch (status) {
      BatchImportStatus.queued => Icon(
        Icons.schedule_rounded,
        size: 16,
        color: c.inkMuted,
      ),
      BatchImportStatus.processing => SizedBox(
        width: 15,
        height: 15,
        child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
      ),
      BatchImportStatus.completed => Icon(
        Icons.check_circle_rounded,
        size: 16,
        color: c.decisionGreen,
      ),
      BatchImportStatus.failed => Icon(
        Icons.error_outline_rounded,
        size: 16,
        color: c.liveRed,
      ),
      BatchImportStatus.cancelled => Icon(
        Icons.cancel_outlined,
        size: 16,
        color: c.inkMuted,
      ),
    };
  }
}

/// Real-time Live Catch-up (3-bullet recap) & Meeting Coach Cue panel.
class VoxLiveCoachPanel extends StatelessWidget {
  const VoxLiveCoachPanel({
    super.key,
    required this.s,
    required this.catchUp,
    required this.cues,
    required this.isGeneratingCatchUp,
    required this.isGeneratingCoach,
    required this.onRequestCatchUp,
    required this.onRefreshCoach,
  });

  final VoxStrings s;
  final LiveCatchUpResult? catchUp;
  final List<LiveCoachCue> cues;
  final bool isGeneratingCatchUp;
  final bool isGeneratingCoach;
  final VoidCallback onRequestCatchUp;
  final VoidCallback onRefreshCoach;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        VoxStudioCard(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [c.heroStart, c.heroEnd],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              VoxSectionHeader(
                icon: Icons.bolt_rounded,
                title: s.liveCatchUp,
                subtitle: s.liveCatchUpHint,
                trailing: FilledButton.icon(
                  onPressed: isGeneratingCatchUp ? null : onRequestCatchUp,
                  icon: isGeneratingCatchUp
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome_rounded, size: 15),
                  label: Text(s.liveCatchUp),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                ),
              ),
              if (catchUp != null) ...[
                const SizedBox(height: 12),
                Text(
                  catchUp!.summary,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.2,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 8),
                for (final bullet in catchUp!.bullets)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: c.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            bullet,
                            style: TextStyle(
                              fontSize: 12.8,
                              color: c.inkSecondary,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        VoxSectionHeader(
          icon: Icons.psychology_alt_rounded,
          title: s.liveCoach,
          subtitle: s.isChinese
              ? '自动提炼追问建议、异议应对与知识库背景提示'
              : 'Real-time follow-up questions, objection cues & memory links',
          trailing: OutlinedButton.icon(
            onPressed: isGeneratingCoach ? null : onRefreshCoach,
            icon: isGeneratingCoach
                ? const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 15),
            label: Text(s.liveCoachRefresh),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (cues.isEmpty)
          VoxStudioCard(
            child: Text(
              s.isChinese ? '点击「刷新建议」，AI 将结合当前讨论和本地知识库给出实时沟通提示。' : 'Tap Refresh Cues to generate real-time coaching suggestions grounded in your discussion and local knowledge.',
              style: TextStyle(color: c.inkSecondary, fontSize: 13),
            ),
          )
        else
          for (final cue in cues)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _coachCueCard(context, cue, c),
            ),
      ],
    );
  }

  Widget _coachCueCard(BuildContext context, LiveCoachCue cue, VoxbarColors c) {
    final (Color tone, IconData icon, String label) = switch (cue.kind) {
      'objection' => (
        c.followUpAmber,
        Icons.shield_outlined,
        s.isChinese ? '异议应对' : 'Objection',
      ),
      'reference' => (
        c.decisionGreen,
        Icons.menu_book_rounded,
        s.isChinese ? '知识关联' : 'Knowledge',
      ),
      _ => (
        c.questionBlue,
        Icons.live_help_outlined,
        s.isChinese ? '建议追问' : 'Follow-up',
      ),
    };
    return VoxStudioCard(
      borderColor: tone.withAlpha(85),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              VoxStatusPill(label: label, color: tone, icon: icon),
              const SizedBox(width: 8),
              if (cue.sourceTitle.isNotEmpty)
                Expanded(
                  child: Text(
                    cue.sourceTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            cue.headline,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            cue.suggestion,
            style: TextStyle(
              fontSize: 12.8,
              color: c.inkSecondary,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}
