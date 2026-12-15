import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/device_kind.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../components/vb_native.dart';
import '../screens/skill_editor.dart';
import '../screens/workflows_screen.dart';

/// A document in the notes list: Markdown with a title, attachments, and an
/// AI menu of text skills. Shown where a meeting note would be.
class DocumentView extends StatefulWidget {
  const DocumentView({
    super.key,
    required this.state,
    required this.noteId,
    this.showBackButton = false,
    this.onBack,
    this.onClosed,
  });

  final AppState state;
  final String noteId;
  final bool showBackButton;
  final VoidCallback? onBack;

  /// After the document is trashed or deleted.
  final VoidCallback? onClosed;

  @override
  State<DocumentView> createState() => _DocumentViewState();
}

class _DocumentViewState extends State<DocumentView> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  String? _boundId;

  /// Markdown source instead of the rendered document. Empty documents
  /// always edit.
  bool _editing = false;
  Timer? _saveDebounce;
  NoteRecord? _pendingSave;

  AppState get state => widget.state;

  @override
  void dispose() {
    _flush();
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _schedule(NoteRecord note) {
    _pendingSave = note;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 400), _flush);
  }

  void _flush() {
    _saveDebounce?.cancel();
    _saveDebounce = null;
    final pending = _pendingSave;
    _pendingSave = null;
    if (pending != null) unawaited(state.docs.saveNote(pending));
  }

  void _bind(NoteRecord note) {
    if (_boundId != note.id) {
      _flush();
      _boundId = note.id;
      _editing = note.content.trim().isEmpty;
      _title.text = note.title;
      _body.text = note.content;
    } else if (_pendingSave == null &&
        _body.text != note.content &&
        !(FocusManager.instance.primaryFocus?.hasFocus ?? false)) {
      _body.text = note.content;
    }
  }

  Future<void> _runSkill(NoteRecord note, String skillId) async {
    _flush();
    final result = await state.docs.runTextSkill(note.id, skillId);
    if (result != null && mounted) setState(() => _body.text = result);
  }

  void _applyTemplate(NoteRecord note, String name) {
    final body = state.docs.templateStarter(name);
    _saveDebounce?.cancel();
    _pendingSave = null;
    _body.text = body;
    state.docs.saveNote(
      note.copyWith(
        title: _title.text.trim().isEmpty ? tx(name) : _title.text,
        content: body,
        templateName: name,
      ),
    );
    setState(() => _editing = true);
  }

  Future<void> _deleteForever(NoteRecord note) async {
    final ok = await VbConfirmModal.show(
      context,
      title: tx('Delete document permanently?'),
      message: txf('"{0}" cannot be recovered.', [
        note.title.isEmpty ? tx('Untitled document') : note.title,
      ]),
      confirmLabel: tx('Delete forever'),
      destructive: true,
      icon: Icons.delete_forever_outlined,
    );
    if (ok == true) {
      await state.docs.deleteNote(note.id, permanent: true);
      widget.onClosed?.call();
    }
  }

  Widget _aiMenu(NoteRecord note) {
    final c = context.vox;
    final skills = state.automation.skillsFor(SkillScope.text);
    return VbMenuButton<String>(
      tooltip: tx('Rewrite with AI'),
      onSelected: (value) async {
        if (value == '__new') {
          final skill = await SkillEditor.show(
            context,
            state,
            scope: SkillScope.text,
          );
          if (skill != null) await _runSkill(note, skill.id);
          return;
        }
        if (!state.isBusy) await _runSkill(note, value);
      },
      items: [
        for (var i = 0; i < skills.length; i++)
          VbMenuItem<String>(
            value: skills[i].id,
            label: tx(skills[i].name),
            icon: skills[i].isBuiltIn
                ? Icons.auto_fix_high_rounded
                : Icons.bolt_rounded,
            dividerBefore:
                i > 0 && !skills[i].isBuiltIn && skills[i - 1].isBuiltIn,
          ),
        if (DeviceKind.isComputer)
          VbMenuItem<String>(
            value: '__new',
            label: tx('New skill'),
            icon: Icons.add_rounded,
            dividerBefore: true,
          ),
      ],
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: c.oliveSoft,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: c.oliveBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.isBusy)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.olive,
                ),
              )
            else
              Icon(Icons.auto_awesome, size: 16, color: c.olive),
            const SizedBox(width: 6),
            Text(
              tx('AI'),
              style: TextStyle(
                fontSize: VbFont.body,
                fontWeight: FontWeight.w600,
                color: c.olive,
              ),
            ),
            Icon(Icons.arrow_drop_down_rounded, size: 18, color: c.olive),
          ],
        ),
      ),
    );
  }

  Widget _moreMenu(NoteRecord note) {
    final strings = VoxStrings.of(state.settings.uiLocale);
    return VbMenuButton<String>(
      tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
      icon: Icons.more_vert_rounded,
      onSelected: (action) async {
        switch (action) {
          case 'pin':
            await state.docs.toggleNotePin(note.id);
          case 'attach':
            await state.docs.pickAndAttachFileToNote(note.id);
          case 'template_new':
            await TemplateEditor.show(context, state, document: true);
          case 'docx' || 'anki':
            _flush();
            final path = await state.docs.exportNote(
              note.id,
              anki: action == 'anki',
            );
            if (path != null && DeviceKind.isComputer) {
              unawaited(launchUrl(Uri.file(path)));
            }
          case 'trash':
            _flush();
            await state.docs.deleteNote(note.id);
            widget.onClosed?.call();
          default:
            if (action.startsWith('tpl:')) {
              _applyTemplate(note, action.substring(4));
            }
        }
      },
      items: [
        VbMenuItem(
          value: 'pin',
          label: note.isPinned ? tx('Unpin') : tx('Pin'),
          icon: Icons.push_pin_outlined,
        ),
        VbMenuItem(
          value: 'attach',
          label: strings.attachFile,
          icon: Icons.attach_file_rounded,
        ),
        VbMenuItem(
          value: 'docx',
          label: tx('Save as Word (.docx)'),
          icon: Icons.description_outlined,
        ),
        if (state.docs.flashcardsIn(note.id).isNotEmpty)
          VbMenuItem(
            value: 'anki',
            label: tx('Save cards for Anki (.csv)'),
            icon: Icons.style_outlined,
          ),
        for (final (i, name) in [
          ...AppCatalogs.noteTemplates.skip(1),
          for (final t in state.meetings.customNoteTemplates) t.name,
        ].indexed)
          VbMenuItem(
            value: 'tpl:$name',
            label: '${tx('Template:')} ${tx(name)}',
            icon: Icons.description_outlined,
            dividerBefore: i == 0,
          ),
        if (DeviceKind.isComputer)
          VbMenuItem(
            value: 'template_new',
            label: tx('New template…'),
            icon: Icons.add_rounded,
          ),
        VbMenuItem(
          value: 'trash',
          label: tx('Move to trash'),
          icon: Icons.delete_outline,
          destructive: true,
          dividerBefore: true,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state.docs, state.automation, state.busy]),
      builder: (context, _) {
        final note = state.docs.notes
            .where((n) => n.id == widget.noteId)
            .firstOrNull;
        if (note == null) return const SizedBox.shrink();
        _bind(note);
        return _build(context, note);
      },
    );
  }

  Widget _build(BuildContext context, NoteRecord note) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final trashed = note.isDeleted;
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Container(
      color: c.surface,
      padding: EdgeInsets.fromLTRB(
        compact ? 12 : 28,
        compact ? 8 : 16,
        compact ? 12 : 28,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (widget.showBackButton)
                VbIconButton(
                  icon: VbNative.backIcon,
                  tooltip: tx('Back'),
                  onPressed: () {
                    _flush();
                    widget.onBack?.call();
                  },
                ),
              Icon(Icons.description_outlined, size: 18, color: c.inkMuted),
              const SizedBox(width: 6),
              Text(
                DateFormat('yyyy-MM-dd HH:mm').format(note.updatedAt),
                style: TextStyle(fontSize: VbFont.small, color: c.inkMuted),
              ),
              const Spacer(),
              if (trashed) ...[
                VbButton(
                  label: strings.restoreLabel,
                  icon: Icons.restore_rounded,
                  variant: VbButtonVariant.secondary,
                  size: VbButtonSize.sm,
                  onPressed: () => state.docs.restoreNote(note.id),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: strings.deleteForever,
                  icon: Icons.delete_forever_outlined,
                  variant: VbButtonVariant.danger,
                  size: VbButtonSize.sm,
                  onPressed: () => _deleteForever(note),
                ),
              ] else ...[
                _aiMenu(note),
                const SizedBox(width: 4),
                VbIconButton(
                  tooltip: _editing ? tx('Preview') : tx('Edit'),
                  icon: _editing
                      ? Icons.visibility_outlined
                      : Icons.edit_outlined,
                  active: _editing,
                  onPressed: () {
                    _flush();
                    setState(() => _editing = !_editing);
                  },
                ),
                _moreMenu(note),
              ],
            ],
          ),
          TextField(
            controller: _title,
            readOnly: trashed,
            style: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
            ),
            decoration: InputDecoration(
              hintText: tx('Untitled document'),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: (v) =>
                _schedule(note.copyWith(title: v, content: _body.text)),
          ),
          if (note.attachments.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final att in note.attachments)
                  VbChip(
                    compact: true,
                    icon: att.isImage
                        ? Icons.image_outlined
                        : Icons.insert_drive_file_outlined,
                    label:
                        '${att.fileName} (${(att.sizeBytes / 1024).toStringAsFixed(1)} KB)',
                    onDelete: trashed
                        ? null
                        : () => state.docs.removeAttachmentFromNote(
                            noteId: note.id,
                            attachmentId: att.id,
                          ),
                  ),
              ],
            ),
          ],
          Divider(color: c.border),
          Expanded(
            child: !_editing && _body.text.trim().isNotEmpty
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: trashed
                        ? null
                        : () => setState(() => _editing = true),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(0, 8, 0, 40),
                      child: VbMarkdownText(
                        _body.text,
                        fontSize: VbFont.title,
                        selectable: false,
                      ),
                    ),
                  )
                : TextField(
                    controller: _body,
                    autofocus: _editing,
                    readOnly: trashed,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    decoration: InputDecoration(
                      hintText: tx('Write in Markdown. Saved automatically.'),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                    ),
                    onChanged: (v) => _schedule(
                      note.copyWith(title: _title.text, content: v),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
