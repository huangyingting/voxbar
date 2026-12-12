import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';
import 'vb_primitives.dart';

/// Pure presentational status pill summarizing current ASR + LLM readiness
/// (On-Device / Hybrid / Cloud / Setup Needed) with a single tap handler to
/// open [ModelSetupSheet].
class VbModelStatusPill extends StatelessWidget {
  const VbModelStatusPill({
    super.key,
    required this.label,
    required this.isReady,
    required this.isHybrid,
    required this.onTap,
    this.fullWidth = false,
  });

  final String label;
  final bool isReady;
  final bool isHybrid;
  final VoidCallback onTap;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final tone = !isReady
        ? VbTone.accent
        : (isHybrid ? VbTone.info : VbTone.success);
    final palette = vbTonePalette(colors, tone);

    final button = TextButton(
      style: TextButton.styleFrom(
        backgroundColor: palette.bg,
        foregroundColor: palette.fg,
        padding: EdgeInsets.symmetric(
          horizontal: fullWidth ? 10 : 8,
          vertical: fullWidth ? 6 : 4,
        ),
        minimumSize: Size(0, fullWidth ? 30 : 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        alignment: fullWidth ? Alignment.centerLeft : Alignment.center,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(fullWidth ? 10 : 999),
          side: BorderSide(color: palette.border),
        ),
      ),
      onPressed: onTap,
      child: Row(
        mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Icon(
            !isReady
                ? Icons.auto_fix_high_rounded
                : (isHybrid
                      ? Icons.hub_rounded
                      : Icons.check_circle_outline_rounded),
            size: 13.5,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    return fullWidth ? SizedBox(width: double.infinity, child: button) : button;
  }
}
