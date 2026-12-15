import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';

/// Semantic tone used across all presentational `Vb*` components.
enum VbTone { neutral, accent, success, warning, danger, info }

/// Resolves foreground, soft background, and border colors for a [VbTone]
/// using the active [VoxbarColors] theme extension.
({Color fg, Color bg, Color border}) vbTonePalette(
  VoxbarColors colors,
  VbTone tone,
) {
  switch (tone) {
    case VbTone.neutral:
      return (
        fg: colors.inkSecondary,
        bg: colors.elevated,
        border: colors.border,
      );
    case VbTone.accent:
      return (
        fg: colors.olive,
        bg: colors.oliveSoft,
        border: colors.oliveBorder,
      );
    case VbTone.success:
      return (
        fg: colors.decisionGreen,
        bg: colors.decisionGreen.withAlpha(24),
        border: colors.decisionGreen.withAlpha(70),
      );
    case VbTone.warning:
      return (
        fg: colors.followUpAmber,
        bg: colors.followUpAmber.withAlpha(26),
        border: colors.followUpAmber.withAlpha(76),
      );
    case VbTone.danger:
      return (
        fg: colors.liveRed,
        bg: colors.liveRed.withAlpha(24),
        border: colors.liveRed.withAlpha(70),
      );
    case VbTone.info:
      return (
        fg: colors.questionBlue,
        bg: colors.questionBlue.withAlpha(24),
        border: colors.questionBlue.withAlpha(70),
      );
  }
}

/// Pure presentational rounded card surface.
///
/// Mirrors a React `<Surface tone="..." padding="..." onPress={...}>` atom:
/// takes only plain props + optional callback, zero business state.
class VbSurface extends StatelessWidget {
  const VbSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = 14,
    this.tone,
    this.backgroundColor,
    this.borderColor,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VbTone? tone;
  final Color? backgroundColor;
  final Color? borderColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final palette = tone != null ? vbTonePalette(colors, tone!) : null;
    final bg = backgroundColor ?? palette?.bg ?? colors.surface;
    final border = borderColor ?? palette?.border ?? colors.border;

    final content = Padding(padding: padding, child: child);
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap != null ? InkWell(onTap: onTap, child: content) : content,
    );
  }
}

/// Compact pill badge with optional leading icon or live dot.
class VbStatusBadge extends StatelessWidget {
  const VbStatusBadge({
    super.key,
    required this.label,
    this.tone = VbTone.neutral,
    this.icon,
    this.showDot = false,
    this.compact = false,
  });

  final String label;
  final VbTone tone;
  final IconData? icon;
  final bool showDot;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final p = vbTonePalette(colors, tone);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: p.bg,
        borderRadius: BorderRadius.circular(VbRadius.pill),
        border: Border.all(color: p.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: p.fg, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ] else if (icon != null) ...[
            Icon(icon, size: compact ? 11.5 : 13, color: p.fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 10.5 : 11.5,
                fontWeight: FontWeight.w600,
                color: p.fg,
                height: 1.15,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Progressive-disclosure accordion panel keeping advanced options folded by
/// default until the user expands them.
class VbCollapsibleSection extends StatefulWidget {
  const VbCollapsibleSection({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.leadingIcon,
    this.initiallyExpanded = false,
    this.badge,
  });

  final String title;
  final String? subtitle;
  final IconData? leadingIcon;
  final bool initiallyExpanded;
  final Widget? badge;
  final Widget child;

  @override
  State<VbCollapsibleSection> createState() => _VbCollapsibleSectionState();
}

class _VbCollapsibleSectionState extends State<VbCollapsibleSection> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return VbSurface(
      padding: EdgeInsets.zero,
      backgroundColor: colors.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  if (widget.leadingIcon != null) ...[
                    Icon(
                      widget.leadingIcon,
                      size: 16,
                      color: colors.inkSecondary,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: VbFont.bodyStrong,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                        if (widget.subtitle != null) ...[
                          const SizedBox(height: 1),
                          Text(
                            widget.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: VbFont.caption,
                              color: colors.inkMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.badge != null) ...[
                    const SizedBox(width: 8),
                    widget.badge!,
                  ],
                  const SizedBox(width: 4),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: colors.inkMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(height: 1, color: colors.border),
            Padding(padding: const EdgeInsets.all(14), child: widget.child),
          ],
        ],
      ),
    );
  }
}

/// Something that changes several times a second while recording, such as a
/// level meter or a clock: laid out at a fixed [size] on a layer of its own,
/// so each change redraws only it. Left to size itself, every change would
/// lay out and repaint the whole page around it.
class VbTicker extends StatelessWidget {
  const VbTicker({super.key, required this.size, required this.child});

