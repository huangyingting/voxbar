import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/audio_capture_service.dart';
import '../../services/live_transcription_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_setup_sheet.dart';
import 'workspace_ask_sheet.dart';
import 'workspace_diagnostics_sheet.dart';
import 'workspace_session_modals.dart';
import 'workspace_transcript_sheet.dart';

enum _NoteSurfaceTab { myNotes, enhanced }

/// Calm, centered paper notepad for live meeting notes and AI enhancement.
///
/// Follows strict UI-serves-function discipline:
/// - Clean top navigation bar with a single overflow `⋯` menu for secondary
///   actions (template, folder, copy markdown, privacy, trash).
/// - Borderless editable title + single-line metadata.
/// - Clean two-mode toggle: **My Notes** (human rough notes) vs **Enhanced**
///   (AI-synthesized notes merged from rough notes + transcript).
/// - Scoped **Live Streaming Caption Strip** powered by [ValueListenableBuilder]
///   so words appear continuously as the user speaks without rebuilding the
///   editor or parent shell.
/// - One floating bottom pill for the 4 core actions:
///   **Record / Pause / Stop**, **Transcript**, **Enhance**, **Ask**.
class WorkspaceNotepadView extends StatefulWidget {
  const WorkspaceNotepadView({
    super.key,
    required this.state,
    required this.sessionId,
    this.showBackButton = false,
    this.onBack,
    this.onDeleted,
    this.onRestored,
  });

  final AppState state;
  final String sessionId;
  final bool showBackButton;
  final VoidCallback? onBack;
  final VoidCallback? onDeleted;
  final ValueChanged<String>? onRestored;

  @override
  State<WorkspaceNotepadView> createState() => _WorkspaceNotepadViewState();
}

