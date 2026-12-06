import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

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
    final titleCtrl = TextEditingController(text: 'Quick Voice Memo');
    final transcriptCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('New Voice Memo Note'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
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
                    controller: transcriptCtrl,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Voice memo transcript',
                      hintText: 'Spoken memo captured locally...',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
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
              child: const Text('Save Memo'),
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isZh ? '清空笔记回收站？' : 'Empty Notes Trash?'),
        content: Text(
          isZh
              ? '这将永久删除 ${widget.state.trashedNotes.length} 篇已删除笔记，无法恢复。'
              : 'This permanently deletes ${widget.state.trashedNotes.length} trashed note(s) and cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isZh ? '永久清空' : 'Empty Trash'),
          ),
        ],
      ),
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isZh ? '永久删除笔记？' : 'Delete Note Permanently?'),
        content: Text(
          isZh
              ? '确定要永久删除 “${note.title.isEmpty ? '无标题笔记' : note.title}” 吗？此操作无法撤销。'
              : 'Permanently delete "${note.title.isEmpty ? 'Untitled Note' : note.title}"? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isZh ? '永久删除' : 'Delete Forever'),
          ),
        ],
      ),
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => AlertDialog(
            title: const Text('Custom Note Templates'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: SingleChildScrollView(
                child: Column(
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
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () async {
                              await widget.state.deleteCustomTemplate(tpl.id);
                              if (ctx.mounted) setModal(() {});
                            },
                          ),
                        ),
                      ),
                      const Divider(),
                    ],
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'New template name',
                        hintText: 'e.g. Incident Postmortem',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: bodyCtrl,
                      minLines: 4,
                      maxLines: 7,
                      decoration: const InputDecoration(
                        labelText: 'Markdown starter body',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Close'),
              ),
              FilledButton(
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
                child: const Text('Save Template'),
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => AlertDialog(
            title: const Text('Custom Note AI Commands'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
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
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () async {
                              await widget.state.deleteNoteAiCommand(cmd.id);
                              if (ctx.mounted) setModal(() {});
                            },
                          ),
                        ),
                      ),
                      const Divider(),
                    ],
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Command label',
                        hintText: 'e.g. Executive TL;DR',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: instrCtrl,
                      minLines: 3,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        labelText: 'Prompt instruction',
                        hintText:
                            'Rewrite this note into 3 crisp bullet points for leadership...',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Close'),
              ),
              FilledButton(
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
                child: const Text('Add Command'),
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
                        child: FilledButton.icon(
                          onPressed: () {
                            setState(() => _showTrash = false);
                            state.createNote();
                          },
                          icon: const Icon(Icons.add, size: 17),
                          label: Text(strings.newNote),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.outlined(
                        tooltip: strings.newVoiceMemo,
                        onPressed: () => _showVoiceMemoDialog(context),
                        icon: const Icon(Icons.mic_none_rounded, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                        value: false,
                        label: Text(
                            '${strings.activeLabel} (${state.activeNotes.length})'),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text(
                            '${strings.trashLabel} (${state.trashedNotes.length})'),
                      ),
                    ],
                    selected: {_showTrash},
                    onSelectionChanged: (sel) {
                      _flushPendingSave();
                      setState(() => _showTrash = sel.first);
                    },
                  ),
                  if (_showTrash && state.trashedNotes.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: state.isBusy
                            ? null
                            : () => _confirmEmptyNotesTrash(context),
                        icon: const Icon(Icons.delete_forever_outlined, size: 16),
                        label: Text(strings.emptyTrash),
                      ),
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
                    ? Text('Trash is empty.',
                        style: Theme.of(context).textTheme.bodySmall)
                    : FilledButton.icon(
                        onPressed: () => state.createNote(),
                        icon: const Icon(Icons.add),
                        label: const Text('Create your first note'),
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
                          IconButton(
                            tooltip: active.isPinned ? 'Unpin note' : 'Pin note',
                            onPressed: () => state.toggleNotePin(active.id),
                            icon: Icon(
                              active.isPinned
                                  ? Icons.push_pin
                                  : Icons.push_pin_outlined,
                              color: active.isPinned ? c.accent : null,
                            ),
                          ),
                          PopupMenuButton<String>(
                            tooltip: 'Apply template',
                            icon: const Icon(Icons.auto_fix_high_outlined),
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
                            itemBuilder: (_) => [
                              ...AppCatalogs.noteTemplates
                                  .map((tpl) => PopupMenuItem<String>(
                                        value: tpl,
                                        child: Text(tpl),
                                      )),
                              if (state.customNoteTemplates.isNotEmpty) ...[
                                const PopupMenuDivider(),
                                ...state.customNoteTemplates.map(
                                  (tpl) => PopupMenuItem<String>(
                                    value: tpl.name,
                                    child: Text('Custom: ${tpl.name}'),
                                  ),
                                ),
                              ],
                              const PopupMenuDivider(),
                              const PopupMenuItem<String>(
                                value: '__manage_custom__',
                                child: Text('Manage Custom Note Templates...'),
                              ),
                            ],
                          ),
                          IconButton(
                            tooltip: strings.attachFile,
                            onPressed: () =>
                                state.pickAndAttachFileToNote(active.id),
                            icon: const Icon(Icons.attach_file_rounded),
                          ),
                          IconButton(
                            tooltip: 'Move to trash',
                            onPressed: state.isBusy
                                ? null
                                : () {
                                    _flushPendingSave();
                                    state.deleteNote(active.id);
                                  },
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ] else ...[
                          FilledButton.tonalIcon(
                            onPressed: state.isBusy
                                ? null
                                : () => state.restoreNote(active.id),
                            icon: const Icon(Icons.restore_from_trash, size: 16),
                            label: Text(strings.restoreLabel),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: state.isBusy
                                ? null
                                : () => _confirmPermanentDeleteNote(
                                      context,
                                      active,
                                    ),
                            icon: const Icon(Icons.delete_forever, size: 16),
                            label: Text(strings.deleteForever),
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
                            (att) => InputChip(
                              avatar: Icon(
                                att.isImage
                                    ? Icons.image_outlined
                                    : Icons.insert_drive_file_outlined,
                                size: 15,
                                color: c.accent,
                              ),
                              label: Text(
                                '${att.fileName} (${(att.sizeBytes / 1024).toStringAsFixed(1)} KB)',
                                style: const TextStyle(fontSize: 12),
                              ),
                              onDeleted: _showTrash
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
                            (act) => ActionChip(
                              label: Text(act.label,
                                  style: const TextStyle(fontSize: 12)),
                              onPressed: state.isBusy
                                  ? null
                                  : () => _runAiAction(active, act),
                            ),
                          ),
                          ...state.noteAiCommands.map(
                            (NoteAiCommand cmd) => ActionChip(
                              avatar: Icon(Icons.bolt_rounded,
                                  size: 14, color: c.accent),
                              label: Text(cmd.name,
                                  style: const TextStyle(fontSize: 12)),
                              onPressed: state.isBusy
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
                          ActionChip(
                            avatar: const Icon(Icons.add_rounded, size: 14),
                            label: const Text('Custom Command',
                                style: TextStyle(fontSize: 12)),
                            onPressed: () =>
                                _showCustomAiCommandDialog(context),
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
                    child: DropdownButton<String>(
                      isExpanded: true,
                      underline: const SizedBox.shrink(),
                      value: active?.id,
                      items: notes
                          .map((n) => DropdownMenuItem(
                                value: n.id,
                                child: Text(n.title,
                                    overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: (id) {
                        if (id != null) state.selectNote(id);
                      },
                    ),
                  ),
                  IconButton(
                    onPressed: () => state.createNote(),
                    icon: const Icon(Icons.note_add_outlined),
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
