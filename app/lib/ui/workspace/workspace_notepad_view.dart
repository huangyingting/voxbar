import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/audio_capture_service.dart';
import '../../services/device_kind.dart';
import '../../services/live_transcription_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../notes/note_outputs.dart';
import '../components/vb_native.dart';
import '../foundation/state_selector.dart';
import '../widgets/model_setup_sheet.dart';
import 'cloud_ai.dart';
import 'workspace_ask_sheet.dart';
import 'workspace_diagnostics_sheet.dart';
import 'workspace_session_modals.dart';
import 'workspace_transcript_sheet.dart';
import '../../l10n/ui_text.dart';

enum _NoteSurfaceTab { myNotes, enhanced }

/// The four views of a note, shown as one tab bar.
enum _NoteView { myNotes, enhanced, transcript, tasks }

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
  bool _catchUpOpen = false;
  String? _catchUpError;

  @override
  void initState() {
    super.initState();
    _syncControllersFromSession(forceTabReset: true);
  }

  @override
  void didUpdateWidget(covariant WorkspaceNotepadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId) {
      unawaited(_flushPendingEdits(oldWidget.sessionId));
      _syncControllersFromSession(forceTabReset: true);
    }
  }

  @override
  void dispose() {
    // Typed in the last moment before leaving: save it.
    unawaited(_flushPendingEdits(widget.sessionId));
    _titleController.dispose();
    _notesController.dispose();
    _quickTaskController.dispose();
    _quickMarkerController.dispose();
    super.dispose();
  }

  Future<void> _flushPendingEdits(String sessionId) async {
    final saves = <Future<void>>[];
    if (_titleDebounce?.isActive ?? false) {
      _titleDebounce?.cancel();
      saves.add(
        widget.state.meetings.updateSessionTitle(
          sessionId,
          _titleController.text,
        ),
      );
    }
    if (_notesDebounce?.isActive ?? false) {
      _notesDebounce?.cancel();
      saves.add(
        widget.state.meetings.updateSessionLiveNotes(
          sessionId,
          _notesController.text,
        ),
      );
    }
    await Future.wait(saves);
  }

  void _syncControllersFromSession({bool forceTabReset = false}) {
    final session = widget.state.meetings.getSessionById(widget.sessionId);
    if (session == null) return;
    if (_boundSessionId != session.id) {
      _boundSessionId = session.id;
      _titleController.text = session.title;
      _notesController.text = session.liveNotes;
      if (forceTabReset) {
        final isLiveHere =
            widget.state.recording.activeLiveSessionId == session.id;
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
      widget.state.meetings.updateSessionTitle(id, value);
    });
  }

  void _onNotesChanged(String value) {
    _notesDebounce?.cancel();
    final id = widget.sessionId;
    _notesDebounce = Timer(const Duration(milliseconds: 450), () {
      widget.state.meetings.updateSessionLiveNotes(id, value);
    });
  }

  Future<void> _handleCatchUp(SessionRecord session) async {
    final provider = await CloudAi.ensure(
      context,
      widget.state,
      feature: CloudAiFeature.catchUp,
      sessionId: session.id,
    );
    if (provider == null || !mounted) return;
    setState(() {
      _catchUpOpen = true;
      _catchUpError = null;
    });
    try {
      final recap = await widget.state.recording.catchUp();
      if (recap == null && mounted) {
        setState(() => _catchUpError = tx('Nothing has been said yet.'));
      }
    } catch (e) {
      if (mounted) setState(() => _catchUpError = CloudAi.errorText(e));
    }
  }

  Future<void> _handleEnhance(SessionRecord session) async {
    if (_enhancing) return;
    // The notes are written from what the user typed: save it first.
    await _flushPendingEdits(session.id);

    if (!mounted || !await CloudAi.ensureAi(context, widget.state)) return;

    if (!mounted) return;
    setState(() => _enhancing = true);
    try {
      await widget.state.meetings.enhanceMeetingNotes(session.id);
      if (mounted) {
        setState(() => _tab = _NoteSurfaceTab.enhanced);
      }
    } finally {
      if (mounted) setState(() => _enhancing = false);
    }
  }

  Future<void> _handleStartRecording(SessionRecord session) async {
    final readiness = widget.state.models.modelReadiness;
    if (!readiness.sttReady) {
      final proceed = await ModelSetupSheet.show(
        context,
        widget.state,
        allowContinueAnyway: true,
        continueLabel: widget.state.settings.uiLocale.startsWith('zh')
            ? '先开始录音'
            : 'Record audio anyway',
      );
      if (proceed != true) return;
    }
    if (!mounted) return;
    VbNative.haptic();
    await widget.state.recording.startRecordingOnNote(session.id);
  }

  Future<void> _copyMarkdown(SessionRecord session) async {
    await _flushPendingEdits(session.id);
    final md = widget.state.meetings.buildShareMarkdown(session.id);
    await Clipboard.setData(ClipboardData(text: md));
    if (!mounted) return;
    VbToast.show(
      context,
      VoxStrings.of(widget.state.settings.uiLocale).gCopied,
      tone: VbTone.success,
    );
  }

  Future<void> _handleStopAndEnhance(SessionRecord session) async {
    await _flushPendingEdits(session.id);
    VbNative.haptic();
    await widget.state.recording.stopLiveSession();
    if (!mounted) return;
    final refreshed = widget.state.meetings.getSessionById(session.id);
    if (refreshed != null && refreshed.summary != null) {
      setState(() => _tab = _NoteSurfaceTab.enhanced);
    }
  }

  _NoteView get _currentView => switch (_layoutMode) {
    VbLiveLayoutMode.transcript => _NoteView.transcript,
    VbLiveLayoutMode.tasks => _NoteView.tasks,
    _ =>
      _tab == _NoteSurfaceTab.enhanced ? _NoteView.enhanced : _NoteView.myNotes,
  };

  void _selectView(_NoteView view) {
    setState(() {
      switch (view) {
        case _NoteView.myNotes || _NoteView.enhanced:
          _tab = view == _NoteView.enhanced
              ? _NoteSurfaceTab.enhanced
              : _NoteSurfaceTab.myNotes;
          if (_layoutMode != VbLiveLayoutMode.split) {
            _layoutMode = VbLiveLayoutMode.notes;
          }
        case _NoteView.transcript:
          _layoutMode = VbLiveLayoutMode.transcript;
        case _NoteView.tasks:
          _layoutMode = VbLiveLayoutMode.tasks;
      }
    });
  }

  Future<void> _showMemoryModePicker(SessionRecord session) async {
    final zh = widget.state.settings.uiLocale.startsWith('zh');
    final selected = await VbPickerModal.show<SessionMemoryMode>(
      context,
      title: zh ? '这场会议的记忆方式' : 'How this meeting is remembered',
      selectedValue: session.memoryMode,
      options: [
        for (final mode in SessionMemoryMode.values)
          VbSelectOption<SessionMemoryMode>(
            value: mode,
            label: mode.label(isChinese: zh),
            subtitle: mode.description(isChinese: zh),
            icon: VbMemoryModeSelector.iconFor(mode),
          ),
      ],
    );
    if (selected != null && selected != session.memoryMode) {
      await widget.state.meetings.updateSessionMemoryMode(session.id, selected);
    }
  }

  /// Runs a meeting skill on this note and opens the result.
  Future<void> _runSkill(SessionRecord session) async {
    final state = widget.state;
    final zh = state.settings.uiLocale.startsWith('zh');
    final skillId = await VbPickerModal.show<String>(
      context,
      title: zh ? '运行技能' : 'Run a skill',
      options: [
        for (final skill in state.automation.skillsFor(SkillScope.meeting))
          VbSelectOption<String>(
            value: skill.id,
            label: tx(skill.name),
            subtitle: tx(skill.description),
            icon: Icons.auto_awesome_outlined,
          ),
      ],
    );
    if (skillId == null || !mounted) return;
    await _runOutput(session, skillId);
  }

  /// Makes [skillId]'s output from this note and opens it.
  Future<void> _runOutput(SessionRecord session, String skillId) async {
    final state = widget.state;
    if (!await CloudAi.ensureAi(context, state)) return;
    final doc = await state.automation.runMeetingSkillToNote(
      skillId,
      session.id,
    );
    if (doc != null) state.shell.openNote(doc.id);
  }

  Future<void> _showTemplatePicker(SessionRecord session) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final selected = await VbPickerModal.show<String>(
      context,
      title: strings.gTemplate,
      selectedValue: session.templateId,
      options: [
        for (final tpl in [
          AppCatalogs.adaptiveFormat,
          ...widget.state.meetings.sessionTemplates,
        ])
          VbSelectOption<String>(
            value: tpl.id,
            label: tx(tpl.name),
            subtitle: tx(tpl.description),
            icon: Icons.auto_awesome_mosaic_outlined,
          ),
      ],
    );
    if (selected != null && selected != session.templateId) {
      await widget.state.meetings.updateSessionTemplate(
        session.id,
        selected,
        reEnhance: session.summary != null,
      );
    }
  }

  Future<void> _showFolderPicker(SessionRecord session) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final folders = widget.state.meetings.projects
        .where((p) => !p.isTrashed)
        .toList();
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
      await widget.state.meetings.updateSessionFolder(
        session.id,
        selected.isEmpty ? null : selected,
      );
    }
  }

  /// Everything this page renders. The page rebuilds only when one of these
  /// changes — not on unrelated workspace updates (a long transcript makes
  /// every rebuild expensive).
  List<Object?> _select() {
    final state = widget.state;
    final id = widget.sessionId;
    final readiness = state.models.modelReadiness;
    return [
      state.meetings.getSessionById(id),
      state.meetings.visibleTurnsForSession(id),
      ...state.tasks.actionItemsForSession(id),
      state.settings,
      state.isBusy,
      state.recording.activeLiveSessionId,
      state.recording.liveAsrNeedsSetup,
      readiness.sttReady,
      readiness.llmReady,
      state.meetings.topics,
      state.meetings.projects,
      state.meetings.customTemplates,
      state.meetings.keywordsBySession[id],
      ...state.meetings.summaryVariantsForSession(id),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return StateSelector<List<Object?>>(
      listenable: widget.state,
      selector: _select,
      builder: (context, _, _) {
        final state = widget.state;
        final session = state.meetings.getSessionById(widget.sessionId);
        if (session == null) {
          return const SizedBox.shrink();
        }
        _syncControllersFromSession();

        final strings = VoxStrings.of(state.settings.uiLocale);
        final isZh = state.settings.uiLocale.startsWith('zh');
        final isLiveHere = state.recording.activeLiveSessionId == session.id;
        final isRecording =
            isLiveHere && session.status == SessionStatus.recording;
        final isPaused = isLiveHere && session.status == SessionStatus.paused;
        final turns = state.meetings.visibleTurnsForSession(session.id);
        final folder = state.meetings.projectById(session.projectId);
        // The note's own format, else its folder's.
        final template = state.meetings.templateById(
          session.templateId.isNotEmpty
              ? session.templateId
              : (folder?.pinnedFormatId ?? ''),
        );
        final dateLabel = DateFormat(isZh ? 'M月d日 · HH:mm' : 'MMM d · h:mm a')
            .format(session.createdAt);

        return Container(
          color: colors.surface,
          child: Stack(
            children: [
              Column(
                children: [
                  _NotepadTopBar(
                    showBackButton: widget.showBackButton,
                    onBack: () {
                      unawaited(_flushPendingEdits(session.id));
                      widget.onBack?.call();
                    },
                    view: _currentView,
                    onViewChanged: _selectView,
                    hasEnhanced: session.summary != null,
                    transcriptCount: turns.length,
                    taskCount: state.tasks
                        .actionItemsForSession(session.id)
                        .length,
                    isSplit: _layoutMode == VbLiveLayoutMode.split,
                    onToggleSplit: () => setState(() {
                      _layoutMode = _layoutMode == VbLiveLayoutMode.split
                          ? VbLiveLayoutMode.notes
                          : VbLiveLayoutMode.split;
                    }),
                    strings: strings,
                    isZh: isZh,
                    extractingKeywords: _extractingKeywords,
                    onCopyMarkdown: () => _copyMarkdown(session),
                    onPickTemplate: () => _showTemplatePicker(session),
                    onPickFolder: () => _showFolderPicker(session),
                    onPickMemoryMode: () => _showMemoryModePicker(session),
                    onRunSkill: () => _runSkill(session),
                    onManageTopics: () => WorkspaceTopicModal.show(
                      context,
                      state,
                      sessionId: session.id,
                    ),
                    onManageSpeakers: () =>
                        WorkspaceSpeakersModal.show(context, state, session),
                    onOpenExportShare: () =>
                        WorkspaceExportShareModal.show(context, state, session),
                    onEditSummarySections: session.summary != null
                        ? () => WorkspaceSummarySectionModal.show(
                            context,
                            state,
                            session,
                          )
                        : null,
                    onExtractKeywords: () async {
                      setState(() => _extractingKeywords = true);
                      try {
                        await state.meetings.extractSessionKeywords(session.id);
                      } finally {
                        if (mounted) {
                          setState(() => _extractingKeywords = false);
                        }
                      }
                    },
                    onTogglePrivate: () =>
                        state.meetings.toggleSessionPrivateOnly(session.id),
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
                      await state.meetings.deleteSessionToTrash(deletedId);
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
                          state.meetings.restoreSession(deletedId);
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
                                  label: tx(template.name),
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
                                  icon: VbMemoryModeSelector.iconFor(
                                    session.memoryMode,
                                  ),
                                  label: session.memoryMode.label(
                                    isChinese: isZh,
                                  ),
                                  tooltip: session.memoryMode.description(
                                    isChinese: isZh,
                                  ),
                                  onTap: () => _showMemoryModePicker(session),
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
                            _SessionTopicsAndMarkersStrip(
                              state: state,
                              session: session,
                              isZh: isZh,
                              isLive: isLiveHere,
                              markerController: _quickMarkerController,
                              onManageTopics: () => WorkspaceTopicModal.show(
                                context,
                                state,
                                sessionId: session.id,
                              ),
                            ),
                            if (session.calendarEventId != null)
                              if (state.calendar.prepBriefForEvent(
                                    session.calendarEventId!,
                                  )
                                  case final brief?)
                                PrepBriefCard(
                                  markdown: brief.summaryMarkdown,
                                  // Open while it is still ahead.
                                  initiallyOpen:
                                      session.summary == null &&
                                      session.durationSeconds < 600,
                                ),
                            if (isLiveHere) ...[
                              const SizedBox(height: 16),
                              _LiveCaptionStrip(
                                state: state,
                                isRecording: isRecording,
                                isPaused: isPaused,
                                latestTurn: turns.isNotEmpty
                                    ? turns.last
                                    : null,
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
                                          onCopyMarkdown: () =>
                                              _copyMarkdown(session),
                                          onRunOutput: (id) =>
                                              _runOutput(session, id),
                                          onMoreOutputs: () =>
                                              _runSkill(session),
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
                                onCopyMarkdown: () => _copyMarkdown(session),
                                onRunOutput: (id) => _runOutput(session, id),
                                onMoreOutputs: () => _runSkill(session),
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
                bottom: 76,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween(
                            begin: const Offset(0, 0.12),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                      child: _catchUpOpen && isLiveHere
                          ? _CatchUpCard(
                              recap: state.recording.liveCatchUp,
                              loading: state.recording.catchingUp,
                              error: _catchUpError,
                              onRefresh: () => _handleCatchUp(session),
                              onClose: () =>
                                  setState(() => _catchUpOpen = false),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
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
                      catchingUp: state.recording.catchingUp,
                      onCatchUp: () => _handleCatchUp(session),
                      enhancing: _enhancing,
                      hasEnhanced: session.summary != null,
                      turnCount: turns.length,
                      strings: strings,
                      isZh: isZh,
                      onRecord: () => _handleStartRecording(session),
                      onPauseResume: () =>
                          state.recording.pauseOrResumeLiveSession(),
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
      style: TextStyle(fontSize: 15.5, height: 1.7, color: colors.ink),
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
    required this.view,
    required this.onViewChanged,
    required this.hasEnhanced,
    required this.transcriptCount,
    required this.taskCount,
    required this.isSplit,
    required this.onToggleSplit,
    required this.strings,
    required this.isZh,
    required this.extractingKeywords,
    required this.onCopyMarkdown,
    required this.onPickTemplate,
    required this.onPickFolder,
    required this.onPickMemoryMode,
    required this.onRunSkill,
    required this.onManageTopics,
    required this.onManageSpeakers,
    required this.onOpenExportShare,
    required this.onEditSummarySections,
    required this.onExtractKeywords,
    required this.onTogglePrivate,
    required this.onOpenDiagnostics,
    required this.isPrivateOnly,
    required this.onDelete,
  });

  final bool showBackButton;
  final VoidCallback onBack;
  final _NoteView view;
  final ValueChanged<_NoteView> onViewChanged;
  final bool hasEnhanced;
  final int transcriptCount;
  final int taskCount;
  final bool isSplit;
  final VoidCallback onToggleSplit;
  final VoxStrings strings;
  final bool isZh;
  final bool extractingKeywords;
  final VoidCallback onCopyMarkdown;
  final VoidCallback onPickTemplate;
  final VoidCallback onPickFolder;
  final VoidCallback onPickMemoryMode;
  final VoidCallback onRunSkill;
  final VoidCallback onManageTopics;
  final VoidCallback onManageSpeakers;
  final VoidCallback onOpenExportShare;
  final VoidCallback? onEditSummarySections;
  final VoidCallback onExtractKeywords;
  final VoidCallback onTogglePrivate;
  final VoidCallback onOpenDiagnostics;
  final bool isPrivateOnly;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final compact = MediaQuery.sizeOf(context).width < 520;
    final tabs = [
      (
        _NoteView.myNotes,
        Icons.edit_note_rounded,
        strings.gMyNotes,
        null,
        isZh ? '会议中你自己记下的要点' : 'Your own notes from the meeting',
      ),
      (
        _NoteView.enhanced,
        Icons.auto_awesome_rounded,
        isZh ? 'AI 纪要' : 'AI notes',
        null,
        isZh ? 'AI 整理的要点、决策和行动项' : 'Key points, decisions and actions by AI',
      ),
      (
        _NoteView.transcript,
        Icons.subject_rounded,
        isZh ? '转写' : 'Transcript',
        transcriptCount,
        isZh ? '逐句的语音转写文字' : 'Line-by-line speech transcript',
      ),
      (
        _NoteView.tasks,
        Icons.task_alt_rounded,
        isZh ? '待办' : 'Tasks',
        taskCount,
        isZh ? '这场会议的行动项' : 'Action items from this meeting',
      ),
    ];
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          if (showBackButton)
            VbIconButton(
              icon: VbNative.backIcon,
              iconSize: 16,
              tooltip: strings.isChinese ? '返回' : 'Back',
              onPressed: onBack,
            ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (value, icon, label, count, tip) in tabs)
                    _ViewTab(
                      icon: icon,
                      label: compact ? null : label,
                      tooltip: compact ? '$label · $tip' : tip,
                      count: count,
                      selected: view == value,
                      showDot:
                          value == _NoteView.enhanced &&
                          hasEnhanced &&
                          view != value,
                      onTap: () => onViewChanged(value),
                    ),
                ],
              ),
            ),
          ),
          if (wide && (view == _NoteView.myNotes || view == _NoteView.enhanced))
            VbIconButton(
              icon: Icons.vertical_split_outlined,
              active: isSplit,
              tooltip: isSplit
                  ? (isZh ? '关闭分屏' : 'Close split view')
                  : (isZh ? '分屏：笔记和转写并排显示' : 'Split: notes beside transcript'),
              onPressed: onToggleSplit,
            ),
          VbIconButton(
            icon: Icons.ios_share_rounded,
            tooltip: isZh ? '导出与分享' : 'Export & share',
            onPressed: onOpenExportShare,
          ),
          VbMenuButton<String>(
            tooltip: strings.isChinese ? '更多操作' : 'More actions',
            icon: Icons.more_horiz_rounded,
            onSelected: (value) {
              switch (value) {
                case 'copy':
                  onCopyMarkdown();
                case 'topics':
                  onManageTopics();
                case 'keywords':
                  onExtractKeywords();
                case 'speakers':
                  onManageSpeakers();
                case 'edit_sections':
                  onEditSummarySections?.call();
                case 'template':
                  onPickTemplate();
                case 'folder':
                  onPickFolder();
                case 'memory':
                  onPickMemoryMode();
                case 'skill':
                  onRunSkill();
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
              if (onEditSummarySections != null)
                VbMenuItem(
                  value: 'edit_sections',
                  label: isZh ? '编辑 / 重新生成纪要段落' : 'Edit / regenerate sections',
                  icon: Icons.tune_rounded,
                ),
              VbMenuItem(
                value: 'template',
                label: isZh ? '纪要模板…' : 'Notes template…',
                icon: Icons.auto_awesome_mosaic_outlined,
              ),
              VbMenuItem(
                value: 'skill',
                label: isZh ? '运行技能…' : 'Run a skill…',
                icon: Icons.auto_awesome_outlined,
              ),
              VbMenuItem(
                value: 'folder',
                label: isZh ? '移到文件夹…' : 'Move to folder…',
                icon: Icons.drive_file_move_outline,
                dividerBefore: true,
              ),
              VbMenuItem(
                value: 'topics',
                label: isZh ? '标签…' : 'Tags…',
                icon: Icons.tag_rounded,
              ),
              VbMenuItem(
                value: 'keywords',
                label: extractingKeywords
                    ? (isZh ? '正在提取关键词…' : 'Extracting keywords…')
                    : (isZh ? '提取关键词' : 'Extract keywords'),
                icon: Icons.key_rounded,
              ),
              VbMenuItem(
                value: 'speakers',
                label: isZh ? '发言人…' : 'Speakers…',
                icon: Icons.record_voice_over_outlined,
              ),
              VbMenuItem(
                value: 'memory',
                label: isZh ? '记忆方式…' : 'Memory mode…',
                icon: Icons.psychology_outlined,
                dividerBefore: true,
              ),
              VbMenuItem(
                value: 'private',
                label: isPrivateOnly
                    ? (isZh ? '✓ 仅本地 AI 处理' : '✓ On-device AI only')
                    : (isZh ? '仅本地 AI 处理' : 'On-device AI only'),
                icon: Icons.lock_outline_rounded,
              ),
              VbMenuItem(
                value: 'diagnostics',
                label: isZh ? '录音与转写诊断' : 'Recording diagnostics',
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

class _ViewTab extends StatelessWidget {
  const _ViewTab({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.count,
    this.showDot = false,
  });

  final IconData icon;
  final String? label;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final fg = selected ? colors.ink : colors.inkSecondary;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(VbRadius.sm),
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? colors.olive : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: selected ? colors.olive : fg),
              if (label != null) ...[
                const SizedBox(width: 6),
                Text(
                  label!,
                  style: TextStyle(
                    fontSize: VbFont.body,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ],
              if (count != null && count! > 0) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? colors.oliveSoft : colors.elevated,
                    borderRadius: BorderRadius.circular(VbRadius.pill),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: VbFont.micro,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
              if (showDot) ...[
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
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool highlight;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 13.5,
          color: highlight ? colors.olive : colors.inkMuted,
        ),
        const SizedBox(width: 4),
        // Large text on a phone: a long label shortens instead of
        // overflowing.
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: VbFont.label,
              fontWeight: highlight ? FontWeight.w600 : FontWeight.w400,
              color: highlight ? colors.olive : colors.inkMuted,
            ),
          ),
        ),
      ],
    );
    final Widget pill = onTap == null
        ? content
        : InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(VbRadius.xs),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: content,
            ),
          );
    return tooltip == null ? pill : Tooltip(message: tooltip!, child: pill);
  }
}

/// Real-time live captions strip scoped solely to [AppState.live.partial]
/// and [AppState.live.levels].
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
    final colors = context.vox;
    final needsSetup = state.recording.liveAsrNeedsSetup;

    // Only the caption text follows the live captions; the meter and the
    // clock redraw on their own, each in its own layer.
    return Builder(
      builder: (context) {
        return InkWell(
          onTap: onOpenTranscript,
          borderRadius: BorderRadius.circular(VbRadius.xl),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: colors.canvas,
              borderRadius: BorderRadius.circular(VbRadius.xl),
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
                    VbTicker(
                      size: _AcousticBars.size,
                      child: ValueListenableBuilder<AudioLevelsSnapshot>(
                        valueListenable: state.live.levels,
                        builder: (context, levels, _) {
                          return _AcousticBars(
                            level: isRecording ? levels.combined : 0.0,
                            color: isRecording ? colors.olive : colors.inkMuted,
                          );
                        },
                      ),
                    ),
                    Text(
                      isPaused
                          ? (isZh ? '录音已暂停' : 'Paused')
                          : (isZh ? '实时转写中' : 'Live transcript'),
                      style: TextStyle(
                        fontSize: VbFont.small,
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
                        color: colors.surface.withAlpha(210),
                        borderRadius: BorderRadius.circular(VbRadius.pill),
                        border: Border.all(color: colors.border),
                      ),
                      child: ValueListenableBuilder<int>(
                        valueListenable: state.live.elapsedSeconds,
                        builder: (context, seconds, _) {
                          final style = VoxbarTypography.mono(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: colors.inkSecondary,
                          );
                          return VbTicker(
                            // Same-width digits: the size changes only when
                            // the clock gains its hours.
                            size: VbTicker.textSize(
                              context,
                              seconds >= 3600 ? '00:00:00' : '00:00',
                              style,
                            ),
                            child: Text(_formatElapsed(seconds), style: style),
                          );
                        },
                      ),
                    ),
                    if (needsSetup)
                      VbButton(
                        label: isZh ? '配置语音模型' : 'Setup Speech',
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.xs,
                        onPressed: () => ModelSetupSheet.show(context, state),
                      )
                    else if (turnCount > 0)
                      Text(
                        isZh ? '查看全部 ($turnCount)' : 'View all ($turnCount)',
                        style: TextStyle(
                          fontSize: VbFont.caption,
                          color: colors.inkMuted,
                        ),
                      ),
                    if (DeviceKind.isComputer)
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
                ValueListenableBuilder<LivePartialTranscript?>(
                  valueListenable: state.live.partial,
                  builder: (context, partial, _) {
                    final interimText = partial?.text.trim() ?? '';
                    final displayText = interimText.isNotEmpty
                        ? interimText
                        : (latestTurn?.text.trim() ?? '');
                    final isInterim =
                        interimText.isNotEmpty &&
                        (partial?.isInterimResult ?? false);
                    return Text(
                      displayText.isNotEmpty
                          ? displayText
                          : (needsSetup
                                ? (isZh
                                      ? '未配置本地语音模型或云端 STT：音频正常采集，配置后立即显示实时文字。'
                                      : 'Audio is capturing. Set up an on-device speech model or Cloud STT to see live text as you speak.')
                                : (isZh
                                      ? '正在聆听，说话时文字将实时出现在这里…'
                                      : 'Listening… words appear here live as you speak.')),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: VbFont.bodyStrong,
                        height: 1.45,
                        fontStyle: isInterim
                            ? FontStyle.italic
                            : FontStyle.normal,
                        color: displayText.isNotEmpty
                            ? colors.ink
                            : colors.inkMuted,
                      ),
                    );
                  },
                ),
                ValueListenableBuilder<LiveNotice?>(
                  valueListenable: state.live.notice,
                  builder: (context, notice, _) => notice == null
                      ? const SizedBox.shrink()
                      : _LiveNoticeRow(notice: notice, state: state),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// What the recording needs the user to know: a long quiet stretch (keep
/// recording or stop?) or the microphone held by a call.
class _LiveNoticeRow extends StatelessWidget {
  const _LiveNoticeRow({required this.notice, required this.state});

  final LiveNotice notice;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final still = notice.kind == LiveNoticeKind.stillRecording;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            still
                ? Icons.hourglass_bottom_rounded
                : Icons.phone_in_talk_rounded,
            size: 16,
            color: colors.followUpAmber,
          ),
          Text(
            still
                ? txf('No one has spoken for {0} min. Still recording?', [
                    notice.minutes,
                  ])
                : tx(
                    'The microphone is in use by a call; recording goes on when it is free.',
                  ),
            style: TextStyle(
              fontSize: VbFont.label,
              color: colors.inkSecondary,
            ),
          ),
          if (still) ...[
            VbButton(
              label: tx('Keep recording'),
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.xs,
              onPressed: state.recording.keepRecording,
            ),
            VbButton(
              label: tx('Stop'),
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.xs,
              onPressed: () => state.recording.stopLiveSession(),
            ),
          ],
        ],
      ),
    );
  }
}

class _AcousticBars extends StatelessWidget {
  const _AcousticBars({required this.level, required this.color});

  /// Four 2.5 px bars 2 px apart, up to 16 px tall.
  static const Size size = Size(18, 16);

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
        // Levels arrive 4 times a second: stepping to them costs 4 frames,
        // a tween to each would draw ~35 a second while someone talks.
        for (final h in heights)
          Container(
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
    required this.onRunOutput,
    required this.onMoreOutputs,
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
  final ValueChanged<String> onRunOutput;
  final VoidCallback onMoreOutputs;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final summary = session.summary;
    final tasks = state.tasks
        .actionItemsForSession(session.id)
        .where(
          (a) =>
              a.kind == ActionItemKind.task ||
              a.kind == ActionItemKind.followUp,
        )
        .toList();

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
              onChanged: (v) => state.meetings.selectOrGenerateSummaryVariant(
                session.id,
                summaryLength: v,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              strings.gEnhancedEmptyTitle,
              style: TextStyle(
                fontSize: VbFont.heading,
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

    final completedTasks = tasks
        .where((t) => t.status == ActionItemStatus.done)
        .length;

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
              onChanged: (v) => state.meetings.selectOrGenerateSummaryVariant(
                session.id,
                summaryLength: v,
              ),
            ),
            VbIconButton(
              icon: Icons.content_copy_rounded,
              tooltip: isZh ? '复制纪要 (Markdown)' : 'Copy notes (Markdown)',
              onPressed: onCopyMarkdown,
            ),
            VbIconButton(
              icon: Icons.edit_note_rounded,
              tooltip: tx('Edit notes'),
              onPressed: onEditSections,
            ),
            VbIconButton(
              icon: Icons.auto_awesome_mosaic_outlined,
              tooltip: isZh ? '更换纪要模板' : 'Change notes template',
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
        const SizedBox(height: 12),
        NoteSubjectChip(state: state, session: session),
        NextOutputsStrip(
          state: state,
          session: session,
          onRun: onRunOutput,
          onMore: onMoreOutputs,
        ),
        const SizedBox(height: 16),
        if (summary.cloudPending) ...[
          Row(
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 16,
                color: colors.followUpAmber,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tx(
                    'Basic notes for now: the AI notes are written when VoxBar can reach the cloud.',
                  ),
                  style: TextStyle(
                    fontSize: VbFont.label,
                    color: colors.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        if (summary.overview.trim().isNotEmpty) ...[
          SelectableText(
            summary.overview,
            style: TextStyle(fontSize: 15.5, height: 1.7, color: colors.ink),
          ),
          const SizedBox(height: 22),
        ],
        if (summary.keyFacts.isNotEmpty) ...[
          _DocHeading(tx('Key facts')),
          const SizedBox(height: 10),
          KeyFactsList(state: state, session: session, facts: summary.keyFacts),
          const SizedBox(height: 18),
        ],
        if (summary.sections.isNotEmpty)
          for (final section in summary.sections) ...[
            if (section.title.isNotEmpty) ...[
              _DocHeading(section.title),
              const SizedBox(height: 10),
            ],
            _DocBullets(section.bullets),
            const SizedBox(height: 18),
          ]
        else if (summary.takeaways.isNotEmpty) ...[
          _DocHeading(strings.gKeyTakeaways),
          const SizedBox(height: 10),
          _DocBullets(summary.takeaways),
          const SizedBox(height: 18),
        ],
        if (summary.decisions.isNotEmpty) ...[
          _DocHeading(strings.gDecisions),
          const SizedBox(height: 10),
          _DocBullets(
            summary.decisions,
            icon: Icons.check_rounded,
            iconColor: colors.decisionGreen,
          ),
          const SizedBox(height: 18),
        ],
        if (tasks.isNotEmpty) ...[
          _DocHeading(strings.gActionItems),
          const SizedBox(height: 8),
          for (final task in tasks)
            InkWell(
              onTap: () => state.tasks.toggleActionItemDone(task),
              borderRadius: BorderRadius.circular(VbRadius.sm),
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
                          if (task.owner.trim().isNotEmpty ||
                              task.dueDate != null)
                            Text(
                              [
                                if (task.owner.trim().isNotEmpty) task.owner,
                                if (task.dueDate != null)
                                  txf('Due {0}', [
                                    DateFormat('yyyy-MM-dd')
                                        .format(task.dueDate!),
                                  ]),
                              ].join(' · '),
                              style: TextStyle(
                                fontSize: VbFont.small,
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
          const SizedBox(height: 18),
        ],
        if (summary.openQuestions.isNotEmpty) ...[
          _DocHeading(tx('Open questions')),
          const SizedBox(height: 10),
          _DocBullets(
            summary.openQuestions,
            icon: Icons.help_outline_rounded,
            iconColor: colors.inkMuted,
          ),
        ],
      ],
    );
  }
}

/// Selectable bullet points of the AI notes, with an optional [icon] for
/// the bullet.
class _DocBullets extends StatelessWidget {
  const _DocBullets(this.items, {this.icon, this.iconColor});

  final List<String> items;
  final IconData? icon;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (icon != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3, right: 8),
                    child: Icon(icon, size: 16, color: iconColor),
                  )
                else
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
                      fontSize: VbFont.title,
                      height: 1.6,
                      color: colors.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DocHeading extends StatelessWidget {
  const _DocHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return Text(
      text,
      style: TextStyle(
        fontSize: VbFont.small,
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
    required this.catchingUp,
    required this.onCatchUp,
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
  final bool catchingUp;
  final VoidCallback onCatchUp;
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
    final colors = context.vox;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: colors.pillSurface,
        borderRadius: BorderRadius.circular(VbRadius.pill),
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
                foregroundColor: colors.onColor,
                onTap: onStop,
              ),
              const SizedBox(width: 4),
              CloudAiPill(
                icon: CloudAiFeature.catchUp.icon,
                label: tx('Catch me up'),
                busy: catchingUp,
                onTap: onCatchUp,
              ),
            ] else
              _PillButton(
                icon: Icons.mic_rounded,
                label: isZh ? '录音' : 'Record',
                filledColor: colors.olive,
                foregroundColor: colors.onColor,
                onTap: onRecord,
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
              label: isZh ? '问 AI' : 'Ask AI',
              onTap: onAsk,
            ),
          ],
        ),
      ),
    );
  }
}

/// The "Catch me up" recap, floating above the live pill.
class _CatchUpCard extends StatelessWidget {
  const _CatchUpCard({
    required this.recap,
    required this.loading,
    required this.error,
    required this.onRefresh,
    required this.onClose,
  });

  final LiveCatchUpResult? recap;
  final bool loading;
  final String? error;
  final VoidCallback onRefresh;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final recap = this.recap;
    final showRecap = !loading && error == null && recap != null;
    final title = loading
        ? tx('Catching you up…')
        : showRecap
        ? txf('The last {0} min', [recap.minutes])
        : tx('Catch me up');
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 10, 16),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.questionBlue.withAlpha(55)),
          boxShadow: [
            BoxShadow(
              color: c.cardShadow,
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CloudAiGlyph(size: 30, icon: CloudAiFeature.catchUp.icon),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: VbFont.reading,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                      if (showRecap)
                        Text(
                          '${recap.providerName} · ${DateFormat.Hm().format(recap.generatedAt)}',
                          style: TextStyle(
                            fontSize: VbFont.caption,
                            color: c.inkMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                VbIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: tx('Catch up again'),
                  size: 30,
                  onPressed: loading ? null : onRefresh,
                ),
                VbIconButton(
                  icon: Icons.close_rounded,
                  tooltip: tx('Close'),
                  size: 30,
                  onPressed: onClose,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: loading
                  ? const _RecapSkeleton()
                  : error != null
                  ? Text(
                      error!,
                      style: TextStyle(
                        fontSize: VbFont.body,
                        height: 1.4,
                        color: c.inkSecondary,
                      ),
                    )
                  : recap == null
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          recap.summary,
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                        for (final point in recap.bullets)
                          Padding(
                            padding: const EdgeInsets.only(top: 7),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  margin: const EdgeInsets.only(
                                    top: 7,
                                    right: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    point,
                                    style: TextStyle(
                                      fontSize: VbFont.bodyStrong,
                                      height: 1.45,
                                      color: c.inkSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (recap.forYou.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                            decoration: BoxDecoration(
                              color: c.questionBlue.withAlpha(
                                c.isDark ? 34 : 20,
                              ),
                              borderRadius: BorderRadius.circular(VbRadius.lg),
                              border: Border.all(
                                color: c.questionBlue.withAlpha(60),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.reply_rounded,
                                  size: 16,
                                  color: c.questionBlue,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: '${tx('For you')}  ',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: c.questionBlue,
                                          ),
                                        ),
                                        TextSpan(text: recap.forYou),
                                      ],
                                    ),
                                    style: TextStyle(
                                      fontSize: VbFont.body,
                                      height: 1.4,
                                      color: c.ink,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder lines that breathe while the recap is written.
class _RecapSkeleton extends StatefulWidget {
  const _RecapSkeleton();

  @override
  State<_RecapSkeleton> createState() => _RecapSkeletonState();
}

class _RecapSkeletonState extends State<_RecapSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _pulse.value = 0.5;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, width) in const [1.0, 0.86, 0.62].indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 9),
              child: FractionallySizedBox(
                widthFactor: width,
                child: Container(
                  height: 11,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(VbRadius.xs),
                    color: Color.lerp(
                      c.accentSoft,
                      c.questionBlue.withAlpha(40),
                      (_pulse.value + i * 0.25) % 1,
                    ),
                  ),
                ),
              ),
            ),
        ],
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
    final colors = context.vox;
    final fg = foregroundColor ?? (accentText ? colors.olive : colors.ink);
    return Material(
      color: filledColor ?? Colors.transparent,
      borderRadius: BorderRadius.circular(VbRadius.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(VbRadius.pill),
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
                  fontSize: VbFont.body,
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
    required this.isLive,
    required this.markerController,
    required this.onManageTopics,
  });

  final AppState state;
  final SessionRecord session;
  final bool isZh;
  final bool isLive;
  final TextEditingController markerController;
  final VoidCallback onManageTopics;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final assignedTopics = state.meetings.topics
        .where((t) => session.topics.contains(t.id))
        .toList();
    final keywords = (state.meetings.keywordsBySession[session.id] ?? const [])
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
                label: tx(topic.name),
                colorHex: topic.colorHex,
                selected: true,
                onTap: () =>
                    state.meetings.toggleSessionTopic(session.id, topic.id),
              ),
            _MetaPill(
              icon: Icons.tag_rounded,
              label: assignedTopics.isEmpty
                  ? (isZh ? '添加标签' : 'Add tag')
                  : (isZh ? '编辑标签' : 'Edit tags'),
              tooltip: isZh ? '标签由笔记和待办共用，可在笔记列表中筛选' : 'Tags are shared by notes and tasks; filter the note list by them',
              onTap: onManageTopics,
            ),
            if (isLive)
              _MetaPill(
                icon: Icons.bookmark_add_outlined,
                label: isZh ? '标记此刻' : 'Mark moment',
                tooltip: isZh ? '为录音当前时间点添加书签，例如「确认上线时间」' : 'Bookmark this point of the recording, e.g. “launch date agreed”',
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
                        onSubmitted: (_) =>
                            Navigator.of(ctx).pop(markerController.text.trim()),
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
                          onPressed: () =>
                              Navigator.of(ctx)
                                  .pop(markerController.text.trim()),
                        ),
                      ],
                    ),
                  );
                  if (label != null && label.isNotEmpty) {
                    await state.recording.addSessionMarker(
                      session.id,
                      label: label,
                    );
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
                style: TextStyle(
                  fontSize: VbFont.caption,
                  color: colors.inkMuted,
                ),
              ),
              for (final kw in keywords)
                InkWell(
                  borderRadius: BorderRadius.circular(VbRadius.pill),
                  onTap: () => state.meetings.convertSessionKeywordToTopic(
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
                      borderRadius: BorderRadius.circular(VbRadius.pill),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 12, color: colors.olive),
                        const SizedBox(width: 3),
                        Text(
                          kw.keyword,
                          style: TextStyle(
                            fontSize: VbFont.caption,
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
                  label: '${_formatSeconds(mk.offsetSeconds)} · ${mk.label}',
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

/// Inline transcript inside the note page. Long meetings render a window of
/// [_InlineTranscriptPane.pageSize] turns — the newest while recording, the
/// first ones otherwise — with buttons to reveal more, so rebuilds stay cheap
/// however long the transcript gets. The full transcript sheet is lazy.
class _InlineTranscriptPane extends StatefulWidget {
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

  static const int pageSize = 150;

  @override
  State<_InlineTranscriptPane> createState() => _InlineTranscriptPaneState();
}

class _InlineTranscriptPaneState extends State<_InlineTranscriptPane> {
  int _shown = _InlineTranscriptPane.pageSize;

  /// Each turn's card, kept while the turn is unchanged: a new turn while
  /// recording then builds one card instead of every visible one.
  final Map<String, (TranscriptTurn, bool, Widget)> _cards = {};

  Widget _card(TranscriptTurn turn, bool isZh) {
    final cached = _cards[turn.id];
    if (cached != null && identical(cached.$1, turn) && cached.$2 == isZh) {
      return cached.$3;
    }
    final card = _TranscriptTurnCard(
      key: ValueKey(turn.id),
      turn: turn,
      isZh: isZh,
    );
    _cards[turn.id] = (turn, isZh, card);
    return card;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final turns = widget.turns;
    final isZh = widget.isZh;
    final isLive =
        widget.state.recording.activeLiveSessionId == widget.session.id;
    final hidden = (turns.length - _shown).clamp(0, turns.length);
    final visible = hidden == 0
        ? turns
        : (isLive
              ? turns.sublist(hidden)
              : turns.sublist(0, turns.length - hidden));
    if (_cards.length > visible.length * 2) {
      final ids = {for (final t in visible) t.id};
      _cards.removeWhere((id, _) => !ids.contains(id));
    }
    final showMore = hidden == 0
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: VbButton(
              label: isLive
                  ? txf('Show {0} earlier turns', [hidden])
                  : txf('Show {0} more turns', [hidden]),
              icon: isLive
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              fullWidth: true,
              onPressed: () =>
                  setState(() => _shown += _InlineTranscriptPane.pageSize * 2),
            ),
          );
    final pane = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              isZh ? '实时转写 (${turns.length})' : 'Transcript (${turns.length})',
              style: TextStyle(
                fontSize: VbFont.body,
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
              onPressed: widget.onOpenSpeakers,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (turns.isNotEmpty) ...[
          TranscriptCloudAiBar(
            state: widget.state,
            session: widget.session,
            isLive: isLive,
            onReview: () => WorkspaceTranscriptSheet.show(
              context,
              widget.state,
              widget.session.id,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (turns.isEmpty)
          VbEmptyState(
            icon: Icons.graphic_eq_rounded,
            title: isZh ? '暂无转写文本' : 'No transcript turns yet',
            subtitle: isZh
                ? '点击下方录音按钮开始实时转写，发言将按时间顺序出现在这里。'
                : 'Start recording below to capture live speech turns here.',
          )
        else ...[
          if (isLive && showMore != null) showMore,
          for (final turn in visible) _card(turn, isZh),
          if (!isLive && showMore != null) showMore,
        ],
      ],
    );
    // One selection area for the whole pane is far cheaper than a
    // SelectableText per turn, and lets users select across turns.
    return SelectionArea(child: pane);
  }
}

class _TranscriptTurnCard extends StatelessWidget {
  const _TranscriptTurnCard({
    super.key,
    required this.turn,
    required this.isZh,
  });

  final TranscriptTurn turn;
  final bool isZh;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: turn.isExcluded
              ? colors.elevated.withAlpha(140)
              : colors.elevated,
          borderRadius: BorderRadius.circular(VbRadius.md),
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
                    fontSize: VbFont.small,
                    fontWeight: FontWeight.w700,
                    color: turn.isExcluded ? colors.inkMuted : colors.olive,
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
            Text(
              turn.text,
              style: TextStyle(
                fontSize: VbFont.bodyStrong,
                height: 1.5,
                color: turn.isExcluded ? colors.inkMuted : colors.ink,
              ),
            ),
            if (turn.translatedText.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.only(left: 9),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: colors.questionBlue.withAlpha(120),
                      width: 2,
                    ),
                  ),
                ),
                child: Text(
                  turn.translatedText,
                  style: TextStyle(
                    fontSize: VbFont.body,
                    height: 1.5,
                    color: colors.inkSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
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
    final colors = context.vox;
    final tasks = state.tasks.actionItemsForSession(session.id);

    Future<void> submit() async {
      final text = controller.text.trim();
      if (text.isEmpty) return;
      controller.clear();
      await state.tasks.addActionItem(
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
            subtitle: isZh ? '可以在上方手动添加，或运行 AI 增强自动提取待办。' : 'Add tasks above or enhance the session to extract follow-ups.',
          )
        else
          for (final task in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(VbRadius.md),
                onTap: () => state.tasks.toggleActionItemDone(task),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.elevated,
                    borderRadius: BorderRadius.circular(VbRadius.md),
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
                            fontSize: VbFont.reading,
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
