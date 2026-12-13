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
  }

  List<ActionItem> actionItems = [];

  /// Tags are shared with notes.
  List<TopicRecord> get tags => meetings.topics;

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

  /// Drops a deleted tag from every task.
  Future<void> removeTagEverywhere(String tagId) async {
    for (final item in actionItems.where((a) => a.labelIds.contains(tagId))) {
      await db.upsertActionItem(
        item.copyWith(
          labelIds: item.labelIds.where((id) => id != tagId).toList(),
        ),
      );
    }
    actionItems = [
      for (final a in actionItems)
        a.labelIds.contains(tagId)
            ? a.copyWith(
                labelIds: a.labelIds.where((id) => id != tagId).toList(),
              )
            : a,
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
    return ExportService.exportTasksCsv(items, tags);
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
