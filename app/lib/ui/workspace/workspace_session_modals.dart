import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/export_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../notes/note_outputs.dart';
import '../notes/subject_page.dart';
import '../../l10n/ui_text.dart';

/// Centered `VbModal` to create and manage workspace Topics with the
/// 16-color [VbColorToken] palette. When [sessionId] is supplied, each topic
/// row also lets the user toggle assignment on that session.
class WorkspaceTopicModal {
  static Future<void> show(
    BuildContext context,
    AppState state, {
    String? sessionId,
  }) {
    return VbModal.show<void>(
      context,
      maxWidth: 500,
      builder: (_) => _TopicManagerBody(state: state, sessionId: sessionId),
    );
  }
}

class _TopicManagerBody extends StatefulWidget {
  const _TopicManagerBody({required this.state, this.sessionId});
  final AppState state;
  final String? sessionId;

  @override
  State<_TopicManagerBody> createState() => _TopicManagerBodyState();
}

class _TopicManagerBodyState extends State<_TopicManagerBody> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  String _selectedColorHex = '#F59E0B';

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _createTopic() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;
    final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    final created = await widget.state.meetings.createTopic(
      name: name,
      description: _descController.text.trim(),
      colorHex: _selectedColorHex,
    );
    if (widget.sessionId != null) {
      await widget.state.meetings.toggleSessionTopic(
        widget.sessionId!,
        created.id,
      );
    }
    _nameController.clear();
    _descController.clear();
    if (!mounted) return;
    VbToast.show(
      context,
      zh ? '已创建标签 "$name"' : 'Created tag "$name"',
      tone: VbTone.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
        final topics = widget.state.meetings.topics;
        final session = widget.sessionId != null
            ? widget.state.meetings.getSessionById(widget.sessionId!)
            : null;
        return VbModalFrame(
          title: zh ? '标签' : 'Tags',
          subtitle: zh ? '标签由笔记和待办共用，用于筛选和跨会议追踪' : 'Tags are shared by notes and tasks, for filtering and tracking across meetings',
          icon: Icons.label_outline_rounded,
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbInput(
                  controller: _nameController,
                  label: zh ? '新标签名称' : 'New tag name',
                  hint: zh
                      ? '例如：产品评审、客户反馈'
                      : 'e.g. Product Review, Customer Calls',
                  onSubmitted: (_) => _createTopic(),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: _descController,
                  label: zh ? '说明（可选）' : 'Description (optional)',
                  hint: zh ? '简短描述（可选）' : 'Short description (optional)',
                ),
                const SizedBox(height: 12),
                Text(
                  zh ? '颜色' : 'Color',
                  style: TextStyle(
                    fontSize: VbFont.small,
                    fontWeight: FontWeight.w600,
                    color: colors.inkSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                VbColorSwatchPicker(
                  selectedHex: _selectedColorHex,
                  onSelected: (token) =>
                      setState(() => _selectedColorHex = token.hex),
                ),
                const SizedBox(height: 12),
                VbButton(
                  label: zh ? '添加标签' : 'Add tag',
                  icon: Icons.add_rounded,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
                  onPressed: _createTopic,
                ),
                if (topics.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Divider(height: 1, color: colors.border),
                  const SizedBox(height: 12),
                  Text(
                    zh ? '已有标签 (${topics.length})' : 'Tags (${topics.length})',
                    style: TextStyle(
                      fontSize: VbFont.small,
                      fontWeight: FontWeight.w600,
                      color: colors.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final topic in topics)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: VbCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        radius: 10,
                        child: Row(
                          children: [
                            if (session != null) ...[
                              VbIconButton(
                                icon: session.topics.contains(topic.id)
                                    ? Icons.check_box_rounded
                                    : Icons.check_box_outline_blank_rounded,
                                iconSize: 18,
                                tooltip: zh
                                    ? '给这条笔记加上或去掉'
                                    : 'Add to or remove from this note',
                                onPressed: () => widget.state.meetings
                                    .toggleSessionTopic(session.id, topic.id),
                              ),
                              const SizedBox(width: 4),
                            ],
                            VbColorDot(
                              color: VbColorToken.resolveColor(topic.colorHex),
                              size: 10,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    topic.name,
                                    style: TextStyle(
                                      fontSize: VbFont.body,
                                      fontWeight: FontWeight.w600,
                                      color: colors.ink,
                                    ),
                                  ),
                                  if (topic.description.isNotEmpty)
                                    Text(
                                      topic.description,
                                      style: TextStyle(
                                        fontSize: VbFont.caption,
                                        color: colors.inkMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            VbStatusBadge(
                              label: '${topic.sessionIds.length}',
                              tone: VbTone.neutral,
                              compact: true,
                            ),
                            const SizedBox(width: 4),
                            VbIconButton(
                              icon: Icons.delete_outline_rounded,
                              iconSize: 16,
                              tooltip: zh ? '删除标签' : 'Delete tag',
                              onPressed: () =>
                                  widget.state.meetings.deleteTopic(topic.id),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            VbButton(
              label: zh ? '完成' : 'Done',
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
      },
    );
  }
}

/// Centered `VbModal` for Project (folder) CRUD & Trash recovery.
class WorkspaceProjectModal {
  static Future<void> show(BuildContext context, AppState state) {
    return VbModal.show<void>(
      context,
      maxWidth: 520,
      builder: (_) => _ProjectManagerBody(state: state),
    );
  }
}

class _ProjectManagerBody extends StatefulWidget {
  const _ProjectManagerBody({required this.state});
  final AppState state;

  @override
  State<_ProjectManagerBody> createState() => _ProjectManagerBodyState();
}

class _ProjectManagerBodyState extends State<_ProjectManagerBody> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  String _colorHex = '#22C55E';
  String _kind = SubjectKind.general;
  bool _showTrash = false;

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _createProject() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;
    final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    await widget.state.meetings.createProject(
      name: name,
      description: _descController.text.trim(),
      colorHex: _colorHex,
      kind: _kind,
    );
    _nameController.clear();
    setState(() => _kind = SubjectKind.general);
    _descController.clear();
    if (!mounted) return;
    VbToast.show(
      context,
      zh ? '已创建文件夹 "$name"' : 'Created folder "$name"',
      tone: VbTone.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
        final active = widget.state.meetings.activeProjects;
        final trashed = widget.state.meetings.trashedProjects;
        final items = _showTrash ? trashed : active;

        return VbModalFrame(
          title: zh ? '文件夹与项目' : 'Folders & Projects',
          subtitle: zh
              ? '创建项目文件夹、设置颜色标识或从回收站恢复'
              : 'Create color-coded folders or restore trashed projects',
          icon: Icons.folder_outlined,
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbSegmentedControl<bool>(
                  value: _showTrash,
                  compact: true,
                  options: [
                    VbSegmentOption(
                      value: false,
                      label: zh
                          ? '文件夹 (${active.length})'
                          : 'Active (${active.length})',
                    ),
                    VbSegmentOption(
                      value: true,
                      label: zh
                          ? '回收站 (${trashed.length})'
                          : 'Trash (${trashed.length})',
                    ),
                  ],
                  onChanged: (v) => setState(() => _showTrash = v),
                ),
                const SizedBox(height: 14),
                if (!_showTrash) ...[
                  VbInput(
                    controller: _nameController,
                    label: zh ? '新建文件夹' : 'New folder name',
                    hint: zh ? '例如：Q2 路线图、一对一沟通' : 'e.g. Q2 Roadmap, 1:1s',
                    onSubmitted: (_) => _createProject(),
                  ),
                  const SizedBox(height: 8),
                  VbInput(
                    controller: _descController,
                    label: zh ? '说明（可选）' : 'Description (optional)',
                    hint: zh
                        ? '用于归档同类会议与知识'
                        : 'Scope for related meetings and docs',
                  ),
                  const SizedBox(height: 10),
                  // A subject keeps track of where things stand and
                  // offers outputs made for it (customer history, exam
                  // review…).
                  Text(
                    tx('What is it about?'),
                    style: TextStyle(
                      fontSize: VbFont.label,
                      color: colors.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final k in SubjectKind.all)
                        VbChip(
                          label: SubjectKind.label(k, zh: zh),
                          icon: subjectIcon(k),
                          selected: _kind == k,
                          compact: true,
                          onTap: () => setState(() {
                            _kind = k;
                            if (k != SubjectKind.general) {
                              _colorHex = SubjectsController.colorFor(k);
                            }
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  VbColorSwatchPicker(
                    selectedHex: _colorHex,
                    onSelected: (t) => setState(() => _colorHex = t.hex),
                  ),
                  const SizedBox(height: 10),
                  VbButton(
                    label: zh ? '创建文件夹' : 'Create folder',
                    icon: Icons.create_new_folder_outlined,
                    variant: VbButtonVariant.primary,
                    size: VbButtonSize.sm,
                    onPressed: _createProject,
                  ),
                  const SizedBox(height: 16),
                  Divider(height: 1, color: colors.border),
                  const SizedBox(height: 12),
                ] else if (trashed.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: VbButton(
                      label: zh ? '清空文件夹回收站' : 'Empty folder trash',
                      icon: Icons.delete_forever_outlined,
                      variant: VbButtonVariant.danger,
                      size: VbButtonSize.xs,
                      onPressed: () =>
                          widget.state.meetings.emptyProjectTrash(),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (items.isEmpty)
                  VbEmptyState(
                    icon: _showTrash
                        ? Icons.delete_outline_rounded
                        : Icons.folder_open_rounded,
                    title: _showTrash
                        ? (zh ? '回收站为空' : 'No trashed folders')
                        : (zh ? '还没有文件夹' : 'No folders yet'),
                  )
                else
                  for (final project in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: VbCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        radius: 10,
                        child: Row(
                          children: [
                            Icon(
                              subjectIcon(project.kind),
                              size: 16,
                              color: VbColorToken.resolveColor(
                                project.colorHex,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    project.name,
                                    style: TextStyle(
                                      fontSize: VbFont.body,
                                      fontWeight: FontWeight.w600,
                                      color: colors.ink,
                                    ),
                                  ),
                                  if (project.description.isNotEmpty)
                                    Text(
                                      project.description,
                                      style: TextStyle(
                                        fontSize: VbFont.caption,
                                        color: colors.inkMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (!_showTrash)
                              VbIconButton(
                                icon: Icons.open_in_new_rounded,
                                iconSize: 16,
                                tooltip: tx('Open its page'),
                                onPressed: () => SubjectPage.open(
                                  context,
                                  widget.state,
                                  project.id,
                                ),
                              ),
                            if (_showTrash)
                              VbButton(
                                label: zh ? '恢复' : 'Restore',
                                variant: VbButtonVariant.secondary,
                                size: VbButtonSize.xs,
                                onPressed: () => widget.state.meetings
                                    .restoreProject(project.id),
                              )
                            else
                              VbIconButton(
                                icon: Icons.delete_outline_rounded,
                                iconSize: 16,
                                tooltip: zh ? '移入回收站' : 'Move to Trash',
                                onPressed: () => widget.state.meetings
                                    .trashProject(project.id),
                              ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
          actions: [
            VbButton(
              label: zh ? '关闭' : 'Close',
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
      },
    );
  }
}

/// Centered `VbModal` to edit a meeting's AI notes: the overview, the
/// sections (as Markdown), decisions and open questions.
class WorkspaceSummarySectionModal {
  static Future<void> show(
    BuildContext context,
    AppState state,
    SessionRecord session,
  ) {
    return VbModal.show<void>(
      context,
      maxWidth: 620,
      builder: (_) =>
          _SummarySectionEditorBody(state: state, sessionId: session.id),
    );
  }
}

class _SummarySectionEditorBody extends StatefulWidget {
  const _SummarySectionEditorBody({
    required this.state,
    required this.sessionId,
  });

  final AppState state;
  final String sessionId;

  @override
  State<_SummarySectionEditorBody> createState() =>
      _SummarySectionEditorBodyState();
}

class _SummarySectionEditorBodyState extends State<_SummarySectionEditorBody> {
  late final TextEditingController _overviewCtrl;
  late final TextEditingController _notesCtrl;
  late final TextEditingController _decisionsCtrl;
  late final TextEditingController _questionsCtrl;

  @override
  void initState() {
    super.initState();
    final summary = widget.state.meetings
        .getSessionById(widget.sessionId)
        ?.summary;
    _overviewCtrl = TextEditingController(text: summary?.overview ?? '');
    _notesCtrl = TextEditingController(text: summary?.sectionsMarkdown ?? '');
    _decisionsCtrl = TextEditingController(
      text: (summary?.decisions ?? const []).join('\n'),
    );
    _questionsCtrl = TextEditingController(
      text: (summary?.openQuestions ?? const []).join('\n'),
    );
  }

  @override
  void dispose() {
    _overviewCtrl.dispose();
    _notesCtrl.dispose();
    _decisionsCtrl.dispose();
    _questionsCtrl.dispose();
    super.dispose();
  }

  static List<String> _lines(String text) => text
      .split('\n')
      .map((l) => l.trim().replaceFirst(RegExp(r'^[-•*]\s+'), ''))
      .where((l) => l.isNotEmpty)
      .toList();

  Future<void> _save() async {
    await widget.state.meetings.editSessionNotes(
      widget.sessionId,
      overview: _overviewCtrl.text.trim(),
      sections: SessionSummary.parseSections(_notesCtrl.text),
      decisions: _lines(_decisionsCtrl.text),
      openQuestions: _lines(_questionsCtrl.text),
    );
    if (mounted) Navigator.of(context).pop();
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: TextStyle(
        fontSize: VbFont.label,
        fontWeight: FontWeight.w600,
        color: context.vox.inkSecondary,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return VbModalFrame(
      title: tx('Edit notes'),
      icon: Icons.edit_note_rounded,
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _label(tx('Overview')),
            VbInput(controller: _overviewCtrl, minLines: 2, maxLines: 6),
            const SizedBox(height: 16),
            _label(tx('Notes (## heading, - point)')),
            VbInput(controller: _notesCtrl, minLines: 6, maxLines: 16),
            const SizedBox(height: 16),
            _label(tx('Decisions (one per line)')),
            VbInput(controller: _decisionsCtrl, minLines: 2, maxLines: 6),
            const SizedBox(height: 16),
            _label(tx('Open questions (one per line)')),
            VbInput(controller: _questionsCtrl, minLines: 2, maxLines: 6),
          ],
        ),
      ),
      actions: [
        VbButton(
          label: tx('Cancel'),
          variant: VbButtonVariant.ghost,
          size: VbButtonSize.sm,
          onPressed: () => Navigator.of(context).pop(),
        ),
        VbButton(
          label: tx('Save'),
          icon: Icons.check_rounded,
          variant: VbButtonVariant.primary,
          size: VbButtonSize.sm,
          onPressed: _save,
        ),
      ],
    );
  }
}

/// Centered `VbModal` to rename speakers, merge duplicate speakers, and toggle
/// per-speaker AI exclusion.
class WorkspaceSpeakersModal {
  static Future<void> show(
    BuildContext context,
    AppState state,
    SessionRecord session,
  ) {
    return VbModal.show<void>(
      context,
      maxWidth: 560,
      builder: (_) => _SpeakersModalBody(state: state, sessionId: session.id),
    );
  }
}

class _SpeakersModalBody extends StatefulWidget {
  const _SpeakersModalBody({required this.state, required this.sessionId});

  final AppState state;
  final String sessionId;

  @override
  State<_SpeakersModalBody> createState() => _SpeakersModalBodyState();
}

class _SpeakersModalBodyState extends State<_SpeakersModalBody> {
  final Map<String, TextEditingController> _nameControllers = {};
  final Map<String, TextEditingController> _roleControllers = {};
  String? _mergeSourceId;
  String? _mergeTargetId;

  @override
  void dispose() {
    for (final c in _nameControllers.values) {
      c.dispose();
    }
    for (final c in _roleControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _nameFor(SessionSpeaker s) => _nameControllers
      .putIfAbsent(s.id, () => TextEditingController(text: s.name));

  TextEditingController _roleFor(SessionSpeaker s) => _roleControllers
      .putIfAbsent(s.id, () => TextEditingController(text: s.role));

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
        final session = widget.state.meetings.getSessionById(widget.sessionId);
        final speakers = session?.speakers ?? const <SessionSpeaker>[];
        // Who was invited: one tap names a voice.
        final names = session == null
            ? const <String>[]
            : widget.state.subjects.namesFor(session);

        return VbModalFrame(
          title: zh ? '发言人标签与合并' : 'Speaker Labels & AI Scope',
          subtitle: zh ? '重命名发言人、合并重复标签或将特定发言人排除在 AI 摘要外' : 'Rename speakers, merge duplicates, or exclude a speaker from AI analysis',
          icon: Icons.people_outline_rounded,
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (speakers.isEmpty)
                  VbEmptyState(
                    icon: Icons.record_voice_over_outlined,
                    title: zh ? '尚未检测到发言人' : 'No speakers recorded yet',
                  )
                else ...[
                  for (final sp in speakers)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: VbCard(
                        padding: const EdgeInsets.all(12),
                        radius: 12,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                VbColorDot(
                                  color: VbColorToken.resolveColor(sp.colorHex),
                                  size: 10,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: VbInput(
                                    controller: _nameFor(sp),
                                    hint: zh ? '姓名' : 'Speaker name',
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 130,
                                  child: VbInput(
                                    controller: _roleFor(sp),
                                    hint: zh ? '角色（可选）' : 'Role',
                                  ),
                                ),
                                const SizedBox(width: 8),
                                VbButton(
                                  label: zh ? '保存' : 'Save',
                                  variant: VbButtonVariant.secondary,
                                  size: VbButtonSize.xs,
                                  onPressed: () async {
                                    final nextName = _nameFor(sp).text.trim();
                                    if (nextName.isEmpty) return;
                                    await widget.state.meetings
                                        .renameSpeakerInSession(
                                          sessionId: widget.sessionId,
                                          speakerId: sp.id,
                                          newName: nextName,
                                          newRole: _roleFor(sp).text.trim(),
                                        );
                                    if (!context.mounted) return;
                                    VbToast.show(
                                      context,
                                      zh
                                          ? '已更新发言人 "$nextName"'
                                          : 'Renamed to "$nextName"',
                                      tone: VbTone.success,
                                    );
                                  },
                                ),
                              ],
                            ),
                            if (names.isNotEmpty &&
                                SessionSpeaker.isUnnamed(sp.name)) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final n in names)
                                    VbChip(
                                      label: n,
                                      icon: Icons.person_outline_rounded,
                                      compact: true,
                                      onTap: () async {
                                        _nameFor(sp).text = n;
                                        await widget.state.meetings
                                            .renameSpeakerInSession(
                                              sessionId: widget.sessionId,
                                              speakerId: sp.id,
                                              newName: n,
                                              newRole: _roleFor(sp).text.trim(),
                                            );
                                      },
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    zh ? '从 AI 摘要与提问中排除该发言人' : 'Exclude this speaker from AI summaries & Q&A',
                                    style: TextStyle(
                                      fontSize: VbFont.small,
                                      color: colors.inkSecondary,
                                    ),
                                  ),
                                ),
                                VbSwitch(
                                  value: sp.isExcluded,
                                  onChanged: (excluded) => widget.state.meetings
                                      .setSpeakerExcludedFromAi(
                                        widget.sessionId,
                                        sp.id,
                                        excluded,
                                      ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (speakers.length >= 2) ...[
                    const SizedBox(height: 8),
                    Divider(height: 1, color: colors.border),
                    const SizedBox(height: 12),
                    Text(
                      zh ? '合并重复发言人' : 'Merge duplicate speakers',
                      style: TextStyle(
                        fontSize: VbFont.label,
                        fontWeight: FontWeight.w600,
                        color: colors.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        VbSelect<String>(
                          value: _mergeSourceId,
                          placeholder: zh ? '来源发言人' : 'Source speaker',
                          compact: true,
                          options: [
                            for (final sp in speakers)
                              VbSelectOption(
                                value: sp.id,
                                label: sp.name,
                                dotColor: VbColorToken.resolveColor(
                                  sp.colorHex,
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(() => _mergeSourceId = v),
                        ),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 16,
                          color: colors.inkMuted,
                        ),
                        VbSelect<String>(
                          value: _mergeTargetId,
                          placeholder: zh ? '合并至' : 'Merge into',
                          compact: true,
                          options: [
                            for (final sp in speakers)
                              VbSelectOption(
                                value: sp.id,
                                label: sp.name,
                                dotColor: VbColorToken.resolveColor(
                                  sp.colorHex,
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(() => _mergeTargetId = v),
                        ),
                        VbButton(
                          label: zh ? '合并' : 'Merge',
                          variant: VbButtonVariant.primary,
                          size: VbButtonSize.xs,
                          onPressed:
                              (_mergeSourceId != null &&
                                  _mergeTargetId != null &&
                                  _mergeSourceId != _mergeTargetId)
                              ? () async {
                                  await widget.state.meetings
                                      .mergeSpeakersInSession(
                                        sessionId: widget.sessionId,
                                        sourceSpeakerId: _mergeSourceId!,
                                        targetSpeakerId: _mergeTargetId!,
                                      );
                                  setState(() {
                                    _mergeSourceId = null;
                                    _mergeTargetId = null;
                                  });
                                }
                              : null,
                        ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
          actions: [
            VbButton(
              label: zh ? '完成' : 'Done',
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
      },
    );
  }
}

/// Centered `VbModal` for multi-format export & branded revocable share links.
class WorkspaceExportShareModal {
  static Future<void> show(
    BuildContext context,
    AppState state,
    SessionRecord session,
  ) {
    return VbModal.show<void>(
      context,
      maxWidth: 560,
      builder: (_) => _ExportShareBody(state: state, sessionId: session.id),
    );
  }
}

class _ExportShareBody extends StatefulWidget {
  const _ExportShareBody({required this.state, required this.sessionId});

  final AppState state;
  final String sessionId;

  @override
  State<_ExportShareBody> createState() => _ExportShareBodyState();
}

class _ExportShareBodyState extends State<_ExportShareBody> {
  ExportFormat _format = ExportFormat.markdown;
  bool _anonymize = false;
  bool _busy = false;

  Future<void> _copyExport(SessionRecord session) async {
    final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    await widget.state.meetings.ensureTurnsLoaded([session.id]);
    final content = ExportService.exportSession(
      session: session,
      turns: widget.state.meetings.turnsForSession(session.id),
      actionItems: widget.state.tasks.actionItemsForSession(session.id),
      format: _format,
      anonymize: _anonymize,
    );
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    VbToast.show(
      context,
      zh
          ? '已复制 ${_format.name.toUpperCase()} 内容到剪贴板'
          : 'Copied ${_format.name.toUpperCase()} to clipboard',
      tone: VbTone.success,
    );
  }

  Future<void> _saveExportFile(SessionRecord session) async {
    setState(() => _busy = true);
    try {
      final path = await widget.state.meetings.saveSessionExportFile(
        sessionId: session.id,
        format: _format,
        anonymize: _anonymize,
      );
      if (!mounted) return;
      final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
      if (path != null) {
        VbToast.show(
          context,
          zh ? '已导出到 $path' : 'Saved export to $path',
          tone: VbTone.success,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _publishBrandedShare(SessionRecord session) async {
    setState(() => _busy = true);
    try {
      final link = await widget.state.automation.publishBrandedShareForSession(
        sessionId: session.id,
        format: _format == ExportFormat.html ? 'html' : 'markdown',
        anonymizeOverride: _anonymize,
      );
      if (!mounted) return;
      final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
      if (link != null) {
        await Clipboard.setData(ClipboardData(text: link.filePath));
        if (!mounted) return;
        VbToast.show(
          context,
          zh ? '已生成分享文件并复制路径' : 'Published branded share & copied path',
          tone: VbTone.success,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendTo(Destination destination, SessionRecord session) async {
    setState(() => _busy = true);
    try {
      final result = await widget.state.automation.sendSession(
        destination,
        session,
        anonymize: _anonymize,
        quiet: true,
      );
      if (!mounted) return;
      VbToast.show(
        context,
        result.message,
        tone: result.success ? VbTone.success : VbTone.danger,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static IconData _connectorIcon(DestinationKind kind) => destinationIcon(kind);

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
        final session = widget.state.meetings.getSessionById(widget.sessionId);
        if (session == null) return const SizedBox.shrink();
        final connectors = widget.state.automation.destinations
            .where((c) => c.enabled)
            .toList();
        final shares = widget.state.automation.shareLinks
            .where((s) => s.entityId == session.id && !s.revoked)
            .toList();

        return VbModalFrame(
          title: zh ? '导出与品牌分享' : 'Export & Branded Share',
          subtitle: session.title,
          icon: Icons.ios_share_rounded,
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  zh ? '导出格式' : 'Format',
                  style: TextStyle(
                    fontSize: VbFont.small,
                    fontWeight: FontWeight.w600,
                    color: colors.inkSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                VbSelect<ExportFormat>(
                  value: _format,
                  fullWidth: true,
                  options: [
                    VbSelectOption(
                      value: ExportFormat.markdown,
                      label: tx('Markdown (.md)'),
                    ),
                    VbSelectOption(
                      value: ExportFormat.docx,
                      label: tx('Word document (.docx)'),
                    ),
                    VbSelectOption(
                      value: ExportFormat.html,
                      label: tx('Branded HTML (.html)'),
                    ),
                    VbSelectOption(
                      value: ExportFormat.plainText,
                      label: tx('Plain Text (.txt)'),
                    ),
                    VbSelectOption(
                      value: ExportFormat.json,
                      label: tx('Structured JSON (.json)'),
                    ),
                    VbSelectOption(
                      value: ExportFormat.srt,
                      label: tx('Subtitles SRT (.srt)'),
                    ),
                    VbSelectOption(
                      value: ExportFormat.vtt,
                      label: tx('WebVTT (.vtt)'),
                    ),
                    VbSelectOption(
                      value: ExportFormat.mermaidMindmap,
                      label: tx('Mermaid Mindmap (.mmd)'),
                    ),
                  ],
                  onChanged: (v) => setState(() => _format = v),
                ),
                const SizedBox(height: 12),
                VbSwitchTile(
                  title: zh ? '匿名化发言人姓名' : 'Anonymize speaker names',
                  subtitle: zh ? '导出时以 Speaker A/B 替代真实姓名' : 'Replace real names with Speaker A/B in exported output',
                  value: _anonymize,
                  onChanged: (v) => setState(() => _anonymize = v),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    VbButton(
                      label: zh ? '复制到剪贴板' : 'Copy',
                      icon: Icons.content_copy_rounded,
                      variant: VbButtonVariant.secondary,
                      size: VbButtonSize.sm,
                      // A Word file can't go on the clipboard.
                      onPressed: _format == ExportFormat.docx
                          ? null
                          : () => _copyExport(session),
                    ),
                    VbButton(
                      label: zh ? '保存本地文件' : 'Save to file',
                      icon: Icons.download_rounded,
                      variant: VbButtonVariant.primary,
                      size: VbButtonSize.sm,
                      loading: _busy,
                      onPressed: _busy ? null : () => _saveExportFile(session),
                    ),
                    VbButton(
                      label: zh ? '生成品牌分享页' : 'Publish share',
                      icon: Icons.public_rounded,
                      variant: VbButtonVariant.outline,
                      size: VbButtonSize.sm,
                      loading: _busy,
                      onPressed: _busy
                          ? null
                          : () => _publishBrandedShare(session),
                    ),
                  ],
                ),
                if (connectors.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text(
                    tx('Send to'),
                    style: TextStyle(
                      fontSize: VbFont.small,
                      fontWeight: FontWeight.w600,
                      color: colors.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final connector in connectors)
                        VbButton(
                          label: connector.name,
                          icon: _connectorIcon(connector.kind),
                          variant: VbButtonVariant.outline,
                          size: VbButtonSize.sm,
                          onPressed: _busy
                              ? null
                              : () => _sendTo(connector, session),
                        ),
                    ],
                  ),
                ],
                if (shares.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Divider(height: 1, color: colors.border),
                  const SizedBox(height: 10),
                  Text(
                    zh
                        ? '已生成的分享 (${shares.length})'
                        : 'Active shares (${shares.length})',
                    style: TextStyle(
                      fontSize: VbFont.small,
                      fontWeight: FontWeight.w600,
                      color: colors.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final share in shares)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: VbCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        radius: 10,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${share.format.toUpperCase()} · ${share.filePath}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: VoxbarTypography.mono(
                                  fontSize: 11,
                                  color: colors.inkSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            VbButton(
                              label: zh ? '撤销' : 'Revoke',
                              variant: VbButtonVariant.danger,
                              size: VbButtonSize.xs,
                              onPressed: () => widget.state.automation
                                  .revokeShareLink(share.id),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            VbButton(
              label: zh ? '完成' : 'Done',
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
      },
    );
  }
}

/// The icon for a destination kind.
IconData destinationIcon(DestinationKind kind) => switch (kind) {
  DestinationKind.folder => Icons.folder_outlined,
  DestinationKind.obsidian => Icons.folder_special_outlined,
  DestinationKind.notion => Icons.article_outlined,
  DestinationKind.slack || DestinationKind.teams => Icons.forum_outlined,
  DestinationKind.telegram => Icons.send_rounded,
  DestinationKind.webhook => Icons.webhook_rounded,
  DestinationKind.desktop => Icons.notifications_outlined,
};
