import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../screens/calendar_screen.dart';
import '../screens/dictation_screen.dart';
import '../screens/knowledge_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/tasks_board_screen.dart';
import '../screens/workflows_screen.dart';
import '../widgets/model_setup_sheet.dart';
import 'workspace_diagnostics_sheet.dart';
import 'workspace_home_view.dart';
import 'workspace_notepad_view.dart';

/// Root responsive workspace shell for iOS, Android, Linux, macOS,
/// and Windows.
///
/// - Calm Notes workspace is always the default primary view.
/// - Mature secondary modules (Calendar & Prep, Tasks Board, Dictation,
///   Knowledge Base, Workflows, Full Settings) live inside a collapsible
///   [VbWorkspaceRailSwitcher] so the canvas stays uncluttered while keeping
///   100% of VoxBar's capabilities 1 tap away.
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

  @override
  void dispose() {
    _searchFocusNode.dispose();
    super.dispose();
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
    return [
      const VbWorkspaceNavItem(
        module: VbWorkspaceModule.notes,
        icon: Icons.description_outlined,
        labelEn: 'Notes',
        labelZh: '会议笔记',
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
        labelEn: 'Knowledge',
        labelZh: '知识库',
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
          if (_activeModule != VbWorkspaceModule.notes) {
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
              final notes = state.workspaceNotes();
              final workspaceItems = _buildWorkspaceItems(state);

              // Keep _openSessionId valid if a note was deleted.
              if (_openSessionId != null &&
                  state.getSessionById(_openSessionId) == null) {
                _openSessionId = null;
              }

              return LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 840;

                  if (!isWide) {
                    if (_activeModule != VbWorkspaceModule.notes) {
                      return _buildSecondaryModulePane(
                        context,
                        state,
                        showBackToNotes: true,
                      );
                    }
                    final mobileId = _openSessionId;
                    if (mobileId != null) {
                      return WorkspaceNotepadView(
                        state: state,
                        sessionId: mobileId,
                        showBackButton: true,
                        onBack: () => setState(() => _openSessionId = null),
                        onDeleted: () => setState(() => _openSessionId = null),
                        onRestored: _restoreAndOpen,
                      );
                    }
                    return WorkspaceHomeView(
                      state: state,
                      selectedSessionId: null,
                      activeModule: _activeModule,
                      workspaceItems: workspaceItems,
                      searchFocusNode: _searchFocusNode,
                      onSelectModule: (m) => setState(() => _activeModule = m),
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

                  final activeDesktopId = _openSessionId ??
                      state.activeLiveSessionId ??
                      (notes.isNotEmpty ? notes.first.id : null);
                  final railWidth =
                      (constraints.maxWidth * 0.27).clamp(250.0, 296.0);

                  return Row(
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
                },
              );
            },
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
                      ? '快捷键：Ctrl+N 新建 · Ctrl+K 搜索'
                      : 'Shortcuts: Ctrl+N New · Ctrl+K Search',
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