  /// The size of [widest] set in [style]: for text whose length barely
  /// changes (digits of a clock), measured with its widest content.
  static Size textSize(BuildContext context, String widest, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(
        text: widest,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final size = Size(
      painter.width.ceilToDouble(),
      painter.height.ceilToDouble(),
    );
    painter.dispose();
    return size;
  }

  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: size,
    child: RepaintBoundary(child: child),
  );
}

/// Audio waveform of rounded bars (`peaks` in 0–1) that grows in on first
/// build. With [cutAt], bars after that fraction are ghosts behind a dashed
/// marker labelled [cutLabel] — e.g. where a recording stopped.
class VbWaveform extends StatefulWidget {
  const VbWaveform({
    super.key,
    required this.peaks,
    this.height = 56,
    this.tone = VbTone.accent,
    this.cutAt,
    this.cutLabel,
    this.cutTone = VbTone.warning,
  });

  final List<double> peaks;
  final double height;
  final VbTone tone;
  final double? cutAt;
  final String? cutLabel;
  final VbTone cutTone;

  @override
  State<VbWaveform> createState() => _VbWaveformState();
}

class _VbWaveformState extends State<VbWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _grow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _grow.value = 1;
    } else if (!_grow.isAnimating && _grow.value == 0) {
      _grow.forward();
    }
  }

  @override
  void dispose() {
    _grow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final bar = vbTonePalette(c, widget.tone).fg;
    final cut = vbTonePalette(c, widget.cutTone);
    final label = widget.cutLabel;
    return SizedBox(
      height: widget.height + (label != null ? 22 : 0),
      child: LayoutBuilder(
        builder: (context, box) {
          final cutX = widget.cutAt == null
              ? null
              : box.maxWidth * widget.cutAt!;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                top: label != null ? 22 : 0,
                child: AnimatedBuilder(
                  animation: _grow,
                  builder: (context, _) => CustomPaint(
                    painter: _WaveformPainter(
                      peaks: widget.peaks,
                      progress: Curves.easeOutCubic.transform(_grow.value),
                      color: bar,
                      ghostColor: c.inkMuted.withAlpha(46),
                      cutAt: widget.cutAt,
                      cutColor: cut.fg,
                    ),
                  ),
                ),
              ),
              if (label != null && cutX != null)
                Positioned(
                  top: 0,
                  left: (cutX - 60).clamp(0, box.maxWidth - 120),
                  width: 120,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: cut.bg,
                        borderRadius: BorderRadius.circular(VbRadius.pill),
                        border: Border.all(color: cut.border),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: VbFont.micro,
                          fontWeight: FontWeight.w600,
                          color: cut.fg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.peaks,
    required this.progress,
    required this.color,
    required this.ghostColor,
    required this.cutColor,
    this.cutAt,
  });

  final List<double> peaks;
  final double progress;
  final Color color;
  final Color ghostColor;
  final Color cutColor;
  final double? cutAt;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;
    final slot = size.width / peaks.length;
    final width = (slot * 0.56).clamp(1.5, 5.0);
    final mid = size.height / 2;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < peaks.length; i++) {
      final x = slot * (i + 0.5);
      final ghost = cutAt != null && x > size.width * cutAt!;
      // Bars rise left to right.
      final local = ((progress * 1.35) - i / peaks.length * 0.35).clamp(
        0.0,
        1.0,
      );
      final h = (0.08 + 0.92 * peaks[i].clamp(0.0, 1.0)) * size.height * local;
      paint
        ..color = ghost
            ? ghostColor
            : color.withAlpha((150 + 105 * local).round())
        ..strokeWidth = width;
      canvas.drawLine(
        Offset(x, mid - h / 2),
        Offset(x, mid + h / 2 + 0.01),
        paint,
      );
    }
    if (cutAt != null) {
      final x = size.width * cutAt!;
      final dash = Paint()
        ..color = cutColor
        ..strokeWidth = 1.5;
      for (var y = 0.0; y < size.height; y += 6) {
        canvas.drawLine(Offset(x, y), Offset(x, min(y + 3, size.height)), dash);
      }
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.progress != progress || old.peaks != peaks || old.cutAt != cutAt;
}
