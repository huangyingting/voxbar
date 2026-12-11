import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';
import 'vb_primitives.dart';

/// Pure presentational banner displayed when an active conferencing app
/// (Microsoft Teams, Zoom, Tencent Meeting, Feishu, DingTalk, Webex, etc.)
/// is auto-detected running on the desktop.
///
/// Props-down / callbacks-up: takes only display strings and tap handlers.
class VbMeetingDetectorBanner extends StatelessWidget {
  const VbMeetingDetectorBanner({
    super.key,
    required this.appName,
    required this.isChinese,
    required this.onStartRecording,
    required this.onDismiss,
    this.compact = false,
  });

  final String appName;
  final bool isChinese;
  final VoidCallback onStartRecording;
  final VoidCallback onDismiss;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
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
                      ? '检测到正在进行 $appName'
                      : '$appName meeting detected',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                  ),
                ),
              ),
              IconButton(
                tooltip: isChinese ? '暂不提示' : 'Dismiss',
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                onPressed: onDismiss,
                icon: Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: colors.inkMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  isChinese
                      ? '一键开始静音转写并自动生成纪要'
                      : 'Start silent transcription & live notes',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colors.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: onStartRecording,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.olive,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: const Icon(Icons.fiber_manual_record_rounded, size: 11),
                label: Text(
                  isChinese ? '开始记录' : 'Take Notes',
                  style: const TextStyle(
                    fontSize: 11.5,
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
