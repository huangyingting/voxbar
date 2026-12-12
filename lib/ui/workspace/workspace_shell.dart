import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../screens/calendar_screen.dart';
import '../screens/chats_screen.dart';
import '../screens/dictation_screen.dart';
import '../screens/knowledge_screen.dart';
import '../screens/notes_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/tasks_board_screen.dart';
import '../screens/workflows_screen.dart';
import '../widgets/compact_session_bar.dart';
import '../widgets/dictation_overlay_hud.dart';
import '../widgets/global_chat_drawer.dart';
import '../widgets/model_setup_sheet.dart';
import '../widgets/onboarding_tour_dialog.dart';
import 'workspace_diagnostics_sheet.dart';
import 'workspace_home_view.dart';
import 'workspace_notepad_view.dart';

/// Root responsive workspace shell for iOS, Android, Linux, macOS,
/// and Windows.
///
/// - Calm Notes workspace is always the default primary view.
/// - Mature secondary modules (Standalone Docs, Ask AI Chats, Calendar & Prep,
///   Tasks Board, Dictation, Knowledge Base, Workflows, Full Settings) live
///   inside a collapsible [VbWorkspaceRailSwitcher] so the canvas stays
///   uncluttered while keeping 100% of VoxBar's capabilities 1 tap away.
/// - Floating HUDs ([CompactSessionBar], [DictationOverlayHud],
///   [GlobalChatDrawerOverlay]) and the privacy Vault Lock screen overlay the
///   unified workspace cleanly.
class WorkspaceShell extends StatefulWidget {
  const WorkspaceShell({super.key, required this.state});

  final AppState state;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  String? _openSessionId;
  VbWorkspaceModule _activeModule = VbWorkspaceModule.notes;
  final FocusNode _searchFocusNode = FocusNode();
  bool _onboardingModalOpen = false;

