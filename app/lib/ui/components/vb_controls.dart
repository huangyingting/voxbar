import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoSlidingSegmentedControl;
import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';
import 'vb_modal.dart';
import 'vb_native.dart';
import 'vb_primitives.dart';
import '../../l10n/ui_text.dart';

// ---------------------------------------------------------------------------
// VbButton — React/shadcn-style composable button replacing stock Material buttons
// ---------------------------------------------------------------------------

enum VbButtonVariant { primary, accent, secondary, outline, ghost, danger }

enum VbButtonSize { xs, sm, md, lg }

/// Custom React-style button with crisp border tokens, smooth hover/press
/// transitions, optional leading/trailing icons, and loading indicator.
class VbButton extends StatefulWidget {
  const VbButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = VbButtonVariant.primary,
    this.size = VbButtonSize.md,
    this.icon,
    this.trailingIcon,
    this.loading = false,
    this.fullWidth = false,
    this.tooltip,
  });

  final String label;
  final VoidCallback? onPressed;
  final VbButtonVariant variant;
  final VbButtonSize size;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool loading;
  final bool fullWidth;
  final String? tooltip;

  @override
  State<VbButton> createState() => _VbButtonState();
}

class _VbButtonState extends State<VbButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final enabled = widget.onPressed != null && !widget.loading;

    ({
      double height,
      double hPad,
      double fontSize,
      double iconSize,
      double radius,
      double gap,
    })
    metrics = switch (widget.size) {
      VbButtonSize.xs => (
        height: 28,
        hPad: 9,
        fontSize: VbFont.caption,
        iconSize: 13.5,
        radius: 8,
        gap: 5,
      ),
      VbButtonSize.sm => (
        height: 34,
        hPad: 12,
        fontSize: VbFont.label,
        iconSize: 15,
        radius: 9,
        gap: 6,
      ),
      VbButtonSize.md => (
        height: 40,
        hPad: 15,
        fontSize: VbFont.bodyStrong,
        iconSize: 16,
        radius: 10,
        gap: 7,
      ),
      VbButtonSize.lg => (
        height: 46,
        hPad: 18,
        fontSize: 14.5,
        iconSize: 18,
        radius: 12,
        gap: 8,
      ),
    };
    // Fingers, not a pointer: phone buttons are taller, with larger text.
    if (VbNative.isPhone(context)) {
      metrics = (
        height: metrics.height + 6,
        hPad: metrics.hPad + 2,
        fontSize: metrics.fontSize + 1,
        iconSize: metrics.iconSize + 1,
        radius: metrics.radius + 1,
        gap: metrics.gap,
      );
    }

    final onOlive = c.olive.computeLuminance() > 0.42 ? c.onAccent : c.onColor;

    final ({Color bg, Color hoverBg, Color fg, Color? border}) style =
        switch (widget.variant) {
          VbButtonVariant.primary => (
            bg: c.ink,
            hoverBg: c.isDark
                ? Color.alphaBlend(Colors.black.withAlpha(24), c.ink)
                : Color.alphaBlend(Colors.white.withAlpha(28), c.ink),
            fg: c.surface,
            border: null,
          ),
          VbButtonVariant.accent => (
            bg: c.olive,
            hoverBg: Color.alphaBlend(c.ink.withAlpha(20), c.olive),
            fg: onOlive,
            border: null,
          ),
          VbButtonVariant.secondary => (
            bg: c.elevated,
            hoverBg: Color.alphaBlend(c.ink.withAlpha(14), c.elevated),
            fg: c.ink,
            border: c.border,
          ),
          VbButtonVariant.outline => (
            bg: c.surface,
            hoverBg: c.elevated,
            fg: c.ink,
            border: c.border,
          ),
          VbButtonVariant.ghost => (
            bg: Colors.transparent,
            hoverBg: c.elevated,
            fg: c.inkSecondary,
            border: null,
          ),
          VbButtonVariant.danger => (
            bg: c.liveRed.withAlpha(20),
            hoverBg: c.liveRed.withAlpha(36),
            fg: c.liveRed,
            border: c.liveRed.withAlpha(76),
          ),
        };

    final resolvedBg = !enabled
        ? style.bg.withAlpha((style.bg.a * 255 * 0.5).round())
        : (_hovered ? style.hoverBg : style.bg);
    final resolvedFg = enabled ? style.fg : style.fg.withAlpha(130);

    Widget btn = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        child: AnimatedScale(
          scale: _pressed ? 0.985 : 1.0,
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOut,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: enabled ? widget.onPressed : null,
              borderRadius: BorderRadius.circular(metrics.radius),
              splashColor: resolvedFg.withAlpha(20),
              highlightColor: resolvedFg.withAlpha(12),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                constraints: BoxConstraints(
                  minHeight: metrics.height,
                  minWidth: widget.fullWidth ? double.infinity : 0,
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: metrics.hPad,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: resolvedBg,
                  borderRadius: BorderRadius.circular(metrics.radius),
                  border: style.border != null
                      ? Border.all(
                          color: _hovered && enabled
                              ? Color.alphaBlend(
                                  c.ink.withAlpha(34),
                                  style.border!,
                                )
                              : style.border!,
                        )
                      : null,
                ),
                child: Row(
                  mainAxisSize: widget.fullWidth
                      ? MainAxisSize.max
                      : MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (widget.loading) ...[
                      SizedBox(
                        width: metrics.iconSize,
                        height: metrics.iconSize,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: resolvedFg,
                        ),
                      ),
                      SizedBox(width: metrics.gap),
                    ] else if (widget.icon != null) ...[
                      Icon(
                        widget.icon,
                        size: metrics.iconSize,
                        color: resolvedFg,
                      ),
                      SizedBox(width: metrics.gap),
                    ],
                    Flexible(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: metrics.fontSize,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.1,
                          color: resolvedFg,
                          height: 1.15,
                        ),
                      ),
                    ),
                    if (widget.trailingIcon != null) ...[
                      SizedBox(width: metrics.gap),
                      Icon(
                        widget.trailingIcon,
                        size: metrics.iconSize,
                        color: resolvedFg,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      btn = Tooltip(message: widget.tooltip!, child: btn);
    }
    return btn;
  }
}

