import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key, required this.state});

  final AppState state;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();
  String? _boundNoteId;
  bool _showTrash = false;
  Timer? _saveDebounce;
  NoteRecord? _pendingSaveNote;

  @override
  void dispose() {
    _flushPendingSave();
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  void _scheduleSave(NoteRecord note) {
    _pendingSaveNote = note;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 400), () {
      _flushPendingSave();
    });
  }

  void _flushPendingSave() {
    _saveDebounce?.cancel();
    _saveDebounce = null;
    final pending = _pendingSaveNote;
    _pendingSaveNote = null;
    if (pending != null) {
      unawaited(widget.state.saveNote(pending));
    }
  }

  void _syncControllers(NoteRecord? note) {
    if (note == null) {
      _flushPendingSave();
      _boundNoteId = null;
      return;
    }
    if (_boundNoteId != note.id) {
      _flushPendingSave();
      _boundNoteId = note.id;
      _titleController.text = note.title;
      _bodyController.text = note.content;
    } else if (_pendingSaveNote == null &&
        _bodyController.text != note.content &&
        !(FocusManager.instance.primaryFocus?.hasFocus ?? false)) {
      _bodyController.text = note.content;
    }
  }

  Future<void> _showVoiceMemoDialog(BuildContext context) async {
    final isZh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    final titleCtrl = TextEditingController(
      text: isZh ? '快捷语音备忘' : 'Quick Voice Memo',
    );
    final transcriptCtrl = TextEditingController();
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => VbModalFrame(
          title: isZh ? '新建语音备忘笔记' : 'New Voice Memo Note',
          icon: Icons.mic_none_rounded,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: titleCtrl,
                label: isZh ? '标题' : 'Title',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: transcriptCtrl,
                minLines: 4,
                maxLines: 6,
                label: isZh ? '语音备忘内容' : 'Voice memo transcript',
                hint: isZh
                    ? '本地口述备忘内容…'
                    : 'Spoken memo captured locally...',
              ),
            ],
          ),
          actions: [
            VbButton(
              label: isZh ? '取消' : 'Cancel',
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            VbButton(
              label: isZh ? '保存备忘' : 'Save Memo',
              variant: VbButtonVariant.primary,
              onPressed: () async {
                final text = transcriptCtrl.text.trim().isNotEmpty
                    ? transcriptCtrl.text.trim()
                    : 'Captured a quick local voice memo for follow-up.';
                final title = titleCtrl.text.trim().isNotEmpty
                    ? titleCtrl.text.trim()
                    : 'Quick Voice Memo';
                await widget.state.addVoiceMemoNote(
                  title: title,
                  transcript: text,
                  durationSeconds: 18,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
            ),
          ],
        ),
      );
    } finally {
      titleCtrl.dispose();
      transcriptCtrl.dispose();
    }
  }

  Future<void> _confirmEmptyNotesTrash(BuildContext context) async {
    final isZh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    final confirmed = await VbConfirmModal.show(
      context,
      title: isZh ? '清空笔记回收站？' : 'Empty Notes Trash?',
      message: isZh
          ? '这将永久删除 ${widget.state.trashedNotes.length} 篇已删除笔记，无法恢复。'
          : 'This permanently deletes ${widget.state.trashedNotes.length} trashed note(s) and cannot be undone.',
      confirmLabel: isZh ? '永久清空' : 'Empty Trash',
      cancelLabel: isZh ? '取消' : 'Cancel',
      destructive: true,
      icon: Icons.delete_forever_outlined,
    );
    if (confirmed == true) {
      await widget.state.emptyNotesTrash();
    }
  }

  Future<void> _confirmPermanentDeleteNote(
    BuildContext context,
    NoteRecord note,
  ) async {
    final isZh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    final confirmed = await VbConfirmModal.show(
      context,
      title: isZh ? '永久删除笔记？' : 'Delete Note Permanently?',
      message: isZh
          ? '确定要永久删除 “${note.title.isEmpty ? '无标题笔记' : note.title}” 吗？此操作无法撤销。'
          : 'Permanently delete "${note.title.isEmpty ? 'Untitled Note' : note.title}"? This cannot be undone.',
      confirmLabel: isZh ? '永久删除' : 'Delete Forever',
      cancelLabel: isZh ? '取消' : 'Cancel',
      destructive: true,
      icon: Icons.delete_forever_outlined,
    );
    if (confirmed == true) {
      _flushPendingSave();
      await widget.state.deleteNote(note.id, permanent: true);
    }
  }

  Future<void> _runAiAction(NoteRecord note, NotesAiAction action) async {
    final updatedText = await widget.state.runNotesAi(note.id, action);
    if (updatedText != null && mounted) {
      _bodyController.text = updatedText;
    }
  }

  String _starterForTemplate(String templateName) {
    final custom = widget.state.customNoteTemplates
        .where((t) => t.name == templateName)
        .firstOrNull;
    if (custom != null && custom.bodyTemplate.trim().isNotEmpty) {
      return custom.bodyTemplate;
    }
    return '# $templateName\n\n'
        '## Context\n-\n\n'
        '## Key Points\n-\n\n'
        '## Decisions & Follow-ups\n- [ ] ';
  }

  Future<void> _showCustomNoteTemplatesDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final bodyCtrl = TextEditingController(
      text: '# Custom Note\n\n## Summary\n-\n\n## Action Items\n- [ ] ',
    );
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 540,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => VbModalFrame(
            title: 'Custom Note Templates',
            icon: Icons.description_outlined,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.state.customNoteTemplates.isNotEmpty) ...[
                  ...widget.state.customNoteTemplates.map(
                    (tpl) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tpl.name),
                      subtitle: Text(
                        tpl.bodyTemplate.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: VbIconButton(
                        icon: Icons.delete_outline,
                        size: 28,
                        iconSize: 16,
                        onPressed: () async {
                          await widget.state.deleteCustomTemplate(tpl.id);
                          if (ctx.mounted) setModal(() {});
                        },
                      ),
                    ),
                  ),
                  const Divider(),
                ],
                VbInput(
                  controller: nameCtrl,
                  label: 'New template name',
                  hint: 'e.g. Incident Postmortem',
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: bodyCtrl,
                  minLines: 4,
                  maxLines: 7,
                  label: 'Markdown starter body',
                ),
              ],
            ),
            actions: [
              VbButton(
                label: 'Close',
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              VbButton(
                label: 'Save Template',
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty) return;
                  await widget.state.saveCustomTemplate(
                    kind: 'note',
                    name: nameCtrl.text,
                    bodyTemplate: bodyCtrl.text,
                  );
                  nameCtrl.clear();
                  if (ctx.mounted) setModal(() {});
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      bodyCtrl.dispose();
    }
  }

  Future<void> _showCustomAiCommandDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final instrCtrl = TextEditingController();
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 520,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => VbModalFrame(
            title: 'Custom Note AI Commands',
            icon: Icons.auto_awesome_outlined,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.state.noteAiCommands.isNotEmpty) ...[
                  ...widget.state.noteAiCommands.map(
                    (cmd) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(cmd.name),
                      subtitle: Text(
                        cmd.instruction,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: VbIconButton(
                        icon: Icons.delete_outline,
                        size: 28,
                        iconSize: 16,
                        onPressed: () async {
                          await widget.state.deleteNoteAiCommand(cmd.id);
                          if (ctx.mounted) setModal(() {});
                        },
                      ),
                    ),
                  ),
                  const Divider(),
                ],
                VbInput(
                  controller: nameCtrl,
                  label: 'Command label',
                  hint: 'e.g. Executive TL;DR',
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: instrCtrl,
                  minLines: 3,
                  maxLines: 5,
                  label: 'Prompt instruction',
                  hint:
                      'Rewrite this note into 3 crisp bullet points for leadership...',
                ),
              ],
            ),
            actions: [
              VbButton(
                label: 'Close',
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              VbButton(
                label: 'Add Command',
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty ||
                      instrCtrl.text.trim().isEmpty) {
                    return;
                  }
                  await widget.state.saveNoteAiCommand(
                    name: nameCtrl.text,
                    instruction: instrCtrl.text,
                  );
                  nameCtrl.clear();
                  instrCtrl.clear();
                  if (ctx.mounted) setModal(() {});
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      instrCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final notes = _showTrash ? state.trashedNotes : state.activeNotes;
    final active = notes.isEmpty
        ? null
        : notes.firstWhere(
            (n) => n.id == state.selectedNoteId,
            orElse: () => notes.first,
          );
    _syncControllers(active);

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 800;

        final sidebar = Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: VbButton(
                          label: strings.newNote,
                          icon: Icons.add_rounded,
                          variant: VbButtonVariant.primary,
                          size: VbButtonSize.sm,
                          fullWidth: true,
                          onPressed: () {
                            setState(() => _showTrash = false);
                            state.createNote();
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      VbIconButton(
                        tooltip: strings.newVoiceMemo,
                        icon: Icons.mic_none_rounded,
                        outlined: true,
                        onPressed: () => _showVoiceMemoDialog(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  VbSegmentedControl<bool>(
                    expand: true,
                    compact: true,
                    value: _showTrash,
                    options: [
                      VbSegmentOption(
                        value: false,
                        label: strings.activeLabel,
                        badge: '${state.activeNotes.length}',
                      ),
                      VbSegmentOption(
                        value: true,
                        label: strings.trashLabel,
                        badge: '${state.trashedNotes.length}',
                      ),
                    ],
                    onChanged: (v) {
                      _flushPendingSave();
                      setState(() => _showTrash = v);
                    },
                  ),
                  if (_showTrash && state.trashedNotes.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    VbButton(
                      label: strings.emptyTrash,
                      icon: Icons.delete_forever_outlined,
                      variant: VbButtonVariant.danger,
                      size: VbButtonSize.sm,
                      fullWidth: true,
                      onPressed: state.isBusy
                          ? null
                          : () => _confirmEmptyNotesTrash(context),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: c.border),
            Expanded(
              child: notes.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _showTrash
                              ? (strings.isChinese
                                  ? '回收站为空'
                                  : 'Trash is empty.')
                              : (strings.isChinese
                                  ? '暂无笔记，点击上方新建。'
                                  : 'No notes yet.'),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    )
                  : ListView.builder(
                padding: const EdgeInsets.all(8),
                itemCount: notes.length,
                itemBuilder: (_, idx) {
                  final n = notes[idx];
                  final selected = active?.id == n.id;
                  return ListTile(
                    dense: true,
                    selected: selected,
                    selectedTileColor: c.accentSoft,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    leading: n.isVoiceMemo
                        ? Icon(Icons.mic_rounded, size: 16, color: c.accent)
                        : (n.isPinned
                            ? Icon(Icons.push_pin, size: 15, color: c.accent)
                            : null),
                    title: Text(
                      n.title.isEmpty ? 'Untitled Note' : n.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                        color: c.ink,
                      ),
                    ),
                    subtitle: Text(
                      DateFormat('MMM d · HH:mm').format(n.updatedAt),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    onTap: () => state.selectNote(n.id),
                  );
                },
              ),
            ),
          ],
        );

        final editor = active == null
            ? Center(
                child: _showTrash
                    ? VbEmptyState(
                        icon: Icons.delete_outline,
                        title: strings.isChinese
                            ? '回收站为空'
                            : 'Trash is empty',
                      )
                    : VbEmptyState(
                        icon: Icons.note_outlined,
                        title: strings.isChinese
                            ? '暂无笔记'
                            : 'No note selected',
                        action: VbButton(
                          label: strings.isChinese
                              ? '创建第一条笔记'
                              : 'Create your first note',
                          icon: Icons.add_rounded,
                          variant: VbButtonVariant.primary,
                          size: VbButtonSize.sm,
                          onPressed: () => state.createNote(),
                        ),
                      ),
              )
            : Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _titleController,
                            readOnly: _showTrash,
                            style: Theme.of(context).textTheme.headlineSmall,
                            decoration: const InputDecoration(
                              hintText: 'Note title...',
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                            ),
                            onChanged: (v) => _scheduleSave(
                              active.copyWith(
                                  title: v, content: _bodyController.text),
                            ),
                          ),
                        ),
                        if (!_showTrash) ...[
                          VbIconButton(
                            tooltip: active.isPinned ? 'Unpin note' : 'Pin note',
                            icon: active.isPinned
                                ? Icons.push_pin_rounded
                                : Icons.push_pin_outlined,
                            color: active.isPinned ? c.accent : null,
                            onPressed: () => state.toggleNotePin(active.id),
                          ),
                          const SizedBox(width: 4),
                          VbMenuButton<String>(
                            tooltip: 'Apply template',
                            icon: Icons.auto_fix_high_outlined,
                            onSelected: (tplName) {
                              if (tplName == '__manage_custom__') {
                                _showCustomNoteTemplatesDialog(context);
                                return;
                              }
                              final body = _starterForTemplate(tplName);
                              _saveDebounce?.cancel();
                              _pendingSaveNote = null;
                              _bodyController.text = body;
                              state.saveNote(active.copyWith(
                                title: _titleController.text.trim().isEmpty
                                    ? tplName
                                    : _titleController.text,
                                content: body,
                                templateName: tplName,
                              ));
                            },
                            items: [
                              ...AppCatalogs.noteTemplates.map(
                                (tpl) => VbMenuItem<String>(
                                  value: tpl,
                                  label: tpl,
                                  icon: Icons.description_outlined,
                                ),
                              ),
                              for (var i = 0;
                                  i < state.customNoteTemplates.length;
                                  i++)
                                VbMenuItem<String>(
                                  value: state.customNoteTemplates[i].name,
                                  label:
                                      'Custom: ${state.customNoteTemplates[i].name}',
                                  icon: Icons.auto_awesome_outlined,
                                  dividerBefore: i == 0,
                                ),
                              const VbMenuItem<String>(
                                value: '__manage_custom__',
                                label: 'Manage Custom Note Templates...',
                                icon: Icons.tune_rounded,
                                dividerBefore: true,
                              ),
                            ],
                          ),
                          const SizedBox(width: 4),
                          VbIconButton(
                            tooltip: strings.attachFile,
                            icon: Icons.attach_file_rounded,
                            onPressed: () =>
                                state.pickAndAttachFileToNote(active.id),
                          ),
                          const SizedBox(width: 4),
                          VbIconButton(
                            tooltip: 'Move to trash',
                            icon: Icons.delete_outline,
                            onPressed: state.isBusy
                                ? null
                                : () {
                                    _flushPendingSave();
                                    state.deleteNote(active.id);
                                  },
                          ),
                        ] else ...[
                          VbButton(
                            label: strings.restoreLabel,
                            icon: Icons.restore_from_trash,
                            variant: VbButtonVariant.secondary,
                            size: VbButtonSize.sm,
                            onPressed: state.isBusy
                                ? null
                                : () => state.restoreNote(active.id),
                          ),
                          const SizedBox(width: 8),
                          VbButton(
                            label: strings.deleteForever,
                            icon: Icons.delete_forever,
                            variant: VbButtonVariant.danger,
                            size: VbButtonSize.sm,
                            onPressed: state.isBusy
                                ? null
                                : () => _confirmPermanentDeleteNote(
                                      context,
                                      active,
                                    ),
                          ),
                        ],
                      ],
                    ),
                    if (active.attachments.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Icon(Icons.attachment_rounded,
                              size: 15, color: c.inkMuted),
                          Text('${strings.attachmentsLabel}:',
                              style: Theme.of(context).textTheme.bodySmall),
                          ...active.attachments.map(
                            (att) => VbChip(
                              compact: true,
                              icon: att.isImage
                                  ? Icons.image_outlined
                                  : Icons.insert_drive_file_outlined,
                              label:
                                  '${att.fileName} (${(att.sizeBytes / 1024).toStringAsFixed(1)} KB)',
                              onDelete: _showTrash
                                  ? null
                                  : () => state.removeAttachmentFromNote(
                                        noteId: active.id,
                                        attachmentId: att.id,
                                      ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (!_showTrash) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Icon(Icons.auto_awesome, size: 15, color: c.accent),
                          Text('Notes AI:',
                              style: Theme.of(context).textTheme.bodySmall),
                          ...NotesAiAction.values.map(
                            (act) => VbChip(
                              compact: true,
                              label: act.label,
                              onTap: state.isBusy
                                  ? null
                                  : () => _runAiAction(active, act),
                            ),
                          ),
                          ...state.noteAiCommands.map(
                            (NoteAiCommand cmd) => VbChip(
                              compact: true,
                              icon: Icons.bolt_rounded,
                              label: cmd.name,
                              onTap: state.isBusy
                                  ? null
                                  : () async {
                                      await state.runCustomNoteAiCommand(
                                        noteId: active.id,
                                        command: cmd,
                                      );
                                      final refreshed = state.notes
                                          .where((n) => n.id == active.id)
                                          .firstOrNull;
                                      if (refreshed != null && mounted) {
                                        _bodyController.text = refreshed.content;
                                      }
                                    },
                            ),
                          ),
                          VbChip(
                            compact: true,
                            icon: Icons.add_rounded,
                            label: 'Custom Command',
                            onTap: () => _showCustomAiCommandDialog(context),
                          ),
                        ],
                      ),
                    ],
                    Divider(color: c.border),
                    Expanded(
                      child: TextField(
                        controller: _bodyController,
                        readOnly: _showTrash,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        decoration: const InputDecoration(
                          hintText:
                              'Write Markdown notes. Saved automatically to local SQLite and indexed in FTS5...',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                        ),
                        onChanged: (v) => _scheduleSave(
                          active.copyWith(
                              title: _titleController.text, content: v),
                        ),
                      ),
                    ),
                  ],
                ),
              );

        if (wide) {
          return Row(
            children: [
              SizedBox(
                width: 260,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: c.border)),
                  ),
                  child: Material(
                    color: c.surface,
                    child: sidebar,
                  ),
                ),
              ),
              Expanded(child: editor),
            ],
          );
        }

        return Column(
          children: [
            Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: c.surface,
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: notes.isEmpty
                        ? Text(
                            strings.isChinese ? '暂无笔记' : 'No notes',
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        : VbSelect<String>(
                            value: active?.id ?? notes.first.id,
                            compact: true,
                            fullWidth: true,
                            title: strings.isChinese ? '选择笔记' : 'Select Note',
                            options: notes
                                .map(
                                  (n) => VbSelectOption<String>(
                                    value: n.id,
                                    label: n.title.isEmpty
                                        ? 'Untitled Note'
                                        : n.title,
                                  ),
                                )
                                .toList(),
                            onChanged: (id) => state.selectNote(id),
                          ),
                  ),
                  const SizedBox(width: 8),
                  VbIconButton(
                    tooltip: strings.newNote,
                    icon: Icons.note_add_outlined,
                    outlined: true,
                    onPressed: () => state.createNote(),
                  ),
                ],
              ),
            ),
            Expanded(child: editor),
          ],
        );
      },
    );
  }
}
