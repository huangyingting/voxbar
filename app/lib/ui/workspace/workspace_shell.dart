import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../services/crash_reporter.dart';
import '../../services/device_kind.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../components/vb_native.dart';
import '../foundation/breakpoints.dart';
import '../foundation/state_selector.dart';
import '../notes/document_view.dart';
import '../notes/notes_list_pane.dart';
import '../onboarding/setup_wizard.dart';
import '../screens/calendar_screen.dart';
import '../screens/chats_screen.dart';
import '../screens/dictation_screen.dart';
import '../screens/knowledge_screen.dart';
import '../screens/tasks_board_screen.dart';
import '../screens/workflows_screen.dart';
import '../settings/settings_page.dart';
import '../shell/app_navigation.dart';
import '../shell/destinations.dart';
import 'command_palette.dart';
import 'interrupted_recording_dialog.dart';
import '../shell/hint_card.dart';
import '../widgets/compact_session_bar.dart';
import '../widgets/dictation_overlay_hud.dart';
import '../widgets/global_chat_drawer.dart';
import '../widgets/model_setup_sheet.dart';
import 'workspace_diagnostics_sheet.dart';
import 'workspace_notepad_view.dart';
import '../widgets/report_problem.dart';

/// Responsive application shell.
///
/// - Phones (< 640 px): bottom navigation with four primary destinations and
///   a "More" sheet; notes open full-screen with a back button.
/// - Tablets / desktop: a navigation rail where every destination is visible
///   with an icon and a label; notes show list and note side by side when
///   there is room.
/// - First visits to a page show a short "what is this / how to use it" hint;
///   first launch shows the setup wizard; status messages appear as
///   snackbars.
class WorkspaceShell extends StatefulWidget {
  const WorkspaceShell({super.key, required this.state});

  final AppState state;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  final FocusNode _searchFocusNode = FocusNode();
  bool _wizardOpen = false;
  bool _recoveryOpen = false;
  int _shownBannerSerial = 0;

  AppState get state => widget.state;
  ShellController get shell => widget.state.shell;

