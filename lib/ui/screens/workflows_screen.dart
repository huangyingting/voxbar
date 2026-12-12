import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

class WorkflowsScreen extends StatefulWidget {
  const WorkflowsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<WorkflowsScreen> createState() => _WorkflowsScreenState();
}

class _WorkflowsScreenState extends State<WorkflowsScreen> {
  int _tabIndex = 0;

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);

    return Column(
      children: [
        VbPageHeader(
          title: strings.workflowsTitle,
          subtitle: tx(
            'Automate post-session pipelines, manage session templates, run reusable AI skills, and generate daily/weekly briefs locally.',
          ),
          icon: Icons.auto_awesome_mosaic_outlined,
          actions: [
            VbButton(
              label: tx('New Session Template'),
              icon: Icons.description_outlined,
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: () => _showNewSessionTemplateDialog(context),
            ),
            VbButton(
              label: tx('New Skill'),
              icon: Icons.add_rounded,
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: () => _showNewSkillDialog(context),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: VbSegmentedControl<int>(
                value: _tabIndex,
                onChanged: (v) => setState(() => _tabIndex = v),
                options: [
                  VbSegmentOption(
                    value: 0,
                    label:
                        '${tx('Brief Presets')} (${AppCatalogs.briefPresets.length + state.automation.customBriefPresets.length})',
                    icon: Icons.auto_awesome_mosaic_outlined,
                  ),
                  VbSegmentOption(
                    value: 1,
                    label:
                        '${tx('Session Templates')} (${state.meetings.customSessionTemplates.length})',
                    icon: Icons.description_outlined,
                  ),
                  VbSegmentOption(
                    value: 2,
                    label:
                        '${tx('Skills')} (${state.automation.skills.length})',
                    icon: Icons.psychology_alt_outlined,
                  ),
                  VbSegmentOption(
                    value: 3,
                    label:
                        '${tx('Workflows')} (${state.automation.workflows.length})',
                    icon: Icons.account_tree_outlined,
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: switch (_tabIndex) {
            0 => _buildBriefsTab(context, c),
            1 => _buildSessionTemplatesTab(context, c),
            2 => _buildSkillsTab(context, c),
            _ => _buildWorkflowsTab(context, c),
          },
        ),
      ],
    );
  }

  Widget _buildBriefsTab(BuildContext context, VoxbarColors c) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        VbResponsiveGrid(
          minItemWidth: 280,
          spacing: 12,
          runSpacing: 12,
          children: AppCatalogs.briefPresets.map((preset) {
            return VbCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_mosaic_outlined,
                        color: c.accent,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tx(preset.name),
                          style: Theme.of(context).textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tx(preset.description),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      VbButton(
                        label: tx('Generate'),
                        variant: VbButtonVariant.primary,
                        size: VbButtonSize.sm,
                        onPressed: state.isBusy
                            ? null
                            : () => state.automation.generateWorkspaceBrief(
                                preset.id,
                              ),
                      ),
                      VbButton(
                        label: tx('Save to Note'),
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.sm,
                        onPressed: state.isBusy
                            ? null
                            : () => state.automation.generateWorkspaceBrief(
                                preset.id,
                                saveAsNote: true,
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }).toList(),
        ),
        if (state.automation.customBriefPresets.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            tx('Custom Brief Presets'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          VbResponsiveGrid(
            minItemWidth: 280,
            spacing: 12,
            runSpacing: 12,
            children: state.automation.customBriefPresets.map((preset) {
              return VbCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tx(preset.name),
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        VbIconButton(
                          icon: Icons.delete_outline,
                          tooltip: tx('Delete preset'),
                          size: 30,
                          iconSize: 16,
                          onPressed: () => state.automation
                              .deleteCustomBriefPreset(preset.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      preset.description.isNotEmpty
                          ? tx(preset.description)
                          : preset.promptTemplate,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    VbButton(
                      label: tx('Run & Save'),
                      variant: VbButtonVariant.primary,
                      size: VbButtonSize.sm,
                      onPressed: state.isBusy
                          ? null
                          : () => state.automation.generateAndSaveBrief(
                              presetId: preset.id,
                              title: tx(preset.name),
                              scope: preset.scope,
                            ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
        if (state.automation.lastBriefMarkdown != null) ...[
          const SizedBox(height: 20),
          VbCard(
            title: tx('Generated Brief'),
            leadingIcon: Icons.article_outlined,
            trailing: VbIconButton(
              icon: Icons.copy_outlined,
              tooltip: tx('Copy brief markdown'),
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: state.automation.lastBriefMarkdown!),
                );
                if (context.mounted) {
                  VbToast.show(
                    context,
                    tx('Copied brief to clipboard.'),
                    tone: VbTone.success,
                  );
                }
              },
            ),
            child: SelectableText(state.automation.lastBriefMarkdown!),
          ),
        ],
      ],
    );
  }

  Widget _buildSessionTemplatesTab(BuildContext context, VoxbarColors c) {
    final templates = state.meetings.customSessionTemplates;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              tx('Custom Session Summary Templates'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                VbButton(
                  label: tx('Import JSON'),
                  icon: Icons.file_upload_outlined,
                  variant: VbButtonVariant.secondary,
                  size: VbButtonSize.sm,
                  onPressed: () => _showImportJsonDialog(
                    context,
                    title: tx('Import Custom Template JSON'),
                    onImport: (raw) =>
                        state.meetings.importCustomTemplateJson(raw),
                  ),
                ),
                VbButton(
                  label: tx('New Template'),
                  icon: Icons.add_rounded,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
                  onPressed: () => _showNewSessionTemplateDialog(context),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (templates.isEmpty)
          VbEmptyState(
            icon: Icons.description_outlined,
            title: tx('No custom session templates yet'),
            subtitle: tx(
              'Define reusable sections and prompt hints for meeting summaries.',
            ),
            action: VbButton(
              label: tx('New Template'),
              icon: Icons.add_rounded,
              size: VbButtonSize.sm,
              onPressed: () => _showNewSessionTemplateDialog(context),
            ),
          )
        else
          ...templates.map(
            (tpl) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: VbCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.description_outlined,
                        color: c.accent,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tx(tpl.name),
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            txf('{0}Sections: {1}', [
                              tpl.description.isNotEmpty
                                  ? "${tx(tpl.description)} · "
                                  : "",
                              tpl.sections.join(", "),
                            ]),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    VbIconButton(
                      icon: Icons.file_download_outlined,
                      tooltip: tx('Export template JSON'),
                      size: 32,
                      iconSize: 17,
                      onPressed: () async {
                        final raw = state.meetings.exportCustomTemplateJson(
                          tpl.id,
                        );
                        if (raw == null) return;
                        await Clipboard.setData(ClipboardData(text: raw));
                        if (context.mounted) {
                          VbToast.show(
                            context,
                            txf('Copied template "{0}" JSON to clipboard.', [
                              tx(tpl.name),
                            ]),
                            tone: VbTone.success,
                          );
                        }
                      },
                    ),
                    const SizedBox(width: 4),
                    VbIconButton(
                      icon: Icons.delete_outline,
                      tooltip: tx('Delete template'),
                      size: 32,
                      iconSize: 17,
                      onPressed: () =>
                          state.meetings.deleteCustomTemplate(tpl.id),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showNewSessionTemplateDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final sectionsCtrl = TextEditingController(
      text: tx('Executive Summary, Key Decisions, Risks, Next Steps'),
    );
    final promptCtrl = TextEditingController();
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => VbModalFrame(
          title: tx('New Custom Session Template'),
          subtitle: tx(
            'Define sections and AI prompt guidance for meeting summaries.',
          ),
          icon: Icons.description_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: nameCtrl,
                label: tx('Template name'),
                hint: tx('e.g. Executive Sync'),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: descCtrl,
                label: tx('Description'),
                hint: tx('Short description of when to use this template'),
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: sectionsCtrl,
                label: tx('Sections (comma-separated)'),
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: promptCtrl,
                label: tx('AI prompt hint'),
                minLines: 2,
                maxLines: 4,
              ),
            ],
          ),
          actions: [
            VbButton(
              label: tx('Cancel'),
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.pop(ctx),
            ),
            VbButton(
              label: tx('Save Template'),
              variant: VbButtonVariant.primary,
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await state.meetings.saveCustomTemplate(
                  kind: 'session',
                  name: nameCtrl.text.trim(),
                  description: descCtrl.text.trim(),
                  sections: sectionsCtrl.text
                      .split(',')
                      .map((e) => e.trim())
                      .where((e) => e.isNotEmpty)
                      .toList(),
                  promptHint: promptCtrl.text.trim(),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ],
        ),
      );
    } finally {
      nameCtrl.dispose();
      descCtrl.dispose();
      sectionsCtrl.dispose();
      promptCtrl.dispose();
    }
  }

  Widget _buildSkillsTab(BuildContext context, VoxbarColors c) {
    final latestSession = state.meetings.completedSessions.isNotEmpty
        ? state.meetings.completedSessions.first
        : null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              tx('Reusable AI Skills'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            VbButton(
              label: tx('Import JSON'),
              icon: Icons.file_upload_outlined,
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: state.isBusy
                  ? null
                  : () => _showImportJsonDialog(
                      context,
                      title: tx('Import Skill JSON'),
                      onImport: (raw) => state.automation.importSkillJson(raw),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.automation.skills.isEmpty)
          VbEmptyState(
            icon: Icons.psychology_alt_outlined,
            title: tx('No AI skills configured yet'),
            subtitle: tx('Create a custom skill or import one from JSON.'),
            action: VbButton(
              label: tx('New Skill'),
              icon: Icons.add_rounded,
              size: VbButtonSize.sm,
              onPressed: () => _showNewSkillDialog(context),
            ),
          ),
        ...state.automation.skills.map(
          (skill) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: VbCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.psychology_alt_outlined,
                            color: c.accent,
                            size: 19,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            tx(skill.name),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ),
                      VbChip(label: skill.category, compact: true),
                      VbButton(
                        label: tx('Run on Latest Session'),
                        icon: Icons.play_arrow_rounded,
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.xs,
                        onPressed: latestSession == null || state.isBusy
                            ? null
                            : () => state.automation.runSkillOnSession(
                                skill.id,
                                latestSession.id,
                              ),
                      ),
                      VbIconButton(
                        icon: Icons.file_download_outlined,
                        tooltip: tx('Export skill JSON'),
                        size: 30,
                        iconSize: 16,
                        onPressed: () async {
                          final raw = state.automation.exportSkillJson(
                            skill.id,
                          );
                          if (raw == null) return;
                          await Clipboard.setData(ClipboardData(text: raw));
                          if (context.mounted) {
                            VbToast.show(
                              context,
                              txf('Copied skill "{0}" JSON to clipboard.', [
                                tx(skill.name),
                              ]),
                              tone: VbTone.success,
                            );
                          }
                        },
                      ),
                      if (!skill.isBuiltIn)
                        VbIconButton(
                          icon: Icons.delete_outline,
                          tooltip: tx('Delete skill'),
                          size: 30,
                          iconSize: 16,
                          onPressed: state.isBusy
                              ? null
                              : () => state.automation.deleteSkill(skill.id),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tx(skill.description),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    skill.promptTemplate,
                    style: VoxbarTypography.mono(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w400,
                      color: c.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (state.automation.lastSkillOutput != null) ...[
          const SizedBox(height: 12),
          VbCard(
            title:
                '${tx('Skill Output')} · ${state.automation.lastSkillName ?? ""}',
            leadingIcon: Icons.auto_awesome_outlined,
            trailing: VbIconButton(
              icon: Icons.copy_outlined,
              tooltip: tx('Copy skill output'),
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: state.automation.lastSkillOutput!),
                );
                if (context.mounted) {
                  VbToast.show(
                    context,
                    tx('Copied skill output to clipboard.'),
                    tone: VbTone.success,
                  );
                }
              },
            ),
            child: SelectableText(state.automation.lastSkillOutput!),
          ),
        ],
      ],
    );
  }

  Widget _buildWorkflowsTab(BuildContext context, VoxbarColors c) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: VbButton(
            label: tx('New Workflow Rule'),
            icon: Icons.add_rounded,
            variant: VbButtonVariant.secondary,
            size: VbButtonSize.sm,
            onPressed: state.isBusy
                ? null
                : () => _showNewWorkflowDialog(context),
          ),
        ),
        const SizedBox(height: 12),
        if (state.automation.workflows.isEmpty)
          VbEmptyState(
            icon: Icons.account_tree_outlined,
            title: tx('No workflow rules yet'),
            subtitle: tx(
              'Automate post-session skills and note creation when recordings finish.',
            ),
            action: VbButton(
              label: tx('New Workflow Rule'),
              icon: Icons.add_rounded,
              size: VbButtonSize.sm,
              onPressed: state.isBusy
                  ? null
                  : () => _showNewWorkflowDialog(context),
            ),
          ),
        ...state.automation.workflows.map(
          (wf) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: VbCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.account_tree_outlined,
                    color: wf.enabled ? c.accent : c.inkMuted,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx(wf.name),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          txf('Trigger: {0} · Runs: {1}{2}', [
                            tx(wf.trigger.label),
                            wf.runCount,
                            wf.autoSaveNote ? tx(" · Auto-save Note") : "",
                          ]),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  VbSwitch(
                    value: wf.enabled,
                    onChanged: state.isBusy
                        ? null
                        : (_) => state.automation.toggleWorkflowEnabled(wf.id),
                  ),
                  const SizedBox(width: 6),
                  VbIconButton(
                    icon: Icons.delete_outline,
                    tooltip: tx('Delete workflow'),
                    size: 32,
                    iconSize: 17,
                    onPressed: state.isBusy
                        ? null
                        : () => state.automation.deleteWorkflow(wf.id),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showNewSkillDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final promptCtrl = TextEditingController();

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => VbModalFrame(
          title: tx('Create AI Skill'),
          subtitle: tx(
            'Define a reusable AI prompt skill to run on meeting sessions.',
          ),
          icon: Icons.psychology_alt_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: nameCtrl,
                label: tx('Skill name'),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              VbInput(controller: descCtrl, label: tx('Description')),
              const SizedBox(height: 12),
              VbInput(
                controller: promptCtrl,
                label: tx('Prompt instructions'),
                minLines: 3,
                maxLines: 5,
              ),
            ],
          ),
          actions: [
            VbButton(
              label: tx('Cancel'),
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.pop(ctx),
            ),
            VbButton(
              label: tx('Save'),
              variant: VbButtonVariant.primary,
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty ||
                    promptCtrl.text.trim().isEmpty) {
                  return;
                }
                await state.automation.saveSkill(
                  name: nameCtrl.text.trim(),
                  description: descCtrl.text.trim(),
                  promptTemplate: promptCtrl.text.trim(),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ],
        ),
      );
    } finally {
      nameCtrl.dispose();
      descCtrl.dispose();
      promptCtrl.dispose();
    }
  }

  Future<void> _showNewWorkflowDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    var trigger = WorkflowTrigger.sessionStopped;
    String? skillId = state.automation.skills.isNotEmpty
        ? state.automation.skills.first.id
        : null;
    var autoNote = true;

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => VbModalFrame(
            title: tx('New Workflow Rule'),
            subtitle: tx(
              'Trigger automated AI skills after sessions complete.',
            ),
            icon: Icons.account_tree_outlined,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbInput(
                  controller: nameCtrl,
                  label: tx('Rule name'),
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                Text(tx('Trigger'), style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 6),
                VbSelect<WorkflowTrigger>(
                  value: trigger,
                  fullWidth: true,
                  title: tx('Select Trigger'),
                  options: WorkflowTrigger.values
                      .map((t) => VbSelectOption(value: t, label: tx(t.label)))
                      .toList(),
                  onChanged: (v) => setModal(() => trigger = v),
                ),
                if (state.automation.skills.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    tx('Run Skill'),
                    style: Theme.of(ctx).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  VbSelect<String>(
                    value: skillId,
                    fullWidth: true,
                    title: tx('Select Skill'),
                    options: state.automation.skills
                        .map((s) => VbSelectOption(value: s.id, label: s.name))
                        .toList(),
                    onChanged: (v) => setModal(() => skillId = v),
                  ),
                ],
                const SizedBox(height: 12),
                VbSwitchTile(
                  title: tx('Auto-save output as Note'),
                  value: autoNote,
                  onChanged: (v) => setModal(() => autoNote = v),
                ),
              ],
            ),
            actions: [
              VbButton(
                label: tx('Cancel'),
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.pop(ctx),
              ),
              VbButton(
                label: tx('Create'),
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty) return;
                  await state.automation.saveWorkflow(
                    name: nameCtrl.text.trim(),
                    trigger: trigger,
                    skillId: skillId,
                    autoSaveNote: autoNote,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
    }
  }

  Future<void> _showImportJsonDialog(
    BuildContext context, {
    required String title,
    required Future<Object?> Function(String raw) onImport,
  }) async {
    final ctrl = TextEditingController();
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 520,
        builder: (ctx) => VbModalFrame(
          title: title,
          icon: Icons.file_upload_outlined,
          body: VbInput(
            controller: ctrl,
            minLines: 6,
            maxLines: 12,
            hint: tx('Paste exported JSON payload here...'),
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
              onPressed: () async {
                final raw = ctrl.text.trim();
                if (raw.isEmpty) return;
                try {
                  final imported = await onImport(raw);
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    if (imported == null && context.mounted) {
                      VbToast.show(
                        context,
                        tx('Import failed: JSON payload could not be parsed.'),
                        tone: VbTone.danger,
                      );
                    }
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    VbToast.show(
                      ctx,
                      '${tx('Import failed:')} $e',
                      tone: VbTone.danger,
                    );
                  }
                }
              },
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }
}
