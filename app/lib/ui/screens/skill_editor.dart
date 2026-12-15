import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

/// What each skill scope works on, for pickers and section headers.
String skillScopeLabel(SkillScope scope) => switch (scope) {
  SkillScope.text => tx('Rewrite text'),
  SkillScope.meeting => tx('One meeting'),
  SkillScope.workspace => tx('Across meetings'),
};

String skillScopeHint(SkillScope scope) => switch (scope) {
  SkillScope.text => tx(
    'Runs on a document, a selection or a dictation and replaces it.',
  ),
  SkillScope.meeting => tx(
    "Runs on a meeting's notes and transcript; the result is saved as a document.",
  ),
  SkillScope.workspace => tx(
    'Writes a brief from recent meetings, tasks and the calendar.',
  ),
};

/// Creates or edits one of your skills: a name, what it works on, and the
/// instruction.
class SkillEditor extends StatefulWidget {
  const SkillEditor({super.key, required this.state, this.skill, this.scope});

  final AppState state;
  final SkillDefinition? skill;
  final SkillScope? scope;

  /// Returns the saved skill, or null when cancelled.
  static Future<SkillDefinition?> show(
    BuildContext context,
    AppState state, {
    SkillDefinition? skill,
    SkillScope? scope,
  }) => VbModal.show<SkillDefinition>(
    context,
    maxWidth: 540,
    builder: (_) => SkillEditor(state: state, skill: skill, scope: scope),
  );

  @override
  State<SkillEditor> createState() => _SkillEditorState();
}

class _SkillEditorState extends State<SkillEditor> {
  late final _name = TextEditingController(text: widget.skill?.name ?? '');
  late final _description = TextEditingController(
    text: widget.skill?.description ?? '',
  );
  late final _prompt = TextEditingController(
    text: widget.skill?.promptTemplate ?? '',
  );
  late SkillScope _scope =
      widget.skill?.scope ?? widget.scope ?? SkillScope.meeting;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || _prompt.text.trim().isEmpty) return;
    final saved = await widget.state.automation.saveSkill(
      id: widget.skill?.id,
      name: _name.text,
      description: _description.text,
      promptTemplate: _prompt.text,
      scope: _scope,
    );
    if (mounted) Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    return VbModalFrame(
      title: widget.skill == null ? tx('New skill') : tx('Edit skill'),
      icon: Icons.auto_awesome_outlined,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VbInput(
            controller: _name,
            label: tx('Name'),
            hint: tx('e.g. Board update'),
          ),
          const SizedBox(height: 12),
          Text(
            tx('Works on'),
            style: const TextStyle(
              fontSize: VbFont.label,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          VbSegmentedControl<SkillScope>(
            value: _scope,
            expand: true,
            compact: true,
            options: [
              for (final scope in SkillScope.values)
                VbSegmentOption(value: scope, label: skillScopeLabel(scope)),
            ],
            onChanged: (v) => setState(() => _scope = v),
          ),
          const SizedBox(height: 6),
          Text(
            skillScopeHint(_scope),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          VbInput(
            controller: _prompt,
            label: tx('Instruction'),
            minLines: 3,
            maxLines: 7,
            hint: tx(
              'e.g. Turn this into three bullet points for leadership: impact, decision, next step.',
            ),
          ),
          const SizedBox(height: 12),
          VbInput(
            controller: _description,
            label: tx('Description (optional)'),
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
          onPressed: _save,
        ),
      ],
    );
  }
}
