import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/meeting_reminder_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import 'note_outputs.dart';
import 'subject_page.dart';
import '../components/vb_native.dart';
import '../foundation/state_selector.dart';
import '../widgets/workspace_switcher.dart';
import '../workspace/workspace_session_modals.dart';
import '../../l10n/ui_text.dart';

/// What the notes list shows.
enum NoteKind { all, meetings, documents }

/// A row in the notes list: a meeting, a document, or (in the trash) a
/// conversation.
class NoteEntry {
  NoteEntry.meeting(SessionRecord this.meeting) : doc = null, chat = null;
  NoteEntry.doc(NoteRecord this.doc) : meeting = null, chat = null;
  NoteEntry.chat(ChatThread this.chat) : meeting = null, doc = null;

  final SessionRecord? meeting;
  final NoteRecord? doc;
  final ChatThread? chat;

  String get id => meeting?.id ?? doc?.id ?? chat!.id;
  DateTime get date => meeting?.createdAt ?? doc?.updatedAt ?? chat!.updatedAt;
}

/// The notes list: meetings and documents in one feed grouped by date, one
/// search field, one compact filter row, and contextual cards (live
/// recording, detected meeting, next calendar event, missing speech model)
/// only when they apply.
class NotesListPane extends StatefulWidget {
  const NotesListPane({
    super.key,
    required this.state,
    required this.selectedSessionId,
    required this.onSelectSession,
    required this.onCreateNewNote,
    required this.onCreateDocument,
    required this.onOpenModelSetup,
    this.onStartDetectedMeeting,
    this.searchFocusNode,
    this.showCreateButton = true,
  });

  final AppState state;
  final String? selectedSessionId;
  final ValueChanged<String> onSelectSession;
  final VoidCallback onCreateNewNote;
  final VoidCallback onCreateDocument;
  final VoidCallback onOpenModelSetup;
  final VoidCallback? onStartDetectedMeeting;
  final FocusNode? searchFocusNode;

  /// Phones show a floating "New note" button instead of the header button.
  final bool showCreateButton;

  @override
  State<NotesListPane> createState() => _NotesListPaneState();
}

