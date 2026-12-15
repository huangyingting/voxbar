import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';
import 'vb_controls.dart';
import 'vb_native.dart';
import 'vb_primitives.dart';
import '../../l10n/ui_text.dart';

/// Centered React/shadcn-style modal presentation system.
///
/// Replaces bottom-anchored `showModalBottomSheet` and stock Material
/// `AlertDialog` with a crisp centered floating card featuring smooth fade +
/// scale entrance, subtle dimmed scrim, keyboard `viewInsets` awareness, and
/// guaranteed viewport-bounded sizing so dialogs never clip or overflow on
/// desktop, tablet, or mobile.
class VbModal {
  const VbModal._();

  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    double maxWidth = 600,
    double maxHeightFraction = 0.86,
    bool barrierDismissible = true,
    String barrierLabel = 'Dismiss dialog',
    bool rawContent = false,
    EdgeInsetsGeometry? margin,
  }) {
    // A phone: a sheet from the bottom, as phone apps do.
    if (VbNative.isPhone(context)) {
      return VbNative.sheet<T>(
        context,
        builder: builder,
        dismissible: barrierDismissible,
      );
    }
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierLabel: tx(barrierLabel),
      barrierColor: Colors.black.withAlpha(115),
      transitionDuration: const Duration(milliseconds: 190),
      pageBuilder: (dialogCtx, animation, secondaryAnimation) {
        return _VbCenteredModalHost(
          maxWidth: maxWidth,
          maxHeightFraction: maxHeightFraction,
          rawContent: rawContent,
          margin: margin,
          child: Builder(builder: builder),
        );
      },
      transitionBuilder: (dialogCtx, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}

class _VbCenteredModalHost extends StatelessWidget {
  const _VbCenteredModalHost({
    required this.maxWidth,
    required this.maxHeightFraction,
    required this.rawContent,
    required this.child,
    this.margin,
  });

  final double maxWidth;
  final double maxHeightFraction;
  final bool rawContent;
  final EdgeInsetsGeometry? margin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final mq = MediaQuery.of(context);
    final isCompact = mq.size.width < 600;
    final resolvedMargin =
        margin ??
        EdgeInsets.symmetric(
          horizontal: isCompact ? 12 : 24,
          vertical: isCompact ? 16 : 24,
        );
    final availableHeight = math.max(
      240.0,
      mq.size.height - mq.viewInsets.bottom - mq.padding.vertical - 32,
    );
    final resolvedMaxHeight = math.min(
      availableHeight,
      mq.size.height * maxHeightFraction,
    );

    final inner = rawContent
        ? child
        : Material(
            color: c.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: c.border, width: 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(c.isDark ? 140 : 34),
                    blurRadius: 36,
                    spreadRadius: 0,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: child,
            ),
          );

    return SafeArea(
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: Center(
          child: Padding(
            padding: resolvedMargin,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxWidth,
                maxHeight: resolvedMaxHeight,
              ),
              child: inner,
            ),
          ),
        ),
      ),
    );
  }
}

/// Structured React `<DialogContent>` frame with fixed header, scrollable or
/// flexible body, and optional sticky footer. Safe both inside [VbModal.show]
/// and when mounted directly in a test [Scaffold].
class VbModalFrame extends StatelessWidget {
  const VbModalFrame({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.icon,
    this.iconTone = VbTone.accent,
    this.headerBadge,
    this.headerActions,
    this.footer,
    this.actions,
    this.onClose,
    this.scrollableBody = true,
    this.bodyPadding = const EdgeInsets.fromLTRB(20, 16, 20, 20),
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final VbTone iconTone;
  final Widget? headerBadge;
  final List<Widget>? headerActions;
  final Widget body;
  final Widget? footer;
  final List<Widget>? actions;
  final VoidCallback? onClose;
  final bool scrollableBody;
  final EdgeInsetsGeometry bodyPadding;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final palette = vbTonePalette(c, iconTone);
    // In a phone sheet: the drag handle is above, no icon badge, and the
    // buttons span the width.
    final phone = VbNative.isPhone(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(20, phone ? 0 : 16, 14, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (icon != null && !phone) ...[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: palette.bg,
                    borderRadius: BorderRadius.circular(VbRadius.md),
                    border: Border.all(color: palette.border),
                  ),
                  child: Icon(icon, size: 17, color: palette.fg),
                ),
                const SizedBox(width: 11),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.25,
                              color: c.ink,
                            ),
                          ),
                        ),
                        if (headerBadge != null) ...[
                          const SizedBox(width: 8),
                          headerBadge!,
                        ],
                      ],
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: VbFont.label,
                          color: c.inkMuted,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (headerActions != null) ...[
                const SizedBox(width: 8),
                ...headerActions!,
              ],
              const SizedBox(width: 4),
              VbIconButton(
                icon: Icons.close_rounded,
                tooltip: tx('Close'),
                size: 32,
                iconSize: 17,
                onPressed: onClose ?? () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: c.border),
        Flexible(
          child: scrollableBody
              ? SingleChildScrollView(padding: bodyPadding, child: body)
              : Padding(padding: bodyPadding, child: body),
        ),
        if (footer != null || (actions != null && actions!.isNotEmpty)) ...[
          Divider(height: 1, color: c.border),
          Container(
            color: c.canvas.withAlpha(180),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            child:
                footer ??
                (phone && actions!.length <= 3
                    ? Row(
                        children: [
                          for (var i = 0; i < actions!.length; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(child: _fill(actions![i])),
                          ],
                        ],
                      )
                    : Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: actions!,
                      )),
          ),
        ],
      ],
    );
  }

  /// [button] stretched to its slot.
  static Widget _fill(Widget button) => button is VbButton
      ? VbButton(
          label: button.label,
          onPressed: button.onPressed,
          variant: button.variant,
          size: button.size,
          icon: button.icon,
          trailingIcon: button.trailingIcon,
          loading: button.loading,
          tooltip: button.tooltip,
          fullWidth: true,
        )
      : button;
}

