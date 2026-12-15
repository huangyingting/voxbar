import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/device_kind.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../settings/destination_editor.dart';
import '../workspace/workspace_session_modals.dart';
import 'skill_editor.dart';

/// AI skills, the rules that run after each meeting, and templates.
class WorkflowsScreen extends StatefulWidget {
  const WorkflowsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<WorkflowsScreen> createState() => _WorkflowsScreenState();
}

class _WorkflowsScreenState extends State<WorkflowsScreen> {
  int _tab = 0;

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final automation = state.automation;
    return Column(
      children: [
        VbPageHeader(
          // Named as in the navigation.
          title: tx('Skills'),
          subtitle: tx(
            'Reusable AI skills, what happens after each meeting, and templates.',
          ),
          icon: Icons.auto_awesome_outlined,
          actions: [
            // A phone uses skills; making and changing them is done on a
            // computer (the editors need room and a keyboard).
            if (DeviceKind.isComputer)
              VbButton(
                label: switch (_tab) {
                  0 => tx('New skill'),
                  1 => tx('New rule'),
                  _ => tx('New template'),
                },
                icon: Icons.add_rounded,
                variant: VbButtonVariant.primary,
                size: VbButtonSize.sm,
                onPressed: () => switch (_tab) {
                  0 => SkillEditor.show(context, state),
                  1 => RuleEditor.show(context, state),
                  _ => TemplateEditor.show(context, state),
                },
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: VbSegmentedControl<int>(
              value: _tab,
              onChanged: (v) => setState(() => _tab = v),
              options: [
                VbSegmentOption(
                  value: 0,
                  label: tx('Skills'),
                  badge: '${automation.skills.length}',
                  icon: Icons.auto_awesome_outlined,
                ),
                VbSegmentOption(
                  value: 1,
                  label: tx('Automations'),
                  badge: '${automation.rules.length}',
                  icon: Icons.bolt_outlined,
                ),
                VbSegmentOption(
                  value: 2,
                  label: tx('Templates'),
                  icon: Icons.description_outlined,
                ),
              ],
            ),
          ),
        ),
        if (DeviceKind.isPhone)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                Icon(
                  Icons.computer_rounded,
                  size: 16,
                  color: context.vox.inkMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tx('Create and edit these in VoxBar on your computer.'),
                    style: TextStyle(
                      fontSize: VbFont.label,
                      color: context.vox.inkMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: switch (_tab) {
            0 => _SkillsTab(state: state),
            1 => _RulesTab(state: state),
            _ => _TemplatesTab(state: state),
          },
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, this.subtitle, required this.children});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: VbFont.reading,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: TextStyle(fontSize: VbFont.small, color: c.inkMuted),
            ),
          ],
          const SizedBox(height: 10),
          VbResponsiveGrid(
            minItemWidth: 260,
            spacing: 10,
            runSpacing: 10,
            children: children,
          ),
        ],
      ),
    );
  }
}

class _SkillsTab extends StatelessWidget {
  const _SkillsTab({required this.state});

  final AppState state;

  Future<void> _run(BuildContext context, SkillDefinition skill) async {
    final automation = state.automation;
    final NoteRecord? note;
    if (skill.scope == SkillScope.workspace) {
      note = await automation.runWorkspaceSkill(skill.id);
    } else {
      final latest = state.meetings.completedSessions.firstOrNull;
      if (latest == null) {
        if (context.mounted) {
          VbToast.show(context, tx('Record a meeting first.'));
        }
        return;
      }
      note = await automation.runMeetingSkillToNote(skill.id, latest.id);
    }
    if (note != null) state.shell.openNote(note.id);
  }

  Future<void> _import(BuildContext context) async {
    final raw = await _askForJson(context, tx('Import skill'));
    if (raw != null) await state.automation.importSkillJson(raw);
  }