class _NotesListPaneState extends State<NotesListPane> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  String? _folderId;
  String? _topicId;
  NoteKind _kind = NoteKind.all;
  bool _showTrash = false;

  bool get _filtered =>
      _query.trim().isNotEmpty ||
      _folderId != null ||
      _topicId != null ||
      _kind != NoteKind.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _folderId = null;
      _topicId = null;
      _kind = NoteKind.all;
      _showTrash = false;
    });
  }

  bool _docMatches(NoteRecord doc) {
    if (_folderId != null && doc.projectId != _folderId) return false;
    if (_topicId != null) {
      final topic = widget.state.meetings.topics
          .where((t) => t.id == _topicId)
          .firstOrNull;
      if (topic == null || !topic.noteIds.contains(doc.id)) return false;
    }
    final q = _query.trim().toLowerCase();
    return q.isEmpty ||
        doc.title.toLowerCase().contains(q) ||
        doc.content.toLowerCase().contains(q);
  }

  /// Meetings and documents (and, in the trash, conversations), newest first
  /// with the live recording on top.
  List<NoteEntry> _entries() {
    final s = widget.state;
    final meetings = _kind == NoteKind.documents
        ? const <SessionRecord>[]
        : s.meetings.workspaceNotes(
            folderId: _showTrash ? null : _folderId,
            topicId: _showTrash ? null : _topicId,
            query: _query,
            onlyTrashed: _showTrash,
          );
    final docs = _kind == NoteKind.meetings
        ? const <NoteRecord>[]
        : (_showTrash ? s.docs.trashedNotes : s.docs.activeNotes).where(
            _showTrash ? (_) => true : _docMatches,
          );
    final entries = [
      for (final m in meetings) NoteEntry.meeting(m),
      for (final d in docs) NoteEntry.doc(d),
      if (_showTrash && _kind == NoteKind.all)
        for (final c in s.chat.trashedChatThreads) NoteEntry.chat(c),
    ];
    final liveId = s.recording.activeLiveSessionId;
    entries.sort((a, b) {
      if (a.id == liveId) return -1;
      if (b.id == liveId) return 1;
      return b.date.compareTo(a.date);
    });
    return entries;
  }

  /// Everything this pane renders; it rebuilds only when one of these change.
  List<Object?> _select() {
    final s = widget.state;
    final readiness = s.models.modelReadiness;
    return [
      s.settings.uiLocale,
      s.meetings.sessions,
      s.docs.notes,
      s.chat.chatThreads,
      s.meetings.projects,
      s.meetings.topics,
      s.meetings.activeWorkspaces,
      s.recording.activeLiveSessionId,
      s.calendar.upcomingCalendarEvents,
      readiness.sttReady,
      s.recording.detectedMeetingApp?.appId,
      s.updates.available?.version,
      s.cloud.appUpdateRequired,
      s.cloud.notice(zh: s.isZh),
      if (_query.trim().isNotEmpty) s.meetings.transcriptSearchMatches,
    ];
  }

  @override
  Widget build(BuildContext context) {
    return StateSelector<List<Object?>>(
      listenable: widget.state,
      selector: _select,
      builder: (context, _, _) => _buildPane(context),
    );
  }

  Widget _buildPane(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final zh = strings.isChinese;
    final notes = _entries();
    final groups = _groupByDate(notes, strings);
    final topicById = {for (final t in state.meetings.topics) t.id: t};
    final upcoming = state.calendar.upcomingCalendarEvents;
    final live = state.recording.activeLiveSession;
    final detected = state.recording.detectedMeetingApp;
    final sttReady = state.models.modelReadiness.sttReady;

    return Container(
      color: c.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: title + primary action.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    zh ? '笔记' : 'Notes',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: c.ink,
                    ),
                  ),
                ),
                if (state.meetings.activeWorkspaces.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: SizedBox(
                      width: 140,
                      child: WorkspaceSwitcherTile(
                        state: state,
                        collapsed: false,
                      ),
                    ),
                  ),
                VbIconButton(
                  icon: Icons.upload_file_outlined,
                  tooltip: tx('Import a recording'),
                  outlined: true,
                  onPressed: state.isBusy
                      ? null
                      : () => state.recording.pickAndImportRecording(),
                ),
                const SizedBox(width: 6),
                VbIconButton(
                  icon: Icons.note_add_outlined,
                  tooltip: zh ? '新建文档' : 'New document',
                  outlined: true,
                  onPressed: widget.onCreateDocument,
                ),
                const SizedBox(width: 6),
                if (widget.showCreateButton)
                  Tooltip(
                    message: zh
                        ? '新建会议笔记并开始录音 (Ctrl+N)'
                        : 'New meeting note and start recording (Ctrl+N)',
                    child: VbButton(
                      label: strings.gNewNote,
                      icon: Icons.mic_rounded,
                      variant: VbButtonVariant.primary,
                      size: VbButtonSize.sm,
                      onPressed: widget.onCreateNewNote,
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: VbInput(
              controller: _search,
              focusNode: widget.searchFocusNode,
              onChanged: (v) {
                setState(() => _query = v);
                unawaited(widget.state.meetings.searchTranscripts(v));
              },
              hint: zh ? '搜索标题、要点和转写内容' : 'Search titles, notes & transcripts',
              prefixIcon: Icons.search_rounded,
              suffix: _query.isEmpty
                  ? null
                  : VbIconButton(
                      icon: Icons.close_rounded,
                      size: 26,
                      iconSize: 15,
                      tooltip: zh ? '清除搜索' : 'Clear search',
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    ),
            ),
          ),
          _FilterRow(
            state: state,
            zh: zh,
            folderId: _folderId,
            topicId: _topicId,
            kind: _kind,
            showTrash: _showTrash,
            onKind: (k) => setState(() {
              _showTrash = false;
              _kind = k;
            }),
            onFolder: (id) => setState(() {
              _showTrash = false;
              _folderId = id;
            }),
            onTopic: (id) => setState(() {
              _showTrash = false;
              _topicId = id;
            }),
            onTrash: () => setState(() {
              _showTrash = !_showTrash;
              _folderId = null;
              _topicId = null;
            }),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
              children: [
                if (!sttReady)
                  _NoticeCard(
                    icon: Icons.mic_off_outlined,
                    tone: c.followUpAmber,
                    title: zh ? '还不能转写语音' : 'Speech-to-text not set up',
                    body: zh
                        ? '下载一个本地语音模型（约 0.2–1.5 GB）或填写云端 API 密钥后，录音才会变成文字。'
                        : 'Download an on-device speech model (~0.2–1.5 GB) or add a cloud key so recordings turn into text.',
                    actionLabel: zh ? '去设置' : 'Set up',
                    onAction: widget.onOpenModelSetup,
                  ),
                if (state.cloud.appUpdateRequired)
                  _NoticeCard(
                    icon: Icons.system_update_alt_rounded,
                    tone: c.followUpAmber,
                    title: tx('Update VoxBar to keep using VoxBar Cloud'),
                    body: tx(
                      "This version is too old for VoxBar Cloud's AI features. Recording, transcription and your notes keep working on this device.",
                    ),
                    actionLabel: tx('Download'),
                    onAction: state.updates.openLatest,
                  ),
                if (state.cloud.notice(zh: zh) case final notice
                    when notice.isNotEmpty)
                  _NoticeCard(
                    icon: state.cloud.noticeIsWarning
                        ? Icons.warning_amber_rounded
                        : Icons.campaign_outlined,
                    tone: state.cloud.noticeIsWarning
                        ? c.followUpAmber
                        : c.accent,
                    title: 'VoxBar Cloud',
                    body: notice,
                    bodyLines: 4,
                    onDismiss: () => state.cloud.dismissNotice(zh: zh),
                    dismissTooltip: tx('Close'),
                  ),
                if (state.updates.available case final update?)
                  _NoticeCard(
                    icon: Icons.system_update_alt_rounded,
                    tone: c.accent,
                    title: zh
                        ? 'VoxBar ${update.version} 已发布'
                        : 'VoxBar ${update.version} is available',
                    body: zh
                        ? '你的笔记和设置会保留。'
                        : 'Your notes and settings stay as they are.',
                    actionLabel: zh ? '下载' : 'Download',
                    onAction: state.updates.download,
                    onDismiss: state.updates.dismiss,
                    dismissTooltip: zh ? '跳过这个版本' : 'Skip this version',
                  ),
                if (detected != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
                    child: VbMeetingDetectorBanner(
                      appName: zh ? detected.nameZh : detected.nameEn,
                      eventTitle: state.recording.detectedMeetingEvent?.title,
                      isChinese: zh,
                      compact: true,
                      onStartRecording:
                          widget.onStartDetectedMeeting ??
                          () =>
                              state.recording.startMeetingNoteForDetectedCall(),
                      onDismiss: state.recording.dismissDetectedMeeting,
                    ),
                  ),
                if (live != null && live.id != widget.selectedSessionId)
                  _LiveReturnCard(
                    title: live.title,
                    label: strings.gTapToReturnLive,
                    onTap: () => widget.onSelectSession(live.id),
                  ),
                if (upcoming.isNotEmpty && !_filtered && !_showTrash)
                  _UpcomingCard(
                    event: upcoming.first,
                    zh: zh,
                    brief: MeetingReminderService.briefLine(
                      state.calendar
                              .prepBriefForEvent(upcoming.first.id)
                              ?.summaryMarkdown ??
                          '',
                    ),
                    label: strings.gTakeNotes,
                    onTakeNotes: () async {
                      final session = await state.calendar
                          .takeNotesForCalendarEvent(upcoming.first);
                      if (session != null) widget.onSelectSession(session.id);
                    },
                  ),
                if (_showTrash && notes.isNotEmpty)
                  _TrashBar(state: state, zh: zh, onEmptied: _clearFilters),
                if (!_showTrash)
                  if (state.meetings.projectById(_folderId) case final folder?)
                    _SubjectBanner(state: state, folder: folder),
                if (groups.isEmpty)
                  VbEmptyState(
                    icon: _showTrash
                        ? Icons.delete_outline_rounded
                        : _filtered
                        ? Icons.search_off_rounded
                        : Icons.mic_none_rounded,
                    title: _showTrash
                        ? (zh ? '回收站是空的' : 'Trash is empty')
                        : _filtered
                        ? (zh ? '没有匹配的笔记' : 'No matching notes')
                        : strings.gNoNotesYet,
                    subtitle: _showTrash
                        ? (zh
                              ? '删除的笔记、文档和对话会保留在这里，可随时恢复'
                              : 'Deleted notes, documents and conversations stay here until you empty the trash')
                        : _filtered
                        ? (zh
                              ? '换个关键词，或清除筛选条件'
                              : 'Try another term or clear the filters')
                        : (zh
                              ? '点「新建笔记」开始第一场录音，转写和 AI 纪要会出现在这里。'
                              : 'Tap “New note” to record your first meeting — transcripts and AI notes appear here.'),
                    actionLabel: _filtered || _showTrash
                        ? (zh ? '清除筛选' : 'Clear filters')
                        : strings.gNewNote,
                    onAction: _filtered || _showTrash
                        ? _clearFilters
                        : widget.onCreateNewNote,
                  )
                else
                  for (final group in groups) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                      child: Text(
                        group.$1,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: c.inkMuted,
                        ),
                      ),
                    ),
                    for (final entry in group.$2)
                      if (entry.meeting case final note?)
                        _swipeToTrash(
                          context,
                          id: note.id,
                          enabled:
                              !note.isTrashed &&
                              note.id != state.recording.activeLiveSessionId,
                          onTrash: () =>
                              state.meetings.deleteSessionToTrash(note.id),
                          onUndo: () => state.meetings.restoreSession(note.id),
                          child: NoteListTile(
                            note: note,
                            selected: note.id == widget.selectedSessionId,
                            isLive:
                                note.id == state.recording.activeLiveSessionId,
                            zh: zh,
                            topics: [
                              for (final id in note.topics)
                                if (topicById[id] != null) topicById[id]!,
                            ],
                            onRestore: note.isTrashed
                                ? () => state.meetings.restoreSession(note.id)
                                : null,
                            onTap: () => widget.onSelectSession(note.id),
                          ),
                        )
                      else if (entry.doc case final doc?)
                        _swipeToTrash(
                          context,
                          id: doc.id,
                          enabled: !doc.isDeleted,
                          onTrash: () => state.docs.deleteNote(doc.id),
                          onUndo: () => state.docs.restoreNote(doc.id),
                          child: _DocumentTile(
                            doc: doc,
                            zh: zh,
                            selected: doc.id == widget.selectedSessionId,
                            onRestore: doc.isDeleted
                                ? () => state.docs.restoreNote(doc.id)
                                : null,
                            onTap: () => widget.onSelectSession(doc.id),
                          ),
                        )
                      else if (entry.chat case final chat?)
                        _ChatTrashTile(
                          chat: chat,
                          zh: zh,
                          onRestore: () =>
                              state.chat.restoreChatThread(chat.id),
                        ),
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A phone: swipe a row left to move it to the trash (with Undo), as in
  /// the system's mail and notes apps.
  Widget _swipeToTrash(
    BuildContext context, {
    required String id,
    required bool enabled,
    required Future<void> Function() onTrash,
    required Future<void> Function() onUndo,
    required Widget child,
  }) {
    if (!enabled || !VbNative.isPhone(context)) return child;
    final c = context.vox;
    final zh = widget.state.settings.uiLocale.startsWith('zh');
    return Dismissible(
      key: ValueKey('swipe-$id'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(
          color: c.liveRed,
          borderRadius: BorderRadius.circular(VbRadius.lg),
        ),
        child: Icon(Icons.delete_outline_rounded, color: c.onColor),
      ),
      onDismissed: (_) async {
        VbNative.haptic();
        // After the trash's own message, so Undo stays on screen.
        await onTrash();
        if (!context.mounted) return;
        VbToast.show(
          context,
          zh ? '已移到回收站' : 'Moved to trash',
          actionLabel: zh ? '撤销' : 'Undo',
          onAction: () => unawaited(onUndo()),
        );
      },
      child: child,
    );
  }

  List<(String, List<NoteEntry>)> _groupByDate(
    List<NoteEntry> notes,
    VoxStrings strings,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final weekStart = today.subtract(const Duration(days: 6));
    final buckets = <String, List<NoteEntry>>{
      strings.gToday: [],
      strings.gYesterday: [],
      strings.gThisWeek: [],
      strings.gEarlier: [],
    };
    for (final note in notes) {
      final d = DateTime(note.date.year, note.date.month, note.date.day);
      final key = !d.isBefore(today)
          ? strings.gToday
          : !d.isBefore(yesterday)
          ? strings.gYesterday
          : !d.isBefore(weekStart)
          ? strings.gThisWeek
          : strings.gEarlier;
      buckets[key]!.add(note);
    }
    return [
      for (final e in buckets.entries)
        if (e.value.isNotEmpty) (e.key, e.value),
    ];
  }
}

