import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../services/model_download_service.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

/// Live byte-level progress for one model download.
///
/// Listens only to that download's [progress] notifier (fed by the download
/// worker isolate), so progress updates repaint this row and nothing else.
class ModelDownloadProgressView extends StatelessWidget {
  const ModelDownloadProgressView({
    super.key,
    required this.progress,
    required this.isChinese,
    this.onCancel,
  });

  final ValueListenable<ModelDownloadProgress?> progress;
  final bool isChinese;
  final VoidCallback? onCancel;

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    const mb = 1024 * 1024;
    if (bytes >= 1024 * mb) {
      return '${(bytes / (1024 * mb)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / mb).toStringAsFixed(bytes >= 100 * mb ? 0 : 1)} MB';
  }

  String _stageLabel(String stage) => switch (stage) {
    'verifying' => isChinese ? '校验 SHA-256' : 'Verifying SHA-256',
    'extracting' => isChinese ? '解压中' : 'Extracting',
    'starting' => isChinese ? '连接中' : 'Connecting',
    'complete' => isChinese ? '完成' : 'Complete',
    'error' => isChinese ? '失败' : 'Failed',
    _ => isChinese ? '下载中' : 'Downloading',
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return ValueListenableBuilder<ModelDownloadProgress?>(
      valueListenable: progress,
      builder: (context, p, _) {
        final stage = p?.stage ?? 'starting';
        final indeterminate =
            p == null ||
            stage == 'starting' ||
            stage == 'verifying' ||
            stage == 'extracting' ||
            p.totalBytes <= 0;
        final percent = p == null ? 0 : (p.fraction * 100).floor();
        final bytes = p != null && p.totalBytes > 0
            ? '${formatBytes(p.receivedBytes)} / ${formatBytes(p.totalBytes)}'
            : '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            VbProgressBar(value: indeterminate ? null : p.fraction),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      _stageLabel(stage),
                      if (!indeterminate) '$percent%',
                      if (bytes.isNotEmpty) bytes,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: VbFont.caption,
                      color: colors.inkSecondary,
                    ),
                  ),
                ),
                if (onCancel != null)
                  VbButton(
                    label: isChinese ? '取消下载' : 'Cancel',
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.xs,
                    onPressed: onCancel,
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
