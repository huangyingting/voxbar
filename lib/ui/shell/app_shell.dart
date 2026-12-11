import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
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
                        onOpenCommandPalette: () =>
                            _openCommandPalette(context, state),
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
          floatingActionButton: (!isDesktop || state.settings.pocketMode) &&
                  !state.globalChatDrawerOpen &&
                  !(live != null &&
                      state.compactBarVisible &&
                      (state.currentSection != AppSection.sessions ||
                          state.selectedSessionId != null))
              ? FloatingActionButton.extended(
                  heroTag: 'voxbar_pocket_quick_fab',
                  backgroundColor:
                      live != null ? c.liveRed : c.accent,
                  foregroundColor: Colors.white,
                  onPressed: () =>
                      _showPocketQuickSheet(context, state, strings),
                  icon: Icon(
                    live != null
                        ? Icons.graphic_eq_rounded
                        : Icons.mic_rounded,
                  ),
                  label: Text(
                    live != null
                        ? (live.status == SessionStatus.recording
                            ? '${strings.compactRecording} ${live.durationLabel}'
                            : '${strings.compactPaused} ${live.durationLabel}')
                        : strings.quickRecord,
                  ),
                )
              : null,
          bottomNavigationBar: isDesktop
              ? null
              : NavigationBar(
                  selectedIndex: _mobileNavIndex(state.currentSection),
                  onDestinationSelected: (idx) {
                    const primarySections = [
                      AppSection.home,
                      AppSection.sessions,
                      AppSection.dictation,
                      AppSection.tasks,
                      AppSection.chats,
                    ];
                    if (idx < primarySections.length) {
                      state.navigateTo(primarySections[idx]);
                    } else {
                      _showMobileMoreSheet(context, state, strings);
                    }
                  },
                  destinations: [
                    NavigationDestination(
                      icon: const Icon(Icons.home_outlined),
                      selectedIcon: const Icon(Icons.home_rounded),
                      label: strings.navHome,
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.graphic_eq_outlined),
                      selectedIcon: const Icon(Icons.graphic_eq_rounded),
                      label: strings.navSessions,
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.keyboard_voice_outlined),
                      selectedIcon: const Icon(Icons.keyboard_voice_rounded),
                      label: strings.navDictation,
                    ),
                    NavigationDestination(
                      icon: Badge(
                        isLabelVisible: state.openTasksCount > 0,
                        label: Text('${state.openTasksCount}'),
                        child: const Icon(Icons.view_kanban_outlined),
                      ),
                      label: strings.navTasks,
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.chat_bubble_outline),
                      selectedIcon: const Icon(Icons.chat_bubble_rounded),
                      label: strings.navChats,
                    ),
                    NavigationDestination(
                      icon: Badge(
                        isLabelVisible: state.pendingSuggestions.isNotEmpty,
                        label: Text('${state.pendingSuggestions.length}'),
                        child: const Icon(Icons.apps_rounded),
                      ),
                      label: strings.navMore,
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
      case AppSection.dictation:
        return 2;
      case AppSection.tasks:
        return 3;
      case AppSection.chats:
        return 4;
      default:
        return 5;
    }
  }

  void _showPocketQuickSheet(
      BuildContext context, AppState state, VoxStrings strings) {
    final c = context.vox;
    final live = state.activeLiveSession;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.pocketQuickRecordTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                strings.pocketQuickRecordSub,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              if (live != null) ...[
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    state.openLiveSessionView();
                  },
                  icon: const Icon(Icons.graphic_eq_rounded),
                  label: Text('${strings.pocketOpenLive} · ${live.title}'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          state.pauseOrResumeLiveSession();
                        },
                        icon: Icon(live.status == SessionStatus.recording
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded),
                        label: Text(live.status == SessionStatus.recording
                            ? strings.pocketPause
                            : strings.pocketResume),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          foregroundColor: c.liveRed,
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          state.stopLiveSession();
                        },
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: Text(strings.pocketStopSave),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                FilledButton.icon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await state.quickStartPocketRecording();
                  },
                  icon: const Icon(Icons.mic_rounded),
                  label: Text(strings.pocketStartMic),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    NewSessionDialog.show(context, state);
                  },
                  icon: const Icon(Icons.tune_rounded),
                  label: Text(strings.newSession),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    avatar: Icon(Icons.keyboard_voice_rounded,
                        size: 16, color: c.accent),
                    label: Text(strings.quickDictation),
                    onPressed: () {
                      Navigator.pop(ctx);
                      state.navigateTo(AppSection.dictation);
                    },
                  ),
                  ActionChip(
                    avatar: Icon(Icons.note_add_outlined,
                        size: 16, color: c.accent),
                    label: Text(strings.quickNote),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await state.createNote(
                        title: strings.isChinese ? '随手笔记' : 'Quick Note',
                      );
                      state.navigateTo(AppSection.notes);
                    },
                  ),
                  ActionChip(
                    avatar: Icon(Icons.auto_awesome_rounded,
                        size: 16, color: c.accent),
                    label: Text(strings.assistantDrawer),
                    onPressed: () {
                      Navigator.pop(ctx);
                      state.toggleGlobalChatDrawer(true);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showMobileMoreSheet(
      BuildContext context, AppState state, VoxStrings strings) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                strings.moreModulesTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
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
              leading: const Icon(Icons.bolt_rounded),
              title: Text(strings.commandPalette),
              onTap: () {
                Navigator.pop(ctx);
                CommandPaletteDialog.show(context, state);
              },
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded),
              title: Text(strings.assistantDrawer),
              onTap: () {
                Navigator.pop(ctx);
                state.toggleGlobalChatDrawer();
              },
            ),
            ListTile(
              leading: const Icon(Icons.keyboard_voice_rounded),
              title: Text(strings.quickDictation),
              onTap: () {
                Navigator.pop(ctx);
                state.toggleDictationOverlay();
              },
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.calendar_month_outlined),
              title: Text(strings.navCalendar),
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.calendar);
              },
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: Text(strings.navKnowledge),
              trailing: state.pendingSuggestions.isNotEmpty
                  ? Chip(label: Text('${state.pendingSuggestions.length}'))
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.knowledge);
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
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(strings.navWorkflows),
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.workflows);
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: Text(strings.navSettings),
              onTap: () {
                Navigator.pop(ctx);
                state.navigateTo(AppSection.settings);
              },
            ),
            ListTile(
              leading: const Icon(Icons.help_outline_rounded),
              title: Text(strings.setupTour),
              onTap: () {
                Navigator.pop(ctx);
                state.openOnboardingTour();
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
    final items = [
      (AppSection.home, Icons.home_outlined, strings.navHome),
      (AppSection.sessions, Icons.graphic_eq_rounded, strings.navSessions),
      (AppSection.dictation, Icons.keyboard_voice_outlined, strings.navDictation),
      (AppSection.tasks, Icons.view_kanban_outlined, strings.navTasks),
      (AppSection.calendar, Icons.calendar_month_outlined, strings.navCalendar),
      (AppSection.knowledge, Icons.auto_awesome_outlined, strings.navKnowledge),
      (AppSection.chats, Icons.chat_bubble_outline, strings.navChats),
      (AppSection.notes, Icons.note_outlined, strings.navNotes),
      (AppSection.workflows, Icons.account_tree_outlined, strings.navWorkflows),
      (AppSection.settings, Icons.settings_outlined, strings.navSettings),
    ];

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: collapsed ? 72 : 228,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(right: BorderSide(color: c.border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 10),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.graphic_eq_rounded,
                      color: Colors.white, size: 18),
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
          WorkspaceSwitcherTile(state: state, collapsed: collapsed),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: SizedBox(
              width: double.infinity,
              child: collapsed
                  ? IconButton.filled(
                      tooltip: strings.newSession,
                      onPressed: () => NewSessionDialog.show(context, state),
                      icon: const Icon(Icons.mic_rounded, size: 18),
                    )
                  : FilledButton.icon(
                      onPressed: () => NewSessionDialog.show(context, state),
                      icon: const Icon(Icons.mic_rounded, size: 17),
                      label: Text(strings.newSession),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: items.map((item) {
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
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: active ? c.accentSoft : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisAlignment: collapsed
                          ? MainAxisAlignment.center
                          : MainAxisAlignment.start,
                      children: [
                        Icon(
                          item.$2,
                          size: 19,
                          color: active ? c.accent : c.inkSecondary,
                        ),
                        if (!collapsed) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.$3,
                              style: TextStyle(
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: active ? c.accent : c.ink,
                              ),
                            ),
                          ),
                          if (badgeCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: c.accent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '$badgeCount',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                );
                return Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Semantics(
                    button: true,
                    selected: active,
                    label: badgeCount > 0 ? '${item.$3} ($badgeCount)' : item.$3,
                    child: collapsed
                        ? Tooltip(
                            message: badgeCount > 0
                                ? '${item.$3} ($badgeCount)'
                                : item.$3,
                            child: navRow,
                          )
                        : navRow,
                  ),
                );
              }).toList(),
            ),
          ),
          if (!collapsed)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Container(
                padding: const EdgeInsets.all(10),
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
                      size: 15,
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
    required this.onOpenCommandPalette,
  });

  final AppState state;
  final VoxStrings strings;
  final TextEditingController searchController;
  final bool isDesktop;
  final VoidCallback onOpenCommandPalette;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      height: 58,
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? 16 : 10),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          if (!isDesktop) ...[
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: c.accent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.graphic_eq_rounded,
                  color: Colors.white, size: 16),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: TextField(
                controller: searchController,
                onChanged: state.updateSearch,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: state.searchQuery.isNotEmpty
                      ? IconButton(
                          tooltip: strings.isChinese ? '清除搜索' : 'Clear search',
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () {
                            searchController.clear();
                            state.updateSearch('');
                          },
                        )
                      : null,
                  hintText:
                      isDesktop ? strings.searchHint : strings.searchHintShort,
                ),
              ),
            ),
          ),
          if (isDesktop) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: '${strings.commandPalette} (Ctrl/Cmd+K)',
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                onPressed: onOpenCommandPalette,
                icon: const Icon(Icons.bolt_rounded, size: 15),
                label: const Text('⌘K', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
          const SizedBox(width: 4),
          if (state.vaultConfig.appLockEnabled)
            IconButton(
              tooltip: strings.lockVault,
              visualDensity: isDesktop ? null : VisualDensity.compact,
              onPressed: state.lockVaultNow,
              icon: Icon(Icons.lock_outline_rounded, size: 18, color: c.accent),
            ),
          if (isDesktop)
            Tooltip(
              message: state.settings.privateAiMode
                  ? (strings.isChinese
                      ? '隐私 AI 模式已开启：点击切换为混合 AI'
                      : 'Private AI Mode active: click to switch to Hybrid AI')
                  : (strings.isChinese
                      ? '混合 AI 模式：点击开启 100% 本地隐私 AI 模式'
                      : 'Hybrid AI Mode: click to enable 100% local Private AI Mode'),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () =>
                    state.setPrivateAiMode(!state.settings.privateAiMode),
                child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: state.settings.privateAiMode
                      ? c.decisionGreen.withAlpha(25)
                      : c.elevated,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: state.settings.privateAiMode
                        ? c.decisionGreen.withAlpha(110)
                        : c.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      state.settings.privateAiMode
                          ? Icons.shield_outlined
                          : Icons.hub_outlined,
                      size: 14,
                      color: state.settings.privateAiMode
                          ? c.decisionGreen
                          : c.inkSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      state.settings.privateAiMode
                          ? strings.privateAiOn
                          : strings.privateAiHybrid,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: state.settings.privateAiMode
                            ? c.decisionGreen
                            : c.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ),
          if (isDesktop) ...[
            const SizedBox(width: 6),
            IconButton(
              tooltip: '${strings.quickDictation} (Ctrl/Cmd+Shift+D)',
              onPressed: () => state.toggleDictationOverlay(),
              icon: Icon(
                Icons.keyboard_voice_rounded,
                size: 19,
                color: state.dictationOverlayVisible ? c.accent : null,
              ),
            ),
          ],
          IconButton(
            tooltip: '${strings.assistantDrawer} (Ctrl/Cmd+Shift+A)',
            visualDensity: isDesktop ? null : VisualDensity.compact,
            onPressed: () => state.toggleGlobalChatDrawer(),
            icon: Icon(
              Icons.auto_awesome_rounded,
              size: 19,
              color: state.globalChatDrawerOpen ? c.accent : null,
            ),
          ),
          if (isDesktop)
            IconButton(
              tooltip: strings.setupTour,
              onPressed: state.openOnboardingTour,
              icon: const Icon(Icons.help_outline_rounded, size: 19),
            ),
          IconButton(
            tooltip: strings.toggleTheme,
            visualDensity: isDesktop ? null : VisualDensity.compact,
            onPressed: state.cycleThemeMode,
            icon: Icon(
              Theme.of(context).brightness == Brightness.dark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              size: 20,
            ),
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