/// Folder and topic filters as two compact menus instead of chip rows.
class _FilterRow extends StatelessWidget {
  const _FilterRow({
    required this.state,
    required this.zh,
    required this.folderId,
    required this.topicId,
    required this.kind,
    required this.showTrash,
    required this.onKind,
    required this.onFolder,
    required this.onTopic,
    required this.onTrash,
  });

  final AppState state;
  final bool zh;
  final String? folderId;
  final String? topicId;
  final NoteKind kind;
  final bool showTrash;
  final ValueChanged<NoteKind> onKind;
  final ValueChanged<String?> onFolder;
  final ValueChanged<String?> onTopic;
  final VoidCallback onTrash;

  @override
  Widget build(BuildContext context) {
    final folders = state.meetings.projects.where((p) => !p.isTrashed).toList();
    final folder = folders.where((f) => f.id == folderId).firstOrNull;
    final topic = state.meetings.topics
        .where((t) => t.id == topicId)
        .firstOrNull;
    final trashCount =
        state.meetings.trashedSessions.length +
        state.docs.trashedNotes.length +
        state.chat.trashedChatThreads.length;
    final kindLabel = switch (kind) {
      NoteKind.all => zh ? '全部' : 'All',
      NoteKind.meetings => zh ? '会议' : 'Meetings',
      NoteKind.documents => zh ? '文档' : 'Documents',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 4),
      child: Row(
        children: [
          Flexible(
            child: _MenuChip<NoteKind>(
              icon: Icons.notes_rounded,
              label: kindLabel,
              active: kind != NoteKind.all,
              tooltip: zh ? '按类型筛选' : 'Filter by type',
              items: [
                (NoteKind.all, Icons.notes_rounded, zh ? '全部' : 'All'),
                (
                  NoteKind.meetings,
                  Icons.mic_none_rounded,
                  zh ? '会议' : 'Meetings',
                ),
                (
                  NoteKind.documents,
                  Icons.description_outlined,
                  zh ? '文档' : 'Documents',
                ),
              ],
              onSelected: onKind,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: _MenuChip<String?>(
              icon: Icons.folder_outlined,
              label: showTrash
                  ? (zh ? '回收站' : 'Trash')
                  : folder?.name ?? (zh ? '文件夹' : 'Folder'),
              active: folder != null || showTrash,
              tooltip: zh ? '按文件夹筛选' : 'Filter by folder',
              items: [
                (null, Icons.inbox_outlined, zh ? '全部文件夹' : 'All folders'),
                for (final f in folders) (f.id, subjectIcon(f.kind), f.name),
                (
                  '__new',
                  Icons.create_new_folder_outlined,
                  zh ? '新建文件夹…' : 'New folder…',
                ),
                if (trashCount > 0 || showTrash)
                  (
                    '__trash',
                    Icons.delete_outline_rounded,
                    zh ? '回收站 ($trashCount)' : 'Trash ($trashCount)',
                  ),
              ],
              onSelected: (value) {
                if (value == '__new') {
                  WorkspaceProjectModal.show(context, state);
                } else if (value == '__trash') {
                  onTrash();
                } else {
                  onFolder(value);
                }
              },
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: _MenuChip<String?>(
              icon: Icons.sell_outlined,
              label: topic != null ? tx(topic.name) : (zh ? '标签' : 'Tag'),
              active: topic != null,
              tooltip: zh ? '按标签筛选' : 'Filter by tag',
              items: [
                (null, Icons.clear_all_rounded, zh ? '全部标签' : 'All tags'),
                for (final t in state.meetings.topics)
                  (t.id, Icons.sell_outlined, tx(t.name)),
                ('__new', Icons.add_rounded, zh ? '新建标签…' : 'New tag…'),
              ],
              onSelected: (value) {
                if (value == '__new') {
                  WorkspaceTopicModal.show(context, state);
                } else {
                  onTopic(value);
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuChip<T> extends StatelessWidget {
  const _MenuChip({
    required this.icon,
    required this.label,
    required this.items,
    required this.onSelected,
    required this.tooltip,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final List<(T, IconData, String)> items;
  final ValueChanged<T> onSelected;
  final String tooltip;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return PopupMenuButton<int>(
      tooltip: tooltip,
      position: PopupMenuPosition.under,
      onSelected: (i) => onSelected(items[i].$1),
      itemBuilder: (_) => [
        for (var i = 0; i < items.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 40,
            child: Row(
              children: [
                Icon(items[i].$2, size: 17, color: c.inkSecondary),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(items[i].$3, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active ? c.oliveSoft : c.surface,
          borderRadius: BorderRadius.circular(VbRadius.sm),
          border: Border.all(color: active ? c.oliveBorder : c.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? c.olive : c.inkSecondary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: VbFont.label,
                  fontWeight: FontWeight.w600,
                  color: active ? c.ink : c.inkSecondary,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.expand_more_rounded, size: 16, color: c.inkMuted),
          ],
        ),
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.icon,
    required this.tone,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
    this.onDismiss,
    this.dismissTooltip,
    this.bodyLines = 2,
  });

  final IconData icon;
  final Color tone;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;
  final int bodyLines;
  final VoidCallback? onDismiss;
  final String? dismissTooltip;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: tone.withAlpha(22),
        borderRadius: BorderRadius.circular(VbRadius.lg),
        border: Border.all(color: tone.withAlpha(90)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: tone),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: VbFont.body,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  maxLines: bodyLines,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.small,
                    height: 1.35,
                    color: c.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Beside the text, so the card stays short above the list.
          if (actionLabel != null && onAction != null)
            VbButton(
              label: actionLabel!,
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.xs,
              onPressed: onAction,
            ),
          if (onDismiss != null)
            VbIconButton(
              icon: Icons.close_rounded,
              size: 28,
              iconSize: 15,
              tooltip: dismissTooltip,
              onPressed: onDismiss,
            ),
        ],
      ),
    );
  }
}

class _LiveReturnCard extends StatelessWidget {
  const _LiveReturnCard({
    required this.title,
    required this.label,
    required this.onTap,
  });

  final String title;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(VbRadius.lg),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: c.liveRed.withAlpha(18),
            borderRadius: BorderRadius.circular(VbRadius.lg),
            border: Border.all(color: c.liveRed.withAlpha(80)),
          ),
          child: Row(
            children: [
              Icon(
                Icons.fiber_manual_record_rounded,
                size: 12,
                color: c.liveRed,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.body,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
              ),
              Text(
                label,
                style: TextStyle(
                  fontSize: VbFont.caption,
                  fontWeight: FontWeight.w600,
                  color: c.liveRed,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UpcomingCard extends StatelessWidget {
  const _UpcomingCard({
    required this.event,
    required this.zh,
    this.brief = '',
    required this.label,
    required this.onTakeNotes,
  });

  final CalendarEventRecord event;
  final bool zh;

  /// The first point of the meeting's prep brief.
  final String brief;
  final String label;
  final VoidCallback onTakeNotes;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final time = DateFormat(zh ? 'HH:mm' : 'h:mm a').format(event.startsAt);
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      padding: const EdgeInsets.fromLTRB(12, 9, 9, 9),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(VbRadius.lg),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Icon(Icons.event_outlined, size: 18, color: c.olive),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  zh ? '即将开始 · $time' : 'Coming up · $time',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: c.olive,
                  ),
                ),
                Text(
                  event.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.body,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                if (brief.isNotEmpty)
                  Text(
                    brief,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: VbFont.small,
                      color: c.inkSecondary,
                    ),
                  ),
              ],
            ),
          ),
          VbButton(
            label: label,
            icon: Icons.mic_none_rounded,
            variant: VbButtonVariant.secondary,
            size: VbButtonSize.xs,
            onPressed: onTakeNotes,
          ),
        ],
      ),
    );
  }
}

class _TrashBar extends StatelessWidget {
  const _TrashBar({
    required this.state,
    required this.zh,
    required this.onEmptied,
  });

  final AppState state;
  final bool zh;
  final VoidCallback onEmptied;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              zh ? '可以恢复，或永久删除' : 'Restore items or delete them permanently',
              style: TextStyle(fontSize: VbFont.caption, color: c.inkMuted),
            ),
          ),
          VbButton(
            label: zh ? '清空回收站' : 'Empty trash',
            icon: Icons.delete_forever_outlined,
            variant: VbButtonVariant.danger,
            size: VbButtonSize.xs,
            onPressed: () async {
              final ok = await VbConfirmModal.show(
                context,
                title: zh ? '清空回收站？' : 'Empty trash?',
                message: zh ? '将永久删除回收站中的笔记、文档和对话，此操作不可撤销。' : 'Notes, documents and conversations in the trash will be permanently deleted.',
                confirmLabel: zh ? '永久删除' : 'Delete forever',
                destructive: true,
              );
              if (ok) {
                await state.emptyTrash();
                onEmptied();
              }
            },
          ),
        ],
      ),
    );
  }
}

