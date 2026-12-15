import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../foundation/state_selector.dart';

/// Dismissible "what is this / how do I use it" card shown until the user
/// closes it once. Dismissal is persisted in settings, so each hint appears
/// only on the first visit.
class HintCard extends StatelessWidget {
  const HintCard({
    super.key,
    required this.settings,
    required this.hintId,
    required this.icon,
    required this.title,
    this.tips = const [],
    this.margin = const EdgeInsets.fromLTRB(16, 12, 16, 0),
  });

  final SettingsController settings;
  final String hintId;
  final IconData icon;
  final String title;
  final List<(IconData, String)> tips;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return StateSelector<bool>(
      listenable: settings,
      selector: () => settings.isHintDismissed(hintId),
      builder: (context, dismissed, _) {
        if (dismissed) return const SizedBox.shrink();
        final c = context.vox;
        final zh = settings.isChinese;
        return Padding(
          padding: margin,
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 6),
            decoration: BoxDecoration(
              color: c.oliveSoft.withAlpha(150),
              borderRadius: BorderRadius.circular(VbRadius.lg),
              border: Border.all(color: c.oliveBorder),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: c.olive,
                    borderRadius: BorderRadius.circular(VbRadius.sm),
                  ),
                  child: Icon(icon, size: 17, color: c.onAccent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: VbFont.bodyStrong,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                      for (final (tipIcon, tip) in tips)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Icon(tipIcon, size: 15, color: c.olive),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  tip,
                                  style: TextStyle(
                                    fontSize: VbFont.label,
                                    height: 1.4,
                                    color: c.inkSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      // Under the tips, so they keep the card's width
                      // (large text on a phone).
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: VbButton(
                          label: zh ? '知道了' : 'Got it',
                          variant: VbButtonVariant.ghost,
                          size: VbButtonSize.xs,
                          onPressed: () => settings.dismissHint(hintId),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
