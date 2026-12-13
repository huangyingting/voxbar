import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../foundation/state_selector.dart';
import '../widgets/workspace_switcher.dart';
import '../workspace/workspace_session_modals.dart';
import '../../l10n/ui_text.dart';

/// The notes list: one search field, one compact filter row, the note feed
/// grouped by date, and contextual cards (live recording, detected meeting,
/// next calendar event, missing speech model) only when they apply.
class NotesListPane extends StatefulWidget {
  const NotesListPane({
    super.key,
    required this.state,
    required this.selectedSessionId,
    required this.onSelectSession,
    required this.onCreateNewNote,
    required this.onOpenModelSetup,
    this.onStartDetectedMeeting,
    this.searchFocusNode,
    this.showCreateButton = true,
  });

  final AppState state;
  final String? selectedSessionId;
  final ValueChanged<String> onSelectSession;
  final VoidCallback onCreateNewNote;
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
  bool _showTrash = false;

  bool get _filtered =>
      _query.trim().isNotEmpty || _folderId != null || _topicId != null;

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
      _showTrash = false;
    });
  }

  /// Everything this pane renders; it rebuilds only when one of these change.
  List<Object?> _select() {
    final s = widget.state;
    final readiness = s.models.modelReadiness;
    return [
      s.settings.uiLocale,
      s.meetings.sessions,
      s.meetings.projects,
      s.meetings.topics,
      s.meetings.activeWorkspaces,
      s.recording.activeLiveSessionId,
      s.calendar.upcomingCalendarEvents,
      readiness.sttReady,
      s.recording.detectedMeetingApp?.appId,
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
    final notes = state.meetings.workspaceNotes(
      folderId: _showTrash ? null : _folderId,
      topicId: _showTrash ? null : _topicId,
      query: _query,
      onlyTrashed: _showTrash,
    );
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
            showTrash: _showTrash,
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
                if (detected != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
                    child: VbMeetingDetectorBanner(
                      appName: zh ? detected.nameZh : detected.nameEn,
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
                    label: strings.gTakeNotes,
                    onTakeNotes: () async {
                      final session = await state.calendar
                          .takeNotesForCalendarEvent(upcoming.first);
                      if (session != null) widget.onSelectSession(session.id);
                    },
                  ),
                if (_showTrash && notes.isNotEmpty)
                  _TrashBar(state: state, zh: zh, onEmptied: _clearFilters),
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
                              ? '删除的笔记会在这里保留，可随时恢复'
                              : 'Deleted notes stay here until you empty the trash')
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
                    for (final note in group.$2)
                      NoteListTile(
                        note: note,
                        selected: note.id == widget.selectedSessionId,
                        isLive: note.id == state.recording.activeLiveSessionId,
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
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<(String, List<SessionRecord>)> _groupByDate(
    List<SessionRecord> notes,
    VoxStrings strings,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final weekStart = today.subtract(const Duration(days: 6));
    final buckets = <String, List<SessionRecord>>{
      strings.gToday: [],
      strings.gYesterday: [],
      strings.gThisWeek: [],
      strings.gEarlier: [],
    };
    for (final note in notes) {
      final d = DateTime(
        note.createdAt.year,
        note.createdAt.month,
        note.createdAt.day,
      );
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
    required this.showTrash,
    required this.onFolder,
    required this.onTopic,
    required this.onTrash,
  });

  final AppState state;
  final bool zh;
  final String? folderId;
  final String? topicId;
  final bool showTrash;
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
    final trashCount = state.meetings.trashedSessions.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 4),
      child: Row(
        children: [
          Flexible(
            child: _MenuChip<String?>(
              icon: Icons.folder_outlined,
              label: showTrash
                  ? (zh ? '回收站' : 'Trash')
                  : folder?.name ?? (zh ? '全部笔记' : 'All notes'),
              active: folder != null || showTrash,
              tooltip: zh ? '按文件夹筛选' : 'Filter by folder',
              items: [
                (null, Icons.inbox_outlined, zh ? '全部笔记' : 'All notes'),
                for (final f in folders) (f.id, Icons.folder_outlined, f.name),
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
              label: topic != null ? tx(topic.name) : (zh ? '主题' : 'Topic'),
              active: topic != null,
              tooltip: zh ? '按主题标签筛选' : 'Filter by topic',
              items: [
                (null, Icons.clear_all_rounded, zh ? '全部主题' : 'All topics'),
                for (final t in state.meetings.topics)
                  (t.id, Icons.sell_outlined, tx(t.name)),
                ('__new', Icons.add_rounded, zh ? '新建主题…' : 'New topic…'),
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
          borderRadius: BorderRadius.circular(8),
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
                  fontSize: 12.5,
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
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final Color tone;
  final String title;
  final String body;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: tone.withAlpha(22),
        borderRadius: BorderRadius.circular(12),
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
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: c.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Beside the text, so the card stays short above the list.
          VbButton(
            label: actionLabel,
            variant: VbButtonVariant.secondary,
            size: VbButtonSize.xs,
            onPressed: onAction,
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
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: c.liveRed.withAlpha(18),
            borderRadius: BorderRadius.circular(12),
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
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
              ),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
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
    required this.label,
    required this.onTakeNotes,
  });

  final CalendarEventRecord event;
  final bool zh;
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
        borderRadius: BorderRadius.circular(12),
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
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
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
              zh
                  ? '回收站中的笔记可恢复或永久删除'
                  : 'Restore notes or delete them permanently',
              style: TextStyle(fontSize: 11.5, color: c.inkMuted),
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
                message: zh
                    ? '将永久删除回收站中的所有笔记，此操作不可撤销。'
                    : 'All notes in the trash will be permanently deleted.',
                confirmLabel: zh ? '永久删除' : 'Delete forever',
                destructive: true,
              );
              if (ok) {
                await state.meetings.emptySessionTrash();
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
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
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
                          fontSize: 13.5,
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
                        fontSize: 10.5,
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
                    style: TextStyle(fontSize: 12, color: c.inkSecondary),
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