  @override
  void initState() {
    super.initState();
    _shownBannerSerial = shell.statusBannerSerial;
    shell.addListener(_handleShellEvents);
    state.recording.addListener(_offerRecovery);
    state.system.addListener(_offerCrashReport);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleShellEvents();
      _offerCrashReport();
    });
  }

  @override
  void didUpdateWidget(covariant WorkspaceShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.state, widget.state)) {
      oldWidget.state.shell.removeListener(_handleShellEvents);
      oldWidget.state.recording.removeListener(_offerRecovery);
      oldWidget.state.system.removeListener(_offerCrashReport);
      shell.addListener(_handleShellEvents);
      state.recording.addListener(_offerRecovery);
      state.system.addListener(_offerCrashReport);
    }
  }

  @override
  void dispose() {
    shell.removeListener(_handleShellEvents);
    state.recording.removeListener(_offerRecovery);
    state.system.removeListener(_offerCrashReport);
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// One-shot UI side effects requested through [ShellController].
  void _handleShellEvents() {
    if (!mounted) return;
    if (shell.setupWizardVisible &&
        !_wizardOpen &&
        !state.security.isVaultLocked) {
      _wizardOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) {
          _wizardOpen = false;
          return;
        }
        await SetupWizard.show(context, state);
        shell.setSetupWizardVisible(false);
        _wizardOpen = false;
      });
      // The request can arrive while idle; make sure a frame runs the callback.
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    _offerRecovery();
    final message = shell.statusBanner;
    if (message != null && shell.statusBannerSerial != _shownBannerSerial) {
      _shownBannerSerial = shell.statusBannerSerial;
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            width: MediaQuery.sizeOf(context).width >= Breakpoints.medium
                ? 420
                : null,
            duration: const Duration(seconds: 4),
          ),
        );
    }
  }

  /// After a native crash ended the last run: say so, and offer to report
  /// it (with what was running).
  void _offerCrashReport() {
    final record = state.system.lastRunCrash;
    if (!mounted || record == null || _wizardOpen) return;
    state.system.lastRunCrash = null;
    final activity = CrashReporter.crashActivity(record);
    final text = activity.isEmpty
        ? tx('VoxBar closed unexpectedly last time.')
        : txf('VoxBar closed unexpectedly last time, while {0}.', [activity]);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        width: MediaQuery.sizeOf(context).width >= Breakpoints.medium
            ? 420
            : null,
        duration: const Duration(seconds: 12),
        action: SnackBarAction(
          label: tx('Report'),
          onPressed: () =>
              ReportProblemSheet.show(context, state, message: text),
        ),
      ),
    );
  }

  /// Asks what to do with each recording a crash interrupted, one at a time.
  void _offerRecovery() {
    if (!mounted ||
        _recoveryOpen ||
        _wizardOpen ||
        shell.setupWizardVisible ||
        state.security.isVaultLocked ||
        state.recording.pendingRecoveries.isEmpty) {
      return;
    }
    _recoveryOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final pending = state.recording.pendingRecoveries;
      if (mounted && pending.isNotEmpty) {
        await InterruptedRecordingDialog.show(context, state, pending.first);
      }
      _recoveryOpen = false;
      _offerRecovery();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _zh => state.settings.uiLocale.startsWith('zh');

  void _openPalette() => CommandPalette.show(
    context,
    state,
    onNewNote: _createNewNote,
    onReportProblem: () => ReportProblemSheet.show(context, state),
  );

  Future<void> _openModelSetup() => ModelSetupSheet.show(context, state);

  Future<void> _createNewNote() async {
    var startRecording = true;
    if (!state.models.modelReadiness.sttReady) {
      final proceed = await ModelSetupSheet.show(
        context,
        state,
        allowContinueAnyway: true,
        continueLabel: _zh ? '先新建笔记并录音' : 'Start note anyway',
      );
      if (proceed != true) startRecording = false;
    }
    if (!mounted) return;
    if (startRecording) VbNative.haptic();
    final created = await state.recording.startNewMeetingNote(
      startRecording: startRecording,
    );
    shell.openNote(created.id);
  }

  Future<void> _createDocument() async {
    final doc = await state.docs.createNote(title: '');
    shell.openNote(doc.id);
  }

  bool _isDocument(String? id) =>
      id != null && state.docs.notes.any((n) => n.id == id);

  Future<void> _startFromDetectedMeeting() async {
    final created = await state.recording.startMeetingNoteForDetectedCall();
    if (created != null) shell.openNote(created.id);
  }

  void _handleEscape() {
    if (shell.globalChatDrawerOpen) {
      shell.toggleGlobalChatDrawer(false);
    } else if (shell.dictationOverlayVisible) {
      shell.toggleDictationOverlay(false);
    } else if (shell.destination != AppDestination.notes) {
      shell.goTo(AppDestination.notes);
    }
  }

  Map<ShortcutActivator, VoidCallback> get _shortcuts {
    final bindings = <ShortcutActivator, VoidCallback>{};
    void both(
      LogicalKeyboardKey key,
      VoidCallback action, {
      bool shift = false,
    }) {
      bindings[SingleActivator(key, control: true, shift: shift)] = action;
      bindings[SingleActivator(key, meta: true, shift: shift)] = action;
    }

    both(LogicalKeyboardKey.keyN, _createNewNote);
    both(LogicalKeyboardKey.keyK, _openPalette);
    both(LogicalKeyboardKey.keyJ, () => shell.toggleGlobalChatDrawer());
    both(
      LogicalKeyboardKey.keyB,
      () => shell.setCompactBarVisible(!shell.compactBarVisible),
      shift: true,
    );
    both(
      LogicalKeyboardKey.keyV,
      () => shell.toggleDictationOverlay(),
      shift: true,
    );
    both(
      LogicalKeyboardKey.keyD,
      () => WorkspaceDiagnosticsSheet.show(
        context,
        state,
        sessionId: shell.openNoteId ?? state.recording.activeLiveSessionId,
      ),
      shift: true,
    );
    bindings[const SingleActivator(LogicalKeyboardKey.escape)] = _handleEscape;
    return bindings;
  }

  /// Everything the frame (navigation, layout choice, overlays) depends on.
  /// Page contents subscribe on their own.
  List<Object?> _selectFrame() {
    final readiness = state.models.modelReadiness;
    final live = state.recording.activeLiveSession;
    return [
      state.security.isVaultLocked,
      state.settings.uiLocale,
      shell.destination,
      shell.openNoteId,
      shell.compactBarVisible,
      shell.dictationOverlayVisible,
      shell.globalChatDrawerOpen,
      readiness.sttReady && readiness.llmReady,
      readiness.sttReady,
      state.tasks.openTasksCount,
      live?.id,
      live?.status,
      live?.title,
      state.meetings.sessions.isEmpty
          ? null
          : state.meetings.workspaceNotes().first.id,
      state.meetings.getSessionById(shell.openNoteId) != null,
      _isDocument(shell.openNoteId),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return CallbackShortcuts(
      bindings: _shortcuts,
      child: Focus(
        autofocus: true,
        child: StateSelector<List<Object?>>(
          listenable: state,
          selector: _selectFrame,
          builder: (context, _, _) {
            if (state.security.isVaultLocked) {
              return Scaffold(
                backgroundColor: c.canvas,
                body: _VaultLockView(state: state),
              );
            }
            // The window's width, not a LayoutBuilder's: a LayoutBuilder
            // lays itself out again whenever anything in it rebuilds (the
            // recording's meter, 4 times a second), repainting the window.
            return _buildFrame(context, MediaQuery.sizeOf(context).width);
          },
        ),
      ),
    );
  }

  Widget _buildFrame(BuildContext context, double width) {
    final c = context.vox;
    final size = Breakpoints.of(width);
    final zh = _zh;
    final destination = shell.destination;
    final badges = {AppDestination.tasks: state.tasks.openTasksCount};
    final readiness = state.models.modelReadiness;

    // Drop a stale selection (e.g. the open note was deleted).
    if (shell.openNoteId != null &&
        state.meetings.getSessionById(shell.openNoteId) == null &&
        !_isDocument(shell.openNoteId)) {
      shell.openNoteId = null;
    }

    final railWidth = size == WindowSize.compact ? 0.0 : 76.0;
    final contentWidth = width - railWidth;
    final phoneNoteOpen =
        size == WindowSize.compact &&
        destination == AppDestination.notes &&
        shell.openNoteId != null;

    final content = destination == AppDestination.notes
        ? _buildNotes(context, contentWidth, size)
        : destination == AppDestination.settings
        ? SettingsPage(state: state)
        : _buildModule(context, destination);

    // The overlays change size as they update (the recording bar's live
    // caption): with the page and the stack on layers of their own, and the
    // stack at a fixed size, that repaints neither the page under them nor
    // the navigation around.
    final body = SizedBox.expand(
      child: RepaintBoundary(
        child: Stack(
          children: [
            Positioned.fill(child: RepaintBoundary(child: content)),
            ..._overlays(context, size),
          ],
        ),
      ),
    );

    if (size == WindowSize.compact) {
      // Back steps out of a note or settings page, then to Notes, before
      // it leaves the app.
      final canLeave =
          destination == AppDestination.notes && shell.openNoteId == null;
      return PopScope(
        canPop: canLeave,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) shell.back();
        },
        child: _compactScaffold(c, body, phoneNoteOpen, destination, badges),
      );
    }

    return Scaffold(
      backgroundColor: c.canvas,
      body: Row(
        children: [
          AppNavigationRail(
            selected: destination,
            isChinese: zh,
            badges: badges,
            onSelect: shell.goTo,
            modelsReady: readiness.sttReady && readiness.llmReady,
            onModelStatus: _openModelSetup,
            onSearch: _openPalette,
          ),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _compactScaffold(
    VoxbarColors c,
    Widget body,
    bool phoneNoteOpen,
    AppDestination destination,
    Map<AppDestination, int> badges,
  ) {
    final zh = _zh;
    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(bottom: false, child: body),
      bottomNavigationBar: phoneNoteOpen
          ? null
          : AppBottomNavigation(
              selected: destination,
              isChinese: zh,
              badges: badges,
              onSelect: shell.goTo,
              onSearch: _openPalette,
            ),
      floatingActionButton:
          destination == AppDestination.notes && !phoneNoteOpen
          ? FloatingActionButton.extended(
              onPressed: _createNewNote,
              backgroundColor: c.ink,
              foregroundColor: c.surface,
              icon: const Icon(Icons.mic_rounded),
              label: Text(VoxStrings.of(state.settings.uiLocale).gNewNote),
            )
          : null,
    );
  }

  Widget _buildNotes(BuildContext context, double width, WindowSize size) {
    final twoPane = width >= Breakpoints.twoPane;
    final listWidth = size == WindowSize.expanded ? 340.0 : 300.0;
    final selectedId =
        shell.openNoteId ??
        (twoPane
            ? (state.recording.activeLiveSessionId ??
                  (state.meetings.sessions.isEmpty
                      ? null
                      : state.meetings.workspaceNotes().firstOrNull?.id))
            : null);

    final list = NotesListPane(
      state: state,
      selectedSessionId: selectedId,
      onSelectSession: shell.openNote,
      onCreateNewNote: _createNewNote,
      onCreateDocument: _createDocument,
      onOpenModelSetup: _openModelSetup,
      onStartDetectedMeeting: _startFromDetectedMeeting,
      searchFocusNode: _searchFocusNode,
      showCreateButton: size != WindowSize.compact,
    );

    if (!twoPane) {
      final listPage = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // On a phone one card at a time: setting up speech comes first
          // (the list shows it), the usage tips after.
          if (state.models.modelReadiness.sttReady)
            HintCard(
              settings: state.settingsController,
              hintId: Destinations.notes.hintId,
              icon: Destinations.notes.icon,
              title: Destinations.notes.description(_zh),
              tips: Destinations.notes.tips(_zh),
            ),
          Expanded(child: list),
        ],
      );
      final openId = shell.openNoteId;
      final notePage = openId == null
          ? null
          : _isDocument(openId)
          ? DocumentView(
              key: ValueKey(openId),
              state: state,
              noteId: openId,
              showBackButton: true,
              onBack: () => shell.openNote(null),
              onClosed: () => shell.openNote(null),
            )
          : WorkspaceNotepadView(
              key: ValueKey(openId),
              state: state,
              sessionId: openId,
              showBackButton: true,
              onBack: () => shell.openNote(null),
              onDeleted: () => shell.openNote(null),
              onRestored: shell.openNote,
            );
      if (!DeviceKind.isPhone) return notePage ?? listPage;
      // A phone: the note slides in over the list, and back (the button,
      // the iOS edge swipe, Android's back) slides it away.
      return Navigator(
        pages: [
          MaterialPage<void>(
            key: const ValueKey('notes-list'),
            child: Material(color: context.vox.canvas, child: listPage),
          ),
          if (notePage != null)
            MaterialPage<void>(
              key: ValueKey('note-$openId'),
              child: Material(color: context.vox.surface, child: notePage),
            ),
        ],
        onDidRemovePage: (page) {
          if (page.key != const ValueKey('notes-list')) shell.openNote(null);
        },
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: listWidth, child: list),
        VerticalDivider(width: 1, thickness: 1, color: context.vox.border),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HintCard(
                settings: state.settingsController,
                hintId: Destinations.notes.hintId,
                icon: Destinations.notes.icon,
                title: Destinations.notes.description(_zh),
                tips: Destinations.notes.tips(_zh),
                margin: const EdgeInsets.fromLTRB(24, 14, 24, 0),
              ),
              Expanded(
                child: selectedId == null
                    ? _EmptyNoteDetail(zh: _zh, onCreateNewNote: _createNewNote)
                    : _isDocument(selectedId)
                    ? DocumentView(
                        key: ValueKey(selectedId),
                        state: state,
                        noteId: selectedId,
                        onClosed: () => shell.openNote(null),
                      )
                    : WorkspaceNotepadView(
                        key: ValueKey(selectedId),
                        state: state,
                        sessionId: selectedId,
                        onDeleted: () => shell.openNote(null),
                        onRestored: shell.openNote,
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// What a module screen reads: its controllers plus settings and the busy
  /// flag. Changes elsewhere in the app do not rebuild it.
  Listenable _moduleListenable(AppDestination destination) {
    final s = state;
    final controllers = <Listenable>[
      s.settingsController,
      s.busy,
      ...switch (destination) {
        AppDestination.ask => [
          s.chat,
          s.meetings,
          s.docs,
          s.knowledge,
          s.automation,
          s.models,
          s.shell,
        ],
        AppDestination.calendar => [s.calendar, s.meetings, s.tasks],
        AppDestination.tasks => [s.tasks, s.meetings],
        AppDestination.dictation => [s.dictation, s.shell, s.automation],
        AppDestination.memory => [s.knowledge, s.tasks],
        AppDestination.workflows => [s.automation, s.meetings],
        AppDestination.notes || AppDestination.settings => const <Listenable>[],
      },
    ];
    return Listenable.merge(controllers);
  }

  Widget _buildModule(BuildContext context, AppDestination destination) {
    final info = Destinations.of(destination);
    // Module screens read AppState directly; scope their rebuilds to the
    // visible module instead of the whole shell.
    final screen = ListenableBuilder(
      listenable: _moduleListenable(destination),
      builder: (context, _) => switch (destination) {
        AppDestination.ask => ChatsScreen(state: state),
        AppDestination.calendar => CalendarScreen(state: state),
        AppDestination.tasks => TasksBoardScreen(state: state),
        AppDestination.dictation => DictationScreen(state: state),
        AppDestination.memory => KnowledgeScreen(state: state),
        AppDestination.workflows => WorkflowsScreen(state: state),
        AppDestination.notes ||
        AppDestination.settings => const SizedBox.shrink(),
      },
    );
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A tip never takes over a small screen (large text on a phone):
          // past a third of the page it scrolls.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight / 3),
            child: SingleChildScrollView(
              child: HintCard(
                settings: state.settingsController,
                hintId: info.hintId,
                icon: info.icon,
                title: info.description(_zh),
                tips: info.tips(_zh),
              ),
            ),
          ),
          // The LayoutBuilder lays out again whenever the screen rebuilds.
          Expanded(child: RepaintBoundary(child: screen)),
        ],
      ),
    );
  }

  List<Widget> _overlays(BuildContext context, WindowSize size) {
    final live = state.recording.activeLiveSession;
    final viewingLive =
        shell.destination == AppDestination.notes &&
        live != null &&
        (shell.openNoteId == live.id ||
            (shell.openNoteId == null && size != WindowSize.compact));
    // The live note has its own controls; elsewhere the bar leads back to
    // it (on a computer, unless turned off in Settings or with Ctrl+Shift+B).
    final showCompactBar =
        live != null &&
        !viewingLive &&
        (shell.compactBarVisible || !DeviceKind.isComputer);
    return [
      if (showCompactBar)
        Positioned(
          right: 16,
          bottom: shell.dictationOverlayVisible ? 78 : 16,
          child: RepaintBoundary(
            child: CompactSessionBar(
              state: state,
              session: live,
              onExpand: () => shell.openNote(live.id),
            ),
          ),
        ),
      if (shell.dictationOverlayVisible)
        Positioned(
          right: 16,
          bottom: 16,
          child: DictationOverlayHud(state: state),
        ),
      if (shell.globalChatDrawerOpen)
        Positioned(
          top: 12,
          right: 12,
          bottom: 12,
          child: GlobalChatDrawerOverlay(
            state: state,
            onOpenFullChats: () => shell.goTo(AppDestination.ask),
          ),
        ),
    ];
  }
}

