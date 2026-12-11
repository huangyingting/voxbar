import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../screens/calendar_screen.dart';
import '../screens/chats_screen.dart';
import '../screens/dictation_screen.dart';
import '../screens/home_screen.dart';
import '../screens/knowledge_screen.dart';
import '../screens/new_session_dialog.dart';
import '../screens/notes_screen.dart';
import '../screens/sessions_list_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/tasks_board_screen.dart';
import '../screens/workflows_screen.dart';
import '../widgets/compact_session_bar.dart';
import '../widgets/dictation_overlay_hud.dart';
import '../widgets/global_chat_drawer.dart';
import '../widgets/model_setup_sheet.dart';
import '../widgets/onboarding_tour_dialog.dart';
import '../widgets/vox_design_kit.dart';
import '../widgets/workspace_switcher.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.state});

  final AppState state;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _searchController = TextEditingController();
  bool _sidebarCollapsed = false;
  bool _mobileSearchOpen = false;
  bool _onboardingDialogShowing = false;
  bool _commandPaletteShowing = false;
  bool _newSessionDialogShowing = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _maybeShowOnboarding(AppState state) {
    if (!state.onboardingDialogVisible || _onboardingDialogShowing) return;
    _onboardingDialogShowing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _onboardingDialogShowing = false;
        return;
      }
      await OnboardingTourDialog.show(context, state);
      _onboardingDialogShowing = false;
      if (state.onboardingDialogVisible) {
        await state.completeOnboardingTour();
      }
    });
  }

  Future<void> _openCommandPalette(BuildContext context, AppState state) async {
    if (_commandPaletteShowing) return;
    _commandPaletteShowing = true;
    try {
      await CommandPaletteDialog.show(context, state);
    } finally {
      _commandPaletteShowing = false;
    }
  }

  Future<void> _openNewSession(BuildContext context, AppState state) async {
    if (_newSessionDialogShowing) return;
    _newSessionDialogShowing = true;
    try {
      await NewSessionDialog.show(context, state);
    } finally {
      _newSessionDialogShowing = false;
    }
  }

  void _handleEscape(AppState state) {
    if (state.searchQuery.isNotEmpty) {
      _searchController.clear();
      state.updateSearch('');
    } else if (state.globalChatDrawerOpen) {
      state.toggleGlobalChatDrawer(false);
    } else if (state.dictationOverlayVisible) {
      state.toggleDictationOverlay(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final state = widget.state;
        _maybeShowOnboarding(state);
        if (state.searchQuery.isEmpty && _searchController.text.isNotEmpty) {
          _searchController.clear();
        }
        final strings = VoxStrings.of(state.settings.uiLocale);
        final c = context.vox;
        final width = MediaQuery.sizeOf(context).width;
        final isDesktop = width >= 860;
        final live = state.activeLiveSession;

        if (state.isVaultLocked) {
          return _VaultLockScreen(state: state);
        }

        return Listener(
          onPointerDown: (_) => state.recordUserActivity(),
          child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                _handleEscape(state),
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
                _openCommandPalette(context, state),
            const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
                _openCommandPalette(context, state),
            const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
                _openNewSession(context, state),
            const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () =>
                _openNewSession(context, state),
            const SingleActivator(LogicalKeyboardKey.keyD,
                control: true, shift: true): () => state.toggleDictationOverlay(),
            const SingleActivator(LogicalKeyboardKey.keyD,
                meta: true, shift: true): () => state.toggleDictationOverlay(),
            const SingleActivator(LogicalKeyboardKey.keyA,
                control: true, shift: true): () => state.toggleGlobalChatDrawer(),
            const SingleActivator(LogicalKeyboardKey.keyA,
                meta: true, shift: true): () => state.toggleGlobalChatDrawer(),
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                if (isDesktop)
                  _DesktopSidebar(
                    state: state,
                    strings: strings,
                    collapsed: _sidebarCollapsed,
                    onToggleCollapse: () =>
                        setState(() => _sidebarCollapsed = !_sidebarCollapsed),
                  ),
                Expanded(
                  child: Column(
                    children: [
                      _TopBar(
                        state: state,
                        strings: strings,
                        searchController: _searchController,
                        isDesktop: isDesktop,
                        mobileSearchOpen: _mobileSearchOpen,
                        onToggleMobileSearch: () {
                          setState(() {
                            _mobileSearchOpen = !_mobileSearchOpen;
                            if (!_mobileSearchOpen) {
                              _searchController.clear();
                              state.updateSearch('');
                            }
                          });
                        },
                        onOpenMoreSheet: () =>
                            _showMobileMoreSheet(context, state, strings),
                      ),
                      if (state.detectedMeetingApp != null && live == null)
                        VoxMeetingDetectorBanner(
                          detected: state.detectedMeetingApp!,
                          s: strings,
                          onRecord: state.startRecordingForDetectedMeeting,
                          onDismiss: state.dismissDetectedMeeting,
                        ),
                      if (state.statusBanner != null)
                        Material(
                          color: c.accentSoft,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 7),
                            child: Row(
                              children: [
                                Icon(Icons.info_outline,
                                    size: 16, color: c.accent),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    state.statusBanner!,
                                    style: TextStyle(
                                        fontSize: 12.5, color: c.ink),
                                  ),
                                ),
                                IconButton(
                                  tooltip: strings.close,
                                  iconSize: 16,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: state.clearBanner,
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Expanded(
                        child: Stack(
                          children: [
                            _buildBody(state),
                            // Search results overlay
                            if (state.searchQuery.trim().isNotEmpty)
                              Positioned(
                                top: 8,
                                left: 16,
                                right: 16,
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                        maxWidth: 680, maxHeight: 380),
                                    child: Material(
                                      elevation: 6,
                                      borderRadius: BorderRadius.circular(14),
                                      color: c.surface,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          border: Border.all(color: c.border),
                                        ),
                                        child: state.searchHits.isEmpty
                                            ? Padding(
                                                padding:
                                                    const EdgeInsets.all(18),
                                                child: Text(
                                                  strings.isChinese
                                                      ? '未找到“${state.searchQuery}”的本地匹配结果。'
                                                      : 'No local matches for "${state.searchQuery}".',
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodySmall,
                                                ),
                                              )
                                            : ListView.separated(
                                                shrinkWrap: true,
                                                itemCount:
                                                    state.searchHits.length,
                                                separatorBuilder: (_, _) =>
                                                    Divider(
                                                        height: 1,
                                                        color: c.border),
                                                itemBuilder: (_, idx) {
                                                  final hit =
                                                      state.searchHits[idx];
                                                  return ListTile(
                                                    dense: true,
                                                    leading: Icon(
                                                      _iconForHit(
                                                          hit.entityType),
                                                      size: 18,
                                                      color: c.accent,
                                                    ),
                                                    title: Text(hit.title),
                                                    subtitle: Text(
                                                      hit.snippet,
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                    trailing: Text(
                                                      hit.entityType
                                                          .toUpperCase(),
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        color: c.inkMuted,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                    onTap: () {
                                                      _searchController.clear();
                                                      state.openSearchHit(hit);
                                                    },
                                                  );
                                                },
                                              ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            // Floating TalkBar Compact Session Bar HUD
                            if (live != null &&
                                state.compactBarVisible &&
                                (state.currentSection != AppSection.sessions ||
                                    state.selectedSessionId != null))
                              Positioned(
                                left: isDesktop ? null : 12,
                                right: isDesktop
                                    ? (state.globalChatDrawerOpen ? 432 : 20)
                                    : 12,
                                bottom: 12,
                                child: CompactSessionBar(
                                  state: state,
                                  session: live,
                                ),
                              ),
                            // Floating Dictation Overlay HUD
                            if (state.dictationOverlayVisible)
                              Positioned(
                                left: isDesktop ? 20 : 12,
                                right: isDesktop ? null : 12,
                                bottom: isDesktop
                                    ? 16
                                    : (live != null && state.compactBarVisible
                                        ? 92
                                        : 12),
                                child: DictationOverlayHud(state: state),
                              ),
                            // Right-docked Global Workspace Assistant Drawer
                            if (state.globalChatDrawerOpen)
                              Positioned(
                                top: 12,
                                right: 12,
                                bottom: 12,
                                child: GlobalChatDrawerOverlay(state: state),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: isDesktop
              ? null
              : NavigationBar(
                  height: 64,
                  selectedIndex: _mobileNavIndex(state.currentSection),
                  onDestinationSelected: (idx) {
                    const coreSections = [
                      AppSection.home,
                      AppSection.sessions,
                      AppSection.chats,
                      AppSection.settings,
                    ];
                    if (idx < coreSections.length) {
                      state.navigateTo(coreSections[idx]);
                    }
                  },
                  destinations: [
                    NavigationDestination(
                      icon: const Icon(Icons.mic_none_rounded),
                      selectedIcon: const Icon(Icons.mic_rounded),
                      label: strings.navHome,
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.graphic_eq_outlined),
                      selectedIcon: const Icon(Icons.graphic_eq_rounded),
                      label: strings.isChinese ? '会议' : strings.navSessions,
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.chat_bubble_outline_rounded),
                      selectedIcon: const Icon(Icons.chat_bubble_rounded),
                      label: strings.navChats,
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.tune_outlined),
                      selectedIcon: const Icon(Icons.tune_rounded),
                      label: strings.navSettings,
                    ),
                  ],
                ),
            ),
          ),
        ),
        );
      },
    );
  }

  Widget _buildBody(AppState state) {
    switch (state.currentSection) {
      case AppSection.home:
        return HomeScreen(state: state);
      case AppSection.sessions:
        return SessionsScreen(state: state);
      case AppSection.dictation:
        return DictationScreen(state: state);
      case AppSection.tasks:
        return TasksBoardScreen(state: state);
      case AppSection.calendar:
        return CalendarScreen(state: state);
      case AppSection.knowledge:
        return KnowledgeScreen(state: state);
      case AppSection.chats:
        return ChatsScreen(state: state);
      case AppSection.notes:
        return NotesScreen(state: state);
      case AppSection.workflows:
        return WorkflowsScreen(state: state);
      case AppSection.settings:
        return SettingsScreen(state: state);
    }
  }

  int _mobileNavIndex(AppSection section) {
    switch (section) {
      case AppSection.home:
        return 0;
      case AppSection.sessions:
        return 1;
      case AppSection.chats:
        return 2;
      case AppSection.settings:
        return 3;
      default:
        return 0;
    }
  }

  void _showMobileMoreSheet(
      BuildContext context, AppState state, VoxStrings strings) {
    final c = context.vox;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                strings.moreTools,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: Icon(Icons.auto_awesome_rounded, color: c.accent),
              title: Text(strings.modelSetupTitle),
              subtitle: Text(
                state.modelReadiness.summaryLabel(isChinese: strings.isChinese),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                Navigator.pop(ctx);
                ModelSetupSheet.show(context, state);
              },
            ),
            ListTile(
              leading: const Icon(Icons.keyboard_voice_outlined),
              title: Text(strings.navDictation),
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.dictation);
              },
            ),
            ListTile(
              leading: const Icon(Icons.check_circle_outline_rounded),
              title: Text(strings.navTasks),
              trailing: state.openTasksCount > 0
                  ? Text('${state.openTasksCount}',
                      style: TextStyle(color: c.inkSecondary))
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.tasks);
              },
            ),
            ListTile(
              leading: const Icon(Icons.note_outlined),
              title: Text(strings.navNotes),
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.notes);
              },
            ),
            ListTile(
              leading: const Icon(Icons.lightbulb_outline_rounded),
              title: Text(strings.navKnowledge),
              trailing: state.pendingSuggestions.isNotEmpty
                  ? Text('${state.pendingSuggestions.length}',
                      style: TextStyle(color: c.accent))
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.knowledge);
              },
            ),
            ListTile(
              leading: const Icon(Icons.calendar_month_outlined),
              title: Text(strings.navCalendar),
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.calendar);
              },
            ),
            ListTile(
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(strings.navWorkflows),
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.workflows);
              },
            ),
            const Divider(height: 12),
            ListTile(
              leading: const Icon(Icons.workspaces_outline),
              title: Text(
                  '${strings.workspaces}: ${state.activeWorkspace?.name ?? 'Default'}'),
              onTap: () {
                Navigator.pop(ctx);
                WorkspaceManagerDialog.show(context, state);
              },
            ),
            ListTile(
              leading: Icon(
                Theme.of(context).brightness == Brightness.dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
              ),
              title: Text(strings.toggleTheme),
              onTap: () {
                Navigator.pop(ctx);
                state.cycleThemeMode();
              },
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconForHit(String type) {
    switch (type) {
      case 'session':
        return Icons.graphic_eq_rounded;
      case 'transcript':
        return Icons.subtitles_outlined;
      case 'knowledge':
        return Icons.auto_awesome_outlined;
      case 'note':
        return Icons.note_outlined;
      case 'document':
        return Icons.description_outlined;
      default:
        return Icons.search;
    }
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.state,
    required this.strings,
    required this.collapsed,
    required this.onToggleCollapse,
  });

  final AppState state;
  final VoxStrings strings;
  final bool collapsed;
  final VoidCallback onToggleCollapse;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final coreItems = [
      (AppSection.home, Icons.mic_none_rounded, strings.navHome),
      (AppSection.sessions, Icons.graphic_eq_rounded, strings.navSessions),
      (AppSection.chats, Icons.chat_bubble_outline_rounded, strings.navChats),
      (AppSection.settings, Icons.tune_outlined, strings.navSettings),
    ];
    final extraItems = [
      (AppSection.dictation, Icons.keyboard_voice_outlined, strings.navDictation),
      (AppSection.tasks, Icons.check_circle_outline_rounded, strings.navTasks),
      (AppSection.notes, Icons.note_outlined, strings.navNotes),
      (AppSection.knowledge, Icons.lightbulb_outline_rounded, strings.navKnowledge),
      (AppSection.calendar, Icons.calendar_month_outlined, strings.navCalendar),
      (AppSection.workflows, Icons.account_tree_outlined, strings.navWorkflows),
    ];

    Widget buildNavItem(
      (AppSection, IconData, String) item, {
      bool secondary = false,
    }) {
      final active = state.currentSection == item.$1;
      final badgeCount = item.$1 == AppSection.knowledge
          ? state.pendingSuggestions.length
          : item.$1 == AppSection.tasks
              ? state.openTasksCount
              : 0;
      final navRow = InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => state.navigateTo(item.$1),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: collapsed ? 0 : 12,
            vertical: secondary ? 7 : 10,
          ),
          decoration: BoxDecoration(
            color: active ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisAlignment:
                collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              Icon(
                item.$2,
                size: secondary ? 17 : 19,
                color: active
                    ? c.accent
                    : (secondary ? c.inkMuted : c.inkSecondary),
              ),
              if (!collapsed) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item.$3,
                    style: TextStyle(
                      fontSize: secondary ? 12.5 : 14,
                      fontWeight: active
                          ? FontWeight.w700
                          : (secondary ? FontWeight.w400 : FontWeight.w500),
                      color: active
                          ? c.accent
                          : (secondary ? c.inkSecondary : c.ink),
                    ),
                  ),
                ),
                if (badgeCount > 0)
                  Text(
                    '$badgeCount',
                    style: TextStyle(
                      color: active ? c.accent : c.inkMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ],
          ),
        ),
      );
      return Padding(
        padding: EdgeInsets.only(bottom: secondary ? 2 : 4),
        child: Semantics(
          button: true,
          selected: active,
          label: badgeCount > 0 ? '${item.$3} ($badgeCount)' : item.$3,
          child: collapsed
              ? Tooltip(
                  message:
                      badgeCount > 0 ? '${item.$3} ($badgeCount)' : item.$3,
                  child: navRow,
                )
              : navRow,
        ),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: collapsed ? 68 : 216,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(right: BorderSide(color: c.border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(Icons.graphic_eq_rounded,
                      color: Colors.white, size: 17),
                ),
                if (!collapsed) ...[
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'VoxBar',
                      style:
                          TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                  ),
                ],
                IconButton(
                  tooltip: collapsed
                      ? (strings.isChinese ? '展开侧边栏' : 'Expand sidebar')
                      : (strings.isChinese ? '收起侧边栏' : 'Collapse sidebar'),
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: onToggleCollapse,
                  icon: Icon(collapsed
                      ? Icons.chevron_right_rounded
                      : Icons.chevron_left_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                ...coreItems.map((item) => buildNavItem(item)),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Divider(height: 1, color: c.border),
                ),
                if (!collapsed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                    child: Text(
                      strings.moreTools.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: c.inkMuted,
                      ),
                    ),
                  ),
                ...extraItems
                    .map((item) => buildNavItem(item, secondary: true)),
              ],
            ),
          ),
          if (!collapsed) ...[
            WorkspaceSwitcherTile(state: state, collapsed: collapsed),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => ModelSetupSheet.show(context, state),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: c.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: c.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        state.settings.privateAiMode
                            ? Icons.lock_rounded
                            : Icons.cloud_outlined,
                        size: 14,
                        color: state.settings.privateAiMode
                            ? c.decisionGreen
                            : c.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          state.settings.privateAiMode
                              ? strings.privateAiOn
                              : strings.privateAiHybrid,
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.state,
    required this.strings,
    required this.searchController,
    required this.isDesktop,
    required this.mobileSearchOpen,
    required this.onToggleMobileSearch,
    required this.onOpenMoreSheet,
  });

  final AppState state;
  final VoxStrings strings;
  final TextEditingController searchController;
  final bool isDesktop;
  final bool mobileSearchOpen;
  final VoidCallback onToggleMobileSearch;
  final VoidCallback onOpenMoreSheet;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final readiness = state.modelReadiness;
    final modelReady = readiness.sttReady && readiness.llmReady;
    final statusColor = modelReady ? c.decisionGreen : c.warningAmber;

    return Container(
      height: 52,
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? 16 : 12),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          if (!isDesktop && !mobileSearchOpen) ...[
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: c.accent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.graphic_eq_rounded,
                  color: Colors.white, size: 15),
            ),
            const SizedBox(width: 8),
            const Text(
              'VoxBar',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            const SizedBox(width: 8),
          ] else ...[
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: TextField(
                  controller: searchController,
                  autofocus: !isDesktop && mobileSearchOpen,
                  onChanged: state.updateSearch,
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    prefixIcon: const Icon(Icons.search_rounded, size: 17),
                    suffixIcon: (state.searchQuery.isNotEmpty ||
                            (!isDesktop && mobileSearchOpen))
                        ? IconButton(
                            tooltip:
                                strings.isChinese ? '关闭搜索' : 'Close search',
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              searchController.clear();
                              state.updateSearch('');
                              if (!isDesktop && mobileSearchOpen) {
                                onToggleMobileSearch();
                              }
                            },
                          )
                        : null,
                    hintText: strings.searchHintShort,
                  ),
                ),
              ),
            ),
            if (isDesktop) const Spacer(),
          ],
          // Compact Model Readiness Pill (taps open ModelSetupSheet)
          if (isDesktop || !mobileSearchOpen)
            Flexible(
              flex: isDesktop ? 0 : 1,
              fit: isDesktop ? FlexFit.loose : FlexFit.tight,
              child: Align(
                alignment: Alignment.centerRight,
                child: Material(
                  color: statusColor.withAlpha(22),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(color: statusColor.withAlpha(90)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => ModelSetupSheet.show(context, state),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: statusColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              modelReady
                                  ? (state.settings.privateAiMode
                                      ? strings.onDeviceShort
                                      : strings.cloudShort)
                                  : strings.modelSetupNeeded,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: statusColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (!isDesktop && !mobileSearchOpen)
            IconButton(
              tooltip: strings.searchHintShort,
              visualDensity: VisualDensity.compact,
              onPressed: onToggleMobileSearch,
              icon: const Icon(Icons.search_rounded, size: 20),
            ),
          if (state.vaultConfig.appLockEnabled)
            IconButton(
              tooltip: strings.lockVault,
              visualDensity: VisualDensity.compact,
              onPressed: state.lockVaultNow,
              icon: Icon(Icons.lock_outline_rounded, size: 18, color: c.accent),
            ),
          if (isDesktop) ...[
            const SizedBox(width: 6),
            IconButton(
              tooltip: strings.toggleTheme,
              visualDensity: VisualDensity.compact,
              onPressed: state.cycleThemeMode,
              icon: Icon(
                Theme.of(context).brightness == Brightness.dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
                size: 19,
              ),
            ),
          ] else
            IconButton(
              tooltip: strings.moreTools,
              visualDensity: VisualDensity.compact,
              onPressed: onOpenMoreSheet,
              icon: const Icon(Icons.more_horiz_rounded, size: 21),
            ),
        ],
      ),
    );
  }
}