// ---------------------------------------------------------------------------
// VbIconButton — Crisp square/rounded icon trigger
// ---------------------------------------------------------------------------

class VbIconButton extends StatefulWidget {
  const VbIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 34,
    this.iconSize = 17,
    this.outlined = false,
    this.active = false,
    this.tone,
    this.color,
    this.radius = 9,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double iconSize;
  final bool outlined;
  final bool active;
  final VbTone? tone;
  final Color? color;
  final double radius;

  @override
  State<VbIconButton> createState() => _VbIconButtonState();
}

class _VbIconButtonState extends State<VbIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final enabled = widget.onPressed != null;
    final palette = widget.tone != null ? vbTonePalette(c, widget.tone!) : null;

    final Color bg;
    final Color fg;
    final Color? border;

    if (palette != null) {
      bg = _hovered ? palette.fg.withAlpha(32) : palette.bg;
      fg = widget.color ?? palette.fg;
      border = widget.outlined ? palette.border : null;
    } else if (widget.active) {
      bg = c.oliveSoft;
      fg = widget.color ?? c.olive;
      border = c.oliveBorder;
    } else {
      bg = _hovered && enabled
          ? c.elevated
          : (widget.outlined ? c.surface : Colors.transparent);
      fg =
          widget.color ??
          (enabled ? c.inkSecondary : c.inkMuted.withAlpha(120));
      border = widget.outlined ? c.border : null;
    }

    // A fingertip-sized target on a phone.
    final phone = VbNative.isPhone(context);
    final side = phone ? math.max(widget.size, 40.0) : widget.size;
    final iconSize = phone ? widget.iconSize + 2 : widget.iconSize;

    Widget button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onPressed,
          borderRadius: BorderRadius.circular(widget.radius),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: side,
            height: side,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(widget.radius),
              border: border != null ? Border.all(color: border) : null,
            ),
            child: Icon(widget.icon, size: iconSize, color: fg),
          ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    return Semantics(button: true, enabled: enabled, child: button);
  }
}

// ---------------------------------------------------------------------------
// VbSwitch & VbSwitchTile — Custom animated pill toggle (replaces Material Switch)
// ---------------------------------------------------------------------------

/// Sleek shadcn/Radix-style pill switch with animated sliding thumb.
class VbSwitch extends StatefulWidget {
  const VbSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.width = 40,
    this.height = 22,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final double width;
  final double height;