  @override
  Widget build(BuildContext context) {
    final automation = state.automation;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        for (final scope in SkillScope.values)
          _Section(
            title: skillScopeLabel(scope),
            subtitle: switch (scope) {
              SkillScope.text => tx(
                'In the AI menu of a document and in Dictation.',
              ),
              SkillScope.meeting => tx(
                'In a meeting note, or after each meeting with an automation.',
              ),
              SkillScope.workspace => tx(
                'Briefs across your meetings, saved as a document.',
              ),
            },
            children: [
              for (final skill in automation.skillsFor(scope))
                _SkillCard(
                  state: state,
                  skill: skill,
                  onRun: scope == SkillScope.text
                      ? null
                      : () => _run(context, skill),
                ),
            ],
          ),
        if (DeviceKind.isComputer)
          Align(
            alignment: Alignment.centerLeft,
            child: VbButton(
              label: tx('Import skill'),
              icon: Icons.file_upload_outlined,
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              onPressed: () => _import(context),
            ),
          ),
      ],
    );
  }
}

class _SkillCard extends StatelessWidget {
  const _SkillCard({required this.state, required this.skill, this.onRun});

  final AppState state;
  final SkillDefinition skill;
  final VoidCallback? onRun;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return VbCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tx(skill.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.reading,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
              ),
              if (!skill.isBuiltIn)
                VbStatusBadge(
                  label: tx('Yours'),
                  tone: VbTone.accent,
                  compact: true,
                ),
              VbMenuButton<String>(
                icon: Icons.more_horiz_rounded,
                tooltip: tx('More'),
                items: [
                  if (!skill.isBuiltIn && DeviceKind.isComputer)
                    VbMenuItem(
                      value: 'edit',
                      label: tx('Edit'),
                      icon: Icons.edit_outlined,
                    ),
                  VbMenuItem(
                    value: 'export',
                    label: tx('Copy as JSON'),
                    icon: Icons.copy_outlined,
                  ),
                  if (!skill.isBuiltIn && DeviceKind.isComputer)
                    VbMenuItem(
                      value: 'delete',
                      label: tx('Delete'),
                      icon: Icons.delete_outline,
                      destructive: true,
                      dividerBefore: true,
                    ),
                ],
                onSelected: (action) async {
                  switch (action) {
                    case 'edit':
                      await SkillEditor.show(context, state, skill: skill);
                    case 'export':
                      final raw = state.automation.exportSkillJson(skill.id);
                      if (raw == null) return;
                      await Clipboard.setData(ClipboardData(text: raw));
                      if (context.mounted) {
                        VbToast.show(context, tx('Copied to clipboard.'));
                      }
                    case 'delete':
                      await state.automation.deleteSkill(skill.id);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            skill.description.isEmpty
                ? skill.promptTemplate
                : tx(skill.description),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: VbFont.small,
              height: 1.35,
              color: c.inkSecondary,
            ),
          ),
          if (onRun != null) ...[
            const SizedBox(height: 8),
            VbButton(
              label: skill.scope == SkillScope.workspace
                  ? tx('Generate')
                  : tx('Run on latest meeting'),
              icon: Icons.play_arrow_rounded,
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.xs,
              onPressed: state.isBusy ? null : onRun,
            ),
          ],
        ],
      ),
    );
  }
}

class _RulesTab extends StatelessWidget {
  const _RulesTab({required this.state});

  final AppState state;

