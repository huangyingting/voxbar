import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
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
          subtitle:
              'Automate post-session pipelines, manage session templates, run reusable AI skills, and generate daily/weekly briefs locally.',
          icon: Icons.auto_awesome_mosaic_outlined,
          actions: [
            VbButton(
              label: 'New Session Template',
              icon: Icons.description_outlined,
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: () => _showNewSessionTemplateDialog(context),
            ),
            VbButton(
              label: 'New Skill',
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
                        'Brief Presets (${AppCatalogs.briefPresets.length + state.customBriefPresets.length})',
                    icon: Icons.auto_awesome_mosaic_outlined,
                  ),
                  VbSegmentOption(
                    value: 1,
                    label:
                        'Session Templates (${state.customSessionTemplates.length})',
                    icon: Icons.description_outlined,
                  ),
                  VbSegmentOption(
                    value: 2,
                    label: 'Skills (${state.skills.length})',
                    icon: Icons.psychology_alt_outlined,
                  ),
                  VbSegmentOption(
                    value: 3,
                    label: 'Workflows (${state.workflows.length})',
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
                      Icon(Icons.auto_awesome_mosaic_outlined,
                          color: c.accent, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          preset.name,
                          style: Theme.of(context).textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(preset.description,
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      VbButton(
                        label: 'Generate',
                        variant: VbButtonVariant.primary,
                        size: VbButtonSize.sm,
                        onPressed: state.isBusy
                            ? null
                            : () => state.generateWorkspaceBrief(preset.id),
                      ),
                      VbButton(
                        label: 'Save to Note',
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.sm,
                        onPressed: state.isBusy
                            ? null
                            : () => state.generateWorkspaceBrief(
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
        if (state.customBriefPresets.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('Custom Brief Presets',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          VbResponsiveGrid(
            minItemWidth: 280,
            spacing: 12,
            runSpacing: 12,
            children: state.customBriefPresets.map((preset) {
              return VbCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preset.name,
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        VbIconButton(
                          icon: Icons.delete_outline,
                          tooltip: 'Delete preset',
                          size: 30,
                          iconSize: 16,
                          onPressed: () =>
                              state.deleteCustomBriefPreset(preset.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(preset.promptTemplate,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 10),
                    VbButton(
                      label: 'Run & Save',
                      variant: VbButtonVariant.primary,
                      size: VbButtonSize.sm,
                      onPressed: state.isBusy
                          ? null
                          : () => state.generateAndSaveBrief(
                                presetId: preset.id,
                                title: preset.name,
                                scope: preset.scope,
                              ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
        if (state.lastBriefMarkdown != null) ...[
          const SizedBox(height: 20),
          VbCard(
            title: 'Generated Brief',
            leadingIcon: Icons.article_outlined,
            trailing: VbIconButton(
              icon: Icons.copy_outlined,
              tooltip: 'Copy brief markdown',
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: state.lastBriefMarkdown!),
                );
                if (context.mounted) {
                  VbToast.show(context, 'Copied brief to clipboard.',
                      tone: VbTone.success);
                }
              },
            ),
            child: SelectableText(state.lastBriefMarkdown!),
          ),
        ],
      ],
    );
  }

  Widget _buildSessionTemplatesTab(BuildContext context, VoxbarColors c) {
    final templates = state.customSessionTemplates;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text('Custom Session Summary Templates',
                style: Theme.of(context).textTheme.titleLarge),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                VbButton(
                  label: 'Import JSON',
                  icon: Icons.file_upload_outlined,
                  variant: VbButtonVariant.secondary,
                  size: VbButtonSize.sm,
                  onPressed: () => _showImportJsonDialog(
                    context,
                    title: 'Import Custom Template JSON',
                    onImport: (raw) => state.importCustomTemplateJson(raw),
                  ),
                ),
                VbButton(
                  label: 'New Template',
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
            title: 'No custom session templates yet',
            subtitle:
                'Define reusable sections and prompt hints for meeting summaries.',
            action: VbButton(
              label: 'New Template',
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Icons.description_outlined,
                          color: c.accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tpl.name,
                              style: Theme.of(context).textTheme.titleSmall),
                          const SizedBox(height: 3),
                          Text(
                            '${tpl.description.isNotEmpty ? "${tpl.description} · " : ""}Sections: ${tpl.sections.join(", ")}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    VbIconButton(
                      icon: Icons.file_download_outlined,
                      tooltip: 'Export template JSON',
                      size: 32,
                      iconSize: 17,
                      onPressed: () async {
                        final raw = state.exportCustomTemplateJson(tpl.id);
                        if (raw == null) return;
                        await Clipboard.setData(ClipboardData(text: raw));
                        if (context.mounted) {
                          VbToast.show(
                            context,
                            'Copied template "${tpl.name}" JSON to clipboard.',
                            tone: VbTone.success,
                          );
                        }
                      },
                    ),
                    const SizedBox(width: 4),
                    VbIconButton(
                      icon: Icons.delete_outline,
                      tooltip: 'Delete template',
                      size: 32,
                      iconSize: 17,
                      onPressed: () => state.deleteCustomTemplate(tpl.id),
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
      text: 'Executive Summary, Key Decisions, Risks, Next Steps',
    );
    final promptCtrl = TextEditingController();
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => VbModalFrame(
          title: 'New Custom Session Template',
          subtitle: 'Define sections and AI prompt guidance for meeting summaries.',
          icon: Icons.description_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: nameCtrl,
                label: 'Template name',
                hint: 'e.g. Executive Sync',
                autofocus: true,
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: descCtrl,
                label: 'Description',
                hint: 'Short description of when to use this template',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: sectionsCtrl,
                label: 'Sections (comma-separated)',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: promptCtrl,
                label: 'AI prompt hint',
                minLines: 2,
                maxLines: 4,
              ),
            ],
          ),
          actions: [
            VbButton(
              label: 'Cancel',
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.pop(ctx),
            ),
            VbButton(
              label: 'Save Template',
              variant: VbButtonVariant.primary,
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await state.saveCustomTemplate(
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
    final latestSession =
        state.completedSessions.isNotEmpty ? state.completedSessions.first : null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text('Reusable AI Skills',
                style: Theme.of(context).textTheme.titleLarge),
            VbButton(
              label: 'Import JSON',
              icon: Icons.file_upload_outlined,
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: state.isBusy
                  ? null
                  : () => _showImportJsonDialog(
                        context,
                        title: 'Import Skill JSON',
                        onImport: (raw) => state.importSkillJson(raw),
                      ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.skills.isEmpty)
          VbEmptyState(
            icon: Icons.psychology_alt_outlined,
            title: 'No AI skills configured yet',
            subtitle: 'Create a custom skill or import one from JSON.',
            action: VbButton(
              label: 'New Skill',
              icon: Icons.add_rounded,
              size: VbButtonSize.sm,
              onPressed: () => _showNewSkillDialog(context),
            ),
          ),
        ...state.skills.map((skill) => Padding(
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
                            Icon(Icons.psychology_alt_outlined,
                                color: c.accent, size: 19),
                            const SizedBox(width: 8),
                            Text(skill.name,
                                style: Theme.of(context).textTheme.titleMedium),
                          ],
                        ),
                        VbChip(label: skill.category, compact: true),
                        VbButton(
                          label: 'Run on Latest Session',
                          icon: Icons.play_arrow_rounded,
                          variant: VbButtonVariant.secondary,
                          size: VbButtonSize.xs,
                          onPressed: latestSession == null || state.isBusy
                              ? null
                              : () => state.runSkillOnSession(
                                    skill.id,
                                    latestSession.id,
                                  ),
                        ),
                        VbIconButton(
                          icon: Icons.file_download_outlined,
                          tooltip: 'Export skill JSON',
                          size: 30,
                          iconSize: 16,
                          onPressed: () async {
                            final raw = state.exportSkillJson(skill.id);
                            if (raw == null) return;
                            await Clipboard.setData(ClipboardData(text: raw));
                            if (context.mounted) {
                              VbToast.show(
                                context,
                                'Copied skill "${skill.name}" JSON to clipboard.',
                                tone: VbTone.success,
                              );
                            }
                          },
                        ),
                        if (!skill.isBuiltIn)
                          VbIconButton(
                            icon: Icons.delete_outline,
                            tooltip: 'Delete skill',
                            size: 30,
                            iconSize: 16,
                            onPressed: state.isBusy
                                ? null
                                : () => state.deleteSkill(skill.id),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(skill.description,
                        style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 6),
                    Text(
                      skill.promptTemplate,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(fontFamily: 'monospace'),
                    ),
                  ],
                ),
              ),
            )),
        if (state.lastSkillOutput != null) ...[
          const SizedBox(height: 12),
          VbCard(
            title: 'Skill Output · ${state.lastSkillName ?? ""}',
            leadingIcon: Icons.auto_awesome_outlined,
            trailing: VbIconButton(
              icon: Icons.copy_outlined,
              tooltip: 'Copy skill output',
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: state.lastSkillOutput!),
                );
                if (context.mounted) {
                  VbToast.show(context, 'Copied skill output to clipboard.',
                      tone: VbTone.success);
                }
              },
            ),
            child: SelectableText(state.lastSkillOutput!),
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
            label: 'New Workflow Rule',
            icon: Icons.add_rounded,
            variant: VbButtonVariant.secondary,
            size: VbButtonSize.sm,
            onPressed: state.isBusy
                ? null
                : () => _showNewWorkflowDialog(context),
          ),
        ),
        const SizedBox(height: 12),
        if (state.workflows.isEmpty)
          VbEmptyState(
            icon: Icons.account_tree_outlined,
            title: 'No workflow rules yet',
            subtitle:
                'Automate post-session skills and note creation when recordings finish.',
            action: VbButton(
              label: 'New Workflow Rule',
              icon: Icons.add_rounded,
              size: VbButtonSize.sm,
              onPressed: state.isBusy
                  ? null
                  : () => _showNewWorkflowDialog(context),
            ),
          ),
        ...state.workflows.map((wf) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: VbCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Icon(Icons.account_tree_outlined,
                        color: wf.enabled ? c.accent : c.inkMuted, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(wf.name,
                              style: Theme.of(context).textTheme.titleSmall),
                          const SizedBox(height: 2),
                          Text(
                            'Trigger: ${wf.trigger.label} · Runs: ${wf.runCount}${wf.autoSaveNote ? " · Auto-save Note" : ""}',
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
                          : (_) => state.toggleWorkflowEnabled(wf.id),
                    ),
                    const SizedBox(width: 6),
                    VbIconButton(
                      icon: Icons.delete_outline,
                      tooltip: 'Delete workflow',
                      size: 32,
                      iconSize: 17,
                      onPressed: state.isBusy
                          ? null
                          : () => state.deleteWorkflow(wf.id),
                    ),
                  ],
                ),
              ),
            )),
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
          title: 'Create AI Skill',
          subtitle: 'Define a reusable AI prompt skill to run on meeting sessions.',
          icon: Icons.psychology_alt_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: nameCtrl,
                label: 'Skill name',
                autofocus: true,
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: descCtrl,
                label: 'Description',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: promptCtrl,
                label: 'Prompt instructions',
                minLines: 3,
                maxLines: 5,
              ),
            ],
          ),
          actions: [
            VbButton(
              label: 'Cancel',
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.pop(ctx),
            ),
            VbButton(
              label: 'Save',
              variant: VbButtonVariant.primary,
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty ||
                    promptCtrl.text.trim().isEmpty) {
                  return;
                }
                await state.saveSkill(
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
    String? skillId = state.skills.isNotEmpty ? state.skills.first.id : null;
    var autoNote = true;

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => VbModalFrame(
            title: 'New Workflow Rule',
            subtitle: 'Trigger automated AI skills after sessions complete.',
            icon: Icons.account_tree_outlined,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbInput(
                  controller: nameCtrl,
                  label: 'Rule name',
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                Text('Trigger', style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 6),
                VbSelect<WorkflowTrigger>(
                  value: trigger,
                  fullWidth: true,
                  title: 'Select Trigger',
                  options: WorkflowTrigger.values
                      .map((t) => VbSelectOption(value: t, label: t.label))
                      .toList(),
                  onChanged: (v) => setModal(() => trigger = v),
                ),
                if (state.skills.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Run Skill', style: Theme.of(ctx).textTheme.labelMedium),
                  const SizedBox(height: 6),
                  VbSelect<String>(
                    value: skillId,
                    fullWidth: true,
                    title: 'Select Skill',
                    options: state.skills
                        .map((s) => VbSelectOption(value: s.id, label: s.name))
                        .toList(),
                    onChanged: (v) => setModal(() => skillId = v),
                  ),
                ],
                const SizedBox(height: 12),
                VbSwitchTile(
                  title: 'Auto-save output as Note',
                  value: autoNote,
                  onChanged: (v) => setModal(() => autoNote = v),
                ),
              ],
            ),
            actions: [
              VbButton(
                label: 'Cancel',
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.pop(ctx),
              ),
              VbButton(
                label: 'Create',
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty) return;
                  await state.saveWorkflow(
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
            hint: 'Paste exported JSON payload here...',
            autofocus: true,
          ),
          actions: [
            VbButton(
              label: 'Cancel',
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.pop(ctx),
            ),
            VbButton(
              label: 'Import',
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
                        'Import failed: JSON payload could not be parsed.',
                        tone: VbTone.danger,
                      );
                    }
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    VbToast.show(ctx, 'Import failed: $e',
                        tone: VbTone.danger);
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
