import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';
import 'vb_controls.dart';
import 'vb_native.dart';
import 'vb_primitives.dart';
import '../../l10n/ui_text.dart';

/// Responsive React-style page header that gracefully wraps title + actions on
/// compact desktop split panes and mobile viewports so header buttons never
/// overflow or clip horizontally.
class VbPageHeader extends StatelessWidget {
  const VbPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.badge,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 12),
    this.showDivider = true,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? badge;

  /// Whether [button] fits next to the title (leaving ~140px for the title
  /// itself); otherwise the header shows it as an icon-only button.
  static bool _fitsBesideTitle(
    BuildContext context,
    VbButton button,
    double width,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: button.label,
        style: const TextStyle(
          fontSize: VbFont.body,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final buttonWidth = painter.width + (button.icon != null ? 22 : 0) + 28;
    painter.dispose();
    return buttonWidth + 8 + 140 <= width;
  }

  final List<Widget> actions;
  final EdgeInsetsGeometry padding;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: padding,
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              final narrow = constraints.maxWidth < 600;
              // A phone: a native large-title bar (no icon badge or
              // explanatory subtitle; actions as icons).
              final phone = narrow && VbNative.isPhone(context);
              final titleBlock = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null && !phone) ...[
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: c.oliveSoft,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: c.oliveBorder),
                          ),
                          child: Icon(icon, size: 17, color: c.olive),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Flexible(
                        child: Text(
                          title,
                          // Phones give long titles a second line rather
                          // than cutting them off.
                          maxLines: narrow ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: phone ? 28 : (narrow ? 20 : 22),
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                            color: c.ink,
                          ),
                        ),
                      ),
                      if (badge != null) ...[const SizedBox(width: 8), badge!],
                    ],
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty && !phone) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle!,
                      maxLines: narrow ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: VbFont.body,
                        color: c.inkSecondary,
                        height: 1.4,
                      ),
                    ),
                  ],
                ],
              );

              if (actions.isEmpty) return titleBlock;

              final actionBar = Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              );

              if (narrow) {
                // Phones: keep the primary action beside the title and fold
                // secondary buttons into one labelled overflow menu so the
                // header never wraps into several rows of buttons.
                final buttons = actions.whereType<VbButton>().toList();
                final primary = buttons
                    .where((b) => b.variant == VbButtonVariant.primary)
                    .firstOrNull;
                final secondary = [
                  for (final b in buttons)
                    if (!identical(b, primary)) b,
                ];
                final others = actions.where((a) => a is! VbButton).toList();
                // Icon buttons (share, filters) are small enough to stay on
                // the title row.
                bool small(Widget a) => a is VbIconButton || a is VbMenuButton;
                final inline = others.where(small).toList();
                final rest = others.where((a) => !small(a)).toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: titleBlock),
                        for (final a in inline) ...[
                          const SizedBox(width: 4),
                          a,
                        ],
                        if (primary != null) ...[
                          const SizedBox(width: 8),
                          if (!phone &&
                                  _fitsBesideTitle(
                                    context,
                                    primary,
                                    constraints.maxWidth -
                                        (secondary.isEmpty ? 0 : 34) -
                                        inline.length * 38 -
                                        // Room for a long title.
                                        100,
                                  ) ||
                              primary.icon == null)
                            VbButton(
                              label: primary.label,
                              icon: primary.icon,
                              variant: VbButtonVariant.primary,
                              size: VbButtonSize.sm,
                              loading: primary.loading,
                              tooltip: primary.tooltip,
                              onPressed: primary.onPressed,
                            )
                          else
                            VbIconButton(
                              icon: primary.icon!,
                              tooltip: primary.label,
                              active: true,
                              onPressed: primary.onPressed,
                            ),
                        ],
                        if (secondary.isNotEmpty)
                          VbMenuButton<int>(
                            tooltip: MaterialLocalizations.of(context)
                                .moreButtonTooltip,
                            icon: Icons.more_vert_rounded,
                            onSelected: (i) => secondary[i].onPressed?.call(),
                            items: [
                              for (var i = 0; i < secondary.length; i++)
                                VbMenuItem<int>(
                                  value: i,
                                  label: secondary[i].label,
                                  icon: secondary[i].icon,
                                ),
                            ],
                          ),
                      ],
                    ),
                    if (rest.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: rest,
                      ),
                    ],
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: titleBlock),
                  const SizedBox(width: 14),
                  Flexible(
                    flex: 0,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.62,
                      ),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: actionBar,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        if (showDivider && !VbNative.isPhone(context))
          Divider(height: 1, color: c.border),
      ],
    );
  }
}

