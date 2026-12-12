import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_setup_sheet.dart';
import '../widgets/workspace_switcher.dart';
import 'workspace_ask_sheet.dart';
import 'workspace_session_modals.dart';
import 'workspace_settings_sheet.dart';

/// Calm chronological meeting-notes feed (doubles as the desktop left rail and
/// mobile home surface).
///
/// Only shows what directly serves taking, finding, and revisiting notes:
/// - Minimal header (VoxBar brand, [VbModelStatusPill], Ask button, Settings)
/// - Contextual [VbMeetingDetectorBanner] when Teams/Zoom/etc. is detected
/// - Collapsible [VbWorkspaceRailSwitcher] folding Calendar, Tasks, Dictation,
///   Knowledge, Workflows, and Full Settings cleanly out of the way
/// - Single search input & date-grouped meeting notes list
/// - One clear primary button: **New note**
class WorkspaceHomeView extends StatefulWidget {
  const WorkspaceHomeView({
    super.key,
    required this.state,
    required this.selectedSessionId,
    required this.onSelectSession,
    required this.onCreateNewNote,
    this.compactRail = false,
    this.activeModule = VbWorkspaceModule.notes,
    this.workspaceItems = const [],
    this.onSelectModule,
    this.onStartDetectedMeeting,
    this.searchFocusNode,
  });

  final AppState state;
  final String? selectedSessionId;
  final ValueChanged<String> onSelectSession;
  final VoidCallback onCreateNewNote;
  final bool compactRail;
  final VbWorkspaceModule activeModule;
  final List<VbWorkspaceNavItem> workspaceItems;
  final ValueChanged<VbWorkspaceModule>? onSelectModule;
  final VoidCallback? onStartDetectedMeeting;
  final FocusNode? searchFocusNode;

  @override
  State<WorkspaceHomeView> createState() => _WorkspaceHomeViewState();
}

