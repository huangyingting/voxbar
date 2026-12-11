import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_setup_sheet.dart';
import 'granola_ask_sheet.dart';
import 'granola_settings_sheet.dart';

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
class GranolaHomeView extends StatefulWidget {
  const GranolaHomeView({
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
  State<GranolaHomeView> createState() => _GranolaHomeViewState();
}

class _GranolaHomeViewState extends State<GranolaHomeView> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _folderId;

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
    final notes = state.granolaNotes(folderId: _folderId, query: _query);
    final groups = _groupNotesByDate(notes, strings);
    final folders = state.projects.where((p) => !p.isTrashed).toList();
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
                    VbModelStatusPill(
                      label: modelPillLabel,
                      isReady: readiness.allReady,
                      isHybrid: readiness.isHybridMode,
                      onTap: () => ModelSetupSheet.show(context, state),
                    ),
                  ],
                  IconButton(
                    tooltip: strings.gAskAnything,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: () => GranolaAskSheet.show(
                      context,
                      state,
                      folderId: _folderId,
                    ),
                    icon: Icon(
                      Icons.auto_awesome_outlined,
                      size: 18,
                      color: colors.inkSecondary,
                    ),
                  ),
                  IconButton(
                    tooltip: strings.navSettings,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: () => GranolaSettingsSheet.show(
                      context,
                      state,
                      onOpenFullSettings: widget.onSelectModule != null
                          ? () => widget.onSelectModule!(
                                VbWorkspaceModule.settings,
                              )
                          : null,
                    ),
                    icon: Icon(
                      Icons.tune_rounded,
                      size: 18,
                      color: colors.inkSecondary,
                    ),
                  ),
                ],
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
                      state.startGranolaNoteForDetectedMeeting();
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
              child: TextField(
                controller: _searchController,
                focusNode: widget.searchFocusNode,
                onChanged: (v) => setState(() => _query = v),
                style: TextStyle(fontSize: 13.5, color: colors.ink),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: widget.compactRail
                      ? '${strings.gSearchNotesHint} (Ctrl+K)'
                      : strings.gSearchNotesHint,
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: colors.inkMuted,
                  ),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: colors.inkMuted,
                          ),
                        ),
                ),
              ),
            ),
            if (folders.isNotEmpty)
              SizedBox(
                height: 34,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _FolderChip(
                      label: strings.gAllNotes,
                      selected: _folderId == null,
                      onTap: () => setState(() => _folderId = null),
                    ),
                    const SizedBox(width: 6),
                    for (final folder in folders) ...[
                      _FolderChip(
                        label: folder.name,
                        selected: _folderId == folder.id,
                        onTap: () => setState(() => _folderId = folder.id),
                      ),
                      const SizedBox(width: 6),
                    ],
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
                        Text(
                          strings.gTapToReturnLive,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: colors.olive,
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
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 48, 12, 24),
                      child: Column(
                        children: [
                          Icon(
                            (_query.trim().isNotEmpty || _folderId != null)
                                ? Icons.search_off_rounded
                                : Icons.edit_note_rounded,
                            size: 36,
                            color: colors.inkMuted.withAlpha(170),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            (_query.trim().isNotEmpty || _folderId != null)
                                ? (isZh ? '未找到匹配的笔记' : 'No matching notes')
                                : strings.gNoNotesYet,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: colors.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            (_query.trim().isNotEmpty || _folderId != null)
                                ? (isZh
                                    ? '尝试更换关键词或清除文件夹筛选'
                                    : 'Try another search term or clear active filters')
                                : strings.gNoNotesHint,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.5,
                              color: colors.inkMuted,
                            ),
                          ),
                          if (_query.trim().isNotEmpty ||
                              _folderId != null) ...[
                            const SizedBox(height: 12),
                            TextButton.icon(
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _query = '';
                                  _folderId = null;
                                });
                              },
                              icon: const Icon(Icons.filter_alt_off_rounded,
                                  size: 16),
                              label: Text(isZh ? '清除筛选' : 'Clear filters'),
                            ),
                          ],
                        ],
                      ),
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
                          onTap: () => widget.onSelectSession(note.id),
                        ),
                    ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: widget.onCreateNewNote,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.olive,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.mic_none_rounded, size: 18),
                  label: Text(
                    strings.gNewNote,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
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

class _FolderChip extends StatelessWidget {
  const _FolderChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? colors.oliveSoft : colors.paper,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? colors.oliveBorder : colors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? colors.olive : colors.inkSecondary,
          ),
        ),
      ),
    );
  }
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
          TextButton(
            style: TextButton.styleFrom(
              backgroundColor: colors.oliveSoft,
              foregroundColor: colors.olive,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 32),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: onTakeNotes,
            child: Text(
              strings.gTakeNotes,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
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
  });

  final SessionRecord note;
  final bool selected;
  final bool isLive;
  final bool isZh;
  final VoidCallback onTap;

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
                    Text(
                      note.durationSeconds > 0
                          ? '$timeStr · ${_formatShortDuration(note.durationSeconds)}'
                          : timeStr,
                      style: VoxbarTypography.mono(
                        fontSize: 11,
                        fontWeight: FontWeight.w400,
                        color: colors.inkMuted,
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}
