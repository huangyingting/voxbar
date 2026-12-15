import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTabBar;
import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_native.dart';
import 'destinations.dart';

/// Vertical navigation for tablet and desktop windows: every destination is
/// visible with an icon *and* a short label (descriptions appear on hover),
/// settings and model status are pinned to the bottom.
class AppNavigationRail extends StatelessWidget {
  const AppNavigationRail({
    super.key,
    required this.selected,
    required this.isChinese,
    required this.onSelect,
    required this.modelsReady,
    required this.onModelStatus,
    required this.onSearch,
    this.badges = const {},
  });

  final AppDestination selected;
  final VoidCallback onSearch;
  final bool isChinese;
  final ValueChanged<AppDestination> onSelect;
  final bool modelsReady;
  final VoidCallback onModelStatus;
  final Map<AppDestination, int> badges;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      width: 76,
      decoration: BoxDecoration(
        color: c.rail,
        border: Border(right: BorderSide(color: c.border)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          children: [
            const SizedBox(height: 14),
            Tooltip(
              message: 'VoxBar',
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: c.olive,
                  borderRadius: BorderRadius.circular(VbRadius.md),
                ),
                child: Icon(
                  Icons.graphic_eq_rounded,
                  size: 19,
                  color: c.onAccent,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Tooltip(
              message: isChinese
                  ? '搜索全部（Ctrl+K）'
                  : 'Search everything (Ctrl+K)',
              child: Semantics(
                button: true,
                label: isChinese ? '搜索' : 'Search',
                child: InkWell(
                  onTap: onSearch,
                  borderRadius: BorderRadius.circular(VbRadius.md),
                  child: Container(
                    width: 50,
                    height: 30,
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(VbRadius.md),
                      border: Border.all(color: c.border),
                    ),
                    child: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: c.inkSecondary,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final info in Destinations.rail)
                      _RailItem(
                        info: info,
                        selected: selected == info.destination,
                        isChinese: isChinese,
                        badge: badges[info.destination] ?? 0,
                        onTap: () => onSelect(info.destination),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: SizedBox(
                        width: 28,
                        child: Divider(height: 1, color: c.border),
                      ),
                    ),
                    for (final info in Destinations.railTools)
                      _RailItem(
                        info: info,
                        selected: selected == info.destination,
                        isChinese: isChinese,
                        onTap: () => onSelect(info.destination),
                      ),
                  ],
                ),
              ),
            ),
            _RailStatusButton(
              ready: modelsReady,
              isChinese: isChinese,
              onTap: onModelStatus,
            ),
            _RailItem(
              info: Destinations.settings,
              selected: selected == AppDestination.settings,
              isChinese: isChinese,
              onTap: () => onSelect(AppDestination.settings),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.info,
    required this.selected,
    required this.isChinese,
    required this.onTap,
    this.badge = 0,
  });

  final DestinationInfo info;
  final bool selected;
  final bool isChinese;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final fg = selected ? c.olive : c.inkSecondary;
    return Tooltip(
      message: info.description(isChinese),
      waitDuration: const Duration(milliseconds: 500),
      preferBelow: false,
      child: Semantics(
        button: true,
        selected: selected,
        label: info.label(isChinese),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(VbRadius.lg),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: SizedBox(
              width: 68,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 46,
                    height: 30,
                    decoration: BoxDecoration(
                      color: selected ? c.oliveSoft : Colors.transparent,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    alignment: Alignment.center,
                    child: Badge(
                      isLabelVisible: badge > 0,
                      label: Text(badge > 99 ? '99+' : '$badge'),
                      backgroundColor: c.olive,
                      child: Icon(
                        selected ? info.selectedIcon : info.icon,
                        size: 20,
                        color: fg,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    info.label(isChinese),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? c.ink : c.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailStatusButton extends StatelessWidget {
  const _RailStatusButton({
    required this.ready,
    required this.isChinese,
    required this.onTap,
  });

  final bool ready;
  final bool isChinese;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final color = ready ? c.decisionGreen : c.followUpAmber;
    final label = ready
        ? (isChinese ? '模型就绪' : 'Models ready')
        : (isChinese ? '设置模型' : 'Set up AI');
    return Tooltip(
      message: ready
          ? (isChinese
                ? '语音转写和 AI 模型已就绪，点击查看或更换'
                : 'Speech and AI models are ready — tap to view or change')
          : (isChinese
                ? '还没有可用的语音或 AI 模型，点击设置'
                : 'No speech or AI model available yet — tap to set up'),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(VbRadius.lg),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: SizedBox(
            width: 68,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(Icons.memory_rounded, size: 20, color: c.inkSecondary),
                    Positioned(
                      right: -3,
                      top: -2,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(color: c.rail, width: 1.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.micro,
                    fontWeight: FontWeight.w600,
                    color: ready ? c.inkMuted : color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom navigation for phones: four primary destinations plus "More".
class AppBottomNavigation extends StatelessWidget {
  const AppBottomNavigation({
    super.key,
    required this.selected,
    required this.isChinese,
    required this.onSelect,
    this.onSearch,
    this.badges = const {},
  });

  final AppDestination selected;
  final bool isChinese;
  final ValueChanged<AppDestination> onSelect;
  final VoidCallback? onSearch;
  final Map<AppDestination, int> badges;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final primary = Destinations.phonePrimary;
    final index = primary.indexWhere((d) => d.destination == selected);
    void select(int i) {
      if (i < primary.length) {
        onSelect(primary[i].destination);
      } else {
        _showMore(context);
      }
    }

    Widget badged(AppDestination d, Widget icon) => Badge(
      isLabelVisible: (badges[d] ?? 0) > 0,
      label: Text('${badges[d] ?? 0}'),
      backgroundColor: c.olive,
      child: icon,
    );

    // iPhone: the iOS tab bar.
    if (VbNative.isIOS) {
      return CupertinoTabBar(
        currentIndex: index < 0 ? primary.length : index,
        onTap: select,
        activeColor: c.olive,
        inactiveColor: c.inkMuted,
        backgroundColor: c.surface.withAlpha(242),
        border: Border(top: BorderSide(color: c.border, width: 0.5)),
        items: [
          for (final info in primary)
            BottomNavigationBarItem(
              icon: badged(info.destination, Icon(info.icon)),
              activeIcon: badged(info.destination, Icon(info.selectedIcon)),
              label: info.label(isChinese),
            ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.grid_view_rounded),
            label: isChinese ? '更多' : 'More',
          ),
        ],
      );
    }
    return NavigationBar(
      height: 64,
      backgroundColor: c.surface,
      indicatorColor: c.oliveSoft,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      selectedIndex: index < 0 ? primary.length : index,
      onDestinationSelected: select,
      destinations: [
        for (final info in primary)
          NavigationDestination(
            icon: Badge(
              isLabelVisible: (badges[info.destination] ?? 0) > 0,
              label: Text('${badges[info.destination] ?? 0}'),
              backgroundColor: c.olive,
              child: Icon(info.icon),
            ),
            selectedIcon: Icon(info.selectedIcon, color: c.olive),
            label: info.label(isChinese),
            tooltip: info.description(isChinese),
          ),
        NavigationDestination(
          icon: const Icon(Icons.grid_view_rounded),
          selectedIcon: Icon(Icons.grid_view_rounded, color: c.olive),
          label: isChinese ? '更多' : 'More',
        ),
      ],
    );
  }

  Future<void> _showMore(BuildContext context) async {
    final c = context.vox;
    final picked = await showModalBottomSheet<AppDestination>(
      context: context,
      backgroundColor: c.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onSearch != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(VbRadius.lg),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onSearch!();
                    },
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: c.elevated,
                        borderRadius: BorderRadius.circular(VbRadius.lg),
                        border: Border.all(color: c.border),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded, color: c.olive),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              isChinese
                                  ? '搜索笔记、转写、文档、待办…'
                                  : 'Search notes, transcripts, docs, tasks…',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: c.inkMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              for (final info in Destinations.phoneMore)
                ListTile(
                  leading: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: info.destination == selected
                          ? c.oliveSoft
                          : c.elevated,
                      borderRadius: BorderRadius.circular(VbRadius.md),
                    ),
                    child: Icon(info.icon, size: 20, color: c.olive),
                  ),
                  title: Text(
                    info.label(isChinese),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    info.description(isChinese),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(ctx).pop(info.destination),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) onSelect(picked);
  }
}
