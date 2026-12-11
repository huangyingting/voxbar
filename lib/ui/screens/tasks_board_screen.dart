import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/export_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class TasksBoardScreen extends StatefulWidget {
  const TasksBoardScreen({super.key, required this.state});

  final AppState state;

  @override
  State<TasksBoardScreen> createState() => _TasksBoardScreenState();
}

class _TasksBoardScreenState extends State<TasksBoardScreen> {
  String? _selectedLabelId;
  bool _showBoardView = true;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);

    final allItems = _selectedLabelId == null
        ? state.actionItems
        : state.actionItems
            .where((a) => a.labelIds.contains(_selectedLabelId))
            .toList();

    final tasksOnly = allItems
        .where((a) =>
            a.kind == ActionItemKind.task || a.kind == ActionItemKind.followUp)
        .toList();
    final decisions =
        allItems.where((a) => a.kind == ActionItemKind.decision).toList();
    final questions =
        allItems.where((a) => a.kind == ActionItemKind.question).toList();

    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(strings.tasksBoardTitle,
                            style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 4),
                        Text(
                          strings.isChinese
                              ? '跨全部会话的看板管理、自定义标签、关键决策与待解答问题。'
                              : 'Kanban board, custom labels, decisions log, and open questions across all sessions.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () =>
                              setState(() => _showBoardView = !_showBoardView),
                          icon: Icon(
                            _showBoardView
                                ? Icons.view_list_rounded
                                : Icons.view_kanban_outlined,
                            size: 17,
                          ),
                          label: Text(_showBoardView
                              ? strings.listView
                              : strings.kanbanView),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _showAddLabelDialog(context),
                          icon: const Icon(Icons.label_outline, size: 17),
                          label: Text(strings.newLabel),
                        ),
                        OutlinedButton.icon(
                          onPressed: state.activeSessions.length < 2
                              ? null
                              : () => _showCarryOverDialog(context),
                          icon: const Icon(Icons.forward_to_inbox_outlined,
                              size: 16),
                          label: Text(strings.carryOver),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final md = ExportService.exportTasksMarkdown(
                              allItems,
                              state.taskLabels,
                            );
                            await Clipboard.setData(ClipboardData(text: md));
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(strings.isChinese
                                      ? '已复制任务 Markdown 到剪贴板。'
                                      : 'Copied tasks as Markdown.'),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.copy_outlined, size: 16),
                          label: Text(strings.exportMd),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final csv = state.exportActionItemsCsv();
                            await Clipboard.setData(ClipboardData(text: csv));
                            final savedPath = await state.saveTasksCsvFile();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    savedPath.isNotEmpty
                                        ? (strings.isChinese
                                            ? '已复制并保存 CSV：$savedPath'
                                            : 'Copied & saved CSV: $savedPath')
                                        : (strings.isChinese
                                            ? '已复制任务 CSV 到剪贴板。'
                                            : 'Copied tasks CSV to clipboard.'),
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.table_view_outlined, size: 16),
                          label: Text(strings.exportCsv),
                        ),
                        FilledButton.icon(
                          onPressed: () => _showAddTaskDialog(context),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(strings.newItem),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Label filter bar
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: Text(strings.isChinese
                          ? '全部标签 (${state.actionItems.length})'
                          : 'All Labels (${state.actionItems.length})'),
                      selected: _selectedLabelId == null,
                      onSelected: (_) => setState(() => _selectedLabelId = null),
                    ),
                    ...state.taskLabels.map((lbl) {
                      final col = parseHexColor(lbl.colorHex);
                      return InputChip(
                        avatar: CircleAvatar(backgroundColor: col, radius: 5),
                        label: Text(lbl.name),
                        selected: _selectedLabelId == lbl.id,
                        onSelected: (_) => setState(() => _selectedLabelId =
                            _selectedLabelId == lbl.id ? null : lbl.id),
                        onDeleted: () => state.deleteTaskLabel(lbl.id),
                      );
                    }),
                  ],
                ),
              ],
            ),
          ),
          TabBar(
            tabs: [
              Tab(
                text: strings.isChinese
                    ? '任务与跟进 (${tasksOnly.length})'
                    : 'Tasks & Follow-ups (${tasksOnly.length})',
              ),
              Tab(
                text: strings.isChinese
                    ? '决策 (${decisions.length})'
                    : 'Decisions (${decisions.length})',
              ),
              Tab(
                text: strings.isChinese
                    ? '待解答问题 (${questions.length})'
                    : 'Questions (${questions.length})',
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _showBoardView
                    ? _buildKanbanBoard(context, tasksOnly)
                    : _buildFlatList(context, tasksOnly),
                _buildFlatList(context, decisions),
                _buildFlatList(context, questions),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKanbanBoard(BuildContext context, List<ActionItem> items) {
    final c = context.vox;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = TaskBoardColumn.values.map((col) {
          final colItems = items.where((i) => i.boardColumn == col).toList();
          return Container(
            padding: const EdgeInsets.all(12),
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
                    Text(col.label,
                        style: Theme.of(context).textTheme.titleMedium),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.border),
                      ),
                      child: Text('${colItems.length}',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (colItems.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text('No items in ${col.label}.',
                        style: Theme.of(context).textTheme.bodySmall),
                  )
                else
                  ...colItems.map((item) => _TaskCard(
                        item: item,
                        state: widget.state,
                      )),
              ],
            ),
          );
        }).toList();

        if (constraints.maxWidth >= 820) {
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
        child: Text(isZh ? '暂无条目。' : 'Nothing here yet.',
            style: Theme.of(context).textTheme.bodySmall),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(20),
      itemCount: items.length,
      itemBuilder: (_, idx) =>
          _TaskCard(item: items[idx], state: widget.state),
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => AlertDialog(
            title: const Text('New Task Label'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Label name'),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: swatches
                        .map((hex) => InkWell(
                              onTap: () => setModal(() => colorHex = hex),
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: parseHexColor(hex),
                                  shape: BoxShape.circle,
                                  border: colorHex == hex
                                      ? Border.all(
                                          color: ctx.vox.ink, width: 2.5)
                                      : null,
                                ),
                              ),
                            ))
                        .toList(),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  final trimmed = nameCtrl.text.trim();
                  if (trimmed.isEmpty) return;
                  await widget.state.addTaskLabel(
                    name: trimmed,
                    colorHex: colorHex,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Create'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
    }
  }

  Future<void> _showAddTaskDialog(BuildContext context) async {
    final titleCtrl = TextEditingController();
    final ownerCtrl = TextEditingController(text: widget.state.settings.userName);
    var kind = ActionItemKind.task;
    var priority = TaskPriority.medium;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => AlertDialog(
            title: const Text('New Action Item'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(labelText: 'Title'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: ownerCtrl,
                      decoration: const InputDecoration(labelText: 'Owner'),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<ActionItemKind>(
                      initialValue: kind,
                      decoration: const InputDecoration(labelText: 'Kind'),
                      items: ActionItemKind.values
                          .map((k) => DropdownMenuItem(
                                value: k,
                                child: Text(k.label),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setModal(() => kind = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<TaskPriority>(
                      initialValue: priority,
                      decoration: const InputDecoration(labelText: 'Priority'),
                      items: TaskPriority.values
                          .map((p) => DropdownMenuItem(
                                value: p,
                                child: Text(p.label),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setModal(() => priority = v);
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  final title = titleCtrl.text.trim();
                  if (title.isEmpty) return;
                  await widget.state.addActionItem(
                    kind: kind,
                    title: title,
                    owner: ownerCtrl.text.trim(),
                    priority: priority,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Add'),
              ),
            ],
          ),
        ),
      );
    } finally {
      titleCtrl.dispose();
      ownerCtrl.dispose();
    }
  }
  Future<void> _showCarryOverDialog(BuildContext context) async {
    final sessions = widget.state.activeSessions;
    if (sessions.length < 2) return;
    var fromId = sessions[1].id;
    var toId = sessions[0].id;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Carry Over Pending Tasks'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: fromId,
                  decoration: const InputDecoration(labelText: 'From session'),
                  items: sessions
                      .map((s) => DropdownMenuItem(
                            value: s.id,
                            child: Text(s.title, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setModal(() => fromId = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: toId,
                  decoration: const InputDecoration(labelText: 'Into session'),
                  items: sessions
                      .map((s) => DropdownMenuItem(
                            value: s.id,
                            child: Text(s.title, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setModal(() => toId = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: fromId == toId
                  ? null
                  : () async {
                      await widget.state.carryOverPendingTasks(
                        fromSessionId: fromId,
                        toSessionId: toId,
                      );
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
              child: const Text('Carry Over'),
            ),
          ],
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
    final labelMap = {for (final l in state.taskLabels) l.id: l};
    final priorityColor = switch (item.priority) {
      TaskPriority.urgent => c.liveRed,
      TaskPriority.high => c.taskRose,
      TaskPriority.medium => c.accent,
      TaskPriority.low => c.inkMuted,
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: item.isDone,
                  visualDensity: VisualDensity.compact,
                  onChanged: (_) => state.toggleActionItemDone(item),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          decoration:
                              item.isDone ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      if (item.owner.isNotEmpty)
                        Text(
                          'Owner: ${item.owner} · ${item.kind.label}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Task options',
                  iconSize: 18,
                  onSelected: (val) {
                    if (val.startsWith('col:')) {
                      final col = TaskBoardColumn.values.firstWhere(
                        (e) => e.name == val.substring(4),
                        orElse: () => item.boardColumn,
                      );
                      state.moveActionItemColumn(item, col);
                    } else if (val.startsWith('pri:')) {
                      final p = TaskPriority.values.firstWhere(
                        (e) => e.name == val.substring(4),
                        orElse: () => item.priority,
                      );
                      state.setActionItemPriority(item, p);
                    } else if (val == 'delete') {
                      state.deleteActionItem(item.id);
                    }
                  },
                  itemBuilder: (_) => [
                    ...TaskBoardColumn.values.map((col) => PopupMenuItem(
                          value: 'col:${col.name}',
                          child: Text('Move to ${col.label}'),
                        )),
                    const PopupMenuDivider(),
                    ...TaskPriority.values.map((p) => PopupMenuItem(
                          value: 'pri:${p.name}',
                          child: Text('Priority: ${p.label}'),
                        )),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text('Delete'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: priorityColor.withAlpha(26),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    item.priority.label,
                    style: TextStyle(
                      color: priorityColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (item.carriedOverFromSessionId != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: c.followUpAmber.withAlpha(32),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Carried Over',
                      style: TextStyle(
                        color: c.followUpAmber,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ...item.labelIds.map((id) {
                  final lbl = labelMap[id];
                  if (lbl == null) return const SizedBox.shrink();
                  final col = parseHexColor(lbl.colorHex);
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: col.withAlpha(25),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      lbl.name,
                      style: TextStyle(
                          color: col,
                          fontSize: 11,
                          fontWeight: FontWeight.w600),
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
