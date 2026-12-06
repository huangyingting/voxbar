import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class WorkflowsScreen extends StatelessWidget {
  const WorkflowsScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);

    return DefaultTabController(
      length: 4,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(strings.workflowsTitle,
                          style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 4),
                      Text(
                        'Automate post-session pipelines, manage session templates, run reusable AI skills, and generate daily/weekly briefs locally.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showNewSessionTemplateDialog(context),
                  icon: const Icon(Icons.description_outlined, size: 17),
                  label: const Text('New Session Template'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => _showNewSkillDialog(context),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('New Skill'),
                ),
              ],
            ),
          ),
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(
                text:
                    'Brief Presets (${AppCatalogs.briefPresets.length + state.customBriefPresets.length})',
              ),
              Tab(
                text:
                    'Session Templates (${state.customSessionTemplates.length})',
              ),
              Tab(text: 'Skills (${state.skills.length})'),
              Tab(text: 'Workflows (${state.workflows.length})'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _buildBriefsTab(context, c),
                _buildSessionTemplatesTab(context, c),
                _buildSkillsTab(context, c),
                _buildWorkflowsTab(context, c),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBriefsTab(BuildContext context, VoxbarColors c) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: AppCatalogs.briefPresets.map((preset) {
            return SizedBox(
              width: 300,
              child: Card(
                child: Padding(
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
                            child: Text(preset.name,
                                style: Theme.of(context).textTheme.titleMedium),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(preset.description,
                          style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: state.isBusy
                                ? null
                                : () => state.generateWorkspaceBrief(preset.id),
                            child: const Text('Generate'),
                          ),
                          OutlinedButton(
                            onPressed: state.isBusy
                                ? null
                                : () => state.generateWorkspaceBrief(
                                      preset.id,
                                      saveAsNote: true,
                                    ),
                            child: const Text('Save to Note'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        if (state.customBriefPresets.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Custom Brief Presets',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: state.customBriefPresets.map((preset) {
              return SizedBox(
                width: 300,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(preset.name,
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.delete_outline, size: 16),
                              onPressed: () =>
                                  state.deleteCustomBriefPreset(preset.id),
                            ),
                          ],
                        ),
                        Text(preset.promptTemplate,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 10),
                        FilledButton(
                          onPressed: state.isBusy
                              ? null
                              : () => state.generateAndSaveBrief(
                                    presetId: preset.id,
                                    title: preset.name,
                                    scope: preset.scope,
                                  ),
                          child: const Text('Run & Save'),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
        if (state.lastBriefMarkdown != null) ...[
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('Generated Brief',
                          style: Theme.of(context).textTheme.titleMedium),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Copy brief markdown',
                        icon: const Icon(Icons.copy_outlined, size: 18),
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: state.lastBriefMarkdown!),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Copied brief to clipboard.'),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SelectableText(state.lastBriefMarkdown!),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSessionTemplatesTab(BuildContext context, VoxbarColors c) {
    final templates = state.customSessionTemplates;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Text('Custom Session Summary Templates',
                style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () => _showImportJsonDialog(
                context,
                title: 'Import Custom Template JSON',
                onImport: (raw) => state.importCustomTemplateJson(raw),
              ),
              icon: const Icon(Icons.file_upload_outlined, size: 17),
              label: const Text('Import JSON'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () => _showNewSessionTemplateDialog(context),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('New Template'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (templates.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No custom session templates yet. Define reusable sections and prompt hints for meeting summaries.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          ...templates.map(
            (tpl) => Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: Icon(Icons.description_outlined, color: c.accent),
                title: Text(tpl.name),
                subtitle: Text(
                  '${tpl.description.isNotEmpty ? "${tpl.description} · " : ""}Sections: ${tpl.sections.join(", ")}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Export template JSON',
                      icon: const Icon(Icons.file_download_outlined, size: 18),
                      onPressed: () async {
                        final raw = state.exportCustomTemplateJson(tpl.id);
                        if (raw == null) return;
                        await Clipboard.setData(ClipboardData(text: raw));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Copied template "${tpl.name}" JSON to clipboard.'),
                            ),
                          );
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Delete template',
                      icon: const Icon(Icons.delete_outline, size: 18),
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('New Custom Session Template'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Template name'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(labelText: 'Description'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: sectionsCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Sections (comma-separated)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: promptCtrl,
                    minLines: 2,
                    maxLines: 4,
                    decoration:
                        const InputDecoration(labelText: 'AI prompt hint'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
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
              child: const Text('Save Template'),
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
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Text('Reusable AI Skills',
                style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: state.isBusy
                  ? null
                  : () => _showImportJsonDialog(
                        context,
                        title: 'Import Skill JSON',
                        onImport: (raw) => state.importSkillJson(raw),
                      ),
              icon: const Icon(Icons.file_upload_outlined, size: 17),
              label: const Text('Import JSON'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.skills.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No AI skills configured yet. Create a custom skill or import one from JSON.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ...state.skills.map((skill) => Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.psychology_alt_outlined,
                            color: c.accent, size: 19),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(skill.name,
                              style: Theme.of(context).textTheme.titleMedium),
                        ),
                        Chip(label: Text(skill.category)),
                        const SizedBox(width: 8),
                        FilledButton.tonalIcon(
                          onPressed: latestSession == null || state.isBusy
                              ? null
                              : () => state.runSkillOnSession(
                                    skill.id,
                                    latestSession.id,
                                  ),
                          icon: const Icon(Icons.play_arrow_rounded, size: 17),
                          label: const Text('Run on Latest Session'),
                        ),
                        IconButton(
                          tooltip: 'Export skill JSON',
                          onPressed: () async {
                            final raw = state.exportSkillJson(skill.id);
                            if (raw == null) return;
                            await Clipboard.setData(ClipboardData(text: raw));
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      'Copied skill "${skill.name}" JSON to clipboard.'),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.file_download_outlined,
                              size: 18),
                        ),
                        if (!skill.isBuiltIn)
                          IconButton(
                            tooltip: 'Delete skill',
                            onPressed: state.isBusy
                                ? null
                                : () => state.deleteSkill(skill.id),
                            icon: const Icon(Icons.delete_outline, size: 18),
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
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                            'Skill Output · ${state.lastSkillName ?? ""}',
                            style: Theme.of(context).textTheme.titleMedium),
                      ),
                      IconButton(
                        tooltip: 'Copy skill output',
                        icon: const Icon(Icons.copy_outlined, size: 18),
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: state.lastSkillOutput!),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content:
                                    Text('Copied skill output to clipboard.'),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SelectableText(state.lastSkillOutput!),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildWorkflowsTab(BuildContext context, VoxbarColors c) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            onPressed: state.isBusy
                ? null
                : () => _showNewWorkflowDialog(context),
            icon: const Icon(Icons.add_rounded, size: 17),
            label: const Text('New Workflow Rule'),
          ),
        ),
        const SizedBox(height: 12),
        if (state.workflows.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'No workflow rules yet. Automate post-session skills and note creation when recordings finish.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ...state.workflows.map((wf) => Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                leading: Icon(Icons.account_tree_outlined,
                    color: wf.enabled ? c.accent : c.inkMuted),
                title: Text(wf.name),
                subtitle: Text(
                  'Trigger: ${wf.trigger.label} · Runs: ${wf.runCount}${wf.autoSaveNote ? " · Auto-save Note" : ""}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: wf.enabled,
                      onChanged: state.isBusy
                          ? null
                          : (_) => state.toggleWorkflowEnabled(wf.id),
                    ),
                    IconButton(
                      tooltip: 'Delete workflow',
                      onPressed: state.isBusy
                          ? null
                          : () => state.deleteWorkflow(wf.id),
                      icon: const Icon(Icons.delete_outline, size: 18),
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Create AI Skill'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Skill name'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(labelText: 'Description'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: promptCtrl,
                    minLines: 3,
                    maxLines: 5,
                    decoration:
                        const InputDecoration(labelText: 'Prompt instructions'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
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
              child: const Text('Save'),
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModal) => AlertDialog(
            title: const Text('New Workflow Rule'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Rule name'),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<WorkflowTrigger>(
                      initialValue: trigger,
                      decoration: const InputDecoration(labelText: 'Trigger'),
                      items: WorkflowTrigger.values
                          .map((t) => DropdownMenuItem(
                                value: t,
                                child: Text(t.label),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setModal(() => trigger = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    if (state.skills.isNotEmpty)
                      DropdownButtonFormField<String>(
                        initialValue: skillId,
                        decoration:
                            const InputDecoration(labelText: 'Run Skill'),
                        items: state.skills
                            .map((s) => DropdownMenuItem(
                                  value: s.id,
                                  child: Text(s.name),
                                ))
                            .toList(),
                        onChanged: (v) => setModal(() => skillId = v),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Auto-save output as Note'),
                      value: autoNote,
                      onChanged: (v) => setModal(() => autoNote = v),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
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
                child: const Text('Create'),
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: TextField(
              controller: ctrl,
              minLines: 6,
              maxLines: 12,
              decoration: const InputDecoration(
                hintText: 'Paste exported JSON payload here...',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final raw = ctrl.text.trim();
                if (raw.isEmpty) return;
                try {
                  final imported = await onImport(raw);
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    if (imported == null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                              'Import failed: JSON payload could not be parsed.'),
                        ),
                      );
                    }
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text('Import failed: $e')),
                    );
                  }
                }
              },
              child: const Text('Import'),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }
}
