import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../theme/voxbar_theme.dart';
import 'vb_controls.dart';
import 'vb_tokens.dart';

/// Pure presentational selector for per-session [SessionMemoryMode].
class VbMemoryModeSelector extends StatelessWidget {
  const VbMemoryModeSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.isChinese = false,
    this.compact = true,
  });

  final SessionMemoryMode value;
  final ValueChanged<SessionMemoryMode> onChanged;
  final bool isChinese;
  final bool compact;

  static IconData iconFor(SessionMemoryMode mode) => switch (mode) {
    SessionMemoryMode.normal => Icons.auto_awesome_outlined,
    SessionMemoryMode.sessionOnly => Icons.timelapse_rounded,
    SessionMemoryMode.manualOnly => Icons.edit_note_rounded,
    SessionMemoryMode.sensitive => Icons.shield_outlined,
  };

  static Color accentFor(SessionMemoryMode mode, VoxbarColors c) =>
      switch (mode) {
        SessionMemoryMode.normal => c.olive,
        SessionMemoryMode.sessionOnly => c.questionBlue,
        SessionMemoryMode.manualOnly => c.followUpAmber,
        SessionMemoryMode.sensitive => c.liveRed,
      };

  @override
  Widget build(BuildContext context) {
    final c = context.vox;

    return Tooltip(
      message: value.description(isChinese: isChinese),
      child: VbSelect<SessionMemoryMode>(
        value: value,
        compact: compact,
        prefixIcon: iconFor(value),
        title: isChinese ? '会话记忆模式' : 'Session Memory Mode',
        onChanged: onChanged,
        options: [
          for (final mode in SessionMemoryMode.values)
            VbSelectOption<SessionMemoryMode>(
              value: mode,
              label: mode.label(isChinese: isChinese),
              subtitle: mode.description(isChinese: isChinese),
              icon: iconFor(mode),
              dotColor: accentFor(mode, c),
              badge: mode == value ? (isChinese ? '当前' : 'Active') : null,
            ),
        ],
      ),
    );
  }
}

/// Pure presentational 3-tier summary length segmented control.
///
/// Uses canonical backend keys (`'concise'`, `'balanced'`, `'detailed'`) while
/// rendering crisp Short / Standard / Detailed labels.
class VbSummaryLengthControl extends StatelessWidget {
  const VbSummaryLengthControl({
    super.key,
    required this.value,
    required this.onChanged,
    this.isChinese = false,
    this.busy = false,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final bool isChinese;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final normalized = switch (value) {
      'concise' || 'short' => 'concise',
      'detailed' => 'detailed',
      _ => 'balanced',
    };

    final options = <(String key, String label)>[
      ('concise', isChinese ? '简短' : 'Short'),
      ('balanced', isChinese ? '标准' : 'Standard'),
      ('detailed', isChinese ? '详细' : 'Detailed'),
    ];

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.border),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (key, label) in options)
              InkWell(
                onTap: busy || key == normalized ? null : () => onChanged(key),
                borderRadius: BorderRadius.circular(7),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: key == normalized ? c.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: key == normalized ? c.border : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: VbFont.caption,
                      fontWeight: key == normalized
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: key == normalized ? c.ink : c.inkSecondary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Active view mode inside the meeting notepad.
enum VbLiveLayoutMode { notes, split, transcript, tasks }

/// Pure presentational colored topic chip with optional count or remove button.
class VbTopicChip extends StatelessWidget {
  const VbTopicChip({
    super.key,
    required this.label,
    required this.colorHex,
    this.selected = false,
    this.count,
    this.onTap,
    this.onRemove,
  });

  final String label;
  final String colorHex;
  final bool selected;
  final int? count;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final color = VbColorToken.resolveColor(colorHex);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(VbRadius.pill),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        decoration: BoxDecoration(
          color: selected ? color.withAlpha(28) : c.elevated,
          borderRadius: BorderRadius.circular(VbRadius.pill),
          border: Border.all(color: selected ? color.withAlpha(110) : c.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            VbColorDot(color: color, size: 7),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: VbFont.caption,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? color : c.ink,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 4),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: VbFont.micro,
                  color: selected ? color : c.inkMuted,
                ),
              ),
            ],
            if (onRemove != null) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: tx('Remove'),
                child: Semantics(
                  button: true,
                  label: tx('Remove'),
                  child: InkWell(
                    onTap: onRemove,
                    borderRadius: BorderRadius.circular(VbRadius.pill),
                    // A larger target than the icon.
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.close_rounded,
                        size: 13,
                        color: selected ? color : c.inkMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