class _WorkspaceHomeViewState extends State<WorkspaceHomeView> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _folderId;
  String? _topicId;
  bool _showTrash = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<_NoteGroup> _groupNotesByDate(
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
      if (!d.isBefore(today)) {
        buckets[strings.gToday]!.add(note);
      } else if (!d.isBefore(yesterday)) {
        buckets[strings.gYesterday]!.add(note);
      } else if (!d.isBefore(weekStart)) {
        buckets[strings.gThisWeek]!.add(note);
      } else {
        buckets[strings.gEarlier]!.add(note);
      }
    }

    return [
      for (final entry in buckets.entries)
        if (entry.value.isNotEmpty) _NoteGroup(entry.key, entry.value),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final isZh = state.settings.uiLocale.startsWith('zh');
    final notes = state.workspaceNotes(
      folderId: _showTrash ? null : _folderId,
      topicId: _showTrash ? null : _topicId,
      query: _query,
      onlyTrashed: _showTrash,
    );
    final groups = _groupNotesByDate(notes, strings);
    final folders = state.projects.where((p) => !p.isTrashed).toList();
    final topics = state.topics;
    final trashedCount = state.trashedSessions.length;
    final upcoming = state.upcomingCalendarEvents;
    final activeLive = state.activeLiveSession;
    final readiness = state.modelReadiness;
    final detectedApp = state.detectedMeetingApp;
    final modelPillLabel = !readiness.allReady
        ? (isZh ? '配置模型' : 'Setup Model')
        : readiness.isHybridMode
            ? (isZh ? '混合模式' : 'Hybrid AI')
            : (!readiness.sttIsCloud && !readiness.llmIsCloud)
                ? (isZh ? '本地模型' : 'On-Device')
                : (isZh ? '云端模型' : 'Cloud AI');
    final topicById = {for (final t in topics) t.id: t};

    return Container(
      color: widget.compactRail ? colors.rail : colors.canvas,
      child: SafeArea(
        right: !widget.compactRail,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: colors.olive,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: const Icon(
                      Icons.graphic_eq_rounded,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'VoxBar',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: colors.ink,
                      ),
                    ),
                  ),
                  if (!widget.compactRail) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: VbModelStatusPill(
                        label: modelPillLabel,
                        isReady: readiness.allReady,
                        isHybrid: readiness.isHybridMode,
                        onTap: () => ModelSetupSheet.show(context, state),
                      ),
                    ),
                  ],
                  VbIconButton(
                    tooltip: isZh ? '听写浮窗 (Ctrl+Shift+V)' : 'Dictation HUD (Ctrl+Shift+V)',
                    icon: Icons.keyboard_voice_outlined,
                    size: 32,
                    iconSize: 17,
                    active: state.dictationOverlayVisible,
                    onPressed: () => state.toggleDictationOverlay(),
                  ),
                  VbIconButton(
                    tooltip: isZh ? '全局 AI 抽屉 (Ctrl+J)' : 'Global AI Drawer (Ctrl+J)',
                    icon: Icons.forum_outlined,
                    size: 32,
                    iconSize: 17,
                    active: state.globalChatDrawerOpen,
                    onPressed: () => state.toggleGlobalChatDrawer(),
                  ),
                  VbIconButton(
                    tooltip: strings.gAskAnything,
                    icon: Icons.auto_awesome_outlined,
                    size: 32,
                    iconSize: 17,
                    onPressed: () => WorkspaceAskSheet.show(
                      context,
                      state,
                      folderId: _folderId,
                    ),
                  ),
                  const SizedBox(width: 2),
                  VbIconButton(
                    tooltip: strings.navSettings,
                    icon: Icons.tune_rounded,
                    size: 32,
                    iconSize: 17,
                    onPressed: () => WorkspaceSettingsSheet.show(
                      context,
                      state,
                      onOpenFullSettings: widget.onSelectModule != null
                          ? () => widget.onSelectModule!(
                                VbWorkspaceModule.settings,
                              )
                          : null,
                    ),
                  ),
                ],
              ),
            ),
            if (state.activeWorkspaces.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: WorkspaceSwitcherTile(
                  state: state,
                  collapsed: false,
                ),
              ),
            if (widget.compactRail)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: VbModelStatusPill(
                  label: modelPillLabel,
                  isReady: readiness.allReady,
                  isHybrid: readiness.isHybridMode,
                  fullWidth: true,
                  onTap: () => ModelSetupSheet.show(context, state),
                ),
              ),
            if (detectedApp != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: VbMeetingDetectorBanner(
                  appName: isZh ? detectedApp.nameZh : detectedApp.nameEn,
                  isChinese: isZh,
                  compact: widget.compactRail,
                  onStartRecording: () {
                    if (widget.onStartDetectedMeeting != null) {
                      widget.onStartDetectedMeeting!();
                    } else {
                      state.startMeetingNoteForDetectedCall();
                    }
                  },
                  onDismiss: () => state.dismissDetectedMeeting(),
                ),
              ),
            if (widget.workspaceItems.isNotEmpty &&
                widget.onSelectModule != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: VbWorkspaceRailSwitcher(
                  activeModule: widget.activeModule,
                  items: widget.workspaceItems,
                  isChinese: isZh,
                  onSelect: widget.onSelectModule!,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
              child: VbInput(
                controller: _searchController,
                focusNode: widget.searchFocusNode,
                onChanged: (v) => setState(() => _query = v),
                hint: widget.compactRail
                    ? '${strings.gSearchNotesHint} (Ctrl+K)'
                    : strings.gSearchNotesHint,
                prefixIcon: Icons.search_rounded,
                suffix: _query.isEmpty
                    ? null
                    : VbIconButton(
                        icon: Icons.close_rounded,
                        size: 26,
                        iconSize: 15,
                        tooltip: isZh ? '清除搜索' : 'Clear search',
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
            ),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  VbChip(
                    label: strings.gAllNotes,
                    selected: !_showTrash && _folderId == null,
                    compact: true,
                    onTap: () => setState(() {
                      _showTrash = false;
                      _folderId = null;
                    }),
                  ),
                  const SizedBox(width: 6),
                  for (final folder in folders) ...[
                    VbChip(
                      label: folder.name,
                      selected: !_showTrash && _folderId == folder.id,
                      compact: true,
                      onTap: () => setState(() {
                        _showTrash = false;
                        _folderId = folder.id;
                      }),
                    ),
                    const SizedBox(width: 6),
                  ],
                  VbChip(
                    label: isZh ? '+ 文件夹' : '+ Folder',
                    compact: true,
                    onTap: () => WorkspaceProjectModal.show(context, state),
                  ),
                  if (trashedCount > 0 || _showTrash) ...[
                    const SizedBox(width: 6),
                    VbChip(
                      label: isZh
                          ? '回收站 ($trashedCount)'
                          : 'Trash ($trashedCount)',
                      icon: Icons.delete_outline_rounded,
                      selected: _showTrash,
                      compact: true,
                      onTap: () => setState(() {
                        _showTrash = !_showTrash;
                        if (_showTrash) {
                          _folderId = null;
                          _topicId = null;
                        }
                      }),
                    ),
                  ],
                ],
              ),
            ),
            if (!_showTrash) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 30,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final topic in topics) ...[
                      VbTopicChip(
                        label: topic.name,
                        colorHex: topic.colorHex,
                        selected: _topicId == topic.id,
                        onTap: () => setState(() {
                          _topicId = _topicId == topic.id ? null : topic.id;
                        }),
                      ),
                      const SizedBox(width: 6),
                    ],
                    VbTopicChip(
                      label: isZh ? '+ 主题' : '+ Topic',
                      colorHex: VbColorToken.palette.first.hex,
                      onTap: () => WorkspaceTopicModal.show(context, state),
                    ),
                  ],
                ),
              ),
            ] else if (trashedCount > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        isZh
                            ? '回收站中的笔记可恢复或永久清空'
                            : 'Restore trashed sessions or empty permanently',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: colors.inkMuted,
                        ),
                      ),
                    ),
                    VbButton(
                      label: isZh ? '清空' : 'Empty',
                      variant: VbButtonVariant.danger,
                      size: VbButtonSize.xs,
                      onPressed: () async {
                        final confirmed = await VbConfirmModal.show(
                          context,
                          title: isZh ? '清空回收站？' : 'Empty session trash?',
                          message: isZh
                              ? '将永久删除回收站中的所有会话，此操作不可撤销。'
                              : 'All trashed sessions will be permanently deleted.',
                          confirmLabel: isZh ? '永久删除' : 'Empty trash',
                          destructive: true,
                        );
                        if (confirmed) {
                          await state.emptySessionTrash();
                          if (mounted) setState(() => _showTrash = false);
                        }
                      },
                    ),
                  ],
                ),
              ),
            if (activeLive != null &&
                activeLive.id != widget.selectedSessionId)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                child: InkWell(
                  onTap: () => widget.onSelectSession(activeLive.id),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: colors.oliveSoft,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.oliveBorder),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: colors.liveRed,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            activeLive.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: colors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          flex: 0,
                          child: Text(
                            strings.gTapToReturnLive,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: colors.olive,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
                children: [
                  if (upcoming.isNotEmpty && _query.isEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
                      child: Text(
                        strings.gComingUp,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.9,
                          color: colors.inkMuted,
                        ),
                      ),
                    ),
                    _UpcomingEventCard(
                      event: upcoming.first,
                      strings: strings,
                      isZh: isZh,
                      onTakeNotes: () async {
                        final session =
                            await state.takeNotesForCalendarEvent(upcoming.first);
                        if (session != null) {
                          widget.onSelectSession(session.id);
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (groups.isEmpty)
                    VbEmptyState(
                      icon: _showTrash
                          ? Icons.delete_outline_rounded
                          : (_query.trim().isNotEmpty ||
                                  _folderId != null ||
                                  _topicId != null)
                              ? Icons.search_off_rounded
                              : Icons.edit_note_rounded,
                      title: _showTrash
                          ? (isZh ? '回收站为空' : 'Trash is empty')
                          : (_query.trim().isNotEmpty ||
                                  _folderId != null ||
                                  _topicId != null)
                              ? (isZh ? '未找到匹配的笔记' : 'No matching notes')
                              : strings.gNoNotesYet,
                      subtitle: _showTrash
                          ? (isZh
                              ? '删除的会议记录会暂存在这里'
                              : 'Deleted sessions will appear here for recovery')
                          : (_query.trim().isNotEmpty ||
                                  _folderId != null ||
                                  _topicId != null)
                              ? (isZh
                                  ? '尝试更换关键词或清除文件夹/主题筛选'
                                  : 'Try another search term or clear active filters')
                              : strings.gNoNotesHint,
                      actionLabel: (!_showTrash &&
                              (_query.trim().isNotEmpty ||
                                  _folderId != null ||
                                  _topicId != null))
                          ? (isZh ? '清除筛选' : 'Clear filters')
                          : null,
                      onAction: (!_showTrash &&
                              (_query.trim().isNotEmpty ||
                                  _folderId != null ||
                                  _topicId != null))
                          ? () {
                              _searchController.clear();
                              setState(() {
                                _query = '';
                                _folderId = null;
                                _topicId = null;
                              });
                            }
                          : null,
                    )
                  else
                    for (final group in groups) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
                        child: Text(
                          group.label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.9,
                            color: colors.inkMuted,
                          ),
                        ),
                      ),
                      for (final note in group.notes)
                        _NoteListTile(
                          note: note,
                          selected: widget.compactRail &&
                              note.id == widget.selectedSessionId,
                          isLive: note.id == state.activeLiveSessionId,
                          isZh: isZh,
                          topics: [
                            for (final tid in note.topics)
                              if (topicById[tid] != null) topicById[tid]!,
                          ],
                          onRestore: note.isTrashed
                              ? () => state.restoreSession(note.id)
                              : null,
                          onTap: () => widget.onSelectSession(note.id),
                        ),
                    ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: VbButton(
                label: strings.gNewNote,
                icon: Icons.mic_none_rounded,
                variant: VbButtonVariant.primary,
                size: VbButtonSize.lg,
                fullWidth: true,
                onPressed: widget.onCreateNewNote,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoteGroup {
  const _NoteGroup(this.label, this.notes);

  final String label;
  final List<SessionRecord> notes;
}

class _UpcomingEventCard extends StatelessWidget {
  const _UpcomingEventCard({
    required this.event,
    required this.strings,
    required this.isZh,
    required this.onTakeNotes,
  });

  final CalendarEventRecord event;
  final VoxStrings strings;
  final bool isZh;
  final VoidCallback onTakeNotes;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final timeStr =
        DateFormat(isZh ? 'HH:mm' : 'h:mm a').format(event.startsAt);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.paper,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  timeStr,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: colors.olive,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  event.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          VbButton(
            label: strings.gTakeNotes,
            variant: VbButtonVariant.secondary,
            size: VbButtonSize.xs,
            onPressed: onTakeNotes,
          ),
        ],
      ),
    );
  }
}