/// React/shadcn `<Card>` layout component with optional structured header
/// (auto-wrapping on tight widths), body, and footer.
class VbCard extends StatelessWidget {
  const VbCard({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.leadingIcon,
    this.trailing,
    this.footer,
    this.padding = const EdgeInsets.all(16),
    this.radius = 14,
    this.tone,
    this.onTap,
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final IconData? leadingIcon;
  final Widget? trailing;
  final Widget? footer;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VbTone? tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final hasHeader = title != null || trailing != null;
    // A header-only card (body is `SizedBox.shrink()`) skips the empty body
    // and its divider instead of rendering a blank strip.
    final body = child;
    final emptyBody =
        hasHeader &&
        body is SizedBox &&
        body.child == null &&
        body.width == 0 &&
        body.height == 0;

    return VbSurface(
      padding: EdgeInsets.zero,
      radius: radius,
      tone: tone,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasHeader) ...[
            Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, emptyBody ? 14 : 10),
              child: LayoutBuilder(
                builder: (ctx, box) {
                  final stack = box.maxWidth < 360 && trailing != null;
                  final headerText = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (leadingIcon != null) ...[
                        Icon(leadingIcon, size: 17, color: c.olive),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (title != null)
                              Text(
                                title!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink,
                                ),
                              ),
                            if (subtitle != null && subtitle!.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                subtitle!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: VbFont.small,
                                  color: c.inkMuted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                  if (stack) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        headerText,
                        const SizedBox(height: 8),
                        trailing!,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: headerText),
                      if (trailing != null) ...[
                        const SizedBox(width: 10),
                        trailing!,
                      ],
                    ],
                  );
                },
              ),
            ),
            if (!emptyBody) Divider(height: 1, color: c.border),
          ],
          if (!emptyBody) Padding(padding: padding, child: child),
          if (footer != null) ...[
            Divider(height: 1, color: c.border),
            Container(
              color: c.canvas.withAlpha(150),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: footer!,
            ),
          ],
        ],
      ),
    );
  }
}

/// Responsive auto-grid that never produces fixed-width horizontal clipping.
/// Computes the optimal column count from available width and gives each card
/// an exact fraction of the row width.
class VbResponsiveGrid extends StatelessWidget {
  const VbResponsiveGrid({
    super.key,
    required this.children,
    this.minItemWidth = 280,
    this.spacing = 12,
    this.runSpacing = 12,
  });

  final List<Widget> children;
  final double minItemWidth;
  final double spacing;
  final double runSpacing;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final cols = maxW <= minItemWidth
            ? 1
            : ((maxW + spacing) / (minItemWidth + spacing)).floor().clamp(1, 4);
        final itemWidth = (maxW - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: runSpacing,
          children: children
              .map((c) => SizedBox(width: itemWidth, child: c))
              .toList(),
        );
      },
    );
  }
}

/// Clean centered empty state matching editorial/shadcn styling.
class VbEmptyState extends StatelessWidget {
  const VbEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BorderRadius.circular(VbRadius.xl),
                  border: Border.all(color: c.border),
                ),
                child: Icon(icon, size: 22, color: c.inkSecondary),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: VbFont.title,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: VbFont.body,
                    color: c.inkMuted,
                    height: 1.45,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 16),
                action!,
              ] else if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 16),
                VbButton(
                  label: actionLabel!,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: onAction,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Floating pill toast notification helper using themed [SnackBar] so it
/// looks custom while preserving full [ScaffoldMessenger] accessibility & tests.
///
/// On desktop viewports (`width >= 600`), the toast constrains itself to a
/// compact centered floating pill (`maxWidth: 460`) rather than stretching
/// edge-to-edge, and includes an inline close button alongside auto-dismiss.
class VbToast {
  const VbToast._();

  static void show(
    BuildContext context,
    String message, {
    VbTone tone = VbTone.neutral,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final c = context.vox;
    final hasAction = actionLabel != null && onAction != null;
    final effectiveDuration = duration ?? Duration(seconds: hasAction ? 5 : 3);
    final viewportWidth = MediaQuery.maybeSizeOf(context)?.width ?? 0;
    final compactDesktop = viewportWidth >= 600;
    final double? toastWidth = compactDesktop
        ? math.min(460.0, math.max(280.0, viewportWidth - 48.0))
        : null;

    final icon = switch (tone) {
      VbTone.success => Icons.check_circle_outline_rounded,
      VbTone.warning => Icons.warning_amber_rounded,
      VbTone.danger => Icons.error_outline_rounded,
      VbTone.info || VbTone.accent => Icons.info_outline_rounded,
      VbTone.neutral => null,
    };
    final iconColor = switch (tone) {
      VbTone.success => c.decisionGreen,
      VbTone.warning => c.followUpAmber,
      VbTone.danger => c.liveRed,
      VbTone.info => c.questionBlue,
      VbTone.accent => c.olive,
      VbTone.neutral => c.surface,
    };

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: effectiveDuration,
          width: toastWidth,
          margin: compactDesktop
              ? null
              : const EdgeInsets.fromLTRB(16, 0, 16, 16),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          backgroundColor: c.ink,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(VbRadius.lg),
          ),
          content: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 17, color: iconColor),
                const SizedBox(width: 9),
              ],
              Expanded(
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.body,
                    fontWeight: FontWeight.w500,
                    color: c.surface,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: tx('Dismiss'),
                child: InkWell(
                  onTap: () => messenger.hideCurrentSnackBar(),
                  borderRadius: BorderRadius.circular(VbRadius.xs),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 15,
                      color: c.surface.withValues(alpha: 0.72),
                    ),
                  ),
                ),
              ),
            ],
          ),
          action: hasAction
              ? SnackBarAction(
                  label: actionLabel,
                  textColor: c.olive.computeLuminance() > 0.35
                      ? c.olive
                      : c.oatHighlight,
                  onPressed: onAction,
                )
              : null,
        ),
      );
  }
}
