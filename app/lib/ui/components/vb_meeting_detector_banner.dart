import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';
import 'vb_controls.dart';
import 'vb_primitives.dart';

/// Offers to take notes for a call in progress: a meeting app (Teams,
/// Zoom, Tencent Meeting, a browser meeting, …) is using the microphone.
///
/// Props-down / callbacks-up: takes only display strings and tap handlers.
class VbMeetingDetectorBanner extends StatelessWidget {
  const VbMeetingDetectorBanner({
    super.key,
    required this.appName,
    this.eventTitle,
    required this.isChinese,
    required this.onStartRecording,
    required this.onDismiss,
    this.compact = false,
  });

  final String appName;

  /// The calendar event the call matches, if any.
  final String? eventTitle;
  final bool isChinese;
  final VoidCallback onStartRecording;
  final VoidCallback onDismiss;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return VbSurface(
      tone: VbTone.accent,
      radius: 12,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 9 : 10,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: colors.olive,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  isChinese
                      ? '通话进行中 · $appName'
                      : 'Call in progress · $appName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.label,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                  ),
                ),
              ),
              VbIconButton(
                tooltip: isChinese ? '暂不提示' : 'Dismiss',
                icon: Icons.close_rounded,
                size: 24,
                iconSize: 14,
                color: colors.inkMuted,
                onPressed: onDismiss,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  eventTitle ??
                      (isChinese ? '为这次通话记笔记' : 'Take notes for this call'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.caption,
                    color: colors.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: isChinese ? '开始记录' : 'Take Notes',
                icon: Icons.fiber_manual_record_rounded,
                variant: VbButtonVariant.accent,
                size: VbButtonSize.xs,
                onPressed: onStartRecording,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