/// Centered React-style confirmation modal.
class VbConfirmModal {
  const VbConfirmModal._();

  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String message,
    String confirmLabel = 'Confirm',
    String cancelLabel = 'Cancel',
    bool destructive = false,
    IconData? icon,
  }) async {
    // A phone: the platform's alert.
    if (VbNative.isPhone(context)) {
      return await VbNative.confirm(
            context,
            title: title,
            message: message,
            confirmLabel: tx(confirmLabel),
            cancelLabel: tx(cancelLabel),
            destructive: destructive,
          ) ??
          false;
    }
    final result = await VbModal.show<bool>(
      context,
      maxWidth: 440,
      builder: (ctx) => VbModalFrame(
        title: title,
        icon:
            icon ??
            (destructive
                ? Icons.warning_amber_rounded
                : Icons.help_outline_rounded),
        iconTone: destructive ? VbTone.danger : VbTone.accent,
        body: Text(
          message,
          style: TextStyle(
            fontSize: VbFont.bodyStrong,
            color: ctx.vox.inkSecondary,
            height: 1.5,
          ),
        ),
        footer: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            VbButton(
              label: tx(cancelLabel),
              variant: VbButtonVariant.outline,
              size: VbButtonSize.sm,
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
            VbButton(
              label: tx(confirmLabel),
              variant: destructive
                  ? VbButtonVariant.danger
                  : VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      ),
    );
    return result ?? false;
  }
}

/// Centered searchable option picker modal replacing bottom-sheet pickers and
/// native dropdown menus.
class VbPickerModal<T> extends StatefulWidget {
  const VbPickerModal({
    super.key,
    required this.title,
    required this.options,
    this.subtitle,
    this.selectedValue,
    this.searchable = false,
    this.searchHint = 'Filter options...',
    this.emptyLabel = 'No matching options',
  });

  final String title;
  final String? subtitle;
  final List<VbSelectOption<T>> options;
  final T? selectedValue;
  final bool searchable;
  final String searchHint;
  final String emptyLabel;

  static Future<T?> show<T>(
    BuildContext context, {
    required String title,
    required List<VbSelectOption<T>> options,
    String? subtitle,
    T? selectedValue,
    bool searchable = false,
    String searchHint = 'Filter options...',
    String emptyLabel = 'No matching options',
    double maxWidth = 460,
  }) {
    return VbModal.show<T>(
      context,
      maxWidth: maxWidth,
      maxHeightFraction: 0.78,
      builder: (_) => VbPickerModal<T>(
        title: title,
        subtitle: subtitle,
        options: options,
        selectedValue: selectedValue,
        searchable: searchable,
        searchHint: searchHint,
        emptyLabel: emptyLabel,
      ),
    );
  }

  @override
  State<VbPickerModal<T>> createState() => _VbPickerModalState<T>();
}

class _VbPickerModalState<T> extends State<VbPickerModal<T>> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.options
        : widget.options
              .where(
                (o) =>
                    o.label.toLowerCase().contains(q) ||
                    (o.subtitle?.toLowerCase().contains(q) ?? false),
              )
              .toList();

    return VbModalFrame(
      title: widget.title,
      subtitle: widget.subtitle,
      scrollableBody: false,
      bodyPadding: EdgeInsets.zero,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.searchable)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: VbInput(
                controller: _searchCtrl,
                hint: tx(widget.searchHint),
                prefixIcon: Icons.search_rounded,
                showClear: true,
                compact: true,
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          Flexible(
            child: filtered.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 32,
                    ),
                    child: Text(
                      tx(widget.emptyLabel),
                      style: TextStyle(
                        fontSize: VbFont.body,
                        color: c.inkMuted,
                      ),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 3),
                    itemBuilder: (_, idx) {
                      final opt = filtered[idx];
                      final selected = opt.value == widget.selectedValue;
                      return _VbPickerRow<T>(
                        option: opt,
                        selected: selected,
                        onTap: () => Navigator.of(context).pop(opt.value),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _VbPickerRow<T> extends StatefulWidget {
  const _VbPickerRow({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final VbSelectOption<T> option;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_VbPickerRow<T>> createState() => _VbPickerRowState<T>();
}

class _VbPickerRowState<T> extends State<_VbPickerRow<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final opt = widget.option;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(VbRadius.md),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: widget.selected
                  ? c.oliveSoft
                  : (_hovered ? c.elevated : Colors.transparent),
              borderRadius: BorderRadius.circular(VbRadius.md),
              border: Border.all(
                color: widget.selected ? c.oliveBorder : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                if (opt.dotColor != null) ...[
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: opt.dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                ] else if (opt.icon != null) ...[
                  Icon(
                    opt.icon,
                    size: 16,
                    color: widget.selected ? c.olive : c.inkSecondary,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        opt.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: VbFont.bodyStrong,
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: c.ink,
                        ),
                      ),
                      if (opt.subtitle != null && opt.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          opt.subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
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
                if (opt.badge != null) ...[
                  const SizedBox(width: 8),
                  VbStatusBadge(
                    label: opt.badge!,
                    tone: widget.selected ? VbTone.accent : VbTone.neutral,
                    compact: true,
                  ),
                ],
                if (widget.selected) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check_rounded, size: 17, color: c.olive),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