/// One note in the feed: title, time/duration, status icons, one-line preview.
class NoteListTile extends StatelessWidget {
  const NoteListTile({
    super.key,
    required this.note,
    required this.selected,
    required this.isLive,
    required this.zh,
    required this.onTap,
    this.topics = const [],
    this.onRestore,
  });

  final SessionRecord note;
  final bool selected;
  final bool isLive;
  final bool zh;
  final VoidCallback onTap;
  final List<TopicRecord> topics;
  final VoidCallback? onRestore;

  static String _shortDuration(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final mins = seconds ~/ 60;
    if (mins < 60) return '${mins}m';
    final hrs = mins ~/ 60;
    final rem = mins % 60;
    return rem == 0 ? txf('{0}h', [hrs]) : txf('{0}h {1}m', [hrs, rem]);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final preview = (note.summary?.overview ?? '').trim().isNotEmpty
        ? note.summary!.overview.trim()
        : note.liveNotes.trim();
    final time = DateFormat(zh ? 'HH:mm' : 'h:mm a').format(note.createdAt);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? c.surface : Colors.transparent,
        borderRadius: BorderRadius.circular(VbRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(VbRadius.md),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(VbRadius.md),
              border: Border.all(
                color: selected ? c.oliveBorder : Colors.transparent,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (isLive)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Tooltip(
                          message: zh ? '正在录音' : 'Recording',
                          child: Icon(
                            Icons.fiber_manual_record_rounded,
                            size: 10,
                            color: c.liveRed,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        note.title.trim().isEmpty
                            ? (zh ? '未命名笔记' : 'Untitled')
                            : note.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: VbFont.bodyStrong,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                    ),
                    if (note.summary != null)
                      Tooltip(
                        message: zh ? '已生成 AI 纪要' : 'AI notes ready',
                        child: Padding(
                          padding: const EdgeInsets.only(left: 5),
                          child: Icon(
                            Icons.auto_awesome_rounded,
                            size: 12,
                            color: c.olive,
                          ),
                        ),
                      ),
                    if (note.privateAiOnly)
                      Tooltip(
                        message: zh ? '仅本地 AI 处理' : 'Processed on-device only',
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Icon(
                            Icons.lock_outline_rounded,
                            size: 12,
                            color: c.inkMuted,
                          ),
                        ),
                      ),
                    const SizedBox(width: 6),
                    Text(
                      note.durationSeconds > 0
                          ? '$time · ${_shortDuration(note.durationSeconds)}'
                          : time,
                      style: VoxbarTypography.mono(
                        fontSize: VbFont.micro,
                        fontWeight: FontWeight.w400,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                ),
                if (preview.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    preview.replaceAll('\n', ' '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: VbFont.small,
                      color: c.inkSecondary,
                    ),
                  ),
                ],
                if (topics.isNotEmpty || onRestore != null) ...[
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final t in topics.take(3))
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  VbColorDot(
                                    color: VbColorToken.resolveColor(
                                      t.colorHex,
                                    ),
                                    size: 7,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    tx(t.name),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      if (onRestore != null)
                        VbButton(
                          label: zh ? '恢复' : 'Restore',
                          icon: Icons.restore_rounded,
                          variant: VbButtonVariant.secondary,
                          size: VbButtonSize.xs,
                          onPressed: onRestore,
                        ),
                    ],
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

/// A document in the feed: title, time and the first line.
class _DocumentTile extends StatelessWidget {
  const _DocumentTile({
    required this.doc,
    required this.zh,
    required this.selected,
    required this.onTap,
    this.onRestore,
  });

  final NoteRecord doc;
  final bool zh;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final preview = doc.content
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'^[#>\-*\s\[\]xX]+'), '').trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    final time = DateFormat(zh ? 'HH:mm' : 'h:mm a').format(doc.updatedAt);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? c.surface : Colors.transparent,
        borderRadius: BorderRadius.circular(VbRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(VbRadius.md),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(VbRadius.md),
              border: Border.all(
                color: selected ? c.oliveBorder : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  doc.isPinned
                      ? Icons.push_pin_rounded
                      : Icons.description_outlined,
                  size: 15,
                  color: c.inkMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        doc.title.trim().isEmpty
                            ? (zh ? '无标题文档' : 'Untitled document')
                            : doc.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: VbFont.bodyStrong,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                      if (preview.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: VbFont.small,
                            color: c.inkSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (onRestore != null)
                  VbButton(
                    label: zh ? '恢复' : 'Restore',
                    icon: Icons.restore_rounded,
                    variant: VbButtonVariant.secondary,
                    size: VbButtonSize.xs,
                    onPressed: onRestore,
                  )
                else
                  Text(
                    time,
                    style: VoxbarTypography.mono(
                      fontSize: VbFont.micro,
                      fontWeight: FontWeight.w400,
                      color: c.inkMuted,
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

/// A deleted Ask AI conversation in the trash.
class _ChatTrashTile extends StatelessWidget {
  const _ChatTrashTile({
    required this.chat,
    required this.zh,
    required this.onRestore,
  });

  final ChatThread chat;
  final bool zh;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
      child: Row(
        children: [
          Icon(Icons.forum_outlined, size: 15, color: c.inkMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              chat.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: VbFont.bodyStrong,
                fontWeight: FontWeight.w600,
                color: c.ink,
              ),
            ),
          ),
          VbButton(
            label: zh ? '恢复' : 'Restore',
            icon: Icons.restore_rounded,
            variant: VbButtonVariant.secondary,
            size: VbButtonSize.xs,
            onPressed: onRestore,
          ),
        ],
      ),
    );
  }
}

/// The open folder's page: what it is about and where things stand.
class _SubjectBanner extends StatelessWidget {
  const _SubjectBanner({required this.state, required this.folder});

  final AppState state;
  final Project folder;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final zh = state.isZh;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      child: Material(
        color: c.surface,
        borderRadius: BorderRadius.circular(VbRadius.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(VbRadius.lg),
          onTap: () => SubjectPage.open(context, state, folder.id),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(VbRadius.lg),
              border: Border.all(color: c.border),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(subjectIcon(folder.kind), size: 18, color: c.olive),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${folder.name} · ${SubjectKind.label(folder.kind, zh: zh)}',
                        style: TextStyle(
                          fontSize: VbFont.body,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        folder.state.isNotEmpty
                            ? folder.state
                            : tx(
                                'Open its page: where things stand, outputs across its meetings, the next meeting.',
                              ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: VbFont.small,
                          height: 1.4,
                          color: c.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: c.inkMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
