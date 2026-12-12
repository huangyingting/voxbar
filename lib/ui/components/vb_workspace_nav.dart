import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';

/// Top-level workspace destinations available inside [WorkspaceShell].
///
/// The primary workspace (`notes`) is always visible first; secondary modules
/// (`standaloneNotes`, `chats`, `calendar`, `tasks`, `dictation`, `knowledge`,
/// `workflows`, `settings`) stay neatly folded inside a collapsible "Workspace"
/// drawer so the minimalist notepad experience never turns into icon clutter
/// while keeping 100% of VoxBar's mature capabilities 1 click away.
enum VbWorkspaceModule {
  notes,
  standaloneNotes,
  chats,
  calendar,
  tasks,
  dictation,
  knowledge,
  workflows,
  settings,
}

/// Display metadata for a [VbWorkspaceModule].
class VbWorkspaceNavItem {
  const VbWorkspaceNavItem({
    required this.module,
    required this.icon,
    required this.labelEn,
    required this.labelZh,
    this.badgeCount = 0,
  });

  final VbWorkspaceModule module;
  final IconData icon;
  final String labelEn;
  final String labelZh;
  final int badgeCount;

  String label({required bool isChinese}) => isChinese ? labelZh : labelEn;
}

/// Pure presentational collapsible workspace module switcher.
///
/// Renders a subtle header pill ("Workspace" / "工作区模块") that folds out
/// compact pills for Notes, Calendar & Prep, Tasks Board, Dictation, Knowledge
/// Base, Workflows, and Full Settings.
class VbWorkspaceRailSwitcher extends StatefulWidget {
  const VbWorkspaceRailSwitcher({
    super.key,
    required this.activeModule,
    required this.items,
    required this.isChinese,
    required this.onSelect,
    this.initiallyExpanded = false,
  });

  final VbWorkspaceModule activeModule;
  final List<VbWorkspaceNavItem> items;
  final bool isChinese;
  final ValueChanged<VbWorkspaceModule> onSelect;
  final bool initiallyExpanded;

  @override
  State<VbWorkspaceRailSwitcher> createState() =>
      _VbWorkspaceRailSwitcherState();
}

class _VbWorkspaceRailSwitcherState extends State<VbWorkspaceRailSwitcher> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded ||
        widget.activeModule != VbWorkspaceModule.notes;
  }

  @override
  void didUpdateWidget(covariant VbWorkspaceRailSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeModule != VbWorkspaceModule.notes && !_expanded) {
      _expanded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final activeItem = widget.items.firstWhere(
      (i) => i.module == widget.activeModule,
      orElse: () => widget.items.first,
    );

    return Container(
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    widget.activeModule == VbWorkspaceModule.notes
                        ? Icons.grid_view_rounded
                        : activeItem.icon,
                    size: 15,
                    color: widget.activeModule == VbWorkspaceModule.notes
                        ? colors.inkSecondary
                        : colors.olive,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.activeModule == VbWorkspaceModule.notes
                          ? (widget.isChinese ? '工作区模块' : 'Workspace')
                          : activeItem.label(isChinese: widget.isChinese),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: colors.ink,
                      ),
                    ),
                  ),
                  Text(
                    widget.isChinese
                        ? (_expanded ? '收起' : '展开')
                        : (_expanded ? 'Hide' : 'More'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: colors.inkMuted,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 16,
                    color: colors.inkMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(height: 1, color: colors.border),
            Padding(
              padding: const EdgeInsets.all(6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final item in widget.items)
                    _ModulePill(
                      item: item,
                      selected: item.module == widget.activeModule,
                      isChinese: widget.isChinese,
                      onTap: () => widget.onSelect(item.module),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModulePill extends StatelessWidget {
  const _ModulePill({
    required this.item,
    required this.selected,
    required this.isChinese,
    required this.onTap,
  });

  final VbWorkspaceNavItem item;
  final bool selected;
  final bool isChinese;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? colors.oliveSoft : colors.canvas,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? colors.oliveBorder : colors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              item.icon,
              size: 13.5,
              color: selected ? colors.olive : colors.inkSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              item.label(isChinese: isChinese),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? colors.olive : colors.ink,
              ),
            ),
            if (item.badgeCount > 0) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: selected ? colors.olive : colors.elevated,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${item.badgeCount}',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : colors.inkSecondary,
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
