import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoDialogAction,
        showCupertinoModalPopup;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../services/device_kind.dart';
import '../../theme/voxbar_theme.dart';

/// Phone-native presentation for the shared components: on a phone, menus
/// open as action sheets, dialogs as bottom sheets and alerts as the
/// platform's alert, following iOS on an iPhone and Material on Android.
/// Computers keep the anchored popovers and centered dialogs.
class VbNative {
  const VbNative._();

  /// A phone held as a phone (a tablet or a split screen keeps the
  /// computer layout).
  static bool isPhone(BuildContext context) =>
      DeviceKind.isPhone && MediaQuery.sizeOf(context).width < 600;

  static bool get isIOS => DeviceKind.isIOS;

  /// The platform's back arrow: a chevron on iOS.
  static IconData get backIcon => isIOS || DeviceKind.isComputer
      ? Icons.arrow_back_ios_new_rounded
      : Icons.arrow_back_rounded;

  /// A light tap of the phone's haptics, for starting and stopping.
  static void haptic() {
    if (DeviceKind.isPhone) HapticFeedback.mediumImpact();
  }

  /// A list of actions from the bottom of the screen; the chosen value, or
  /// null when dismissed.
  static Future<T?> actionSheet<T>(
    BuildContext context, {
    required List<VbSheetAction<T>> actions,
    String? title,
  }) {
    if (isIOS) {
      return showCupertinoModalPopup<T>(
        context: context,
        builder: (ctx) => CupertinoActionSheet(
          title: title == null ? null : Text(title),
          actions: [
            for (final a in actions)
              CupertinoActionSheetAction(
                isDestructiveAction: a.destructive,
                onPressed: () => Navigator.of(ctx).pop(a.value),
                child: Text(a.label),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tx('Cancel')),
          ),
        ),
      );
    }
    final c = context.vox;
    return showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: c.surface,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  title,
                  style: TextStyle(fontSize: VbFont.body, color: c.inkMuted),
                ),
              ),
            for (final a in actions) ...[
              if (a.dividerBefore) Divider(height: 9, color: c.border),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: a.icon == null
                    ? null
                    : Icon(
                        a.icon,
                        color: a.destructive ? c.liveRed : c.inkSecondary,
                      ),
                title: Text(
                  a.label,
                  style: TextStyle(color: a.destructive ? c.liveRed : c.ink),
                ),
                subtitle: a.subtitle == null ? null : Text(a.subtitle!),
                onTap: () => Navigator.of(ctx).pop(a.value),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// A dialog's content as a sheet from the bottom, up to nearly the full
  /// height, above the keyboard.
  static Future<T?> sheet<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool dismissible = true,
  }) {
    final c = context.vox;
    return showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      isDismissible: dismissible,
      enableDrag: dismissible,
      backgroundColor: c.surface,
      builder: (ctx) {
        final mq = MediaQuery.of(ctx);
        return Padding(
          padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: mq.size.height * 0.9),
            child: Builder(builder: builder),
          ),
        );
      },
    );
  }

  /// The platform's alert: a question with a cancel and a confirm button.
  static Future<bool?> confirm(
    BuildContext context, {
    required String title,
    String? message,
    required String confirmLabel,
    String? cancelLabel,
    bool destructive = false,
  }) {
    return showAdaptiveDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog.adaptive(
        title: Text(title),
        content: message == null ? null : Text(message),
        actions: [
          _action(
            ctx,
            label: cancelLabel ?? tx('Cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          _action(
            ctx,
            label: confirmLabel,
            destructive: destructive,
            isDefault: !destructive,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
  }

  static Widget _action(
    BuildContext context, {
    required String label,
    required VoidCallback onPressed,
    bool destructive = false,
    bool isDefault = false,
  }) {
    final c = context.vox;
    return adaptiveAction(
      label: label,
      onPressed: onPressed,
      destructive: destructive,
      isDefault: isDefault,
      destructiveColor: c.liveRed,
    );
  }

  /// A dialog button in the platform's style.
  static Widget adaptiveAction({
    required String label,
    required VoidCallback onPressed,
    bool destructive = false,
    bool isDefault = false,
    Color? destructiveColor,
  }) {
    if (isIOS) {
      return CupertinoDialogAction(
        onPressed: onPressed,
        isDestructiveAction: destructive,
        isDefaultAction: isDefault,
        child: Text(label),
      );
    }
    return TextButton(
      onPressed: onPressed,
      style: destructive
          ? TextButton.styleFrom(foregroundColor: destructiveColor)
          : null,
      child: Text(label),
    );
  }
}

/// One choice in [VbNative.actionSheet].
class VbSheetAction<T> {
  const VbSheetAction({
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
