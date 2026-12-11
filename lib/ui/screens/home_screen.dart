import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../widgets/vox_design_kit.dart';
import 'new_session_dialog.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.state});

  final AppState state;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _templateFilter = 'all';

  String _greeting(VoxStrings strings) {
    final hour = DateTime.now().hour;
    if (strings.isChinese) {
      if (hour < 12) return '早上好';
      if (hour < 18) return '下午好';
      return '晚上好';
    }
    if (hour < 12) return 'Good morning';
    if (hour < 18) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final isCompact = MediaQuery.sizeOf(context).width < 600;
    final pendingCount = state.pendingSuggestions.length;
    final openItems = state.actionItems.where((a) => !a.isDone).toList();
    final upcoming = state.upcomingSessions;
    final workspaceAnalytics = state.computeWorkspaceAnalytics();

    var recent = state.sessions
        .where((s) => s.status != SessionStatus.scheduled)
        .toList();
    if (state.selectedProjectFilter != null) {
      recent = recent
          .where((s) => s.projectId == state.selectedProjectFilter)
          .toList();
    }
    if (_templateFilter != 'all') {
      recent = recent.where((s) => s.templateId == _templateFilter).toList();
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        isCompact ? 16 : 24,
        isCompact ? 14 : 20,
        isCompact ? 16 : 24,
        isCompact ? 88 : 48,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Warm-editorial Studio Hero Banner
              VoxHeroBanner(
                eyebrow: strings.isChinese
                    ? '本地隐私 · 随身对话工作台 · ${state.settings.activeAsrModelId}'
                    : 'LOCAL-FIRST STUDIO · ${state.settings.activeAsrModelId}',
                title:
                    '${_greeting(strings)}${strings.isChinese ? '，' : ', '}${state.settings.userName}',
                subtitle: strings.isChinese
                    ? '随时录制、双语实时字幕、智能术语纠错与可溯源 AI 问答，一切留在你的设备中。'
                    : 'Record anywhere with live bilingual captions, smart glossary correction, and source-grounded AI.',
                actions: [
                  FilledButton.icon(
                    onPressed: () => state.quickStartPocketRecording(),
                    icon: const Icon(Icons.mic_rounded, size: 18),
                    label: Text(strings.homeStartPocketMic),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => NewSessionDialog.show(context, state),
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: Text(strings.homeStartSession),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => state.navigateTo(AppSection.dictation),
                    icon: const Icon(Icons.record_voice_over_outlined, size: 18),
                    label: Text(strings.homeOpenDictation),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => state.createNote(
                      title: strings.quickNote,
                      templateName: 'Blank note',
                    ),
                    icon: const Icon(Icons.note_add_outlined, size: 18),
                    label: Text(strings.quickNote),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => state.createChatThread(),
                    icon: const Icon(Icons.chat_bubble_outline, size: 17),
                    label: Text(strings.newChat),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // 4-Tile Studio KPI Strip
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 820
                      ? 4
                      : (constraints.maxWidth >= 460 ? 2 : 2);
                  final tileWidth =
                      (constraints.maxWidth - 12 * (cols - 1)) / cols;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: tileWidth,
                        child: VoxKpiTile(
                          icon: Icons.graphic_eq_rounded,
                          label: strings.isChinese ? '已完成会话' : 'Sessions',
                          value: '${state.completedSessions.length}',
                          color: c.accent,
                          onTap: () => state.navigateTo(AppSection.sessions),
                        ),
                      ),
                      SizedBox(
                        width: tileWidth,
                        child: VoxKpiTile(
                          icon: Icons.check_circle_outline_rounded,
                          label: strings.isChinese ? '待办事项' : 'Open Tasks',
                          value: '${openItems.length}',
                          color: c.followUpAmber,
                          onTap: () => state.navigateTo(AppSection.tasks),
                        ),
                      ),
                      SizedBox(
                        width: tileWidth,
                        child: VoxKpiTile(
                          icon: Icons.schedule_rounded,
                          label: strings.isChinese ? '近7天时长' : '7d Minutes',
                          value: '${workspaceAnalytics.thisWeekMinutes.toStringAsFixed(0)}m',
                          color: c.decisionGreen,
                          onTap: () => state.navigateTo(AppSection.sessions),
                        ),
                      ),
                      SizedBox(
                        width: tileWidth,
                        child: VoxKpiTile(
                          icon: Icons.auto_stories_outlined,
                          label: strings.isChinese ? '记忆卡片' : 'Memory Cards',
                          value: '${state.knowledgeCards.length}',
                          color: c.questionBlue,
                          onTap: () => state.navigateTo(AppSection.knowledge),
                        ),
                      ),
                    ],
                  );
                },
              ),

              const SizedBox(height: 14),
              // Workspace shortcuts bar (Tasks Board, Calendar, Briefs & Skills)
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  ActionChip(
                    avatar: Icon(Icons.view_kanban_outlined,
                        size: 16, color: c.accent),
                    label: Text(strings.isChinese
                        ? '${strings.navTasks} (${openItems.length})'
                        : 'Tasks Board (${openItems.length} open)'),
                    onPressed: () => state.navigateTo(AppSection.tasks),
                  ),
                  ActionChip(
                    avatar: Icon(Icons.calendar_month_outlined,
                        size: 16, color: c.accent),
                    label: Text(strings.isChinese
                        ? '${strings.navCalendar} (${state.upcomingCalendarEvents.length})'
                        : 'Calendar (${state.upcomingCalendarEvents.length} upcoming)'),
                    onPressed: () => state.navigateTo(AppSection.calendar),
                  ),
                  ActionChip(
                    avatar: Icon(Icons.auto_awesome_motion_outlined,
                        size: 16, color: c.accent),
                    label: Text(strings.isChinese
                        ? '${strings.navWorkflows} (${state.skills.length})'
                        : 'Briefs & Workflows (${state.skills.length} skills)'),
                    onPressed: () => state.navigateTo(AppSection.workflows),
                  ),
                  ActionChip(
                    avatar: Icon(Icons.record_voice_over_outlined,
                        size: 16, color: c.accent),
                    label: Text(strings.isChinese
                        ? '${strings.navDictation} (${state.dictations.length})'
                        : 'Dictations (${state.dictations.length})'),
                    onPressed: () => state.navigateTo(AppSection.dictation),
                  ),
                  ActionChip(
                    avatar: Icon(Icons.move_to_inbox_outlined,
                        size: 16, color: c.accent),
                    label: Text(strings.importSharedInbox),
                    onPressed: () => state.ingestSharedInboxFiles(),
                  ),
                ],
              ),

              const SizedBox(height: 16),
              // 7-Day Speaking & Topic Insights Card
              VoxWeeklyInsightsCard(
                analytics: workspaceAnalytics,
                s: strings,
              ),

              // Crash Recovery Banner (v6 TalkBar parity)
              if (state.recoverableSessions.isNotEmpty) ...[
                const SizedBox(height: 14),
                ...state.recoverableSessions.map(
                  (cp) => Card(
                    color: c.accentSoft,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.restore_rounded,
                                  color: c.accent, size: 22),
                              const SizedBox(width: 10),
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 420),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${strings.crashRecoveryTitle}: ${cp.title}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      strings.isChinese
                                          ? '${strings.crashRecoverySubtitle} · ${cp.durationSeconds}秒 · ${cp.turnCount} 条发言'
                                          : '${strings.crashRecoverySubtitle} · ${cp.durationSeconds}s · ${cp.turnCount} turns',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              FilledButton.icon(
                                onPressed: state.isBusy
                                    ? null
                                    : () => state.recoverInterruptedSession(
                                          cp.sessionId,
                                          resumeRecording: false,
                                        ),
                                icon: const Icon(Icons.save_outlined, size: 16),
                                label: Text(strings.recoverSave),
                              ),
                              OutlinedButton.icon(
                                onPressed: state.isBusy
                                    ? null
                                    : () => state.recoverInterruptedSession(
                                          cp.sessionId,
                                          resumeRecording: true,
                                        ),
                                icon: const Icon(Icons.mic_rounded, size: 16),
                                label: Text(strings.recoverResume),
                              ),
                              TextButton(
                                onPressed: state.isBusy
                                    ? null
                                    : () => state.discardRecoverableSession(
                                          cp.sessionId,
                                        ),
                                child: Text(strings.dismiss),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 18),

              // Pending Knowledge Review Banner
              if (pendingCount > 0) ...[
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => state.navigateTo(AppSection.knowledge),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 13),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.accent.withAlpha(110)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.auto_awesome, color: c.accent, size: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            strings.isChinese
                                ? '$pendingCount 条待审核知识建议等待确认——未经你批准的内容不会进入长期记忆。'
                                : '$pendingCount staged knowledge suggestion${pendingCount == 1 ? '' : 's'} waiting in Review Inbox — nothing enters long-term memory until you approve.',
                            style: TextStyle(
                              color: c.ink,
                              fontWeight: FontWeight.w500,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          strings.isChinese ? '去审核' : 'Review',
                          style: TextStyle(
                            color: c.accent,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        Icon(Icons.chevron_right, color: c.accent, size: 18),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
              ],

              // Upcoming Sessions
              if (upcoming.isNotEmpty) ...[
                _SectionHeader(
                  title: strings.homeUpcoming,
                  trailing: Text(
                    strings.isChinese
                        ? '${upcoming.length} 场待开始'
                        : '${upcoming.length} scheduled',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final cardWidth = constraints.maxWidth < 600
                        ? constraints.maxWidth
                        : 340.0;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: upcoming.map((s) {
                        final scheduledText = s.scheduledFor != null
                            ? DateFormat('EEE, MMM d · HH:mm')
                                .format(s.scheduledFor!)
                            : (strings.isChinese ? '已排期' : 'Scheduled');
                        return SizedBox(
                          width: cardWidth,
                          child: Card(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => state.openSessionDetail(s.id),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(Icons.schedule,
                                            size: 15, color: c.accent),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            scheduledText,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: c.accent,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          state.templateById(s.templateId).name,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      s.title,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      s.prepNotes.isEmpty
                                          ? (strings.isChinese
                                              ? '打开会前准备，添加议程与关联记忆卡。'
                                              : 'Open prep workspace to add agenda & link memory cards.')
                                          : s.prepNotes.replaceAll('\n', ' '),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        OutlinedButton(
                                          onPressed: () =>
                                              state.openSessionDetail(s.id),
                                          child: Text(strings.isChinese
                                              ? '准备'
                                              : 'Prepare'),
                                        ),
                                        FilledButton.icon(
                                          onPressed: state.isBusy
                                              ? null
                                              : () => state
                                                  .startRecordingFromPrep(s.id),
                                          icon: const Icon(
                                              Icons.fiber_manual_record,
                                              size: 12),
                                          label: Text(strings.isChinese
                                              ? '开始录制'
                                              : 'Start'),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
                const SizedBox(height: 24),
              ],

              // Recent Sessions + filter chips
              _SectionHeader(
                title: strings.homeRecentSessions,
                trailing: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in strings.isChinese
                        ? const [
                            ('all', '全部'),
                            ('meeting', '会议'),
                            ('call', '通话'),
                            ('one_on_one', '1对1'),
                            ('interview', '访谈'),
                          ]
                        : const [
                            ('all', 'All'),
                            ('meeting', 'Meeting'),
                            ('call', 'Call'),
                            ('one_on_one', '1:1'),
                            ('interview', 'Interview'),
                          ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected: _templateFilter == entry.$1,
                        onSelected: (_) =>
                            setState(() => _templateFilter = entry.$1),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (recent.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        strings.homeNoSessions,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ),
                )
              else
                Column(
                  children: recent.map((s) {
                    final project = state.projectById(s.projectId);
                    final itemCount = state
                        .actionItemsForSession(s.id)
                        .where((i) => !i.isDone)
                        .length;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => state.openSessionDetail(s.id),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (s.status == SessionStatus.recording ||
                                        s.status == SessionStatus.paused)
                                      Container(
                                        margin: const EdgeInsets.only(right: 8),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: c.liveRed.withAlpha(24),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          s.status == SessionStatus.recording
                                              ? (strings.isChinese
                                                  ? '录制中'
                                                  : 'LIVE')
                                              : (strings.isChinese
                                                  ? '已暂停'
                                                  : 'PAUSED'),
                                          style: TextStyle(
                                            color: c.liveRed,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    Expanded(
                                      child: Text(
                                        s.title,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                    ),
                                    if (s.privateAiOnly)
                                      Tooltip(
                                        message: strings.privateSessionOnly,
                                        child: Icon(
                                          Icons.shield_outlined,
                                          size: 16,
                                          color: c.decisionGreen,
                                        ),
                                      ),
                                    const SizedBox(width: 8),
                                    Text(
                                      s.durationLabel,
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                if (s.summary != null &&
                                    s.summary!.overview.isNotEmpty)
                                  Text(
                                    s.summary!.overview,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    _MetaPill(
                                      label:
                                          state.templateById(s.templateId).name,
                                      color: c.elevated,
                                      textColor: c.inkSecondary,
                                    ),
                                    if (project != null)
                                      _MetaPill(
                                        label: project.name,
                                        color: parseHexColor(project.colorHex)
                                            .withAlpha(26),
                                        textColor:
                                            parseHexColor(project.colorHex),
                                      ),
                                    _MetaPill(
                                      label: DateFormat('MMM d, HH:mm')
                                          .format(s.createdAt),
                                      color: c.elevated,
                                      textColor: c.inkSecondary,
                                    ),
                                    if (itemCount > 0)
                                      _MetaPill(
                                        label: strings.isChinese
                                            ? '$itemCount 项待办'
                                            : '$itemCount open items',
                                        color: c.accentSoft,
                                        textColor: c.accent,
                                      ),
                                    ...s.topics.take(3).map(
                                          (t) => _MetaPill(
                                            label: '#$t',
                                            color: c.elevated,
                                            textColor: c.inkSecondary,
                                          ),
                                        ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),

              const SizedBox(height: 22),

              // Bottom two-column split: Open Action Items + Pinned Knowledge
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 760;
                  final actionCard = _OpenActionItemsCard(
                    state: state,
                    items: openItems.take(6).toList(),
                  );
                  final knowledgeCard = _PinnedKnowledgeCard(
                    state: state,
                    cards: state.knowledgeCards.take(4).toList(),
                  );
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: actionCard),
                        const SizedBox(width: 16),
                        Expanded(child: knowledgeCard),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      actionCard,
                      const SizedBox(height: 16),
                      knowledgeCard,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        ?trailing,
      ],
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({
    required this.label,
    required this.color,
    required this.textColor,
  });

  final String label;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          color: textColor,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _OpenActionItemsCard extends StatelessWidget {
  const _OpenActionItemsCard({required this.state, required this.items});

  final AppState state;
  final List<ActionItem> items;

  Color _kindColor(BuildContext context, ActionItemKind kind) {
    final c = context.vox;
    return switch (kind) {
      ActionItemKind.task => c.taskRose,
      ActionItemKind.followUp => c.followUpAmber,
      ActionItemKind.question => c.questionBlue,
      ActionItemKind.decision => c.decisionGreen,
    };
  }

  @override
  Widget build(BuildContext context) {
    final strings = VoxStrings.of(state.settings.uiLocale);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    strings.isChinese ? '待办行动项' : 'Open Action Items',
                    style: Theme.of(context).textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () => state.navigateTo(AppSection.tasks),
                  child: Text(strings.isChinese ? '查看全部' : 'View all'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  strings.isChinese
                      ? '暂无未完成的待办或问题。'
                      : 'All caught up — no open tasks or questions.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else
              ...items.map((item) {
                final color = _kindColor(context, item.kind);
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Checkbox(
                    value: item.isDone,
                    onChanged: (_) => state.toggleActionItemDone(item),
                  ),
                  title: Text(
                    item.title,
                    style: const TextStyle(fontSize: 13.5),
                  ),
                  subtitle: Text(
                    '${item.kind.label}${item.owner.isNotEmpty ? ' · ${item.owner}' : ''}',
                    style: TextStyle(fontSize: 11.5, color: color),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _PinnedKnowledgeCard extends StatelessWidget {
  const _PinnedKnowledgeCard({required this.state, required this.cards});

  final AppState state;
  final List<KnowledgeCard> cards;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    strings.isChinese ? '本地记忆卡' : 'Local Memory Cards',
                    style: Theme.of(context).textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () => state.navigateTo(AppSection.knowledge),
                  child: Text(strings.navKnowledge),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (cards.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  strings.isChinese
                      ? '暂无本地记忆卡。录制会话后可自动提取关键知识。'
                      : 'No local memory cards yet. Record a session to extract knowledge.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ...cards.map((card) => Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: c.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            card.category.label.toUpperCase(),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: c.accent,
                              letterSpacing: 0.5,
                            ),
                          ),
                          const Spacer(),
                          if (card.isPinned)
                            Icon(Icons.push_pin_outlined,
                                size: 14, color: c.inkMuted),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        card.title,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        card.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }
}
