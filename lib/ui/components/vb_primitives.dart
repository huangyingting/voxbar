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
    final colors = context.voxColors;
    final palette = tone != null ? vbTonePalette(colors, tone!) : null;
    final bg = backgroundColor ?? palette?.bg ?? colors.paper;
    final border = borderColor ?? palette?.border ?? colors.border;

    final content = Padding(padding: padding, child: child);
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap != null
          ? InkWell(onTap: onTap, child: content)
          : content,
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
    final colors = context.voxColors;
    final p = vbTonePalette(colors, tone);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: p.bg,
        borderRadius: BorderRadius.circular(999),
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

/// Calm uppercase section header matching Granola's editorial typography.
class VbSectionHeader extends StatelessWidget {
  const VbSectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(6, 8, 6, 6),
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
                color: colors.inkMuted,
              ),
            ),
          ),
          ?trailing,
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
    final colors = context.voxColors;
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
                            fontSize: 13.5,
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
                              fontSize: 11.5,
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
            Padding(
              padding: const EdgeInsets.all(14),
              child: widget.child,
            ),
          ],
        ],
      ),
    );
  }
}
