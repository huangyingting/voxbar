import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/domain_models.dart';
import '../../services/export_service.dart';
import '../app_state.dart';
import 'workspace_domain.dart';
import '../../l10n/ui_text.dart';

class TasksController extends WorkspaceDomain {
  TasksController(super.app);

  @override
  Future<void> load() async {
    actionItems = await db.listActionItems();
    taskLabels = await db.listTaskLabels();
  }

  List<ActionItem> actionItems = [];

  List<TaskLabel> taskLabels = [];

  int get openTasksCount => actionItems.where((a) => !a.isDone).length;

  List<ActionItem> actionItemsForSession(String sessionId) =>
      actionItems.where((a) => a.sessionId == sessionId).toList();

  Future<void> addActionItem({
    String? sessionId,
    String? projectId,
    required ActionItemKind kind,
    required String title,
    String owner = '',
    String detail = '',
    TaskPriority priority = TaskPriority.medium,
    TaskBoardColumn boardColumn = TaskBoardColumn.todo,
    List<String> labelIds = const [],
    DateTime? dueDate,
  }) async {
    if (title.trim().isEmpty) return;
    final item = ActionItem(
      id: 'ai_${uuid.v4().substring(0, 8)}',
      sessionId: sessionId,
      projectId: projectId,
      kind: kind,
      title: title.trim(),
      detail: detail.trim(),
      owner: owner.trim(),
      priority: priority,
      boardColumn: boardColumn,
      labelIds: labelIds,
      dueDate: dueDate,
      createdAt: DateTime.now(),
    );
    await db.upsertActionItem(item);
    actionItems = [item, ...actionItems];
    notifyListeners();
  }

  Future<void> toggleActionItemDone(ActionItem item) async {
    final nowDone = !item.isDone;
    final updated = item.copyWith(
      status: nowDone ? ActionItemStatus.done : ActionItemStatus.open,
      boardColumn: nowDone ? TaskBoardColumn.done : TaskBoardColumn.todo,
    );
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> moveActionItemColumn(
    ActionItem item,
    TaskBoardColumn column,
  ) async {
    final updated = item.copyWith(
      boardColumn: column,
      status: column == TaskBoardColumn.done
          ? ActionItemStatus.done
          : ActionItemStatus.open,
    );
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> setActionItemPriority(
    ActionItem item,
    TaskPriority priority,
  ) async {
    final updated = item.copyWith(priority: priority);
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> toggleActionItemLabel(ActionItem item, String labelId) async {
    final next = List<String>.from(item.labelIds);
    if (next.contains(labelId)) {
      next.remove(labelId);
    } else {
      next.add(labelId);
    }
    final updated = item.copyWith(labelIds: next);
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> addTaskLabel({
    required String name,
    String colorHex = '#2563EB',
  }) async {
    if (name.trim().isEmpty) return;
    final label = TaskLabel(
      id: 'lbl_${uuid.v4().substring(0, 8)}',
      name: name.trim(),
      colorHex: colorHex,
    );
    await db.upsertTaskLabel(label);
    taskLabels = [...taskLabels, label];
    notifyListeners();
  }

  Future<void> deleteTaskLabel(String id) async {
    await db.deleteTaskLabel(id);
    taskLabels = taskLabels.where((l) => l.id != id).toList();
    notifyListeners();
  }

  Future<void> answerQuestionItem(ActionItem item, String answer) async {
    final updated = item.copyWith(
      answer: answer.trim(),
      status: answer.trim().isNotEmpty ? ActionItemStatus.done : item.status,
    );
    await db.upsertActionItem(updated);
    actionItems = [
      for (final a in actionItems) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
  }

  Future<void> deleteActionItem(String id) async {
    await db.deleteActionItem(id);
    actionItems = actionItems.where((a) => a.id != id).toList();
    notifyListeners();
  }

  String exportActionItemsCsv({String? sessionId}) {
    final items = sessionId == null
        ? actionItems
        : actionItems.where((a) => a.sessionId == sessionId).toList();
    return ExportService.exportTasksCsv(items, taskLabels);
  }

  Future<String> saveTasksCsvFile({
    String? sessionId,
    String? customDirectory,
  }) async {
    final csv = exportActionItemsCsv(sessionId: sessionId);
    final savedPath = await ExportService.saveExportToFile(
      content: csv,
      baseFileName: sessionId == null
          ? 'voxbar_tasks'
          : 'voxbar_tasks_$sessionId',
      extension: 'csv',
      directory: customDirectory != null ? Directory(customDirectory) : null,
    );
    message(
      isZh
          ? '已导出任务 CSV：${p.basename(savedPath)}'
          : 'Exported tasks CSV: ${p.basename(savedPath)}',
    );
    notifyListeners();
    return savedPath;
  }

  Future<List<ActionItem>> carryOverPendingTasks({
    required String fromSessionId,
    required String toSessionId,
  }) async {
    final pending = actionItems
        .where((a) => a.sessionId == fromSessionId && !a.isDone)
        .toList();
    if (pending.isEmpty) {
      message(tx('No pending tasks to carry over.'));
      return const [];
    }
    final created = <ActionItem>[];
    for (final item in pending) {
      final copy = ActionItem(
        id: 'act_${uuid.v4().substring(0, 8)}',
        kind: item.kind,
        sessionId: toSessionId,
        title: item.title,
        owner: item.owner,
        dueDate: item.dueDate,
        status: ActionItemStatus.open,
        priority: item.priority,
        labelIds: item.labelIds,
        projectId: item.projectId,
        carriedOverFromSessionId: fromSessionId,
        detail: item.detail.isEmpty
            ? 'Carried over from session $fromSessionId'
            : '${item.detail}\n(Carried over from $fromSessionId)',
        createdAt: DateTime.now(),
      );
      await db.upsertActionItem(copy);
      created.add(copy);
    }
    actionItems = [...created, ...actionItems];
    message(txf('Carried over {0} pending task(s).', [created.length]));
    return created;
  }
}