class _EmptyNoteDetail extends StatelessWidget {
  const _EmptyNoteDetail({required this.zh, required this.onCreateNewNote});

  final bool zh;
  final VoidCallback onCreateNewNote;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final steps = zh
        ? const [
            (Icons.mic_rounded, '新建笔记', '开始录音，实时看到转写'),
            (Icons.edit_note_rounded, '随手记要点', '录音时写下关键词或想法'),
            (Icons.auto_awesome_rounded, '生成纪要', '结束后 AI 整理要点和待办'),
          ]
        : const [
            (
              Icons.mic_rounded,
              'New note',
              'Start recording and watch the live transcript',
            ),
            (
              Icons.edit_note_rounded,
              'Jot notes',
              'Write keywords or thoughts while recording',
            ),
            (
              Icons.auto_awesome_rounded,
              'Get AI notes',
              'AI summarises key points and tasks afterwards',
            ),
          ];
    return Container(
      color: c.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  zh ? '记录你的第一场会议' : 'Capture your first meeting',
                  style: TextStyle(
                    fontSize: VbFont.display,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < steps.length; i++)
                      Expanded(
                        child: Column(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: c.oliveSoft,
                                borderRadius: BorderRadius.circular(
                                  VbRadius.lg,
                                ),
                              ),
                              child: Icon(steps[i].$1, color: c.olive),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${i + 1}. ${steps[i].$2}',
                              style: TextStyle(
                                fontSize: VbFont.bodyStrong,
                                fontWeight: FontWeight.w600,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: Text(
                                steps[i].$3,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: VbFont.small,
                                  height: 1.4,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                VbButton(
                  label: zh ? '新建笔记' : 'New note',
                  icon: Icons.mic_rounded,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.lg,
                  onPressed: onCreateNewNote,
                ),
                if (DeviceKind.isComputer) ...[
                  const SizedBox(height: 12),
                  Text(
                    zh
                        ? 'Ctrl+N 新建 · Ctrl+K 搜索 · Ctrl+J AI 助手'
                        : 'Ctrl+N new · Ctrl+K search · Ctrl+J AI assistant',
                    style: TextStyle(fontSize: VbFont.small, color: c.inkMuted),
                  ),
                ],
              ],
            ),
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
    final ok = widget.state.security.unlockVaultWithPassphrase(
      _passphrase.text,
    );
    setState(() => _failed = !ok);
    if (ok) _passphrase.clear();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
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
                        borderRadius: BorderRadius.circular(VbRadius.md),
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
                            isZh ? '输入本地主口令以解密会议记录与记忆库。' : 'Enter your local passphrase to unlock notes and memory.',
                            style: TextStyle(
                              fontSize: VbFont.label,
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
                      fontSize: VbFont.small,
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
                    if (widget.state.security.vaultConfig.biometricEnabled) ...[
                      const SizedBox(width: 8),
                      VbButton(
                        label: isZh ? '生物识别' : 'Biometric',
                        icon: Icons.fingerprint_rounded,
                        variant: VbButtonVariant.secondary,
                        onPressed:
                            widget.state.security.unlockVaultWithBiometric,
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