/// Global Cmd/Ctrl+K Command Palette & Quick Switcher (TalkBar 0.3.7 parity).
class CommandPaletteDialog extends StatefulWidget {
  const CommandPaletteDialog({super.key, required this.state});

  final AppState state;

  static Future<void> show(BuildContext context, AppState state) {
    return showDialog<void>(
      context: context,
      builder: (_) => CommandPaletteDialog(state: state),
    );
  }

  @override
  State<CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<CommandPaletteDialog> {
  final _ctrl = TextEditingController();
  String _query = '';
  int _selectedIndex = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final zh = strings.isChinese;
    final c = context.vox;
    final q = _query.trim().toLowerCase();

    final entries = <_PaletteEntry>[
      _PaletteEntry(
        icon: Icons.mic_rounded,
        title: zh ? '开始新录制会话' : 'Start New Recording Session',
        subtitle: zh ? '操作 · Ctrl/Cmd+N' : 'Action · Ctrl/Cmd+N',
        onRun: () {
          Navigator.pop(context);
          NewSessionDialog.show(context, state);
        },
      ),
      _PaletteEntry(
        icon: Icons.keyboard_voice_rounded,
        title: zh ? '切换语音听写浮窗' : 'Toggle Floating Dictation HUD',
        subtitle: zh ? '操作 · Ctrl/Cmd+Shift+D' : 'Action · Ctrl/Cmd+Shift+D',
        onRun: () {
          Navigator.pop(context);
          state.toggleDictationOverlay();
        },
      ),
      _PaletteEntry(
        icon: Icons.auto_awesome_rounded,
        title: zh ? '切换工作区 AI 助手抽屉' : 'Toggle Workspace Assistant Drawer',
        subtitle: zh ? '操作 · Ctrl/Cmd+Shift+A' : 'Action · Ctrl/Cmd+Shift+A',
        onRun: () {
          Navigator.pop(context);
          state.toggleGlobalChatDrawer();
        },
      ),
      _PaletteEntry(
        icon: Icons.add_comment_outlined,
        title: zh ? '新建有据可查的对话' : 'New Grounded Chat',
        subtitle: zh ? '操作' : 'Action',
        onRun: () async {
          Navigator.pop(context);
          await state.createChatThread();
          state.navigateTo(AppSection.chats);
        },
      ),
      _PaletteEntry(
        icon: Icons.note_add_outlined,
        title: zh ? '新建本地笔记' : 'New Local Note',
        subtitle: zh ? '操作' : 'Action',
        onRun: () async {
          Navigator.pop(context);
          await state.createNote(title: zh ? '未命名笔记' : 'Untitled Note');
          state.navigateTo(AppSection.notes);
        },
      ),
      _PaletteEntry(
        icon: Icons.shield_outlined,
        title: state.settings.privateAiMode
            ? (zh ? '切换到混合 AI（本地 + 云端）' : 'Switch to Hybrid (Cloud + Local) AI')
            : (zh ? '开启隐私 AI 模式（100% 本地）' : 'Enable Private AI Mode (100% Local)'),
        subtitle: zh ? '隐私防火墙' : 'Privacy Firewall',
        onRun: () async {
          Navigator.pop(context);
          await state.setPrivateAiMode(!state.settings.privateAiMode);
        },
      ),
      ...state.activeSessions.take(8).map(
            (s) => _PaletteEntry(
              icon: Icons.graphic_eq_rounded,
              title: s.title,
              subtitle: '${zh ? '会话' : 'Session'} · ${s.durationLabel}',
              onRun: () {
                Navigator.pop(context);
                state.openSessionDetail(s.id);
              },
            ),
          ),
      ...state.activeNotes.take(6).map(
            (n) => _PaletteEntry(
              icon: Icons.note_outlined,
              title: n.title,
              subtitle: zh ? '笔记' : 'Note',
              onRun: () {
                Navigator.pop(context);
                state.selectNote(n.id);
                state.navigateTo(AppSection.notes);
              },
            ),
          ),
      ...state.actionItems.take(6).map(
            (t) => _PaletteEntry(
              icon: Icons.check_circle_outline,
              title: t.title,
              subtitle: '${zh ? '任务' : 'Task'} · ${t.status.name}',
              onRun: () {
                Navigator.pop(context);
                state.navigateTo(AppSection.tasks);
              },
            ),
          ),
      ...state.knowledgeCards.take(6).map(
            (k) => _PaletteEntry(
              icon: Icons.auto_awesome_outlined,
              title: k.title,
              subtitle: '${zh ? '记忆' : 'Memory'} · ${k.category.name}',
              onRun: () {
                Navigator.pop(context);
                state.navigateTo(AppSection.knowledge);
              },
            ),
          ),
    ];

    final filtered = q.isEmpty
        ? entries
        : entries
            .where((e) =>
                e.title.toLowerCase().contains(q) ||
                e.subtitle.toLowerCase().contains(q))
            .toList();
    final safeIndex = filtered.isEmpty
        ? 0
        : _selectedIndex.clamp(0, filtered.length - 1);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowDown): () {
          if (filtered.isEmpty) return;
          setState(() => _selectedIndex = (safeIndex + 1) % filtered.length);
        },
        const SingleActivator(LogicalKeyboardKey.arrowUp): () {
          if (filtered.isEmpty) return;
          setState(() => _selectedIndex =
              (safeIndex - 1 + filtered.length) % filtered.length);
        },
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580, maxHeight: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                child: TextField(
                  controller: _ctrl,
                  autofocus: true,
                  onChanged: (v) => setState(() {
                    _query = v;
                    _selectedIndex = 0;
                  }),
                  onSubmitted: (_) {
                    if (filtered.isNotEmpty) filtered[safeIndex].onRun();
                  },
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.bolt_rounded, color: c.accent),
                    hintText: zh
                        ? '跳转至会话、笔记、任务、记忆或快捷操作…'
                        : 'Jump to session, note, task, memory or action...',
                    suffixIcon: IconButton(
                      tooltip: strings.close,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                ),
              ),
              Divider(height: 1, color: c.border),
              Flexible(
                child: filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          zh
                              ? '未找到与“$_query”匹配的命令或工作区内容。'
                              : 'No matching commands or workspace items for "$_query".',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: c.border),
                        itemBuilder: (_, idx) {
                          final item = filtered[idx];
                          final selected = idx == safeIndex;
                          return ListTile(
                            dense: true,
                            selected: selected,
                            selectedTileColor: c.accentSoft,
                            leading: Icon(item.icon, size: 18, color: c.accent),
                            title: Text(item.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(item.subtitle,
                                style: Theme.of(context).textTheme.bodySmall),
                            onTap: item.onRun,
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaletteEntry {
  const _PaletteEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onRun,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onRun;
}

class _VaultLockScreen extends StatefulWidget {
  const _VaultLockScreen({required this.state});

  final AppState state;

  @override
  State<_VaultLockScreen> createState() => _VaultLockScreenState();
}

class _VaultLockScreenState extends State<_VaultLockScreen> {
  final _passCtrl = TextEditingController();
  String _error = '';
  bool _obscure = true;

  @override
  void dispose() {
    _passCtrl.dispose();
    super.dispose();
  }

  void _tryUnlock() {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final ok = widget.state.unlockVaultWithPassphrase(_passCtrl.text);
    if (!ok) {
      setState(() => _error = strings.isChinese
          ? '保险库密码不正确。'
          : 'Incorrect vault passphrase.');
    } else {
      _passCtrl.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    return Scaffold(
      backgroundColor: c.canvas,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child:
                          Icon(Icons.lock_rounded, color: c.accent, size: 28),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      strings.isChinese
                          ? 'VoxBar 隐私保险库已锁定'
                          : 'VoxBar Vault Locked',
                      style: Theme.of(context).textTheme.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      strings.isChinese
                          ? '请输入本地解锁密码以访问转写、笔记和知识库。'
                          : 'Enter your local passphrase to unlock transcripts, notes, and knowledge.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 18),
                    TextField(
                      controller: _passCtrl,
                      obscureText: _obscure,
                      autofocus: true,
                      onChanged: (_) {
                        if (_error.isNotEmpty) setState(() => _error = '');
                      },
                      onSubmitted: (_) => _tryUnlock(),
                      decoration: InputDecoration(
                        labelText:
                            strings.isChinese ? '保险库密码' : 'Vault Passphrase',
                        prefixIcon: const Icon(Icons.key_rounded, size: 18),
                        suffixIcon: IconButton(
                          tooltip: _obscure
                              ? (strings.isChinese ? '显示密码' : 'Show passphrase')
                              : (strings.isChinese ? '隐藏密码' : 'Hide passphrase'),
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 18,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                        errorText: _error.isEmpty ? null : _error,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _tryUnlock,
                        icon: const Icon(Icons.lock_open_rounded, size: 18),
                        label: Text(strings.unlockVault),
                      ),
                    ),
                    if (widget.state.vaultConfig.biometricEnabled) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final ok =
                                await widget.state.unlockVaultWithBiometric();
                            if (!ok && mounted) {
                              setState(() => _error = strings.isChinese
                                  ? '生物识别验证未通过。'
                                  : 'Biometric authentication did not succeed.');
                            }
                          },
                          icon: const Icon(Icons.fingerprint_rounded, size: 18),
                          label: Text(strings.isChinese
                              ? '使用生物识别解锁'
                              : 'Unlock with Biometrics'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