  @override
  State<VbSwitch> createState() => _VbSwitchState();
}

class _VbSwitchState extends State<VbSwitch> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    // The platform's own switch on a phone (iOS or Material).
    if (VbNative.isPhone(context)) {
      return Switch.adaptive(
        value: widget.value,
        onChanged: widget.onChanged,
        activeTrackColor: c.olive,
      );
    }
    final enabled = widget.onChanged != null;
    final knobSize = widget.height - 6;

    final trackColor = widget.value
        ? c.olive
        : (_hovered && enabled
              ? Color.alphaBlend(c.ink.withAlpha(18), c.elevated)
              : c.elevated);
    final borderColor = widget.value ? c.olive : c.border;

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? () => widget.onChanged!(!widget.value) : null,
          child: Opacity(
            opacity: enabled ? 1.0 : 0.45,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              width: widget.width,
              height: widget.height,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: trackColor,
                borderRadius: BorderRadius.circular(VbRadius.pill),
                border: Border.all(color: borderColor, width: 1),
              ),
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                alignment: widget.value
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  width: knobSize,
                  height: knobSize,
                  decoration: BoxDecoration(
                    color: widget.value
                        ? (c.olive.computeLuminance() > 0.42
                              ? c.onAccent
                              : c.onColor)
                        : c.surface,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(c.isDark ? 90 : 32),
                        blurRadius: 3,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings row pairing title, optional subtitle/icon, and [VbSwitch].
class VbSwitchTile extends StatelessWidget {
  const VbSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.leadingIcon,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
  });

  final String title;
  final String? subtitle;
  final IconData? leadingIcon;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return InkWell(
      onTap: onChanged != null ? () => onChanged!(!value) : null,
      borderRadius: BorderRadius.circular(VbRadius.md),
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            if (leadingIcon != null) ...[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: value ? c.oliveSoft : c.elevated,
                  borderRadius: BorderRadius.circular(VbRadius.sm),
                ),
                child: Icon(
                  leadingIcon,
                  size: 15,
                  color: value ? c.olive : c.inkSecondary,
                ),
              ),
              const SizedBox(width: 11),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: VbFont.bodyStrong,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: VbFont.small,
                        color: c.inkMuted,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            VbSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// VbSegmentedControl<T> — Custom React/Radix Tabs pill control
// ---------------------------------------------------------------------------

class VbSegmentOption<T> {
  const VbSegmentOption({
    required this.value,
    required this.label,
    this.icon,
    this.badge,
  });

  final T value;
  final String label;
  final IconData? icon;
  final String? badge;
}

/// Clean recessed pill-track segmented control replacing bulky Material
/// [SegmentedButton] (no intrusive checkmarks, zero label clipping).
class VbSegmentedControl<T> extends StatelessWidget {
  const VbSegmentedControl({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.expand = false,
    this.compact = false,
  });

  final List<VbSegmentOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  final bool expand;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    if (VbNative.isPhone(context) && VbNative.isIOS && value is Object) {
      return CupertinoSlidingSegmentedControl<Object>(
        groupValue: value as Object,
        thumbColor: c.surface,
        backgroundColor: c.elevated,
        onValueChanged: (v) {
          if (v != null) onChanged(v as T);
        },
        children: {
          for (final o in options)
            o.value as Object: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                o.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: VbFont.body, color: c.ink),
              ),
            ),
        },
      );
    }
    final items = options.map((opt) {
      final selected = opt.value == value;
      final child = _VbSegmentItem(
        option: opt,
        selected: selected,
        compact: compact,
        onTap: () => onChanged(opt.value),
      );
      return expand ? Expanded(child: child) : child;
    }).toList();

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BorderRadius.circular(compact ? 9 : 11),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: items,
      ),
    );
  }
}