class _WorkspaceNotepadViewState extends State<WorkspaceNotepadView> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _quickTaskController = TextEditingController();
  final TextEditingController _quickMarkerController = TextEditingController();
  Timer? _titleDebounce;
  Timer? _notesDebounce;
  String? _boundSessionId;
  _NoteSurfaceTab _tab = _NoteSurfaceTab.myNotes;
  VbLiveLayoutMode _layoutMode = VbLiveLayoutMode.notes;
  bool _enhancing = false;
  bool _extractingKeywords = false;

  @override
  void initState() {
    super.initState();
    _syncControllersFromSession(forceTabReset: true);
  }

  @override
  void didUpdateWidget(covariant WorkspaceNotepadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId) {
      _flushPendingEdits(oldWidget.sessionId);
      _syncControllersFromSession(forceTabReset: true);
    }
  }

  @override
  void dispose() {
    _titleDebounce?.cancel();
    _notesDebounce?.cancel();
    _titleController.dispose();
    _notesController.dispose();
    _quickTaskController.dispose();
    _quickMarkerController.dispose();
    super.dispose();
  }

  void _flushPendingEdits(String sessionId) {
    if (_titleDebounce?.isActive ?? false) {
      _titleDebounce?.cancel();
      widget.state.updateSessionTitle(sessionId, _titleController.text);
    }
    if (_notesDebounce?.isActive ?? false) {
      _notesDebounce?.cancel();
      widget.state.updateSessionLiveNotes(sessionId, _notesController.text);
    }
  }

  void _syncControllersFromSession({bool forceTabReset = false}) {
    final session = widget.state.getSessionById(widget.sessionId);
    if (session == null) return;
    if (_boundSessionId != session.id) {
      _boundSessionId = session.id;
      _titleController.text = session.title;
      _notesController.text = session.liveNotes;
      if (forceTabReset) {
        final isLiveHere = widget.state.activeLiveSessionId == session.id;
        _tab = (!isLiveHere && session.summary != null)
            ? _NoteSurfaceTab.enhanced
            : _NoteSurfaceTab.myNotes;
      }
    }
  }

  void _onTitleChanged(String value) {
    _titleDebounce?.cancel();
    final id = widget.sessionId;
    _titleDebounce = Timer(const Duration(milliseconds: 350), () {
      widget.state.updateSessionTitle(id, value);
    });
  }

  void _onNotesChanged(String value) {
    _notesDebounce?.cancel();
    final id = widget.sessionId;
    _notesDebounce = Timer(const Duration(milliseconds: 450), () {
      widget.state.updateSessionLiveNotes(id, value);
    });
  }

  Future<void> _handleEnhance(SessionRecord session) async {
    if (_enhancing) return;
    _flushPendingEdits(session.id);

    if (!widget.state.modelReadiness.llmReady &&
        !widget.state.settings.privateAiMode) {
      final proceed = await ModelSetupSheet.show(
        context,
        widget.state,
        focus: ModelSetupFocus.llm,
        allowContinueAnyway: true,
        continueLabel: widget.state.settings.uiLocale.startsWith('zh')
            ? '使用内置离线规则整理'
            : 'Use built-in offline summary',
      );
      if (proceed != true) return;
    }

    if (!mounted) return;
    setState(() => _enhancing = true);
    try {
      await widget.state.enhanceMeetingNotes(session.id);
      if (mounted) {
        setState(() => _tab = _NoteSurfaceTab.enhanced);
      }
    } finally {
      if (mounted) setState(() => _enhancing = false);
    }
  }

  Future<void> _handleStartRecording(SessionRecord session) async {
    final readiness = widget.state.modelReadiness;
    if (!readiness.sttReady) {
      final proceed = await ModelSetupSheet.show(
        context,
        widget.state,
        focus: ModelSetupFocus.stt,
        allowContinueAnyway: true,
        continueLabel: widget.state.settings.uiLocale.startsWith('zh')
            ? '先开始录音'
            : 'Record audio anyway',
      );
      if (proceed != true) return;
    }
    if (!mounted) return;
    await widget.state.startRecordingOnNote(session.id);
  }

  Future<void> _handleStopAndEnhance(SessionRecord session) async {
    _flushPendingEdits(session.id);
    await widget.state.stopLiveSession();
    if (!mounted) return;
    final refreshed = widget.state.getSessionById(session.id);
    if (refreshed != null && refreshed.summary != null) {
      setState(() => _tab = _NoteSurfaceTab.enhanced);
    }
  }

  Future<void> _showTemplatePicker(SessionRecord session) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final selected = await VbPickerModal.show<String>(
      context,
      title: strings.gTemplate,
      selectedValue: session.templateId,
      options: [
        for (final tpl in AppCatalogs.sessionTemplates)
          VbSelectOption<String>(
            value: tpl.id,
            label: tpl.name,
            subtitle: tpl.description,
            icon: Icons.auto_awesome_mosaic_outlined,
          ),
      ],
    );
    if (selected != null && selected != session.templateId) {
      await widget.state.updateSessionTemplate(
        session.id,
        selected,
        reEnhance: session.summary != null,
      );
    }
  }

  Future<void> _showFolderPicker(SessionRecord session) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final folders =
        widget.state.projects.where((p) => !p.isTrashed).toList();
    final selected = await VbPickerModal.show<String>(
      context,
      title: strings.gFolder,
      selectedValue: session.projectId ?? '',
      options: [
        VbSelectOption<String>(
          value: '',
          label: strings.gAllNotes,
          icon: Icons.inbox_outlined,
        ),
        for (final folder in folders)
          VbSelectOption<String>(
            value: folder.id,
            label: folder.name,
            icon: Icons.folder_outlined,
          ),
      ],
    );
    if (selected != null) {
      await widget.state.updateSessionFolder(
        session.id,
        selected.isEmpty ? null : selected,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final state = widget.state;
        final session = state.getSessionById(widget.sessionId);
        if (session == null) {
          return const SizedBox.shrink();
        }
        _syncControllersFromSession();

        final strings = VoxStrings.of(state.settings.uiLocale);
        final isZh = state.settings.uiLocale.startsWith('zh');
        final isLiveHere = state.activeLiveSessionId == session.id;
        final isRecording =
            isLiveHere && session.status == SessionStatus.recording;
        final isPaused = isLiveHere && session.status == SessionStatus.paused;
        final turns = state.turnsForSession(session.id);
        final folder = state.projectById(session.projectId);
        final template = state.templateById(session.templateId);
        final dateLabel = DateFormat(
          isZh ? 'M月d日 · HH:mm' : 'MMM d · h:mm a',
        ).format(session.createdAt);

        return Container(
          color: colors.paper,
          child: Stack(
            children: [
              Column(
                children: [
                  _NotepadTopBar(
                    showBackButton: widget.showBackButton,
                    onBack: () {
                      _flushPendingEdits(session.id);
                      widget.onBack?.call();
                    },
                    tab: _tab,
                    onTabChanged: (t) => setState(() {
                      _tab = t;
                      if (_layoutMode == VbLiveLayoutMode.transcript ||
                          _layoutMode == VbLiveLayoutMode.tasks) {
                        _layoutMode = VbLiveLayoutMode.notes;
                      }
                    }),
                    layoutMode: _layoutMode,
                    onLayoutChanged: (m) => setState(() => _layoutMode = m),
                    hasEnhanced: session.summary != null,
                    strings: strings,
                    isZh: isZh,
                    onCopyMarkdown: () {
                      _flushPendingEdits(session.id);
                      final md = state.buildShareMarkdown(session.id);
                      Clipboard.setData(ClipboardData(text: md));
                      VbToast.show(context, strings.gCopied, tone: VbTone.success);
                    },
                    onPickTemplate: () => _showTemplatePicker(session),
                    onPickFolder: () => _showFolderPicker(session),
                    onManageTopics: () => WorkspaceTopicModal.show(
                      context,
                      state,
                      sessionId: session.id,
                    ),
                    onManageSpeakers: () => WorkspaceSpeakersModal.show(
                      context,
                      state,
                      session,
                    ),
                    onOpenExportShare: () => WorkspaceExportShareModal.show(
                      context,
                      state,
                      session,
                    ),
                    onEditSummarySections: session.summary != null
                        ? () => WorkspaceSummarySectionModal.show(
                              context,
                              state,
                              session,
                            )
                        : null,
                    onTogglePrivate: () =>
                        state.toggleSessionPrivateOnly(session.id),
                    onOpenDiagnostics: () => WorkspaceDiagnosticsSheet.show(
                      context,
                      state,
                      sessionId: session.id,
                    ),
                    isPrivateOnly: session.privateAiOnly,
                    onDelete: () async {
                      final deletedId = session.id;
                      final deletedTitle = session.title.trim().isEmpty
                          ? strings.gUntitledNote
                          : session.title.trim();
                      final onRestored = widget.onRestored;
                      await state.deleteSessionToTrash(deletedId);
                      widget.onDeleted?.call();
                      if (!context.mounted) return;
                      VbToast.show(
                        context,
                        isZh
                            ? '已将“$deletedTitle”移至回收站'
                            : 'Moved "$deletedTitle" to Trash',
                        tone: VbTone.neutral,
                        actionLabel: isZh ? '撤销' : 'Undo',
                        onAction: () {
                          state.restoreSession(deletedId);
                          onRestored?.call(deletedId);
                        },
                      );
                    },
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: _layoutMode == VbLiveLayoutMode.split
                              ? 1060
                              : 760,
                        ),
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(28, 20, 28, 132),
                          children: [
                            TextField(
                              controller: _titleController,
                              onChanged: _onTitleChanged,
                              maxLines: null,
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                                letterSpacing: -0.6,
                                color: colors.ink,
                              ),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                contentPadding: EdgeInsets.zero,
                                hintText: strings.gUntitledNote,
                                hintStyle: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  color: colors.inkMuted.withAlpha(140),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 10,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _MetaPill(
                                  icon: Icons.schedule_rounded,
                                  label: dateLabel,
                                ),
                                if (folder != null)
                                  _MetaPill(
                                    icon: Icons.folder_outlined,
                                    label: folder.name,
                                    onTap: () => _showFolderPicker(session),
                                  ),
                                _MetaPill(
                                  icon: Icons.auto_awesome_mosaic_outlined,
                                  label: template.name,
                                  onTap: () => _showTemplatePicker(session),
                                ),
                                _MetaPill(
                                  icon: Icons.record_voice_over_outlined,
                                  label: isZh
                                      ? '发言人 (${session.speakers.length})'
                                      : 'Speakers (${session.speakers.length})',
                                  onTap: () => WorkspaceSpeakersModal.show(
                                    context,
                                    state,
                                    session,
                                  ),
                                ),
                                _MetaPill(
                                  icon: Icons.ios_share_rounded,
                                  label: isZh ? '导出/分享' : 'Export',
                                  onTap: () => WorkspaceExportShareModal.show(
                                    context,
                                    state,
                                    session,
                                  ),
                                ),
                                if (session.privateAiOnly)
                                  _MetaPill(
                                    icon: Icons.lock_outline_rounded,
                                    label: strings.gPrivateNote,
                                    highlight: true,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                VbMemoryModeSelector(
                                  value: session.memoryMode,
                                  compact: true,
                                  isChinese: isZh,
                                  onChanged: (mode) =>
                                      state.updateSessionMemoryMode(
                                    session.id,
                                    mode,
                                  ),
                                ),
                                VbLiveLayoutTabs(
                                  active: _layoutMode,
                                  isChinese: isZh,
                                  transcriptCount: turns.length,
                                  taskCount: state
                                      .actionItemsForSession(session.id)
                                      .length,
                                  onChanged: (m) =>
                                      setState(() => _layoutMode = m),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            _SessionTopicsAndMarkersStrip(
                              state: state,
                              session: session,
                              isZh: isZh,
                              extractingKeywords: _extractingKeywords,
                              markerController: _quickMarkerController,
                              onManageTopics: () => WorkspaceTopicModal.show(
                                context,
                                state,
                                sessionId: session.id,
                              ),
                              onExtractKeywords: () async {
                                setState(() => _extractingKeywords = true);
                                try {
                                  await state
                                      .extractSessionKeywords(session.id);
                                } finally {
                                  if (mounted) {
                                    setState(() => _extractingKeywords = false);
                                  }
                                }
                              },
                            ),
                            if (isLiveHere) ...[
                              const SizedBox(height: 16),
                              _LiveCaptionStrip(
                                state: state,
                                isRecording: isRecording,
                                isPaused: isPaused,
                                latestTurn:
                                    turns.isNotEmpty ? turns.last : null,
                                turnCount: turns.length,
                                isZh: isZh,
                                onOpenTranscript: () =>
                                    WorkspaceTranscriptSheet.show(
                                  context,
                                  state,
                                  session.id,
                                ),
                                onOpenDiagnostics: () =>
                                    WorkspaceDiagnosticsSheet.show(
                                  context,
                                  state,
                                  sessionId: session.id,
                                ),
                              ),
                            ] else if (session.audioFilePath != null &&
                                session.audioFilePath!.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              WorkspaceSessionAudioStrip(
                                state: state,
                                session: session,
                                isZh: isZh,
                                onOpenDiagnostics: () =>
                                    WorkspaceDiagnosticsSheet.show(
                                  context,
                                  state,
                                  sessionId: session.id,
                                  initialTab: DiagnosticsTab.audio,
                                ),
                              ),
                            ],
                            const SizedBox(height: 20),
                            if (_layoutMode == VbLiveLayoutMode.transcript)
                              _InlineTranscriptPane(
                                state: state,
                                session: session,
                                turns: turns,
                                isZh: isZh,
                                onOpenSpeakers: () =>
                                    WorkspaceSpeakersModal.show(
                                  context,
                                  state,
                                  session,
                                ),
                              )
                            else if (_layoutMode == VbLiveLayoutMode.tasks)
                              _InlineTasksPane(
                                state: state,
                                session: session,
                                isZh: isZh,
                                controller: _quickTaskController,
                              )
                            else if (_layoutMode == VbLiveLayoutMode.split)
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final notesWidget =
                                      _tab == _NoteSurfaceTab.myNotes
                                          ? _buildNotesEditor(colors, strings)
                                          : _EnhancedNotesBody(
                                              state: state,
                                              session: session,
                                              strings: strings,
                                              isZh: isZh,
                                              enhancing: _enhancing,
                                              onEnhance: () =>
                                                  _handleEnhance(session),
                                              onPickTemplate: () =>
                                                  _showTemplatePicker(session),
                                              onEditSections: () =>
                                                  WorkspaceSummarySectionModal
                                                      .show(
                                                context,
                                                state,
                                                session,
                                              ),
                                              onOpenExport: () =>
                                                  WorkspaceExportShareModal
                                                      .show(
                                                context,
                                                state,
                                                session,
                                              ),
                                              onCopyMarkdown: () {
                                                _flushPendingEdits(session.id);
                                                final md =
                                                    state.buildShareMarkdown(
                                                  session.id,
                                                );
                                                Clipboard.setData(
                                                  ClipboardData(text: md),
                                                );
                                                VbToast.show(
                                                  context,
                                                  strings.gCopied,
                                                  tone: VbTone.success,
                                                );
                                              },
                                            );
                                  final transcriptWidget =
                                      _InlineTranscriptPane(
                                    state: state,
                                    session: session,
                                    turns: turns,
                                    isZh: isZh,
                                    onOpenSpeakers: () =>
                                        WorkspaceSpeakersModal.show(
                                      context,
                                      state,
                                      session,
                                    ),
                                  );
                                  if (constraints.maxWidth < 680) {
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        notesWidget,
                                        const SizedBox(height: 20),
                                        Divider(color: colors.border),
                                        const SizedBox(height: 16),
                                        transcriptWidget,
                                      ],
                                    );
                                  }
                                  return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(flex: 6, child: notesWidget),
                                      const SizedBox(width: 24),
                                      Expanded(
                                        flex: 5,
                                        child: Container(
                                          padding: const EdgeInsets.only(
                                            left: 20,
                                          ),
                                          decoration: BoxDecoration(
                                            border: Border(
                                              left: BorderSide(
                                                color: colors.border,
                                              ),
                                            ),
                                          ),
                                          child: transcriptWidget,
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              )
                            else if (_tab == _NoteSurfaceTab.myNotes)
                              _buildNotesEditor(colors, strings)
                            else
                              _EnhancedNotesBody(
                                state: state,
                                session: session,
                                strings: strings,
                                isZh: isZh,
                                enhancing: _enhancing,
                                onEnhance: () => _handleEnhance(session),
                                onPickTemplate: () =>
                                    _showTemplatePicker(session),
                                onEditSections: () =>
                                    WorkspaceSummarySectionModal.show(
                                  context,
                                  state,
                                  session,
                                ),
                                onOpenExport: () =>
                                    WorkspaceExportShareModal.show(
                                  context,
                                  state,
                                  session,
                                ),
                                onCopyMarkdown: () {
                                  _flushPendingEdits(session.id);
                                  final md =
                                      state.buildShareMarkdown(session.id);
                                  Clipboard.setData(ClipboardData(text: md));
                                  VbToast.show(
                                    context,
                                    strings.gCopied,
                                    tone: VbTone.success,
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 20,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: _FloatingActionPill(
                      isLiveHere: isLiveHere,
                      isRecording: isRecording,
                      isPaused: isPaused,
                      enhancing: _enhancing,
                      hasEnhanced: session.summary != null,
                      turnCount: turns.length,
                      strings: strings,
                      isZh: isZh,
                      onRecord: () => _handleStartRecording(session),
                      onPauseResume: () => state.pauseOrResumeLiveSession(),
                      onStop: () => _handleStopAndEnhance(session),
                      onTranscript: () => WorkspaceTranscriptSheet.show(
                        context,
                        state,
                        session.id,
                      ),
                      onEnhance: () => _handleEnhance(session),
                      onAsk: () => WorkspaceAskSheet.show(
                        context,
                        state,
                        sessionId: session.id,
                        folderId: session.projectId,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
  Widget _buildNotesEditor(VoxbarColors colors, VoxStrings strings) {
    return TextField(
      controller: _notesController,
      onChanged: _onNotesChanged,
      minLines: 14,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      style: TextStyle(
        fontSize: 15.5,
        height: 1.7,
        color: colors.ink,
      ),
      decoration: InputDecoration(
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
        contentPadding: EdgeInsets.zero,
        hintText: strings.gMyNotesPlaceholder,
        hintStyle: TextStyle(
          fontSize: 15.5,
          height: 1.7,
          color: colors.inkMuted.withAlpha(160),
        ),
      ),
    );
  }
}

class _NotepadTopBar extends StatelessWidget {
  const _NotepadTopBar({
    required this.showBackButton,
    required this.onBack,
    required this.tab,
    required this.onTabChanged,
    required this.layoutMode,
    required this.onLayoutChanged,
    required this.hasEnhanced,
    required this.strings,
    required this.isZh,
    required this.onCopyMarkdown,
    required this.onPickTemplate,
    required this.onPickFolder,
    required this.onManageTopics,
    required this.onManageSpeakers,
    required this.onOpenExportShare,
    required this.onEditSummarySections,
    required this.onTogglePrivate,
    required this.onOpenDiagnostics,
    required this.isPrivateOnly,
    required this.onDelete,
  });

  final bool showBackButton;
  final VoidCallback onBack;
  final _NoteSurfaceTab tab;
  final ValueChanged<_NoteSurfaceTab> onTabChanged;
  final VbLiveLayoutMode layoutMode;
  final ValueChanged<VbLiveLayoutMode> onLayoutChanged;
  final bool hasEnhanced;
  final VoxStrings strings;
  final bool isZh;
  final VoidCallback onCopyMarkdown;
  final VoidCallback onPickTemplate;
  final VoidCallback onPickFolder;
  final VoidCallback onManageTopics;
  final VoidCallback onManageSpeakers;
  final VoidCallback onOpenExportShare;
  final VoidCallback? onEditSummarySections;
  final VoidCallback onTogglePrivate;
  final VoidCallback onOpenDiagnostics;
  final bool isPrivateOnly;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: colors.paper,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          if (showBackButton)
            VbIconButton(
              icon: Icons.arrow_back_ios_new_rounded,
              iconSize: 16,
              tooltip: strings.isChinese ? '返回' : 'Back',
              onPressed: onBack,
            )
          else
            const SizedBox(width: 8),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: colors.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SurfaceSegment(
                        label: strings.gMyNotes,
                        selected: tab == _NoteSurfaceTab.myNotes,
                        onTap: () => onTabChanged(_NoteSurfaceTab.myNotes),
                      ),
                      _SurfaceSegment(
                        label: strings.gEnhanced,
                        selected: tab == _NoteSurfaceTab.enhanced,
                        showDot: hasEnhanced,
                        onTap: () => onTabChanged(_NoteSurfaceTab.enhanced),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          VbMenuButton<String>(
            tooltip: strings.isChinese ? '更多操作' : 'More actions',
            icon: Icons.more_horiz_rounded,
            onSelected: (value) {
              switch (value) {
                case 'copy':
                  onCopyMarkdown();
                case 'export':
                  onOpenExportShare();
                case 'topics':
                  onManageTopics();
                case 'speakers':
                  onManageSpeakers();
                case 'edit_sections':
                  onEditSummarySections?.call();
                case 'template':
                  onPickTemplate();
                case 'folder':
                  onPickFolder();
                case 'private':
                  onTogglePrivate();
                case 'diagnostics':
                  onOpenDiagnostics();
                case 'delete':
                  onDelete();
              }
            },
            items: [
              VbMenuItem(
                value: 'copy',
                label: strings.gCopyMarkdown,
                icon: Icons.content_copy_rounded,
              ),
              VbMenuItem(
                value: 'export',
                label: isZh ? '导出与分享…' : 'Export & Share…',
                icon: Icons.ios_share_rounded,
              ),
              VbMenuItem(
                value: 'topics',
                label: isZh ? '管理主题标签' : 'Manage Topics',
                icon: Icons.tag_rounded,
              ),
              VbMenuItem(
                value: 'speakers',
                label: isZh ? '发言人与声道' : 'Speakers & Exclusion',
                icon: Icons.record_voice_over_outlined,
              ),
              if (onEditSummarySections != null)
                VbMenuItem(
                  value: 'edit_sections',
                  label: isZh ? '编辑 / 重生成纪要分段' : 'Edit / Regenerate Sections',
                  icon: Icons.tune_rounded,
                ),
              VbMenuItem(
                value: 'template',
                label: strings.gTemplate,
                icon: Icons.auto_fix_high_outlined,
              ),
              VbMenuItem(
                value: 'folder',
                label: strings.gFolder,
                icon: Icons.folder_outlined,
              ),
              VbMenuItem(
                value: 'private',
                label: isPrivateOnly
                    ? '✓ ${strings.gPrivateNote}'
                    : strings.gPrivateNote,
                icon: Icons.lock_outline_rounded,
              ),
              VbMenuItem(
                value: 'diagnostics',
                label: strings.isChinese
                    ? '调试与录音检查'
                    : 'Debug & Audio Inspector',
                icon: Icons.bug_report_outlined,
                dividerBefore: true,
              ),
              VbMenuItem(
                value: 'delete',
                label: strings.gDeleteNote,
                icon: Icons.delete_outline_rounded,
                destructive: true,
                dividerBefore: true,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SurfaceSegment extends StatelessWidget {
  const _SurfaceSegment({
    required this.label,
    required this.selected,
    required this.onTap,
    this.showDot = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? colors.paper : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: colors.cardShadow,
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? colors.ink : colors.inkSecondary,
              ),
            ),
            if (showDot && !selected) ...[
              const SizedBox(width: 5),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: colors.olive,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({
    required this.icon,
    required this.label,
    this.onTap,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 13.5,
          color: highlight ? colors.olive : colors.inkMuted,
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: highlight ? FontWeight.w600 : FontWeight.w400,
            color: highlight ? colors.olive : colors.inkMuted,
          ),
        ),
      ],
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: content,
      ),
    );
  }
}

/// Real-time live captions strip scoped solely to [AppState.livePartialNotifier]
/// and [AppState.liveAudioLevelsNotifier].
class _LiveCaptionStrip extends StatelessWidget {
  const _LiveCaptionStrip({
    required this.state,
    required this.isRecording,
    required this.isPaused,
    required this.latestTurn,
    required this.turnCount,
    required this.isZh,
    required this.onOpenTranscript,
    required this.onOpenDiagnostics,
  });

  final AppState state;
  final bool isRecording;
  final bool isPaused;
  final TranscriptTurn? latestTurn;
  final int turnCount;
  final bool isZh;
  final VoidCallback onOpenTranscript;
  final VoidCallback onOpenDiagnostics;

  static String _formatElapsed(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = safe ~/ 3600;
    final minutes = (safe % 3600) ~/ 60;
    final seconds = safe % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
    }
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final needsSetup = state.liveAsrNeedsSetup;

    return ValueListenableBuilder<LivePartialTranscript?>(
      valueListenable: state.livePartialNotifier,
      builder: (context, partial, _) {
        final interimText = partial?.text.trim() ?? '';
        final displayText = interimText.isNotEmpty
            ? interimText
            : (latestTurn?.text.trim() ?? '');
        final isInterim = interimText.isNotEmpty &&
            (partial?.isInterimResult ?? false);

        return InkWell(
          onTap: onOpenTranscript,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: colors.canvas,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isRecording ? colors.oliveBorder : colors.border,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ValueListenableBuilder<AudioLevelsSnapshot>(
                      valueListenable: state.liveAudioLevelsNotifier,
                      builder: (context, levels, _) {
                        return _AcousticBars(
                          level: isRecording ? levels.combined : 0.0,
                          color: isRecording ? colors.olive : colors.inkMuted,
                        );
                      },
                    ),
                    Text(
                      isPaused
                          ? (isZh ? '录音已暂停' : 'Paused')
                          : (isZh ? '实时转写中' : 'Live transcript'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isRecording ? colors.olive : colors.inkSecondary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: colors.paper.withAlpha(210),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: colors.border),
                      ),
                      child: Text(
                        _formatElapsed(
                          state.activeLiveSession?.durationSeconds ?? 0,
                        ),
                        style: VoxbarTypography.mono(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: colors.inkSecondary,
                        ),
                      ),
                    ),
                    if (needsSetup)
                      VbButton(
                        label: isZh ? '配置语音模型' : 'Setup Speech',
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.xs,
                        onPressed: () => ModelSetupSheet.show(
                          context,
                          state,
                          focus: ModelSetupFocus.stt,
                        ),
                      )
                    else if (turnCount > 0)
                      Text(
                        isZh ? '查看全部 ($turnCount)' : 'View all ($turnCount)',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: colors.inkMuted,
                        ),
                      ),
                    VbButton(
                      label: isZh ? '实时诊断' : 'Trace',
                      icon: Icons.bug_report_outlined,
                      variant: VbButtonVariant.ghost,
                      size: VbButtonSize.xs,
                      onPressed: onOpenDiagnostics,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  displayText.isNotEmpty
                      ? displayText
                      : (needsSetup
                          ? (isZh
                              ? '未配置本地 Whisper 或云端 STT：音频正常采集，配置后立即显示实时文字。'
                              : 'Audio is capturing. Configure on-device Whisper or Cloud STT to see live text as you speak.')
                          : (isZh
                              ? '正在聆听，说话时文字将实时出现在这里…'
                              : 'Listening… words appear here live as you speak.')),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    fontStyle: isInterim ? FontStyle.italic : FontStyle.normal,
                    color: displayText.isNotEmpty
                        ? colors.ink
                        : colors.inkMuted,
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

class _AcousticBars extends StatelessWidget {
  const _AcousticBars({required this.level, required this.color});

  final double level;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final v = level.clamp(0.0, 1.0);
    final heights = [
      4.0 + v * 7.0,
      5.0 + v * 11.0,
      4.0 + v * 9.0,
      4.0 + v * 6.0,
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final h in heights)
          AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            width: 2.5,
            height: h,
            margin: const EdgeInsets.only(right: 2),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }
}

class _EnhancedNotesBody extends StatelessWidget {
  const _EnhancedNotesBody({
    required this.state,
    required this.session,
    required this.strings,
    required this.isZh,
    required this.enhancing,
    required this.onEnhance,
    required this.onPickTemplate,
    required this.onEditSections,
    required this.onOpenExport,
    required this.onCopyMarkdown,
  });

  final AppState state;
  final SessionRecord session;
  final VoxStrings strings;
  final bool isZh;
  final bool enhancing;
  final VoidCallback onEnhance;
  final VoidCallback onPickTemplate;
  final VoidCallback onEditSections;
  final VoidCallback onOpenExport;
  final VoidCallback onCopyMarkdown;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final summary = session.summary;
    final tasks = state.actionItemsForSession(session.id);

    if (summary == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VbSummaryLengthControl(
              value: session.summaryLength,
              isChinese: isZh,
              busy: enhancing,
              onChanged: (v) => state.selectOrGenerateSummaryVariant(
                session.id,
                summaryLength: v,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              strings.gEnhancedEmptyTitle,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: colors.ink,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              strings.gEnhancedEmptyBody,
              style: TextStyle(
                fontSize: 14.5,
                height: 1.6,
                color: colors.inkSecondary,
              ),
            ),
            const SizedBox(height: 18),
            VbButton(
              label: enhancing ? strings.gEnhancing : strings.gEnhanceNotes,
              icon: Icons.auto_awesome_rounded,
              variant: VbButtonVariant.primary,
              loading: enhancing,
              onPressed: enhancing ? null : onEnhance,
            ),
          ],
        ),
      );
    }

    final completedTasks =
        tasks.where((t) => t.status == ActionItemStatus.done).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            VbSummaryLengthControl(
              value: session.summaryLength,
              isChinese: isZh,
              busy: enhancing,
              onChanged: (v) => state.selectOrGenerateSummaryVariant(
                session.id,
                summaryLength: v,
              ),
            ),
            VbButton(
              label: isZh ? '编辑/重生成分段' : 'Edit Sections',
              icon: Icons.tune_rounded,
              variant: VbButtonVariant.outline,
              size: VbButtonSize.sm,
              onPressed: onEditSections,
            ),
            VbButton(
              label: isZh ? '导出/分享' : 'Export',
              icon: Icons.ios_share_rounded,
              variant: VbButtonVariant.outline,
              size: VbButtonSize.sm,
              onPressed: onOpenExport,
            ),
            VbButton(
              label: isZh ? '复制纪要' : 'Copy summary',
              icon: Icons.content_copy_rounded,
              variant: VbButtonVariant.outline,
              size: VbButtonSize.sm,
              onPressed: onCopyMarkdown,
            ),
            VbButton(
              label: isZh ? '更换模板' : 'Template',
              icon: Icons.auto_fix_high_outlined,
              variant: VbButtonVariant.outline,
              size: VbButtonSize.sm,
              onPressed: onPickTemplate,
            ),
            if (tasks.isNotEmpty)
              VbStatusBadge(
                label: isZh
                    ? '待办 $completedTasks/${tasks.length}'
                    : '$completedTasks/${tasks.length} tasks done',
                tone: VbTone.accent,
                compact: true,
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (summary.overview.trim().isNotEmpty) ...[
          SelectableText(
            summary.overview,
            style: TextStyle(
              fontSize: 15.5,
              height: 1.7,
              color: colors.ink,
            ),
          ),
          const SizedBox(height: 22),
        ],
        if (summary.takeaways.isNotEmpty) ...[
          _DocHeading(strings.gKeyTakeaways),
          const SizedBox(height: 10),
          for (final item in summary.takeaways)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 10),
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: colors.olive,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      item,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.6,
                        color: colors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 18),
        ],
        if (summary.decisions.isNotEmpty) ...[
          _DocHeading(strings.gDecisions),
          const SizedBox(height: 10),
          for (final d in summary.decisions)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3, right: 8),
                    child: Icon(
                      Icons.check_rounded,
                      size: 16,
                      color: colors.decisionGreen,
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      d,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.6,
                        color: colors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 18),
        ],
        if (tasks.isNotEmpty) ...[
          _DocHeading(strings.gActionItems),
          const SizedBox(height: 8),
          for (final task in tasks)
            InkWell(
              onTap: () => state.toggleActionItemDone(task),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      task.status == ActionItemStatus.done
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded,
                      size: 19,
                      color: task.status == ActionItemStatus.done
                          ? colors.olive
                          : colors.inkMuted,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            task.title,
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.45,
                              decoration: task.status == ActionItemStatus.done
                                  ? TextDecoration.lineThrough
                                  : null,
                              color: task.status == ActionItemStatus.done
                                  ? colors.inkMuted
                                  : colors.ink,
                            ),
                          ),
                          if (task.owner.trim().isNotEmpty)
                            Text(
                              task.owner,
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.inkMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _DocHeading extends StatelessWidget {
  const _DocHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.7,
        color: colors.inkMuted,
      ),
    );
  }
}

class _FloatingActionPill extends StatelessWidget {
  const _FloatingActionPill({
    required this.isLiveHere,
    required this.isRecording,
    required this.isPaused,
    required this.enhancing,
    required this.hasEnhanced,
    required this.turnCount,
    required this.strings,
    required this.isZh,
    required this.onRecord,
    required this.onPauseResume,
    required this.onStop,
    required this.onTranscript,
    required this.onEnhance,
    required this.onAsk,
  });

  final bool isLiveHere;
  final bool isRecording;
  final bool isPaused;
  final bool enhancing;
  final bool hasEnhanced;
  final int turnCount;
  final VoxStrings strings;
  final bool isZh;
  final VoidCallback onRecord;
  final VoidCallback onPauseResume;
  final VoidCallback onStop;
  final VoidCallback onTranscript;
  final VoidCallback onEnhance;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: colors.pillSurface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.border),
        boxShadow: [
          BoxShadow(
            color: colors.cardShadow,
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLiveHere) ...[
              _PillButton(
                icon: isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                label: isPaused
                    ? (isZh ? '继续' : 'Resume')
                    : (isZh ? '暂停' : 'Pause'),
                onTap: onPauseResume,
              ),
              const SizedBox(width: 4),
              _PillButton(
                icon: Icons.stop_rounded,
                label: isZh ? '结束' : 'Stop',
                filledColor: colors.liveRed,
                foregroundColor: Colors.white,
                onTap: onStop,
              ),
            ] else
              _PillButton(
                icon: Icons.mic_rounded,
                label: isZh ? '录音' : 'Record',
                filledColor: colors.olive,
                foregroundColor: Colors.white,
                onTap: onRecord,
              ),
            const SizedBox(width: 4),
            _PillButton(
              icon: Icons.subject_rounded,
              label: turnCount > 0
                  ? '${strings.gTranscript} ($turnCount)'
                  : strings.gTranscript,
              onTap: onTranscript,
            ),
            const SizedBox(width: 4),
            _PillButton(
              icon: Icons.auto_awesome_rounded,
              label: enhancing
                  ? strings.gEnhancing
                  : (hasEnhanced ? strings.gReEnhance : strings.gEnhanceNotes),
              accentText: true,
              onTap: enhancing ? null : onEnhance,
            ),
            const SizedBox(width: 4),
            _PillButton(
              icon: Icons.chat_bubble_outline_rounded,
              label: isZh ? '提问' : 'Ask',
              onTap: onAsk,
            ),
          ],
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.filledColor,
    this.foregroundColor,
    this.accentText = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? filledColor;
  final Color? foregroundColor;
  final bool accentText;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final fg = foregroundColor ?? (accentText ? colors.olive : colors.ink);
    return Material(
      color: filledColor ?? Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SessionTopicsAndMarkersStrip extends StatelessWidget {
  const _SessionTopicsAndMarkersStrip({
    required this.state,
    required this.session,
    required this.isZh,
    required this.extractingKeywords,
    required this.markerController,
    required this.onManageTopics,
    required this.onExtractKeywords,
  });

  final AppState state;
  final SessionRecord session;
  final bool isZh;
  final bool extractingKeywords;
  final TextEditingController markerController;
  final VoidCallback onManageTopics;
  final VoidCallback onExtractKeywords;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final assignedTopics = state.topics
        .where((t) => session.topics.contains(t.id))
        .toList();
    final keywords = (state.keywordsBySession[session.id] ?? const [])
        .where((k) => !k.dismissed && k.topicId == null)
        .take(6)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final topic in assignedTopics)
              VbTopicChip(
                label: topic.name,
                colorHex: topic.colorHex,
                selected: true,
                onTap: () => state.toggleSessionTopic(session.id, topic.id),
              ),
            _MetaPill(
              icon: Icons.tag_rounded,
              label: isZh ? '+ 主题' : '+ Topic',
              onTap: onManageTopics,
            ),
            _MetaPill(
              icon: Icons.auto_awesome_outlined,
              label: extractingKeywords
                  ? (isZh ? '提取中…' : 'Extracting…')
                  : (isZh ? '提取关键词' : 'Extract keywords'),
              onTap: extractingKeywords ? null : onExtractKeywords,
            ),
            _MetaPill(
              icon: Icons.bookmark_add_outlined,
              label: isZh ? '+ 标记时刻' : '+ Marker',
              onTap: () async {
                markerController.clear();
                final label = await VbModal.show<String>(
                  context,
                  maxWidth: 420,
                  builder: (ctx) => VbModalFrame(
                    title: isZh ? '添加时间标记' : 'Add Timeline Marker',
                    icon: Icons.bookmark_add_outlined,
                    body: VbInput(
                      controller: markerController,
                      hint: isZh
                          ? '例如：确认上线时间 / 关键风险'
                          : 'e.g. Launch date agreed / Key risk',
                      autofocus: true,
                      onSubmitted: (_) => Navigator.of(ctx)
                          .pop(markerController.text.trim()),
                    ),
                    actions: [
                      VbButton(
                        label: isZh ? '取消' : 'Cancel',
                        variant: VbButtonVariant.ghost,
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                      VbButton(
                        label: isZh ? '添加' : 'Add Marker',
                        variant: VbButtonVariant.primary,
                        onPressed: () => Navigator.of(ctx)
                            .pop(markerController.text.trim()),
                      ),
                    ],
                  ),
                );
                if (label != null && label.isNotEmpty) {
                  await state.addSessionMarker(session.id, label: label);
                }
              },
            ),
          ],
        ),
        if (keywords.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                isZh ? '建议关键词：' : 'Suggested:',
                style: TextStyle(fontSize: 11.5, color: colors.inkMuted),
              ),
              for (final kw in keywords)
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => state.convertSessionKeywordToTopic(
                    session.id,
                    kw.id,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colors.elevated,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.add_rounded,
                          size: 12,
                          color: colors.olive,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          kw.keyword,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (session.markers.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final mk in session.markers)
                VbStatusBadge(
                  label:
                      '${_formatSeconds(mk.offsetSeconds)} · ${mk.label}',
                  icon: Icons.bookmark_rounded,
                  tone: VbTone.info,
                  compact: true,
                ),
            ],
          ),
        ],
      ],
    );
  }

  static String _formatSeconds(int total) {
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

class _InlineTranscriptPane extends StatelessWidget {
  const _InlineTranscriptPane({
    required this.state,
    required this.session,
    required this.turns,
    required this.isZh,
    required this.onOpenSpeakers,
  });

  final AppState state;
  final SessionRecord session;
  final List<TranscriptTurn> turns;
  final bool isZh;
  final VoidCallback onOpenSpeakers;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              isZh
                  ? '实时转写 (${turns.length})'
                  : 'Transcript (${turns.length})',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: colors.ink,
              ),
            ),
            const Spacer(),
            VbButton(
              label: isZh ? '管理发言人' : 'Speakers',
              icon: Icons.record_voice_over_outlined,
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.xs,
              onPressed: onOpenSpeakers,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (turns.isEmpty)
          VbEmptyState(
            icon: Icons.graphic_eq_rounded,
            title: isZh ? '暂无转写文本' : 'No transcript turns yet',
            subtitle: isZh
                ? '点击下方录音按钮开始实时转写，发言将按时间顺序出现在这里。'
                : 'Start recording below to capture live speech turns here.',
          )
        else
          for (final turn in turns)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: turn.isExcluded
                      ? colors.elevated.withAlpha(140)
                      : colors.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          turn.speakerName,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: turn.isExcluded
                                ? colors.inkMuted
                                : colors.olive,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _SessionTopicsAndMarkersStrip._formatSeconds(
                            turn.startSeconds.round(),
                          ),
                          style: VoxbarTypography.mono(
                            fontSize: 11,
                            color: colors.inkMuted,
                          ),
                        ),
                        if (turn.isExcluded) ...[
                          const SizedBox(width: 6),
                          VbStatusBadge(
                            label: isZh ? '已排除AI' : 'Excluded',
                            tone: VbTone.warning,
                            compact: true,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      turn.text,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: turn.isExcluded
                            ? colors.inkMuted
                            : colors.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

class _InlineTasksPane extends StatelessWidget {
  const _InlineTasksPane({
    required this.state,
    required this.session,
    required this.isZh,
    required this.controller,
  });

  final AppState state;
  final SessionRecord session;
  final bool isZh;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final tasks = state.actionItemsForSession(session.id);

    Future<void> submit() async {
      final text = controller.text.trim();
      if (text.isEmpty) return;
      controller.clear();
      await state.addActionItem(
        sessionId: session.id,
        projectId: session.projectId,
        kind: ActionItemKind.task,
        title: text,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: VbInput(
                controller: controller,
                hint: isZh ? '快速添加此笔记的待办事项…' : 'Add a task for this session…',
                onSubmitted: (_) => submit(),
              ),
            ),
            const SizedBox(width: 8),
            VbButton(
              label: isZh ? '添加' : 'Add',
              icon: Icons.add_rounded,
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: submit,
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (tasks.isEmpty)
          VbEmptyState(
            icon: Icons.check_circle_outline_rounded,
            title: isZh ? '暂无关联待办' : 'No action items yet',
            subtitle: isZh
                ? '可以在上方手动添加，或运行 AI 增强自动提取待办。'
                : 'Add tasks above or enhance the session to extract follow-ups.',
          )
        else
          for (final task in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => state.toggleActionItemDone(task),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        task.status == ActionItemStatus.done
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                        size: 18,
                        color: task.status == ActionItemStatus.done
                            ? colors.olive
                            : colors.inkMuted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          task.title,
                          style: TextStyle(
                            fontSize: 14,
                            decoration: task.status == ActionItemStatus.done
                                ? TextDecoration.lineThrough
                                : null,
                            color: task.status == ActionItemStatus.done
                                ? colors.inkMuted
                                : colors.ink,
                          ),
                        ),
                      ),
                      if (task.owner.trim().isNotEmpty)
                        VbStatusBadge(
                          label: task.owner,
                          tone: VbTone.neutral,
                          compact: true,
                        ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
