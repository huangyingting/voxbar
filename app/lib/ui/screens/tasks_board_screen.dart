import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/export_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

enum _TasksSection { tasks, decisions, questions }

class TasksBoardScreen extends StatefulWidget {
  const TasksBoardScreen({super.key, required this.state});

  final AppState state;

  @override
  State<TasksBoardScreen> createState() => _TasksBoardScreenState();
}

class _TasksBoardScreenState extends State<TasksBoardScreen> {
  String? _selectedLabelId;

  /// Columns side by side need the width: a list on a phone.
  bool? _board;
  bool get _showBoardView => _board ?? true;
  set _showBoardView(bool v) => _board = v;
  _TasksSection _section = _TasksSection.tasks;

  @override
  Widget build(BuildContext context) {
    _board ??= MediaQuery.sizeOf(context).width >= 600;
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final c = context.vox;

    final allItems = _selectedLabelId == null
        ? state.tasks.actionItems
        : state.tasks.actionItems
              .where((a) => a.labelIds.contains(_selectedLabelId))
              .toList();

    final tasksOnly = allItems
        .where(
          (a) =>
              a.kind == ActionItemKind.task ||
              a.kind == ActionItemKind.followUp,
        )
        .toList();
    final decisions = allItems
        .where((a) => a.kind == ActionItemKind.decision)
        .toList();
    final questions = allItems
        .where((a) => a.kind == ActionItemKind.question)
        .toList();

    final activeContent = switch (_section) {
      _TasksSection.tasks =>
        _showBoardView
            ? _buildKanbanBoard(context, tasksOnly)
            : _buildFlatList(context, tasksOnly),
      _TasksSection.decisions => _buildFlatList(context, decisions),
      _TasksSection.questions => _buildFlatList(context, questions),
    };

    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          // On a small screen with large text the header could outgrow the
          // page: it scrolls, and always leaves room for the list.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: constraints.maxHeight * 0.55,
            ),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    VbPageHeader(
                      // The page already pads the header.
                      padding: const EdgeInsets.only(bottom: 12),
                      title: strings.tasksBoardTitle,
                      subtitle: strings.isChinese
                          ? '跨全部会话的看板管理、自定义标签、关键决策与待解答问题。'
                          : 'Kanban board, custom labels, decisions log, and open questions across all sessions.',
                      icon: Icons.check_box_outlined,
                      actions: [
                        VbButton(
                          label: _showBoardView
                              ? strings.listView
                              : strings.kanbanView,
                          icon: _showBoardView
                              ? Icons.view_list_rounded
                              : Icons.view_kanban_outlined,
                          variant: VbButtonVariant.outline,
                          size: VbButtonSize.sm,
                          onPressed: () =>
                              setState(() => _showBoardView = !_showBoardView),
                        ),
                        VbButton(
                          label: strings.newLabel,
                          icon: Icons.label_outline,
                          variant: VbButtonVariant.outline,
                          size: VbButtonSize.sm,
                          onPressed: () => _showAddLabelDialog(context),
                        ),
                        VbButton(
                          label: strings.carryOver,
                          icon: Icons.forward_to_inbox_outlined,
                          variant: VbButtonVariant.outline,
                          size: VbButtonSize.sm,
                          onPressed: state.meetings.activeSessions.length < 2
                              ? null
                              : () => _showCarryOverDialog(context),
                        ),
                        VbMenuButton<String>(
                          tooltip: tx('Export tasks'),
                          icon: Icons.ios_share_rounded,
                          items: [
                            VbMenuItem<String>(
                              value: 'md',
                              label: strings.exportMd,
                              icon: Icons.copy_outlined,
                            ),
                            VbMenuItem<String>(
                              value: 'csv',
                              label: strings.exportCsv,
                              icon: Icons.table_view_outlined,
                            ),
                          ],
                          onSelected: (choice) async {
                            if (choice == 'md') {
                              final md = ExportService.exportTasksMarkdown(
                                allItems,
                                state.tasks.tags,
                              );
                              await Clipboard.setData(ClipboardData(text: md));
                              if (context.mounted) {
                                VbToast.show(
                                  context,
                                  strings.isChinese
                                      ? '已复制任务 Markdown 到剪贴板。'
                                      : 'Copied tasks as Markdown.',
                                );
                              }
                            } else if (choice == 'csv') {
                              final csv = state.tasks.exportActionItemsCsv();
                              await Clipboard.setData(ClipboardData(text: csv));
                              final savedPath = await state.tasks
                                  .saveTasksCsvFile();
                              if (context.mounted) {
                                VbToast.show(
                                  context,
                                  savedPath.isNotEmpty
                                      ? (strings.isChinese
                                            ? '已复制并保存 CSV：$savedPath'
                                            : 'Copied & saved CSV: $savedPath')
                                      : (strings.isChinese
                                            ? '已复制任务 CSV 到剪贴板。'
                                            : 'Copied tasks CSV to clipboard.'),
                                );
                              }
                            }
                          },
                        ),
                        VbButton(
                          label: strings.newItem,
                          icon: Icons.add_rounded,
                          variant: VbButtonVariant.primary,
                          size: VbButtonSize.sm,
                          onPressed: () => _showAddTaskDialog(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // Section switcher + label filter chips
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: VbSegmentedControl<_TasksSection>(
                            value: _section,
                            onChanged: (v) => setState(() => _section = v),
                            options: [
                              VbSegmentOption(
                                value: _TasksSection.tasks,
                                label: strings.isChinese
                                    ? '任务 (${tasksOnly.length})'
                                    : 'Tasks (${tasksOnly.length})',
                              ),
                              VbSegmentOption(
                                value: _TasksSection.decisions,
                                label: strings.isChinese
                                    ? '决策 (${decisions.length})'
                                    : 'Decisions (${decisions.length})',
                              ),
                              VbSegmentOption(
                                value: _TasksSection.questions,
                                label: strings.isChinese
                                    ? '问题 (${questions.length})'
                                    : 'Questions (${questions.length})',
                              ),
                            ],
                          ),
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            VbChip(
                              label: strings.isChinese
                                  ? '全部 (${state.tasks.actionItems.length})'
                                  : 'All (${state.tasks.actionItems.length})',
                              selected: _selectedLabelId == null,
                              onTap: () =>
                                  setState(() => _selectedLabelId = null),
                            ),
                            ...state.tasks.tags.map((lbl) {
                              final col = parseHexColor(lbl.colorHex);
                              return VbChip(
                                label: tx(lbl.name),
                                dotColor: col,
                                selected: _selectedLabelId == lbl.id,
                                onTap: () => setState(
                                  () => _selectedLabelId =
                                      _selectedLabelId == lbl.id
                                      ? null
                                      : lbl.id,
                                ),
                                // Only the active filter offers delete, and asks
                                // first: a stray tap shouldn't remove a label.
                                onDelete: _selectedLabelId != lbl.id
                                    ? null
                                    : () async {
                                        final ok = await VbConfirmModal.show(
                                          context,
                                          title: txf('Delete tag "{0}"?', [
                                            tx(lbl.name),
                                          ]),
                                          message: tx(
                                            'The tag is removed from notes and tasks; they keep their content.',
                                          ),
                                          confirmLabel: tx('Delete'),
                                          destructive: true,
                                        );
                                        if (!ok) return;
                                        setState(() => _selectedLabelId = null);
                                        await state.meetings.deleteTopic(
                                          lbl.id,
                                        );
                                      },
                              );
                            }),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: c.border),
          Expanded(child: activeContent),
        ],
      ),
    );
  }

  Widget _buildKanbanBoard(BuildContext context, List<ActionItem> items) {
    final c = context.vox;
    final zh = widget.state.settings.uiLocale.startsWith('zh');
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = TaskBoardColumn.values.map((col) {
          final colItems = items.where((i) => i.boardColumn == col).toList();
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.elevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        col.labelFor(isChinese: zh),
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    VbStatusBadge(
                      label: '${colItems.length}',
                      tone: VbTone.neutral,
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (colItems.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Text(
                      zh ? '暂无事项' : 'No items in ${col.label}.',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: c.inkMuted),
                    ),
                  )
                else
                  ...colItems.map(
                    (item) => _TaskCard(item: item, state: widget.state),
                  ),
              ],
            ),
          );
        }).toList();

        if (constraints.maxWidth >= 860) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: columns[0]),
                const SizedBox(width: 14),
                Expanded(child: columns[1]),
                const SizedBox(width: 14),
                Expanded(child: columns[2]),
              ],
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: columns.length,
          separatorBuilder: (_, _) => const SizedBox(height: 14),
          itemBuilder: (_, idx) => columns[idx],
        );
      },
    );
  }

  Widget _buildFlatList(BuildContext context, List<ActionItem> items) {
    final isZh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: VbEmptyState(
            icon: Icons.check_circle_outline_rounded,
            title: isZh ? '暂无条目' : 'Nothing here yet',
            subtitle: isZh ? '点击右上角“新建条目”或通过 AI 会话自动提取。' : 'Click New Item above or let Private AI extract items from your meetings.',
          ),
        ),
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView.builder(
          padding: const EdgeInsets.all(20),
          itemCount: items.length,
          itemBuilder: (_, idx) =>
              _TaskCard(item: items[idx], state: widget.state),
        ),
      ),
    );
  }

  Future<void> _showAddLabelDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    var colorHex = '#2563EB';
    const swatches = [
      '#D98A1C',
      '#2563EB',
      '#16A34A',
      '#E11D48',
      '#7C3AED',
      '#0D9488',
    ];
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 420,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => VbModalFrame(
            title: tx('New tag'),
            subtitle: tx('Tags are shared by notes and tasks.'),
            icon: Icons.label_outline_rounded,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VbInput(
                  controller: nameCtrl,
                  label: tx('Tag name'),
                  hint: tx('e.g. Launch, Engineering, Follow-up'),
                  autofocus: true,
                ),
                const SizedBox(height: 14),
                Text(
                  tx('Color'),
                  style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                    color: ctx.vox.inkSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: swatches
                      .map(
                        (hex) => GestureDetector(
                          onTap: () => setModal(() => colorHex = hex),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: parseHexColor(hex),
                              shape: BoxShape.circle,
                              border: colorHex == hex
                                  ? Border.all(color: ctx.vox.ink, width: 2.5)
                                  : null,
                            ),
                            child: colorHex == hex
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 14,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Create'),
                  variant: VbButtonVariant.primary,
                  onPressed: () async {
                    final trimmed = nameCtrl.text.trim();
                    if (trimmed.isEmpty) return;
                    await widget.state.meetings.createTopic(
                      name: trimmed,
                      colorHex: colorHex,
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
    }
  }

  Future<void> _showAddTaskDialog(BuildContext context) async {
    final titleCtrl = TextEditingController();
    final ownerCtrl = TextEditingController(
      text: widget.state.settings.userName,
    );
    var kind = ActionItemKind.task;
    var priority = TaskPriority.medium;

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => VbModalFrame(
            title: tx('New Action Item'),
            subtitle: tx('Add a task, follow-up, decision, or open question.'),
            icon: Icons.add_task_rounded,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VbInput(
                  controller: titleCtrl,
                  label: tx('Title'),
                  hint: tx('What needs to happen?'),
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                VbInput(
                  controller: ownerCtrl,
                  label: tx('Owner'),
                  hint: tx('Assignee name'),
                ),
                const SizedBox(height: 12),
                VbSelect<ActionItemKind>(
                  label: tx('Kind'),
                  value: kind,
                  title: tx('Action Item Kind'),
                  options: ActionItemKind.values
                      .map(
                        (k) => VbSelectOption(
                          value: k,
                          label: k.labelFor(isChinese: UiText.isChinese),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setModal(() => kind = v),
                ),
                const SizedBox(height: 12),
                VbSelect<TaskPriority>(
                  label: tx('Priority'),
                  value: priority,
                  title: tx('Priority'),
                  options: TaskPriority.values
                      .map(
                        (p) => VbSelectOption(
                          value: p,
                          label: p.labelFor(isChinese: UiText.isChinese),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setModal(() => priority = v),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Add'),
                  variant: VbButtonVariant.primary,
                  onPressed: () async {
                    final title = titleCtrl.text.trim();
                    if (title.isEmpty) return;
                    await widget.state.tasks.addActionItem(
                      kind: kind,
                      title: title,
                      owner: ownerCtrl.text.trim(),
                      priority: priority,
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      titleCtrl.dispose();
      ownerCtrl.dispose();
    }
  }

  Future<void> _showCarryOverDialog(BuildContext context) async {
    final sessions = widget.state.meetings.activeSessions;
    if (sessions.length < 2) return;
    var fromId = sessions[1].id;
    var toId = sessions[0].id;
    final options = sessions
        .map((s) => VbSelectOption<String>(value: s.id, label: s.title))
        .toList();
    await VbModal.show<void>(
      context,
      maxWidth: 460,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => VbModalFrame(
          title: tx('Carry Over Pending Tasks'),
          subtitle: tx(
            'Copy unfinished action items from an earlier meeting into a newer one.',
          ),
          icon: Icons.forward_to_inbox_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VbSelect<String>(
                label: tx('From session'),
                value: fromId,
                options: options,
                title: tx('Source Session'),
                onChanged: (v) => setModal(() => fromId = v),
              ),
              const SizedBox(height: 12),
              VbSelect<String>(
                label: tx('Into session'),
                value: toId,
                options: options,
                title: tx('Target Session'),
                onChanged: (v) => setModal(() => toId = v),
              ),
            ],
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: tx('Cancel'),
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: tx('Carry Over'),
                variant: VbButtonVariant.primary,
                onPressed: fromId == toId
                    ? null
                    : () async {
                        await widget.state.tasks.carryOverPendingTasks(
                          fromSessionId: fromId,
                          toSessionId: toId,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.item, required this.state});

  final ActionItem item;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final labelMap = {for (final l in state.tasks.tags) l.id: l};
    final zh = state.settings.uiLocale.startsWith('zh');
    final priorityTone = switch (item.priority) {
      TaskPriority.urgent => VbTone.danger,
      TaskPriority.high => VbTone.warning,
      TaskPriority.medium => VbTone.accent,
      TaskPriority.low => VbTone.neutral,
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: VbCard(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: () => state.tasks.toggleActionItemDone(item),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 20,
                    height: 20,
                    margin: const EdgeInsets.only(top: 1, right: 10),
                    decoration: BoxDecoration(
                      color: item.isDone ? c.accent : c.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: item.isDone ? c.accent : c.border,
                        width: 1.4,
                      ),
                    ),
                    child: item.isDone
                        ? const Icon(
                            Icons.check_rounded,
                            size: 13,
                            color: Colors.white,
                          )
                        : null,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: item.isDone ? c.inkMuted : c.ink,
                          decoration: item.isDone
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      if (item.owner.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          zh
                              ? '负责人：${item.owner} · ${item.kind.labelFor(isChinese: true)}'
                              : 'Owner: ${item.owner} · ${item.kind.labelFor(isChinese: zh)}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: c.inkMuted),
                        ),
                      ],
                    ],
                  ),
                ),
                VbMenuButton<String>(
                  tooltip: tx('Task options'),
                  icon: Icons.more_horiz_rounded,
                  items: [
                    ...TaskBoardColumn.values.map(
                      (col) => VbMenuItem<String>(
                        value: 'col:${col.name}',
                        label: zh
                            ? '移到「${col.labelFor(isChinese: true)}」'
                            : 'Move to ${col.label}',
                        icon: Icons.drive_file_move_outlined,
                      ),
                    ),
                    ...TaskPriority.values.map(
                      (p) => VbMenuItem<String>(
                        value: 'pri:${p.name}',
                        label:
                            '${tx('Priority:')} ${p.labelFor(isChinese: zh)}',
                        icon: Icons.flag_outlined,
                      ),
                    ),
                    VbMenuItem<String>(
                      value: 'delete',
                      label: tx('Delete'),
                      icon: Icons.delete_outline_rounded,
                      destructive: true,
                    ),
                  ],
                  onSelected: (val) {
                    if (val.startsWith('col:')) {
                      final col = TaskBoardColumn.values.firstWhere(
                        (e) => e.name == val.substring(4),
                        orElse: () => item.boardColumn,
                      );
                      state.tasks.moveActionItemColumn(item, col);
                    } else if (val.startsWith('pri:')) {
                      final p = TaskPriority.values.firstWhere(
                        (e) => e.name == val.substring(4),
                        orElse: () => item.priority,
                      );
                      state.tasks.setActionItemPriority(item, p);
                    } else if (val == 'delete') {
                      state.tasks.deleteActionItem(item.id);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                VbStatusBadge(
                  label: item.priority.labelFor(isChinese: zh),
                  tone: priorityTone,
                  compact: true,
                ),
                if (item.carriedOverFromSessionId != null)
                  VbStatusBadge(
                    label: tx('Carried Over'),
                    tone: VbTone.warning,
                    compact: true,
                  ),
                ...item.labelIds.map((id) {
                  final lbl = labelMap[id];
                  if (lbl == null) return const SizedBox.shrink();
                  final col = parseHexColor(lbl.colorHex);
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: col.withAlpha(24),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: col.withAlpha(70)),
                    ),
                    child: Text(
                      tx(lbl.name),
                      style: TextStyle(
                        color: col,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