class _VbSegmentItem<T> extends StatefulWidget {
  const _VbSegmentItem({
    required this.option,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final VbSegmentOption<T> option;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  State<_VbSegmentItem<T>> createState() => _VbSegmentItemState<T>();
}

class _VbSegmentItemState<T> extends State<_VbSegmentItem<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 10 : 12,
            vertical: widget.compact ? 5.5 : 7,
          ),
          decoration: BoxDecoration(
            color: widget.selected
                ? c.surface
                : (_hovered ? c.surface.withAlpha(110) : Colors.transparent),
            borderRadius: BorderRadius.circular(widget.compact ? 6.5 : 8),
            border: widget.selected
                ? Border.all(color: c.border.withAlpha(190))
                : Border.all(color: Colors.transparent),
            boxShadow: widget.selected
                ? [
                    BoxShadow(
                      color: c.cardShadow,
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.option.icon != null) ...[
                Icon(
                  widget.option.icon,
                  size: widget.compact ? 13.5 : 14.5,
                  color: widget.selected ? c.olive : c.inkSecondary,
                ),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  widget.option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: widget.compact ? 12 : 12.5,
                    fontWeight: widget.selected
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: widget.selected ? c.ink : c.inkSecondary,
                  ),
                ),
              ),
              if (widget.option.badge != null) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: widget.selected ? c.oliveSoft : c.canvas,
                    borderRadius: BorderRadius.circular(VbRadius.pill),
                  ),
                  child: Text(
                    widget.option.badge!,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: widget.selected ? c.olive : c.inkMuted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// VbChip — Custom pill chip replacing ChoiceChip / FilterChip / ActionChip
// ---------------------------------------------------------------------------

class VbChip extends StatefulWidget {
  const VbChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.onDelete,
    this.icon,
    this.dotColor,
    this.tone,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;
  final IconData? icon;
  final Color? dotColor;
  final VbTone? tone;
  final bool compact;

  @override
  State<VbChip> createState() => _VbChipState();
}

class _VbChipState extends State<VbChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final palette = widget.tone != null ? vbTonePalette(c, widget.tone!) : null;

    final Color bg;
    final Color border;
    final Color fg;

    if (widget.selected) {
      bg = palette?.bg ?? c.oliveSoft;
      border = palette?.border ?? c.oliveBorder;
      fg = palette?.fg ?? c.olive;
    } else if (palette != null) {
      bg = _hovered ? palette.bg : c.surface;
      border = palette.border;
      fg = palette.fg;
    } else {
      bg = _hovered ? c.elevated : c.surface;
      border = c.border;
      fg = c.inkSecondary;
    }

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(VbRadius.pill),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 9 : 11,
              vertical: widget.compact ? 4 : 6,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(VbRadius.pill),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.dotColor != null) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: widget.dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ] else if (widget.icon != null) ...[
                  Icon(
                    widget.icon,
                    size: widget.compact ? 12.5 : 13.5,
                    color: fg,
                  ),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: widget.compact ? 11.5 : 12.5,
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: widget.selected ? c.ink : fg,
                      height: 1.15,
                    ),
                  ),
                ),
                if (widget.onDelete != null) ...[
                  const SizedBox(width: 4),
                  Tooltip(
                    message: tx('Remove'),
                    child: Semantics(
                      button: true,
                      label: tx('Remove'),
                      child: GestureDetector(
                        onTap: widget.onDelete,
                        behavior: HitTestBehavior.opaque,
                        // A larger target than the icon.
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Icon(
                            Icons.close_rounded,
                            size: widget.compact ? 13 : 14,
                            color: c.inkMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// VbSelect<T> — Custom React-style select trigger opening a centered VbPickerModal
// ---------------------------------------------------------------------------

class VbSelectOption<T> {
  const VbSelectOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.dotColor,
    this.badge,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final Color? dotColor;
  final String? badge;
}

/// Custom select control replacing stock [DropdownButton]. Displays a crisp
/// bordered trigger and opens a centered [VbPickerModal] so long option lists
/// and descriptions never clip or misalign on Windows, Linux, or mobile.
class VbSelect<T> extends StatefulWidget {
  const VbSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.label,
    this.title,
    this.placeholder = 'Select...',
    this.prefixIcon,
    this.compact = false,
    this.fullWidth = false,
    this.searchable = false,
  });

  final T? value;
  final List<VbSelectOption<T>> options;
  final ValueChanged<T> onChanged;
  final String? label;
  final String? title;
  final String placeholder;
  final IconData? prefixIcon;
  final bool compact;
  final bool fullWidth;
  final bool searchable;

  @override
  State<VbSelect<T>> createState() => _VbSelectState<T>();
}

class _VbSelectState<T> extends State<VbSelect<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    VbSelectOption<T>? current;
    for (final opt in widget.options) {
      if (opt.value == widget.value) {
        current = opt;
        break;
      }
    }

    final trigger = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(VbRadius.md),
          onTap: () async {
            final picked = await VbPickerModal.show<T>(
              context,
              title: widget.title ?? widget.label ?? tx(widget.placeholder),
              selectedValue: widget.value,
              searchable: widget.searchable || widget.options.length > 7,
              options: widget.options,
            );
            if (picked != null) {
              widget.onChanged(picked);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            constraints: BoxConstraints(
              minHeight: widget.compact ? 34 : 40,
              minWidth: widget.fullWidth ? double.infinity : 0,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 10 : 12,
              vertical: widget.compact ? 6 : 8,
            ),
            decoration: BoxDecoration(
              color: _hovered ? c.elevated : c.surface,
              borderRadius: BorderRadius.circular(VbRadius.md),
              border: Border.all(
                color: _hovered
                    ? Color.alphaBlend(c.ink.withAlpha(34), c.border)
                    : c.border,
              ),
            ),
            child: Row(
              mainAxisSize: widget.fullWidth
                  ? MainAxisSize.max
                  : MainAxisSize.min,
              children: [
                if (current?.dotColor != null) ...[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: current!.dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                ] else if (current?.icon != null) ...[
                  Icon(current!.icon, size: 15, color: c.olive),
                  const SizedBox(width: 7),
                ] else if (widget.prefixIcon != null) ...[
                  Icon(widget.prefixIcon, size: 15, color: c.inkMuted),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  fit: widget.fullWidth ? FlexFit.tight : FlexFit.loose,
                  child: Text(
                    current?.label ?? tx(widget.placeholder),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: widget.compact ? 12.5 : 13.5,
                      fontWeight: FontWeight.w500,
                      color: current != null ? c.ink : c.inkMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.unfold_more_rounded, size: 16, color: c.inkMuted),
              ],
            ),
          ),
        ),
      ),
    );

    if (widget.label == null) return trigger;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.label!,
          style: TextStyle(
            fontSize: VbFont.label,
            fontWeight: FontWeight.w600,
            color: c.ink,
          ),
        ),
        const SizedBox(height: 6),
        trigger,
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// VbMenuButton<T> — Custom styled popover action menu (replaces PopupMenuButton)
// ---------------------------------------------------------------------------

class VbMenuItem<T> {
  const VbMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.subtitle,
    this.destructive = false,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool destructive;
  final bool dividerBefore;
}

/// Custom styled action menu button that opens a clean floating popover menu
/// anchored to the trigger (falling back neatly within screen bounds).
class VbMenuButton<T> extends StatelessWidget {
  const VbMenuButton({
    super.key,
    required this.items,
    required this.onSelected,
    this.tooltip = 'More actions',
    this.icon = Icons.more_horiz_rounded,
    this.size = 34,
    this.iconSize = 18,
    this.outlined = false,
    this.child,
  });

  final List<VbMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final String tooltip;
  final IconData icon;
  final double size;
  final double iconSize;
  final bool outlined;
  final Widget? child;

  Future<void> _openMenu(BuildContext context) async {
    // A phone: the actions slide up from the bottom.
    if (VbNative.isPhone(context)) {
      final picked = await VbNative.actionSheet<T>(
        context,
        actions: [
          for (final item in items)
            VbSheetAction<T>(
              value: item.value,
              label: item.label,
              icon: item.icon,
              subtitle: item.subtitle,
              destructive: item.destructive,
              dividerBefore: item.dividerBefore,
            ),
        ],
      );
      if (picked != null) onSelected(picked);
      return;
    }
    final c = context.vox;
    final box = context.findRenderObject() as RenderBox?;
    final overlayBox =
        Overlay.of(context).context.findRenderObject() as RenderBox?;

    RelativeRect position = const RelativeRect.fromLTRB(100, 100, 100, 100);
    if (box != null && overlayBox != null) {
      final offset = box.localToGlobal(Offset.zero, ancestor: overlayBox);
      position = RelativeRect.fromLTRB(
        offset.dx,
        offset.dy + box.size.height + 6,
        overlayBox.size.width - (offset.dx + box.size.width),
        overlayBox.size.height - (offset.dy + box.size.height + 6),
      );
    }

    final entries = <PopupMenuEntry<T>>[];
    for (final item in items) {
      if (item.dividerBefore && entries.isNotEmpty) {
        entries.add(const PopupMenuDivider(height: 8));
      }
      final fg = item.destructive ? c.liveRed : c.ink;
      entries.add(
        PopupMenuItem<T>(
          value: item.value,
          height: item.subtitle != null ? 46 : 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (item.icon != null) ...[
                Icon(
                  item.icon,
                  size: 16,
                  color: item.destructive ? c.liveRed : c.inkSecondary,
                ),
                const SizedBox(width: 9),
              ],
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: VbFont.body,
                        fontWeight: FontWeight.w500,
                        color: fg,
                      ),
                    ),
                    if (item.subtitle != null)
                      Text(
                        item.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: c.inkMuted),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final selected = await showMenu<T>(
      context: context,
      position: position,
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: Colors.black.withAlpha(c.isDark ? 120 : 34),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(VbRadius.lg),
        side: BorderSide(color: c.border),
      ),
      items: entries,
    );
    if (selected != null) {
      onSelected(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (child != null) {
      return Tooltip(
        message: tx(tooltip),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: () => _openMenu(context),
          child: child,
        ),
      );
    }
    return VbIconButton(
      icon: icon,
      tooltip: tx(tooltip),
      size: size,
      iconSize: iconSize,
      outlined: outlined,
      onPressed: () => _openMenu(context),
    );
  }
}

// ---------------------------------------------------------------------------
// VbInput — React/shadcn-style text input with label, icons, clear & secret toggle
// ---------------------------------------------------------------------------

class VbInput extends StatefulWidget {
  const VbInput({
    super.key,
    this.controller,
    this.focusNode,
    this.label,
    this.hint,
    this.helperText,
    this.errorText,
    this.prefixIcon,
    this.suffix,
    this.obscureText = false,
    this.showClear = false,
    this.autofocus = false,
    this.readOnly = false,
    this.minLines = 1,
    this.maxLines = 1,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.compact = false,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? label;
  final String? hint;
  final String? helperText;
  final String? errorText;
  final IconData? prefixIcon;
  final Widget? suffix;
  final bool obscureText;
  final bool showClear;
  final bool autofocus;
  final bool readOnly;
  final int minLines;
  final int maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final bool compact;

  @override
  State<VbInput> createState() => _VbInputState();
}

class _VbInputState extends State<VbInput> {
  late bool _obscured;

  @override
  void initState() {
    super.initState();
    _obscured = widget.obscureText;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final hasText = (widget.controller?.text ?? '').isNotEmpty;

    Widget? suffixWidget = widget.suffix;
    if (widget.obscureText) {
      suffixWidget = IconButton(
        tooltip: _obscured ? tx('Show') : tx('Hide'),
        icon: Icon(
          _obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          size: 18,
          color: c.inkMuted,
        ),
        onPressed: () => setState(() => _obscured = !_obscured),
      );
    } else if (widget.showClear && hasText) {
      suffixWidget = IconButton(
        tooltip: tx('Clear'),
        icon: Icon(Icons.close_rounded, size: 16, color: c.inkMuted),
        onPressed: () {
          widget.controller?.clear();
          widget.onChanged?.call('');
          widget.onClear?.call();
          setState(() {});
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label != null) ...[
          Text(
            widget.label!,
            style: TextStyle(
              fontSize: VbFont.label,
              fontWeight: FontWeight.w600,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 6),
        ],
        TextField(
          controller: widget.controller,
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          readOnly: widget.readOnly,
          obscureText: widget.obscureText ? _obscured : false,
          minLines: widget.obscureText ? 1 : widget.minLines,
          maxLines: widget.obscureText ? 1 : widget.maxLines,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          onChanged: (v) {
            if (widget.showClear) setState(() {});
            widget.onChanged?.call(v);
          },
          onSubmitted: widget.onSubmitted,
          style: TextStyle(fontSize: widget.compact ? 13 : 13.5, color: c.ink),
          decoration: InputDecoration(
            hintText: widget.hint,
            isDense: widget.compact,
            filled: true,
            fillColor: c.canvas,
            contentPadding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: widget.compact ? 9 : 11,
            ),
            prefixIcon: widget.prefixIcon != null
                ? Icon(widget.prefixIcon, size: 17, color: c.inkMuted)
                : null,
            prefixIconConstraints: widget.prefixIcon != null
                ? const BoxConstraints(minWidth: 38, minHeight: 34)
                : null,
            suffixIcon: suffixWidget,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(VbRadius.md),
              borderSide: BorderSide(
                color: widget.errorText != null ? c.liveRed : c.border,
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(VbRadius.md),
              borderSide: BorderSide(
                color: widget.errorText != null ? c.liveRed : c.border,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(VbRadius.md),
              borderSide: BorderSide(
                color: widget.errorText != null ? c.liveRed : c.olive,
                width: 1.5,
              ),
            ),
          ),
        ),
        if (widget.errorText != null && widget.errorText!.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            widget.errorText!,
            style: TextStyle(fontSize: VbFont.caption, color: c.liveRed),
          ),
        ] else if (widget.helperText != null) ...[
          const SizedBox(height: 5),
          Text(
            widget.helperText!,
            style: TextStyle(fontSize: VbFont.caption, color: c.inkMuted),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// VbProgressBar — Sleek rounded progress bar (replaces LinearProgressIndicator)
// ---------------------------------------------------------------------------

class VbProgressBar extends StatelessWidget {
  const VbProgressBar({
    super.key,
    required this.value,
    this.height = 6,
    this.tone = VbTone.accent,
    this.label,
    this.trailing,
  });

  /// 0.0 .. 1.0, or null for subtle indeterminate pulse.
  final double? value;
  final double height;
  final VbTone tone;
  final String? label;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final p = vbTonePalette(c, tone);
    final clamped = value?.clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null || trailing != null) ...[
          Row(
            children: [
              if (label != null)
                Expanded(
                  child: Text(
                    label!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: VbFont.caption,
                      fontWeight: FontWeight.w500,
                      color: c.inkSecondary,
                    ),
                  ),
                ),
              if (trailing != null)
                Text(
                  trailing!,
                  style: VoxbarTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: p.fg,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 5),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(VbRadius.pill),
          child: Container(
            height: height,
            color: c.elevated,
            child: clamped == null
                ? LinearProgressIndicator(
                    minHeight: height,
                    backgroundColor: c.elevated,
                    color: p.fg,
                  )
                : Align(
                    alignment: Alignment.centerLeft,
                    child: AnimatedFractionallySizedBox(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      widthFactor: clamped,
                      child: Container(
                        decoration: BoxDecoration(
                          color: p.fg,
                          borderRadius: BorderRadius.circular(VbRadius.pill),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

/// Compact tappable card for a secondary choice: icon, title and a one-line
/// caption, with hover lift and a busy spinner.
class VbChoiceCard extends StatefulWidget {
  const VbChoiceCard({
    super.key,
    required this.icon,
    required this.title,
    required this.onPressed,
    this.caption,
    this.tone = VbTone.neutral,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String? caption;
  final VoidCallback? onPressed;
  final VbTone tone;
  final bool busy;

  @override
  State<VbChoiceCard> createState() => _VbChoiceCardState();
}

class _VbChoiceCardState extends State<VbChoiceCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final tone = vbTonePalette(c, widget.tone);
    final enabled = widget.onPressed != null && !widget.busy;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(
          0,
          _hovered && enabled ? -1.5 : 0,
          0,
        ),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(VbRadius.xl),
          border: Border.all(
            color: _hovered && enabled ? tone.border : c.border,
          ),
          boxShadow: _hovered && enabled
              ? [
                  BoxShadow(
                    color: c.cardShadow,
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ]
              : const [],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(VbRadius.xl),
            onTap: enabled ? widget.onPressed : null,
            child: Opacity(
              opacity: widget.onPressed == null && !widget.busy ? 0.5 : 1,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: tone.bg,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: widget.busy
                          ? Padding(
                              padding: const EdgeInsets.all(9),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: tone.fg,
                              ),
                            )
                          : Icon(widget.icon, size: 16, color: tone.fg),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.title,
                            style: TextStyle(
                              fontSize: VbFont.body,
                              fontWeight: FontWeight.w600,
                              color: c.ink,
                            ),
                          ),
                          if (widget.caption != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              widget.caption!,
                              style: TextStyle(
                                fontSize: VbFont.caption,
                                height: 1.3,
                                color: c.inkMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