class _NoteListTile extends StatelessWidget {
  const _NoteListTile({
    required this.note,
    required this.selected,
    required this.isLive,
    required this.isZh,
    required this.onTap,
    this.topics = const [],
    this.onRestore,
  });

  final SessionRecord note;
  final bool selected;
  final bool isLive;
  final bool isZh;
  final VoidCallback onTap;
  final List<TopicRecord> topics;
  final VoidCallback? onRestore;

  String _formatShortDuration(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final mins = seconds ~/ 60;
    if (mins < 60) return '${mins}m';
    final hrs = mins ~/ 60;
    final rem = mins % 60;
    return rem == 0 ? '${hrs}h' : '${hrs}h${rem}m';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final preview = (note.summary?.overview ?? '').trim().isNotEmpty
        ? note.summary!.overview.trim()
        : note.liveNotes.trim();
    final timeStr =
        DateFormat(isZh ? 'HH:mm' : 'h:mm a').format(note.createdAt);
    final hasSummary = note.summary != null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? colors.paper : Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: selected ? colors.border : Colors.transparent,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (isLive) ...[
                      Container(
                        width: 7,
                        height: 7,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: colors.liveRed,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                    Expanded(
                      child: Text(
                        note.title.trim().isEmpty ? 'Untitled' : note.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color: colors.ink,
                        ),
                      ),
                    ),
                    if (hasSummary) ...[
                      const SizedBox(width: 5),
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 12,
                        color: colors.olive,
                      ),
                    ],
                    if (note.privateAiOnly) ...[
                      const SizedBox(width: 4),
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 12,
                        color: colors.inkMuted,
                      ),
                    ],
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: Text(
                        note.durationSeconds > 0
                            ? '$timeStr · ${_formatShortDuration(note.durationSeconds)}'
                            : timeStr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VoxbarTypography.mono(
                          fontSize: 11,
                          fontWeight: FontWeight.w400,
                          color: colors.inkMuted,
                        ),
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
                      fontSize: 12.5,
                      color: colors.inkSecondary,
                    ),
                  ),
                ],
                if (topics.isNotEmpty || onRestore != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final t in topics.take(3))
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  VbColorDot(
                                    color: VbColorToken.resolveColor(t.colorHex),
                                    size: 7,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    t.name,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colors.inkMuted,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      if (onRestore != null)
                        VbButton(
                          label: isZh ? '恢复' : 'Restore',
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