  @override
  void dispose() {
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _maybePresentOnboarding(AppState state) {
    if (!state.onboardingDialogVisible || _onboardingModalOpen) return;
    _onboardingModalOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _onboardingModalOpen = false;
        return;
      }
      await OnboardingTourDialog.show(context, state);
      _onboardingModalOpen = false;
    });
  }

  void _focusSearch() {
    if (_activeModule != VbWorkspaceModule.notes) {
      setState(() => _activeModule = VbWorkspaceModule.notes);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _restoreAndOpen(String id) {
    widget.state.selectedSessionId = id;
    if (!mounted) return;
    setState(() {
      _activeModule = VbWorkspaceModule.notes;
      _openSessionId = id;
    });
  }

  Future<void> _createNewNote() async {
    final state = widget.state;
    final readiness = state.modelReadiness;
    bool startRecording = true;

    if (!readiness.sttReady) {
      final proceed = await ModelSetupSheet.show(
        context,
        state,
        focus: ModelSetupFocus.stt,
        allowContinueAnyway: true,
        continueLabel: state.settings.uiLocale.startsWith('zh')
            ? '先新建笔记并录音'
            : 'Start note anyway',
      );
      if (proceed != true) {
        startRecording = false;
      }
    }

    if (!mounted) return;
    final created = await state.startNewMeetingNote(
      startRecording: startRecording,
    );
    if (mounted) {
      setState(() {
        _activeModule = VbWorkspaceModule.notes;
        _openSessionId = created.id;
      });
    }
  }

  Future<void> _startFromDetectedMeeting() async {
    final state = widget.state;
    final created = await state.startMeetingNoteForDetectedCall();
    if (!mounted || created == null) return;
    setState(() {
      _activeModule = VbWorkspaceModule.notes;
      _openSessionId = created.id;
    });
  }

  List<VbWorkspaceNavItem> _buildWorkspaceItems(AppState state) {
    final openTasks = state.openTasksCount;
    final upcomingCount = state.upcomingCalendarEvents.length;
    final docCount = state.notes.length;
    final chatCount = state.activeChatThreads.length;
    return [
      const VbWorkspaceNavItem(
        module: VbWorkspaceModule.notes,
        icon: Icons.description_outlined,
        labelEn: 'Meetings',
        labelZh: '会议笔记',
      ),
      VbWorkspaceNavItem(
        module: VbWorkspaceModule.standaloneNotes,
        icon: Icons.sticky_note_2_outlined,
        labelEn: 'Docs',
        labelZh: '独立文档',
        badgeCount: docCount,
      ),
      VbWorkspaceNavItem(
        module: VbWorkspaceModule.chats,
        icon: Icons.auto_awesome_outlined,
        labelEn: 'Ask AI',
        labelZh: 'AI 对话',
        badgeCount: chatCount,
      ),
      VbWorkspaceNavItem(
        module: VbWorkspaceModule.calendar,
        icon: Icons.calendar_today_rounded,
        labelEn: 'Calendar',
        labelZh: '日历与准备',
        badgeCount: upcomingCount,
      ),
      VbWorkspaceNavItem(
        module: VbWorkspaceModule.tasks,
        icon: Icons.check_circle_outline_rounded,
        labelEn: 'Tasks',
        labelZh: '待办任务',
        badgeCount: openTasks,
      ),
      const VbWorkspaceNavItem(
        module: VbWorkspaceModule.dictation,
        icon: Icons.mic_none_rounded,
        labelEn: 'Dictation',
        labelZh: '语音听写',
      ),
      const VbWorkspaceNavItem(
        module: VbWorkspaceModule.knowledge,
        icon: Icons.auto_stories_outlined,
        labelEn: 'Memory',
        labelZh: '记忆库',
      ),
      const VbWorkspaceNavItem(
        module: VbWorkspaceModule.workflows,
        icon: Icons.account_tree_outlined,
        labelEn: 'Workflows',
        labelZh: '工作流',
      ),
      const VbWorkspaceNavItem(
        module: VbWorkspaceModule.settings,
        icon: Icons.settings_outlined,
        labelEn: 'All Settings',
        labelZh: '完整设置',
      ),
    ];
  }

  Widget _buildSecondaryModulePane(
    BuildContext context,
    AppState state, {
    required bool showBackToNotes,
  }) {
    final colors = context.voxColors;
    final isZh = state.settings.uiLocale.startsWith('zh');
    final items = _buildWorkspaceItems(state);
    final activeItem = items.firstWhere(
      (i) => i.module == _activeModule,
      orElse: () => items.first,
    );

    final Widget screen = switch (_activeModule) {
      VbWorkspaceModule.notes => const SizedBox.shrink(),
      VbWorkspaceModule.standaloneNotes => NotesScreen(state: state),
      VbWorkspaceModule.chats => ChatsScreen(state: state),
      VbWorkspaceModule.calendar => CalendarScreen(state: state),
      VbWorkspaceModule.tasks => TasksBoardScreen(state: state),
      VbWorkspaceModule.dictation => DictationScreen(state: state),
      VbWorkspaceModule.knowledge => KnowledgeScreen(state: state),
      VbWorkspaceModule.workflows => WorkflowsScreen(state: state),
      VbWorkspaceModule.settings => SettingsScreen(state: state),
    };

    return Container(
      color: colors.canvas,
      child: SafeArea(
        left: !showBackToNotes,
        child: Column(
          children: [
            Container(
              height: 50,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: colors.paper,
                border: Border(bottom: BorderSide(color: colors.border)),
              ),
              child: Row(
                children: [
                  VbButton(
                    label: isZh ? '返回会议笔记' : 'Back to Notes',
                    icon: Icons.arrow_back_rounded,
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.sm,
                    onPressed: () =>
                        setState(() => _activeModule = VbWorkspaceModule.notes),
                  ),
                  const SizedBox(width: 8),
                  Icon(activeItem.icon, size: 16, color: colors.inkSecondary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      activeItem.label(isChinese: isZh),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                  ),
                  VbIconButton(
                    icon: Icons.auto_awesome_rounded,
                    tooltip: isZh
                        ? 'AI 助手抽屉 (Ctrl+J)'
                        : 'AI Assistant Drawer (Ctrl+J)',
                    active: state.globalChatDrawerOpen,
                    size: 30,
                    iconSize: 15,
                    onPressed: () => state.toggleGlobalChatDrawer(),
                  ),
                  const SizedBox(width: 4),
                  VbIconButton(
                    icon: Icons.graphic_eq_rounded,
                    tooltip: isZh
                        ? '听写浮窗 (Ctrl+Shift+V)'
                        : 'Dictation HUD (Ctrl+Shift+V)',
                    active: state.dictationOverlayVisible,
                    size: 30,
                    iconSize: 15,
                    onPressed: () => state.toggleDictationOverlay(),
                  ),
                ],
              ),
            ),
            Expanded(child: screen),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            _createNewNote,
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true):
            _createNewNote,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.keyJ, control: true): () =>
            widget.state.toggleGlobalChatDrawer(),
        const SingleActivator(LogicalKeyboardKey.keyJ, meta: true): () =>
            widget.state.toggleGlobalChatDrawer(),
        const SingleActivator(
          LogicalKeyboardKey.keyB,
          control: true,
          shift: true,
        ): () => widget.state.setCompactBarVisible(
            !widget.state.compactBarVisible,
          ),
        const SingleActivator(
          LogicalKeyboardKey.keyB,
          meta: true,
          shift: true,
        ): () => widget.state.setCompactBarVisible(
            !widget.state.compactBarVisible,
          ),
        const SingleActivator(
          LogicalKeyboardKey.keyV,
          control: true,
          shift: true,
        ): () => widget.state.toggleDictationOverlay(),
        const SingleActivator(
          LogicalKeyboardKey.keyV,
          meta: true,
          shift: true,
        ): () => widget.state.toggleDictationOverlay(),
        const SingleActivator(
          LogicalKeyboardKey.keyD,
          control: true,
          shift: true,
        ): () => WorkspaceDiagnosticsSheet.show(
              context,
              widget.state,
              sessionId: _openSessionId ?? widget.state.activeLiveSessionId,
            ),
        const SingleActivator(
          LogicalKeyboardKey.keyD,
          meta: true,
          shift: true,
        ): () => WorkspaceDiagnosticsSheet.show(
              context,
              widget.state,
              sessionId: _openSessionId ?? widget.state.activeLiveSessionId,
            ),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (widget.state.globalChatDrawerOpen) {
            widget.state.toggleGlobalChatDrawer(false);
          } else if (widget.state.dictationOverlayVisible) {
            widget.state.toggleDictationOverlay(false);
          } else if (_activeModule != VbWorkspaceModule.notes) {
            setState(() => _activeModule = VbWorkspaceModule.notes);
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: colors.canvas,
          body: ListenableBuilder(
            listenable: widget.state,
            builder: (context, _) {
              final state = widget.state;

              if (state.isVaultLocked) {
                return _VaultLockView(state: state);
              }

              _maybePresentOnboarding(state);

              final notes = state.workspaceNotes();
              final workspaceItems = _buildWorkspaceItems(state);
              final live = state.activeLiveSession;

              // Keep _openSessionId valid if a note was deleted.
              if (_openSessionId != null &&
                  state.getSessionById(_openSessionId) == null) {
                _openSessionId = null;
              }

              return LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 840;
                  final activeDesktopId = _openSessionId ??
                      state.activeLiveSessionId ??
                      (notes.isNotEmpty ? notes.first.id : null);

                  final Widget mainBody;
                  if (!isWide) {
                    if (_activeModule != VbWorkspaceModule.notes) {
                      mainBody = _buildSecondaryModulePane(
                        context,
                        state,
                        showBackToNotes: true,
                      );
                    } else if (_openSessionId != null) {
                      mainBody = WorkspaceNotepadView(
                        state: state,
                        sessionId: _openSessionId!,
                        showBackButton: true,
                        onBack: () => setState(() => _openSessionId = null),
                        onDeleted: () => setState(() => _openSessionId = null),
                        onRestored: _restoreAndOpen,
                      );
                    } else {
                      mainBody = WorkspaceHomeView(
                        state: state,
                        selectedSessionId: null,
                        activeModule: _activeModule,
                        workspaceItems: workspaceItems,
                        searchFocusNode: _searchFocusNode,
                        onSelectModule: (m) =>
                            setState(() => _activeModule = m),
                        onStartDetectedMeeting: _startFromDetectedMeeting,
                        onSelectSession: (id) {
                          state.selectedSessionId = id;
                          setState(() {
                            _activeModule = VbWorkspaceModule.notes;
                            _openSessionId = id;
                          });
                        },
                        onCreateNewNote: _createNewNote,
                      );
                    }
                  } else {
                    final railWidth =
                        (constraints.maxWidth * 0.27).clamp(250.0, 296.0);
                    mainBody = Row(
                      children: [
                        SizedBox(
                          width: railWidth,
                          child: WorkspaceHomeView(
                            state: state,
                            compactRail: true,
                            selectedSessionId: activeDesktopId,
                            activeModule: _activeModule,
                            workspaceItems: workspaceItems,
                            searchFocusNode: _searchFocusNode,
                            onSelectModule: (m) =>
                                setState(() => _activeModule = m),
                            onStartDetectedMeeting: _startFromDetectedMeeting,
                            onSelectSession: (id) {
                              state.selectedSessionId = id;
                              setState(() {
                                _activeModule = VbWorkspaceModule.notes;
                                _openSessionId = id;
                              });
                            },
                            onCreateNewNote: _createNewNote,
                          ),
                        ),
                        VerticalDivider(
                            width: 1, thickness: 1, color: colors.border),
                        Expanded(
                          child: _activeModule != VbWorkspaceModule.notes
                              ? _buildSecondaryModulePane(
                                  context,
                                  state,
                                  showBackToNotes: false,
                                )
                              : activeDesktopId != null
                                  ? WorkspaceNotepadView(
                                      state: state,
                                      sessionId: activeDesktopId,
                                      onDeleted: () =>
                                          setState(() => _openSessionId = null),
                                      onRestored: _restoreAndOpen,
                                    )
                                  : _EmptyDesktopPaper(
                                      state: state,
                                      onCreateNewNote: _createNewNote,
                                    ),
                        ),
                      ],
                    );
                  }

                  final viewingLiveSession =
                      _activeModule == VbWorkspaceModule.notes &&
                          live != null &&
                          (isWide
                              ? activeDesktopId == live.id
                              : _openSessionId == live.id);
                  final showCompactBar = live != null &&
                      (state.compactBarVisible || !viewingLiveSession);

                  return Stack(
                    children: [
                      mainBody,
                      if (showCompactBar)
                        Positioned(
                          right: 16,
                          bottom: state.dictationOverlayVisible ? 78 : 16,
                          child: CompactSessionBar(
                            state: state,
                            session: live,
                            onExpand: () {
                              state.selectedSessionId = live.id;
                              state.setCompactBarVisible(false);
                              setState(() {
                                _activeModule = VbWorkspaceModule.notes;
                                _openSessionId = live.id;
                              });
                            },
                          ),
                        ),
                      if (state.dictationOverlayVisible)
                        Positioned(
                          right: 16,
                          bottom: 16,
                          child: DictationOverlayHud(state: state),
                        ),
                      if (state.globalChatDrawerOpen)
                        Positioned(
                          top: 12,
                          right: 12,
                          bottom: 12,
                          child: GlobalChatDrawerOverlay(
                            state: state,
                            onOpenFullChats: () => setState(
                              () => _activeModule = VbWorkspaceModule.chats,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _VaultLockView extends StatefulWidget {
  const _VaultLockView({required this.state});

  final AppState state;

  @override
  State<_VaultLockView> createState() => _VaultLockViewState();
}

class _VaultLockViewState extends State<_VaultLockView> {
  final TextEditingController _passphrase = TextEditingController();
  bool _failed = false;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  void _unlock() {
    final ok = widget.state.unlockVaultWithPassphrase(_passphrase.text);
    setState(() => _failed = !ok);
    if (ok) _passphrase.clear();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final isZh = widget.state.settings.uiLocale.startsWith('zh');
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: VbSurface(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colors.accentSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.lock_rounded,
                        size: 20,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isZh ? '保险箱已锁定' : 'VoxBar Vault Locked',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: colors.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isZh
                                ? '输入本地主口令以解密会议记录与记忆库。'
                                : 'Enter your local passphrase to unlock notes and memory.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: colors.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                VbInput(
                  controller: _passphrase,
                  obscureText: true,
                  hint: isZh ? '输入口令…' : 'Enter passphrase…',
                  onSubmitted: (_) => _unlock(),
                ),
                if (_failed) ...[
                  const SizedBox(height: 8),
                  Text(
                    isZh ? '口令不正确，请重试。' : 'Incorrect passphrase. Try again.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.liveRed,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: VbButton(
                        label: isZh ? '解锁工作区' : 'Unlock Workspace',
                        icon: Icons.lock_open_rounded,
                        variant: VbButtonVariant.primary,
                        fullWidth: true,
                        onPressed: _unlock,
                      ),
                    ),
                    if (widget.state.vaultConfig.biometricEnabled) ...[
                      const SizedBox(width: 8),
                      VbButton(
                        label: isZh ? '生物识别' : 'Biometric',
                        icon: Icons.fingerprint_rounded,
                        variant: VbButtonVariant.secondary,
                        onPressed: widget.state.unlockVaultWithBiometric,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyDesktopPaper extends StatelessWidget {
  const _EmptyDesktopPaper({
    required this.state,
    required this.onCreateNewNote,
  });

  final AppState state;
  final VoidCallback onCreateNewNote;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final strings = VoxStrings.of(state.settings.uiLocale);
    return Container(
      color: colors.paper,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.edit_note_rounded,
                  size: 44,
                  color: colors.olive.withAlpha(180),
                ),
                const SizedBox(height: 14),
                Text(
                  strings.gNoNotesYet,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: colors.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  strings.gNoNotesHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.55,
                    color: colors.inkSecondary,
                  ),
                ),
                const SizedBox(height: 20),
                VbButton(
                  label: strings.gNewNote,
                  icon: Icons.mic_none_rounded,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.lg,
                  onPressed: onCreateNewNote,
                ),
                const SizedBox(height: 14),
                Text(
                  state.settings.uiLocale.startsWith('zh')
                      ? '快捷键：Ctrl+N 新建 · Ctrl+K 搜索 · Ctrl+J AI 抽屉'
                      : 'Shortcuts: Ctrl+N New · Ctrl+K Search · Ctrl+J Ask AI',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.inkMuted,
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