  String _describe(AutomationRule rule) {
    final automation = state.automation;
    final parts = <String>[];
    final skill = automation.skillById(rule.skillId);
    if (skill != null) {
      parts.add(
        rule.saveAsNote
            ? txf('Run "{0}" and save it as a document', [tx(skill.name)])
            : txf('Run "{0}"', [tx(skill.name)]),
      );
    }
    final names = [
      for (final id in rule.destinationIds)
        ?automation.destinations.where((d) => d.id == id).firstOrNull?.name,
    ];
    if (names.isNotEmpty) {
      parts.add(txf('send the notes to {0}', [names.join(', ')]));
    }
    return parts.isEmpty ? tx('Does nothing yet') : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final rules = state.automation.rules;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        Text(
          tx(
            'After each meeting ends, VoxBar writes the summary and tasks, then runs these rules.',
          ),
          style: TextStyle(fontSize: VbFont.label, color: c.inkSecondary),
        ),
        const SizedBox(height: 12),
        if (rules.isEmpty)
          VbEmptyState(
            icon: Icons.bolt_outlined,
            title: tx('No automations yet'),
            subtitle: tx(
              'For example: draft a follow-up email after every meeting, or save the notes to your Obsidian vault.',
            ),
            action: DeviceKind.isPhone
                ? null
                : VbButton(
                    label: tx('New rule'),
                    icon: Icons.add_rounded,
                    size: VbButtonSize.sm,
                    onPressed: () => RuleEditor.show(context, state),
                  ),
          )
        else
          for (final rule in rules)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: VbCard(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      size: 20,
                      color: rule.enabled ? c.olive : c.inkMuted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tx(rule.name),
                            style: TextStyle(
                              fontSize: VbFont.reading,
                              fontWeight: FontWeight.w600,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _describe(rule),
                            style: TextStyle(
                              fontSize: VbFont.small,
                              color: c.inkSecondary,
                            ),
                          ),
                          if (rule.lastRunAt != null)
                            Text(
                              txf('Ran {0} times · last: {1}', [
                                rule.runCount,
                                rule.lastStatus.isEmpty
                                    ? tx('done')
                                    : rule.lastStatus,
                              ]),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: VbFont.caption,
                                color: c.inkMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    VbSwitch(
                      value: rule.enabled,
                      onChanged: (v) =>
                          state.automation.saveRule(rule.copyWith(enabled: v)),
                    ),
                    VbMenuButton<String>(
                      icon: Icons.more_horiz_rounded,
                      tooltip: tx('More'),
                      items: [
                        if (DeviceKind.isComputer)
                          VbMenuItem(
                            value: 'edit',
                            label: tx('Edit'),
                            icon: Icons.edit_outlined,
                          ),
                        if (state.meetings.completedSessions.isNotEmpty)
                          VbMenuItem(
                            value: 'run',
                            label: tx('Run on latest meeting'),
                            icon: Icons.play_arrow_rounded,
                          ),
                        if (DeviceKind.isComputer)
                          VbMenuItem(
                            value: 'delete',
                            label: tx('Delete'),
                            icon: Icons.delete_outline,
                            destructive: true,
                            dividerBefore: true,
                          ),
                      ],
                      onSelected: (action) async {
                        switch (action) {
                          case 'edit':
                            await RuleEditor.show(context, state, rule: rule);
                          case 'run':
                            await state.automation.runRule(
                              rule,
                              state.meetings.completedSessions.first.id,
                            );
                          case 'delete':
                            await state.automation.deleteRule(rule.id);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// Creates or edits an automation rule: a meeting skill to run, and where to
/// send the notes.
class RuleEditor extends StatefulWidget {
  const RuleEditor({super.key, required this.state, this.rule});

  final AppState state;
  final AutomationRule? rule;

  static Future<void> show(
    BuildContext context,
    AppState state, {
    AutomationRule? rule,
  }) => VbModal.show<void>(
    context,
    maxWidth: 540,
    builder: (_) => RuleEditor(state: state, rule: rule),
  );

  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  late final _name = TextEditingController(text: widget.rule?.name ?? '');
  late String _skillId = widget.rule?.skillId ?? '';
  late bool _saveAsNote = widget.rule?.saveAsNote ?? true;
  late final Set<String> _destinations = {...?widget.rule?.destinationIds};
  late bool _anonymize = widget.rule?.anonymize ?? false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final automation = widget.state.automation;
    final skill = automation.skillById(_skillId);
    final name = _name.text.trim().isNotEmpty
        ? _name.text.trim()
        : skill != null
        ? tx(skill.name)
        : tx('Send meeting notes');
    final rule = widget.rule;
    if (rule == null) {
      await automation.createRule(
        name: name,
        skillId: _skillId.isEmpty ? null : _skillId,
        saveAsNote: _saveAsNote,
        destinationIds: _destinations.toList(),
        anonymize: _anonymize,
      );
    } else {
      await automation.saveRule(
        rule.copyWith(
          name: name,
          skillId: _skillId.isEmpty ? null : _skillId,
          clearSkill: _skillId.isEmpty,
          saveAsNote: _saveAsNote,
          destinationIds: _destinations.toList(),
          anonymize: _anonymize,
        ),
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final automation = widget.state.automation;
    final label = TextStyle(
      fontSize: VbFont.label,
      fontWeight: FontWeight.w600,
      color: c.ink,
    );
    return ListenableBuilder(
      listenable: automation,
      builder: (context, _) => VbModalFrame(
        title: widget.rule == null ? tx('New rule') : tx('Edit rule'),
        subtitle: tx('Runs after each meeting ends.'),
        icon: Icons.bolt_outlined,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VbInput(controller: _name, label: tx('Name')),
            const SizedBox(height: 14),
            Text(tx('1. Run a skill'), style: label),
            const SizedBox(height: 6),
            VbSelect<String>(
              value: _skillId,
              fullWidth: true,
              options: [
                VbSelectOption(value: '', label: tx('No skill')),
                for (final s in automation.skillsFor(SkillScope.meeting))
                  VbSelectOption(
                    value: s.id,
                    label: tx(s.name),
                    subtitle: tx(s.description),
                  ),
              ],
              onChanged: (v) => setState(() => _skillId = v),
            ),
            if (_skillId.isNotEmpty)
              VbSwitchTile(
                title: tx('Save the result as a document'),
                value: _saveAsNote,
                onChanged: (v) => setState(() => _saveAsNote = v),
              ),
            const SizedBox(height: 14),
            Text(tx('2. Send the meeting notes to'), style: label),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final d in automation.destinations)
                  VbChip(
                    label: d.name,
                    icon: destinationIcon(d.kind),
                    selected: _destinations.contains(d.id),
                    onTap: () => setState(() {
                      if (!_destinations.remove(d.id)) _destinations.add(d.id);
                    }),
                  ),
                VbChip(
                  label: tx('Add destination'),
                  icon: Icons.add_rounded,
                  onTap: () async {
                    final added = await DestinationEditor.show(
                      context,
                      widget.state,
                    );
                    if (added != null) {
                      setState(() => _destinations.add(added.id));
                    }
                  },
                ),
              ],
            ),
            if (_destinations.isNotEmpty)
              VbSwitchTile(
                title: tx('Hide people and company names'),
                value: _anonymize,
                onChanged: (v) => setState(() => _anonymize = v),
              ),
          ],
        ),
        actions: [
          VbButton(
            label: tx('Cancel'),
            variant: VbButtonVariant.ghost,
            onPressed: () => Navigator.of(context).pop(),
          ),
          VbButton(
            label: tx('Save'),
            variant: VbButtonVariant.primary,
            onPressed: _skillId.isEmpty && _destinations.isEmpty ? null : _save,
          ),
        ],
      ),
    );
  }
}

class _TemplatesTab extends StatelessWidget {
  const _TemplatesTab({required this.state});

  final AppState state;

  Widget _card(
    BuildContext context, {
    required String name,
    required String detail,
    CustomTemplate? custom,
  }) {
    final c = context.vox;
    return VbCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx(name),
                  style: TextStyle(
                    fontSize: VbFont.reading,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: VbFont.small,
                    color: c.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (custom != null)
            VbMenuButton<String>(
              icon: Icons.more_horiz_rounded,
              tooltip: tx('More'),
              items: [
                VbMenuItem(
                  value: 'export',
                  label: tx('Copy as JSON'),
                  icon: Icons.copy_outlined,
                ),
                if (DeviceKind.isComputer)
                  VbMenuItem(
                    value: 'delete',
                    label: tx('Delete'),
                    icon: Icons.delete_outline,
                    destructive: true,
                    dividerBefore: true,
                  ),
              ],
              onSelected: (action) async {
                if (action == 'delete') {
                  await state.meetings.deleteCustomTemplate(custom.id);
                  return;
                }
                final raw = state.meetings.exportCustomTemplateJson(custom.id);
                if (raw == null) return;
                await Clipboard.setData(ClipboardData(text: raw));
                if (context.mounted) {
                  VbToast.show(context, tx('Copied to clipboard.'));
                }
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final meetings = state.meetings;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: [
        _Section(
          title: tx('Meeting notes'),
          subtitle: tx('The sections AI writes for a meeting.'),
          children: [
            for (final t in AppCatalogs.sessionTemplates)
              _card(
                context,
                name: t.name,
                detail: t.sections.map(tx).join(' · '),
              ),
            for (final t in meetings.customSessionTemplates)
              _card(
                context,
                name: t.name,
                detail: t.sections.join(' · '),
                custom: t,
              ),
          ],
        ),
        _Section(
          title: tx('Documents'),
          subtitle: tx('A starting layout for a new document.'),
          children: [
            for (final name in AppCatalogs.noteTemplates.skip(1))
              _card(context, name: name, detail: tx('Built-in')),
            for (final t in meetings.customNoteTemplates)
              _card(
                context,
                name: t.name,
                detail: t.bodyTemplate.replaceAll('\n', ' '),
                custom: t,
              ),
          ],
        ),
        if (DeviceKind.isComputer)
          Align(
            alignment: Alignment.centerLeft,
            child: VbButton(
              label: tx('Import template'),
              icon: Icons.file_upload_outlined,
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              onPressed: () async {
                final raw = await _askForJson(context, tx('Import template'));
                if (raw != null) await meetings.importCustomTemplateJson(raw);
              },
            ),
          ),
      ],
    );
  }
}

/// Creates a meeting-notes template (sections) or a document template
/// (starting Markdown).
class TemplateEditor extends StatefulWidget {
  const TemplateEditor({super.key, required this.state, this.document = false});

  final AppState state;
  final bool document;

  static Future<void> show(
    BuildContext context,
    AppState state, {
    bool document = false,
  }) => VbModal.show<void>(
    context,
    maxWidth: 520,
    builder: (_) => TemplateEditor(state: state, document: document),
  );

  @override
  State<TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<TemplateEditor> {
  late bool _document = widget.document;
  final _name = TextEditingController();
  final _sections = TextEditingController(
    text: tx('Summary, Decisions, Risks, Next steps'),
  );
  final _body = TextEditingController(
    text: '## Summary\n-\n\n## Action items\n- [ ] ',
  );
  final _hint = TextEditingController();

  @override
  void dispose() {
    for (final c in [_name, _sections, _body, _hint]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return;
    await widget.state.meetings.saveCustomTemplate(
      kind: _document ? 'note' : 'session',
      name: _name.text.trim(),
      sections: _document
          ? const []
          : _sections.text
                .split(RegExp(r'[,，]'))
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList(),
      bodyTemplate: _document ? _body.text : '',
      promptHint: _document ? '' : _hint.text.trim(),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return VbModalFrame(
      title: tx('New template'),
      icon: Icons.description_outlined,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VbSegmentedControl<bool>(
            value: _document,
            expand: true,
            compact: true,
            options: [
              VbSegmentOption(value: false, label: tx('Meeting notes')),
              VbSegmentOption(value: true, label: tx('Document')),
            ],
            onChanged: (v) => setState(() => _document = v),
          ),
          const SizedBox(height: 12),
          VbInput(controller: _name, label: tx('Name'), autofocus: true),
          const SizedBox(height: 12),
          if (_document)
            VbInput(
              controller: _body,
              label: tx('Starting Markdown'),
              minLines: 4,
              maxLines: 8,
            )
          else ...[
            VbInput(
              controller: _sections,
              label: tx('Sections (comma-separated)'),
            ),
            const SizedBox(height: 12),
            VbInput(
              controller: _hint,
              label: tx('Guidance for AI (optional)'),
              minLines: 2,
              maxLines: 4,
            ),
          ],
        ],
      ),
      actions: [
        VbButton(
          label: tx('Cancel'),
          variant: VbButtonVariant.ghost,
          onPressed: () => Navigator.of(context).pop(),
        ),
        VbButton(
          label: tx('Save'),
          variant: VbButtonVariant.primary,
          onPressed: _save,
        ),
      ],
    );
  }
}

/// Asks for pasted JSON; null when cancelled.
Future<String?> _askForJson(BuildContext context, String title) async {
  final ctrl = TextEditingController();
  try {
    return await VbModal.show<String>(
      context,
      maxWidth: 520,
      builder: (ctx) => VbModalFrame(
        title: title,
        icon: Icons.file_upload_outlined,
        body: VbInput(
          controller: ctrl,
          minLines: 6,
          maxLines: 12,
          hint: tx('Paste the copied JSON here'),
          autofocus: true,
        ),
        actions: [
          VbButton(
            label: tx('Cancel'),
            variant: VbButtonVariant.ghost,
            onPressed: () => Navigator.pop(ctx),
          ),
          VbButton(
            label: tx('Import'),
            variant: VbButtonVariant.primary,
            onPressed: () => Navigator.pop(
              ctx,
              ctrl.text.trim().isEmpty ? null : ctrl.text.trim(),
            ),
          ),
        ],
      ),
    );
  } finally {
    ctrl.dispose();
  }
}
