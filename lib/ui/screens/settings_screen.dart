import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/mcp_server_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../widgets/model_setup_sheet.dart';
import '../widgets/vox_design_kit.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _hostCtrl = TextEditingController();
  LocalModelKind? _modelFilter;

  @override
  void dispose() {
    _hostCtrl.dispose();
    super.dispose();
  }

  Future<void> _openAddGlossaryRuleDialog(
    BuildContext context,
    VoxStrings strings,
  ) async {
    final isZh = strings.isChinese;
    final srcCtrl = TextEditingController();
    final dstCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(strings.addGlossaryRule),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: srcCtrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: isZh ? '误识别词 / 原词' : 'Misheard term / source',
                    hintText: isZh ? '例如：夸克转写' : 'e.g. co here',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: dstCtrl,
                  decoration: InputDecoration(
                    labelText: isZh ? '替换为（正确术语）' : 'Replace with (canonical term)',
                    hintText: isZh ? '例如：Cohere Transcribe' : 'e.g. Cohere Transcribe',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                if (srcCtrl.text.trim().isEmpty || dstCtrl.text.trim().isEmpty) {
                  return;
                }
                await widget.state.upsertGlossaryReplacement(
                  srcCtrl.text.trim(),
                  dstCtrl.text.trim(),
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: Text(strings.save),
            ),
          ],
        ),
      );
    } finally {
      srcCtrl.dispose();
      dstCtrl.dispose();
    }
  }

  Future<void> _openBulkGlossaryDialog(
    BuildContext context,
    VoxStrings strings,
  ) async {
    final isZh = strings.isChinese;
    final bulkCtrl = TextEditingController(
      text: widget.state.exportGlossaryBulk(),
    );
    var replaceAll = false;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(strings.bulkGlossaryImport),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isZh
                        ? '每行一条，支持 `原词 -> 正确词`、`原词 = 正确词` 或逗号分隔。'
                        : 'One rule per line: `source -> target`, `source = target`, or `source, target`.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: bulkCtrl,
                    minLines: 6,
                    maxLines: 12,
                    decoration: const InputDecoration(
                      hintText: 'co here -> Cohere\nllama cpp -> llama.cpp',
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: replaceAll,
                    onChanged: (v) =>
                        setDialogState(() => replaceAll = v ?? false),
                    title: Text(
                      isZh
                          ? '覆盖现有全部词条（取消勾选则增量合并）'
                          : 'Replace all existing rules (unchecked merges)',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: bulkCtrl.text));
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(
                          isZh ? '已复制术语表到剪贴板' : 'Copied glossary to clipboard',
                        ),
                      ),
                    );
                  }
                },
                child: Text(isZh ? '复制全部' : 'Copy All'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(strings.cancel),
              ),
              FilledButton(
                onPressed: () async {
                  await widget.state.importGlossaryBulk(
                    bulkCtrl.text,
                    replaceAll: replaceAll,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: Text(strings.save),
              ),
            ],
          ),
        ),
      );
    } finally {
      bulkCtrl.dispose();
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 1.0) return '${gb.toStringAsFixed(2)} GB';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1.0) return '${mb.toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  String _kindLabel(LocalModelKind k) => switch (k) {
        LocalModelKind.llm => 'LLM',
        LocalModelKind.embedding => 'Embedding',
        LocalModelKind.asr => 'ASR',
        LocalModelKind.vad => 'VAD',
        LocalModelKind.diarizer => 'Diarization',
      };

  Future<bool> _confirmAction(
    BuildContext context, {
    required String title,
    required String message,
    String confirmLabel = 'Delete',
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(message),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _openRuntimeConfigDialog(BuildContext context) async {
    final s = widget.state.settings;
    final llmUrlCtrl = TextEditingController(text: s.llamaServerUrl);
    final whisperUrlCtrl = TextEditingController(text: s.whisperServerUrl);
    final embedUrlCtrl = TextEditingController(text: s.embeddingServerUrl);
    final onnxUrlCtrl = TextEditingController(text: s.onnxWorkerUrl);
    final llamaBinCtrl = TextEditingController(text: s.llamaServerPath);
    final whisperBinCtrl = TextEditingController(text: s.whisperServerPath);
    final ctxCtrl = TextEditingController(text: '${s.localContextSize}');
    final gpuCtrl = TextEditingController(text: '${s.localGpuLayers}');

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Local Runtime Endpoints & Binaries'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: llmUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'llama-server URL (Local LLM)',
                      hintText: 'http://127.0.0.1:8081',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: whisperUrlCtrl,
                    decoration: const InputDecoration(
                      labelText:
                          'ASR Server URL (whisper-server / crispasr-server)',
                      hintText: 'http://127.0.0.1:8082',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: embedUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'BGE-M3 Embedding Server URL',
                      hintText: 'http://127.0.0.1:8083',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: onnxUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'ONNX Speech Worker URL (VAD/Diarization/Parakeet)',
                      hintText: 'http://127.0.0.1:8084',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: llamaBinCtrl,
                    decoration: const InputDecoration(
                      labelText: 'llama-server binary path (optional override)',
                      hintText: 'Leave empty for auto-discovery',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: whisperBinCtrl,
                    decoration: const InputDecoration(
                      labelText: 'whisper-server binary path (optional override)',
                      hintText: 'Leave empty for auto-discovery',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: ctxCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Context Size (-c)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: gpuCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'GPU Layers (-ngl)',
                          ),
                        ),
                      ),
                    ],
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
                final parsedCtx = int.tryParse(ctxCtrl.text.trim());
                final parsedGpu = int.tryParse(gpuCtrl.text.trim());
                final updated = s.copyWith(
                  llamaServerUrl: llmUrlCtrl.text.trim().isEmpty
                      ? s.llamaServerUrl
                      : llmUrlCtrl.text.trim(),
                  whisperServerUrl: whisperUrlCtrl.text.trim().isEmpty
                      ? s.whisperServerUrl
                      : whisperUrlCtrl.text.trim(),
                  embeddingServerUrl: embedUrlCtrl.text.trim().isEmpty
                      ? s.embeddingServerUrl
                      : embedUrlCtrl.text.trim(),
                  onnxWorkerUrl: onnxUrlCtrl.text.trim().isEmpty
                      ? s.onnxWorkerUrl
                      : onnxUrlCtrl.text.trim(),
                  llamaServerPath: llamaBinCtrl.text.trim(),
                  whisperServerPath: whisperBinCtrl.text.trim(),
                  localContextSize: parsedCtx != null && parsedCtx >= 256
                      ? parsedCtx.clamp(256, 131072)
                      : s.localContextSize,
                  localGpuLayers: parsedGpu != null && parsedGpu >= 0
                      ? parsedGpu.clamp(0, 999)
                      : s.localGpuLayers,
                );
                await widget.state.updateSettings(updated);
                await widget.state.refreshRuntimeStatuses();
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      llmUrlCtrl.dispose();
      whisperUrlCtrl.dispose();
      embedUrlCtrl.dispose();
      onnxUrlCtrl.dispose();
      llamaBinCtrl.dispose();
      whisperBinCtrl.dispose();
      ctxCtrl.dispose();
      gpuCtrl.dispose();
    }
  }

  Future<void> _openCustomMirrorDialog(
    BuildContext context,
    WorkspaceSettings settings,
    VoxStrings strings,
  ) async {
    final initial = settings.huggingFaceMirror == 'official' ||
            settings.huggingFaceMirror == 'hf_mirror'
        ? ''
        : settings.huggingFaceMirror;
    final ctrl = TextEditingController(text: initial);
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            strings.isChinese
                ? '自定义 Hugging Face 镜像地址'
                : 'Custom Hugging Face Mirror URL',
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: strings.isChinese ? '镜像根地址' : 'Mirror origin URL',
              hintText: 'https://hf-mirror.com',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                final value = ctrl.text.trim();
                await widget.state.updateSettings(
                  settings.copyWith(
                    huggingFaceMirror: value.isEmpty ? 'official' : value,
                  ),
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: Text(strings.isChinese ? '保存' : 'Save'),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _openProviderDialog(
    BuildContext context, {
    AiProviderProfile? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final urlCtrl = TextEditingController(
      text: existing?.baseUrl ?? 'http://127.0.0.1:11434',
    );
    final modelCtrl = TextEditingController(text: existing?.modelId ?? '');
    final keyCtrl = TextEditingController(text: existing?.apiKey ?? '');
    var selectedType = existing?.type ?? AiProviderType.openAiCompatible;
    var isLocal = existing?.isLocal ?? false;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(existing == null ? 'Add AI Provider' : 'Edit Provider'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Provider Name'),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<AiProviderType>(
                      initialValue: selectedType,
                      decoration: const InputDecoration(labelText: 'Protocol Type'),
                      items: AiProviderType.values
                          .map((t) => DropdownMenuItem(
                                value: t,
                                child: Text(t.name),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setDialogState(() {
                            selectedType = v;
                            if (v == AiProviderType.builtInLocal ||
                                v == AiProviderType.ollama) {
                              isLocal = true;
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: urlCtrl,
                      decoration: const InputDecoration(labelText: 'Base URL'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: modelCtrl,
                      decoration: const InputDecoration(labelText: 'Model ID'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: keyCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'API Key (optional for local)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: isLocal,
                      onChanged: (v) => setDialogState(() => isLocal = v),
                      title: const Text('Local / Trusted LAN Provider'),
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
                  final name = nameCtrl.text.trim();
                  final baseUrl = urlCtrl.text.trim();
                  if (name.isEmpty || baseUrl.isEmpty) return;
                  final profile = AiProviderProfile(
                    id: existing?.id ??
                        'custom_${DateTime.now().millisecondsSinceEpoch}',
                    name: name,
                    type: selectedType,
                    baseUrl: baseUrl,
                    modelId: modelCtrl.text.trim().isEmpty
                        ? 'default'
                        : modelCtrl.text.trim(),
                    apiKey: keyCtrl.text.trim(),
                    isLocal: isLocal,
                    enabled: existing?.enabled ?? true,
                  );
                  await widget.state.upsertProvider(profile);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: Text(existing == null ? 'Add' : 'Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      urlCtrl.dispose();
      modelCtrl.dispose();
      keyCtrl.dispose();
    }
  }

  Future<void> _exportBackupDialog(BuildContext context) async {
    final json = await widget.state.exportWorkspaceBackupJson();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Workspace JSON Backup'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 360),
          child: SingleChildScrollView(
            child: SelectableText(
              json,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: json));
              if (ctx.mounted) {
                Navigator.of(ctx).pop();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Copied workspace backup JSON to clipboard.')),
                  );
                }
              }
            },
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy JSON'),
          ),
        ],
      ),
    );
  }

  Future<void> _importBackupDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore Workspace Backup'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: TextField(
              controller: ctrl,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'Paste exported VoxBar JSON backup',
                alignLabelWithHint: true,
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
                final payload = ctrl.text.trim();
                if (payload.isEmpty) return;
                try {
                  await widget.state.importWorkspaceBackupJson(payload);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Restore failed: $e')),
                    );
                  }
                }
              },
              child: const Text('Restore'),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _openIdentityDialog(
    BuildContext context, {
    IdentityProfile? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final roleCtrl = TextEditingController(text: existing?.role ?? '');
    final emailCtrl = TextEditingController(text: existing?.email ?? '');
    final orgCtrl = TextEditingController(text: existing?.organization ?? '');
    final bioCtrl = TextEditingController(text: existing?.bio ?? '');
    var makeDefault = existing?.isDefault ?? widget.state.identityProfiles.isEmpty;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(existing == null
                ? 'Add Identity Profile'
                : 'Edit Identity Profile'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Full Name'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: roleCtrl,
                      decoration: const InputDecoration(labelText: 'Role / Title'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: emailCtrl,
                      decoration: const InputDecoration(labelText: 'Email'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: orgCtrl,
                      decoration: const InputDecoration(labelText: 'Organization'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: bioCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Context Bio (used in AI summaries & chat)',
                      ),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: makeDefault,
                      onChanged: (v) => setDialogState(() => makeDefault = v),
                      title: const Text('Set as Active Default Identity'),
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
                  if (nameCtrl.text.trim().isEmpty) return;
                  await widget.state.saveIdentityProfile(
                    id: existing?.id,
                    name: nameCtrl.text.trim(),
                    role: roleCtrl.text.trim(),
                    email: emailCtrl.text.trim(),
                    organization: orgCtrl.text.trim(),
                    bio: bioCtrl.text.trim(),
                    makeDefault: makeDefault,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      roleCtrl.dispose();
      emailCtrl.dispose();
      orgCtrl.dispose();
      bioCtrl.dispose();
    }
  }

  Future<void> _openExportDestinationDialog(
    BuildContext context, {
    ExportDestination? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final targetCtrl = TextEditingController(
      text: existing?.targetPathOrUrl ?? '',
    );
    final authCtrl = TextEditingController(text: existing?.authHeader ?? '');
    var kind = existing?.kind ?? ExportDestinationKind.localFolder;
    var enabled = existing?.enabled ?? true;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(existing == null
                ? 'Add Export Destination'
                : 'Edit Export Destination'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Name'),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<ExportDestinationKind>(
                      initialValue: kind,
                      decoration: const InputDecoration(labelText: 'Destination Kind'),
                      items: ExportDestinationKind.values
                          .map((k) => DropdownMenuItem(
                                value: k,
                                child: Text(k.name),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => kind = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: targetCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Local Folder Path or Webhook/API URL',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: authCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Authorization Header / Token (optional)',
                      ),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: enabled,
                      onChanged: (v) => setDialogState(() => enabled = v),
                      title: const Text('Enabled'),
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
                  if (nameCtrl.text.trim().isEmpty ||
                      targetCtrl.text.trim().isEmpty) {
                    return;
                  }
                  await widget.state.saveExportDestination(
                    id: existing?.id,
                    name: nameCtrl.text.trim(),
                    kind: kind,
                    targetPathOrUrl: targetCtrl.text.trim(),
                    authHeader: authCtrl.text.trim(),
                    enabled: enabled,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      targetCtrl.dispose();
      authCtrl.dispose();
    }
  }

  Future<void> _openExportRuleDialog(BuildContext context, {ExportRule? existing}) async {
    final dests = widget.state.exportDestinations;
    if (dests.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add an export destination first.')),
      );
      return;
    }
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    var destId = existing != null && dests.any((d) => d.id == existing.destinationId)
        ? existing.destinationId
        : dests.first.id;
    const formats = ['markdown', 'html', 'json', 'srt', 'vtt', 'txt'];
    var format = existing != null && formats.contains(existing.format)
        ? existing.format
        : 'markdown';
    var anonymize = existing?.anonymize ?? false;
    var autoOnEnd = existing?.autoOnSessionEnd ?? true;
    var enabled = existing?.enabled ?? true;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(existing == null ? 'Add Export Rule' : 'Edit Export Rule'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Rule Name'),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: destId,
                      decoration: const InputDecoration(labelText: 'Destination'),
                      items: dests
                          .map((d) => DropdownMenuItem(
                                value: d.id,
                                child: Text('${d.name} (${d.kind.name})'),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => destId = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: format,
                      decoration: const InputDecoration(labelText: 'Format'),
                      items: formats
                          .map((f) => DropdownMenuItem(
                                value: f,
                                child: Text(f.toUpperCase()),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => format = v);
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: anonymize,
                      onChanged: (v) => setDialogState(() => anonymize = v),
                      title: const Text('Anonymize PII (redact names/emails)'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: autoOnEnd,
                      onChanged: (v) => setDialogState(() => autoOnEnd = v),
                      title: const Text('Auto-run when session finishes'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: enabled,
                      onChanged: (v) => setDialogState(() => enabled = v),
                      title: const Text('Enabled'),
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
                  if (nameCtrl.text.trim().isEmpty) return;
                  await widget.state.saveExportRule(
                    id: existing?.id,
                    name: nameCtrl.text.trim(),
                    destinationId: destId,
                    format: format,
                    anonymize: anonymize,
                    autoOnSessionEnd: autoOnEnd,
                    enabled: enabled,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
    }
  }

  Future<void> _openShareBrandingDialog(BuildContext context) async {
    final b = widget.state.settings.shareBranding;
    final brandCtrl = TextEditingController(text: b.brandName);
    final handleCtrl = TextEditingController(text: b.handle);
    final accentCtrl = TextEditingController(text: b.accentHex);
    final footerCtrl = TextEditingController(text: b.footerNote);
    var hideNames = b.hideParticipantNames;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Branded Share Settings'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: brandCtrl,
                      decoration: const InputDecoration(labelText: 'Brand Name'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: handleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Handle / Domain (optional)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: accentCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Accent Hex (e.g. #D97706)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: footerCtrl,
                      decoration: const InputDecoration(labelText: 'Footer Note'),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: hideNames,
                      onChanged: (v) => setDialogState(() => hideNames = v),
                      title: const Text('Anonymize / Hide Participant Names by Default'),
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
                  await widget.state.updateShareBranding(
                    b.copyWith(
                      brandName: brandCtrl.text.trim().isEmpty
                          ? 'VoxBar'
                          : brandCtrl.text.trim(),
                      handle: handleCtrl.text.trim(),
                      accentHex: accentCtrl.text.trim().isEmpty
                          ? '#D97706'
                          : accentCtrl.text.trim(),
                      footerNote: footerCtrl.text.trim(),
                      hideParticipantNames: hideNames,
                    ),
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      brandCtrl.dispose();
      handleCtrl.dispose();
      accentCtrl.dispose();
      footerCtrl.dispose();
    }
  }

  Future<void> _openNotificationChannelDialog(
    BuildContext context, {
    NotificationChannel? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final endpointCtrl =
        TextEditingController(text: existing?.endpointOrChatId ?? '');
    final tokenCtrl = TextEditingController(text: existing?.secretToken ?? '');
    var kind = existing?.kind ?? NotificationChannelKind.desktop;
    var enabled = existing?.enabled ?? true;
    var onSummary = existing?.notifyOnSessionSummary ?? true;
    var onBrief = existing?.notifyOnBrief ?? true;
    var onReminder = existing?.notifyOnCalendarReminder ?? true;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(existing == null
                ? 'Add Notification Channel'
                : 'Edit Notification Channel'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Channel Name'),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<NotificationChannelKind>(
                      initialValue: kind,
                      decoration: const InputDecoration(labelText: 'Channel Type'),
                      items: NotificationChannelKind.values
                          .map((k) => DropdownMenuItem(
                                value: k,
                                child: Text(k.name),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => kind = v);
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: endpointCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Webhook URL or Telegram Chat ID',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: tokenCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Bot Token / Auth Secret (optional)',
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: onSummary,
                      onChanged: (v) => setDialogState(() => onSummary = v),
                      title: const Text('Notify on Session Summary'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: onBrief,
                      onChanged: (v) => setDialogState(() => onBrief = v),
                      title: const Text('Notify on Brief Generated'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: onReminder,
                      onChanged: (v) => setDialogState(() => onReminder = v),
                      title: const Text('Notify on Calendar Reminders'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: enabled,
                      onChanged: (v) => setDialogState(() => enabled = v),
                      title: const Text('Enabled'),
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
                  if (nameCtrl.text.trim().isEmpty) return;
                  await widget.state.saveNotificationChannel(
                    id: existing?.id,
                    name: nameCtrl.text.trim(),
                    kind: kind,
                    endpointOrChatId: endpointCtrl.text.trim(),
                    secretToken: tokenCtrl.text.trim(),
                    enabled: enabled,
                    notifyOnSessionSummary: onSummary,
                    notifyOnBrief: onBrief,
                    notifyOnCalendarReminder: onReminder,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      endpointCtrl.dispose();
      tokenCtrl.dispose();
    }
  }

  Future<void> _importZipBackupDialog(BuildContext context) async {
    final pathCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore Full ZIP Backup'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: TextField(
              controller: pathCtrl,
              decoration: const InputDecoration(
                labelText: 'Path to voxbar_backup_*.zip',
                hintText: '/path/to/voxbar_backup.zip',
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
                final path = pathCtrl.text.trim();
                if (path.isEmpty) return;
                try {
                  await widget.state.importFullZipBackup(path);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('ZIP restore failed: $e')),
                    );
                  }
                }
              },
              child: const Text('Restore ZIP'),
            ),
          ],
        ),
      );
    } finally {
      pathCtrl.dispose();
    }
  }

  Future<void> _openMcpPortDialog(BuildContext context) async {
    final portCtrl = TextEditingController(
      text: '${widget.state.settings.mcpServerPort}',
    );
    String? errorText;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Configure Local MCP Port'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: TextField(
                controller: portCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Loopback Port (127.0.0.1)',
                  hintText: '41892',
                  errorText: errorText,
                ),
                onChanged: (_) {
                  if (errorText != null) {
                    setDialogState(() => errorText = null);
                  }
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  final port = int.tryParse(portCtrl.text.trim());
                  if (port == null || port < 1 || port > 65535) {
                    setDialogState(
                        () => errorText = 'Enter a valid port (1–65535).');
                    return;
                  }
                  await widget.state.updateSettings(
                    widget.state.settings.copyWith(mcpServerPort: port),
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      portCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final settings = state.settings;
    final strings = VoxStrings.of(settings.uiLocale);
    final isCompact = MediaQuery.sizeOf(context).width < 600;
    final cap = state.audioCapability;
    final hw = state.hardwareProfile;
    final rec = state.modelRecommendation;
    final filteredModels = _modelFilter == null
        ? state.localModels
        : state.localModels.where((m) => m.kind == _modelFilter).toList();
    final pocketChineseActive =
        settings.pocketMode && settings.uiLocale.startsWith('zh');
    final readiness = state.modelReadiness;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        isCompact ? 16 : 24,
        isCompact ? 12 : 20,
        isCompact ? 16 : 24,
        isCompact ? 40 : 36,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.settingsTitle,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
              ),
              const SizedBox(height: 16),

              // 1. Compact Models & AI Card (On-Device Default + Major Cloud)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 6),
                child: Text(
                  strings.isChinese ? '模型与语音引擎' : 'Models & Speech',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.textMuted,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  children: [
                    _ModelQuickRow(
                      icon: Icons.mic_none_rounded,
                      title: strings.speechModelLabel,
                      subtitle: readiness.sttSourceLabel,
                      ready: readiness.sttReady,
                      strings: strings,
                      onTap: () => ModelSetupSheet.show(
                        context,
                        state,
                        focus: ModelSetupFocus.stt,
                      ),
                    ),
                    Divider(height: 1, indent: 16, endIndent: 16, color: c.border),
                    _ModelQuickRow(
                      icon: Icons.auto_awesome_outlined,
                      title: strings.aiModelLabel,
                      subtitle: readiness.llmSourceLabel,
                      ready: readiness.llmReady,
                      strings: strings,
                      onTap: () => ModelSetupSheet.show(
                        context,
                        state,
                        focus: ModelSetupFocus.llm,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // 2. Compact Privacy & Appearance Card
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 6),
                child: Text(
                  strings.isChinese ? '隐私与外观' : 'Privacy & Appearance',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.textMuted,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
              Material(
                color: c.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: c.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      value: settings.privateAiMode,
                      onChanged: state.togglePrivateAiMode,
                      title: Text(
                        strings.isChinese
                            ? '隐私 AI 模式（100% 本地）'
                            : 'Private AI Mode',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        strings.isChinese
                            ? '仅使用设备本地模型，禁用云端请求'
                            : 'Keep all speech and AI strictly on-device',
                        style: TextStyle(fontSize: 12, color: c.textSecondary),
                      ),
                    ),
                    Divider(height: 1, indent: 16, endIndent: 16, color: c.border),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.translate_rounded,
                              size: 18, color: c.textSecondary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              strings.isChinese ? '界面语言' : 'Language',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                          SegmentedButton<String>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                            segments: const [
                              ButtonSegment(value: 'en', label: Text('EN')),
                              ButtonSegment(value: 'zh-CN', label: Text('中文')),
                            ],
                            selected: {
                              settings.uiLocale.startsWith('zh')
                                  ? 'zh-CN'
                                  : 'en',
                            },
                            onSelectionChanged: (sel) =>
                                state.setUiLocale(sel.first),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, indent: 16, endIndent: 16, color: c.border),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.contrast_rounded,
                              size: 18, color: c.textSecondary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              strings.isChinese ? '外观主题' : 'Theme',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                          SegmentedButton<String>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                            segments: [
                              ButtonSegment(
                                value: 'system',
                                label:
                                    Text(strings.isChinese ? '自动' : 'Auto'),
                              ),
                              ButtonSegment(
                                value: 'light',
                                label:
                                    Text(strings.isChinese ? '浅色' : 'Light'),
                              ),
                              ButtonSegment(
                                value: 'dark',
                                label:
                                    Text(strings.isChinese ? '深色' : 'Dark'),
                              ),
                            ],
                            selected: {
                              const {'light', 'dark', 'system'}
                                      .contains(settings.themeMode)
                                  ? settings.themeMode
                                  : 'system',
                            },
                            onSelectionChanged: (sel) => state.updateSettings(
                              settings.copyWith(themeMode: sel.first),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),

              // 3. Folded Accordion Groups (collapsed by default)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  strings.isChinese
                      ? '高级设置（点击展开）'
                      : 'Advanced Settings (Collapsed)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.textMuted,
                    letterSpacing: 0.2,
                  ),
                ),
              ),

              _SettingsAccordion(
                icon: Icons.smartphone_rounded,
                title: strings.isChinese
                    ? '口袋模式、主题色与身份资料'
                    : 'Pocket Mode, Accent & Profiles',
                subtitle: strings.isChinese
                    ? '单手录音优化、主题配色、多身份资料'
                    : 'Mobile companion, accent colors & identity profiles',
                children: [
              // Mobile Pocket Companion & Chinese Optimization Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Icon(Icons.smartphone_rounded,
                              color: c.accent, size: 20),
                          Text(
                            strings.pocketCardTitle,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (pocketChineseActive)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              avatar: Icon(Icons.check_circle_rounded,
                                  size: 15, color: c.decisionGreen),
                              label: Text(
                                strings.pocketPresetBadge,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        strings.pocketCardDesc,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: () async {
                              await state.applyChineseMobilePocketPreset();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      VoxStrings.of(state.settings.uiLocale)
                                          .pocketPresetBadge,
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.bolt_rounded, size: 17),
                            label: Text(strings.pocketPresetBtn),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => state.quickStartPocketRecording(),
                            icon: const Icon(Icons.mic_rounded, size: 17),
                            label: Text(strings.pocketStartMic),
                          ),
                        ],
                      ),
                      const Divider(height: 22),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: settings.pocketMode,
                        onChanged: (v) =>
                            state.updatePocketPreferences(pocketMode: v),
                        title: Text(strings.pocketModeToggle),
                        subtitle: Text(strings.pocketModeSub),
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: settings.wifiOnlyModelDownloads,
                        onChanged: (v) => state.updatePocketPreferences(
                          wifiOnlyModelDownloads: v,
                        ),
                        title: Text(strings.wifiOnlyToggle),
                        subtitle: Text(strings.wifiOnlySub),
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: settings.keepScreenAwakeWhileRecording,
                        onChanged: (v) => state.updatePocketPreferences(
                          keepScreenAwakeWhileRecording: v,
                        ),
                        title: Text(strings.keepAwakeToggle),
                        subtitle: Text(strings.keepAwakeSub),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Appearance & 9 Accent Color Presets + Privacy
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        strings.isChinese
                            ? '外观、语言与隐私'
                            : 'Appearance, Language & Privacy',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(strings.isChinese ? '主题模式' : 'Theme'),
                          SegmentedButton<String>(
                            segments: [
                              ButtonSegment(
                                value: 'light',
                                label: Text(strings.isChinese ? '浅色' : 'Light'),
                                icon: const Icon(Icons.light_mode_outlined,
                                    size: 16),
                              ),
                              ButtonSegment(
                                value: 'dark',
                                label: Text(strings.isChinese ? '深色' : 'Dark'),
                                icon: const Icon(Icons.dark_mode_outlined,
                                    size: 16),
                              ),
                              ButtonSegment(
                                value: 'system',
                                label:
                                    Text(strings.isChinese ? '系统' : 'System'),
                                icon: const Icon(
                                    Icons.brightness_auto_outlined,
                                    size: 16),
                              ),
                            ],
                            selected: {
                              const {'light', 'dark', 'system'}
                                      .contains(settings.themeMode)
                                  ? settings.themeMode
                                  : 'system'
                            },
                            onSelectionChanged: (sel) =>
                                state.setThemeMode(sel.first),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        strings.isChinese
                            ? '主题强调色（9 种预设）'
                            : 'Accent Color (9 Presets)',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: AccentPreset.values.map((preset) {
                          final color = AppCatalogs.accentSwatch(preset);
                          final selected = settings.accentPreset == preset;
                          return ChoiceChip(
                            avatar: CircleAvatar(
                              radius: 7,
                              backgroundColor: color,
                            ),
                            label: Text(preset.label),
                            selected: selected,
                            onSelected: (_) => state.setAccentPreset(preset),
                          );
                        }).toList(),
                      ),
                      const Divider(height: 24),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: settings.privateAiMode,
                        onChanged: state.setPrivateAiMode,
                        title: Text(strings.isChinese
                            ? '私有 AI 模式（100% 本地）'
                            : 'Private AI Mode (100% Local)'),
                        subtitle: Text(
                          strings.isChinese
                              ? '硬防火墙拦截一切云端请求，仅允许本机引擎与受信任局域网主机。'
                              : 'Hard firewall blocking all outbound cloud API calls. Routes summaries, scans, and chat strictly to local engines & trusted LAN hosts.',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        strings.isChinese
                            ? '受信任的本机 / 局域网主机'
                            : 'Trusted Local / LAN Hosts',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: settings.trustedLocalHosts
                            .map((h) => InputChip(
                                  label: Text(h,
                                      style: const TextStyle(fontSize: 12)),
                                  onDeleted: () =>
                                      state.removeTrustedLocalHost(h),
                                ))
                            .toList(),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _hostCtrl,
                              decoration: InputDecoration(
                                hintText: strings.isChinese
                                    ? '添加受信任主机（如 192.168.1.50）'
                                    : 'Add trusted host (e.g. 192.168.1.50 or mac-studio.local)',
                                isDense: true,
                              ),
                              onSubmitted: (v) {
                                final host = v.trim();
                                if (host.isEmpty) return;
                                state.addTrustedLocalHost(host);
                                _hostCtrl.clear();
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () {
                              final host = _hostCtrl.text.trim();
                              if (host.isEmpty) return;
                              state.addTrustedLocalHost(host);
                              _hostCtrl.clear();
                            },
                            child: Text(strings.isChinese ? '添加' : 'Add Host'),
                          ),
                        ],
                      ),
                      const Divider(height: 24),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final langDropdown =
                              DropdownButtonFormField<String>(
                            initialValue: SupportedLocaleInfo.all
                                    .any((l) => l.code == settings.uiLocale)
                                ? settings.uiLocale
                                : 'en',
                            isExpanded: true,
                            isDense: true,
                            items: SupportedLocaleInfo.all
                                .map(
                                  (l) => DropdownMenuItem(
                                    value: l.code,
                                    child: Text(
                                      '${l.nativeName} (${l.label})',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) state.setUiLocale(v);
                            },
                          );
                          if (constraints.maxWidth < 460) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(strings.interfaceLanguageLabel),
                                const SizedBox(height: 8),
                                langDropdown,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(
                                child: Text(
                                  strings.interfaceLanguageLabel,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(width: 240, child: langDropdown),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            strings.isChinese
                                ? '引导设置与隐私说明'
                                : 'Guided Setup & Privacy Tour',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          OutlinedButton.icon(
                            onPressed: state.openOnboardingTour,
                            icon: const Icon(Icons.explore_outlined, size: 16),
                            label: Text(strings.isChinese
                                ? '重播引导教程'
                                : 'Replay Onboarding Tour'),
                          ),
                        ],
                      ),
                      const Divider(height: 24),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: settings.keepAudioLocally,
                        onChanged: (v) => state.updateSettings(
                            settings.copyWith(keepAudioLocally: v)),
                        title: const Text('Keep recorded audio locally'),
                        subtitle: const Text(
                          'Store WAV recordings inside your local VoxBar workspace folder for offline playback and re-transcription.',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Identity Profiles (multi-profile context for AI summaries & attribution)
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
                              'Identity Profiles (${state.identityProfiles.length})',
                              style: Theme.of(context).textTheme.titleMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonalIcon(
                            onPressed: () => _openIdentityDialog(context),
                            icon: const Icon(Icons.person_add_outlined, size: 16),
                            label: const Text('Add Identity'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Your active identity supplies your name, role, organization, and context bio for meeting attribution, summaries, and AI chat.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      if (state.identityProfiles.isEmpty)
                        Text(
                          'No identity profiles configured yet.',
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      else
                        ...state.identityProfiles.map((profile) {
                          final active =
                              state.activeIdentityProfile?.id == profile.id;
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              active
                                  ? Icons.check_circle_rounded
                                  : Icons.person_outline_rounded,
                              color: active ? c.accent : c.inkSecondary,
                            ),
                            title: Text(
                              '${profile.name}${profile.role.isNotEmpty ? ' · ${profile.role}' : ''}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              [
                                if (profile.organization.isNotEmpty)
                                  profile.organization,
                                if (profile.email.isNotEmpty) profile.email,
                                if (profile.bio.isNotEmpty) profile.bio,
                              ].join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Wrap(
                              spacing: 4,
                              children: [
                                if (!active)
                                  OutlinedButton(
                                    onPressed: () =>
                                        state.selectIdentityProfile(profile.id),
                                    child: const Text('Set Active'),
                                  )
                                else
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: const Text('Active',
                                        style: TextStyle(fontSize: 11)),
                                  ),
                                IconButton(
                                  tooltip: 'Edit Identity',
                                  onPressed: () => _openIdentityDialog(
                                    context,
                                    existing: profile,
                                  ),
                                  icon:
                                      const Icon(Icons.edit_outlined, size: 18),
                                ),
                                IconButton(
                                  tooltip: 'Delete Identity',
                                  onPressed: state.isBusy
                                      ? null
                                      : () async {
                                          final ok = await _confirmAction(
                                            context,
                                            title: 'Delete Identity Profile',
                                            message:
                                                'Delete "${profile.name}"? Existing sessions keep their transcript text.',
                                          );
                                          if (ok) {
                                            await state.deleteIdentityProfile(
                                                profile.id);
                                          }
                                        },
                                  icon: const Icon(Icons.delete_outline,
                                      size: 18),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ),
                ],
              ),
              const SizedBox(height: 10),

              _SettingsAccordion(
                icon: Icons.graphic_eq_rounded,
                title: strings.isChinese
                    ? '音频采集、实时字幕与词表'
                    : 'Audio, Live Captions & Glossary',
                subtitle: strings.isChinese
                    ? '麦克风输入、专有名词纠错、会议自动检测'
                    : 'Audio source, smart glossary & meeting detector',
                children: [
              // Live Transcription & Audio Settings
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
                              strings.isChinese
                                  ? '实时转写与音频管线'
                                  : 'Live Transcription & Audio Pipeline',
                              style: Theme.of(context).textTheme.titleMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: state.refreshAudioDevices,
                            icon: const Icon(Icons.refresh, size: 15),
                            label: Text(
                              strings.isChinese
                                  ? '设备 (${state.audioDevices.length})'
                                  : 'Devices (${state.audioDevices.length})',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: settings.liveTranslationEnabled,
                        onChanged: (v) => state.updateSettings(
                          settings.copyWith(liveTranslationEnabled: v),
                        ),
                        title: Text(
                          strings.isChinese
                              ? '实时字幕翻译'
                              : 'Live Transcript Translation',
                        ),
                        subtitle: Text(
                          strings.isChinese
                              ? '自动将实时转写结果翻译为 ${settings.translationTargetLanguage}。'
                              : 'Automatically translate live turns into ${settings.translationTargetLanguage}.',
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: settings.compactBarAutoShow,
                        onChanged: (v) => state.updateSettings(
                          settings.copyWith(compactBarAutoShow: v),
                        ),
                        title: Text(
                          strings.isChinese
                              ? '录音时自动显示迷你悬浮控制条'
                              : 'Auto-show Compact Session Bar HUD',
                        ),
                        subtitle: Text(
                          strings.isChinese
                              ? '录音时悬浮展示实时字幕、音量电平与快捷控制。'
                              : 'Display floating live captions, meters, and quick controls whenever recording.',
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              strings.isChinese
                                  ? 'VAD 语音能量阈值：${settings.vadEnergyThreshold.toStringAsFixed(3)}'
                                  : 'VAD Energy Threshold: ${settings.vadEnergyThreshold.toStringAsFixed(3)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: settings.vadEnergyThreshold
                                  .clamp(0.004, 0.08),
                              min: 0.004,
                              max: 0.08,
                              onChanged: (v) => state.updateSettings(
                                settings.copyWith(vadEnergyThreshold: v),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Smart Glossary & Domain Term Correction Card
              VoxStudioCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    VoxSectionHeader(
                      icon: Icons.spellcheck_rounded,
                      title: strings.smartGlossaryTitle,
                      subtitle: strings.smartGlossaryDesc,
                      trailing: Wrap(
                        spacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () =>
                                _openBulkGlossaryDialog(context, strings),
                            icon: const Icon(Icons.upload_file_outlined,
                                size: 15),
                            label: Text(strings.bulkGlossaryImport),
                          ),
                          FilledButton.icon(
                            onPressed: () =>
                                _openAddGlossaryRuleDialog(context, strings),
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: Text(strings.addGlossaryRule),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (settings.glossaryReplacements.isEmpty)
                      Text(
                        strings.isChinese
                            ? '尚未添加替换词条。例如配置“夸克转写 -> Cohere Transcribe”后，实时转写与历史会话均可一键自动修正。'
                            : 'No replacement rules yet. Add domain terms (e.g. "co here -> Cohere") to auto-correct live & saved transcripts.',
                        style: Theme.of(context).textTheme.bodySmall,
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: settings.glossaryReplacements.entries
                            .map(
                              (entry) => InputChip(
                                avatar: Icon(
                                  Icons.compare_arrows_rounded,
                                  size: 15,
                                  color: c.accent,
                                ),
                                label: Text('${entry.key} → ${entry.value}'),
                                onDeleted: () =>
                                    state.removeGlossaryReplacement(entry.key),
                              ),
                            )
                            .toList(),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Desktop Meeting Auto-Detector Card
              VoxStudioCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    VoxSectionHeader(
                      icon: Icons.videocam_rounded,
                      title: strings.meetingDetectorTitle,
                      subtitle: strings.meetingDetectorDesc,
                      trailing: OutlinedButton.icon(
                        onPressed: () async {
                          final hit = await state.pollMeetingDetectorNow();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  hit != null
                                      ? (strings.isChinese
                                          ? '检测到会议软件：${hit.nameZh}'
                                          : 'Detected meeting app: ${hit.nameEn}')
                                      : (strings.isChinese
                                          ? '当前未检测到正在运行的会议软件。'
                                          : 'No active meeting application detected right now.'),
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.radar_rounded, size: 15),
                        label: Text(strings.isChinese ? '立即检测' : 'Scan Now'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: settings.meetingDetectorEnabled,
                      onChanged: (v) => state.setMeetingDetectorEnabled(v),
                      title: Text(
                        strings.isChinese
                            ? '后台自动侦测 Zoom / Teams / 腾讯会议 / 飞书 / 钉钉'
                            : 'Auto-detect Zoom, Teams, Tencent Meeting, Feishu & DingTalk',
                      ),
                      subtitle: Text(
                        state.detectedMeetingApp != null
                            ? (strings.isChinese
                                ? '当前检测到：${state.detectedMeetingApp!.nameZh}'
                                : 'Currently detected: ${state.detectedMeetingApp!.nameEn}')
                            : (strings.isChinese
                                ? '检测到会议进程后，顶部将弹出非打扰的一键录制提醒横幅。'
                                : 'Shows a non-intrusive 1-click record banner at the top when a meeting starts.'),
                      ),
                    ),
                  ],
                ),
              ),
                ],
              ),
              const SizedBox(height: 10),

              _SettingsAccordion(
                icon: Icons.memory_rounded,
                title: strings.isChinese
                    ? '设备端模型库与本地推理'
                    : 'On-Device Models & Local Runtime',
                subtitle: strings.isChinese
                    ? '下载 Whisper / Moonshine / Cohere / Qwen 本地模型'
                    : 'Download & manage local Whisper, Moonshine, Cohere & Qwen models',
                children: [
              // Local Inference Runtime Control Panel
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            strings.isChinese
                                ? '本机推理运行时（回环接口）'
                                : 'Local Inference Runtimes (Loopback)',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                onPressed: state.refreshRuntimeStatuses,
                                icon: const Icon(Icons.refresh, size: 15),
                                label:
                                    Text(strings.isChinese ? '检测' : 'Probe'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    _openRuntimeConfigDialog(context),
                                icon: const Icon(Icons.tune_rounded, size: 15),
                                label: Text(
                                    strings.isChinese ? '配置' : 'Configure'),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        strings.isChinese
                            ? '管理本地 llama-server（LLM 与 BGE-M3 向量）、whisper-server / crispasr-server，以及 Python ONNX 语音服务（VAD、说话人分离、SenseVoice / Cohere / Parakeet ASR）。'
                            : 'Manage local llama-server (LLM + BGE-M3 embeddings), whisper-server / crispasr-server, and the Python ONNX speech worker (VAD, Sortformer/WeSpeaker diarization, Cohere/Parakeet/SenseVoice ASR).',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: settings.autoStartLocalRuntime,
                        onChanged: (v) => state.updateSettings(
                          settings.copyWith(autoStartLocalRuntime: v),
                        ),
                        title: Text(
                          strings.isChinese
                              ? '自动启动已安装的本地推理服务'
                              : 'Auto-start installed local runtimes',
                        ),
                        subtitle: Text(
                          strings.isChinese
                              ? '上下文：${settings.localContextSize} tokens · GPU 层数：${settings.localGpuLayers}'
                              : 'Context: ${settings.localContextSize} tokens · GPU layers: ${settings.localGpuLayers}',
                        ),
                      ),
                      const SizedBox(height: 8),
                      ...['llm', 'whisper', 'embedding', 'onnx'].map((role) {
                        final st = state.runtimeStatuses[role];
                        final running = st?.running ?? false;
                        final activeAsrSpec =
                            AppCatalogs.modelById(settings.activeAsrModelId);
                        final isCrispAsr =
                            activeAsrSpec?.runtimeEngine == 'crispasr';
                        final roleLabel = switch (role) {
                          'llm' => strings.isChinese
                              ? '本地大模型 (llama-server)'
                              : 'Local LLM (llama-server)',
                          'whisper' => isCrispAsr
                              ? (strings.isChinese
                                  ? 'CrispASR / Cohere 语音识别 (crispasr)'
                                  : 'CrispASR / Cohere Transcribe (crispasr)')
                              : (strings.isChinese
                                  ? 'Whisper 语音识别 (whisper-server)'
                                  : 'Whisper ASR (whisper-server)'),
                          'embedding' => strings.isChinese
                              ? 'BGE-M3 向量引擎 (llama-server)'
                              : 'BGE-M3 Embeddings (llama-server)',
                          'onnx' => strings.isChinese
                              ? 'ONNX 语音服务 (VAD / 声纹 / ASR)'
                              : 'ONNX Speech Worker (VAD / Diarizer / ASR)',
                          _ => role,
                        };
                        final endpoint = st?.endpointUrl ??
                            state.localRuntime.endpointForRole(role, settings);
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: c.elevated,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: running ? Colors.green.shade600 : c.border,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                running
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 18,
                                color: running
                                    ? Colors.green.shade600
                                    : c.inkSecondary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$roleLabel · $endpoint',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      st?.message ??
                                          (strings.isChinese
                                              ? '点击“检测”查看服务状态'
                                              : 'Tap Probe to check status'),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (running && (st?.managedByApp ?? false))
                                OutlinedButton(
                                  onPressed: () =>
                                      state.stopLocalRuntime(role),
                                  child: Text(
                                    strings.isChinese ? '停止' : 'Stop',
                                  ),
                                )
                              else
                                FilledButton.tonal(
                                  onPressed: () =>
                                      state.startLocalRuntime(role),
                                  child: Text(
                                    strings.isChinese ? '启动' : 'Start',
                                  ),
                                ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Hardware Profile & Model Advisor + Local Models Catalog (21+ TalkBar 0.3.7 Models)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            strings.isChinese
                                ? '硬件推荐与本地模型库 (${state.localModels.length})'
                                : 'Hardware Advisor & Local Models (${state.localModels.length})',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Chip(
                            label: Text(
                              '${strings.isChinese ? '已安装' : 'Installed'}: ${state.localModels.where((m) => m.isInstalled).length}/${state.localModels.length} · ${_formatBytes(state.totalInstalledModelBytes)}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${hw.osLabel} · ${hw.cpuCores} cores · ${hw.ramGb} GB RAM · Tier: ${hw.tier}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Recommended LLM: ${rec.llmModelId} · ASR: ${rec.asrModelId} · VAD: ${rec.vadModelId} · Diarizer: ${rec.diarizerModelId}\n${rec.rationale}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () => state.runHardwareBenchmark(),
                                  icon: const Icon(Icons.speed_rounded, size: 15),
                                  label: Text(strings.runHardwareBenchmark),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: () => state.runHardwareBenchmark(
                                    applyRecommendation: true,
                                  ),
                                  icon: const Icon(Icons.auto_fix_high_rounded,
                                      size: 15),
                                  label: Text(strings.applyRecommendedStack),
                                ),
                              ],
                            ),
                            if (state.lastHardwareBenchmark != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                'Last Benchmark (${state.lastHardwareBenchmark!.tierLabel} · ${state.lastHardwareBenchmark!.gpuAccelerator} · '
                                '${(state.lastHardwareBenchmark!.cpuScoreOpsPerSec / 1000).toStringAsFixed(0)}k ops/s):\n'
                                '${state.lastHardwareBenchmark!.summary}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ],
                        ),
                      ),
                      // Hugging Face Download Mirror Selector (SHA-256 verified)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              strings.isChinese
                                  ? '模型下载源：'
                                  : 'Model Download Mirror:',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            ChoiceChip(
                              label: Text(
                                strings.isChinese
                                    ? '官方 (huggingface.co)'
                                    : 'Official (huggingface.co)',
                              ),
                              selected:
                                  settings.huggingFaceMirror == 'official',
                              onSelected: (_) => state.updateSettings(
                                settings.copyWith(
                                  huggingFaceMirror: 'official',
                                ),
                              ),
                            ),
                            ChoiceChip(
                              label: Text(
                                strings.isChinese
                                    ? 'HF-Mirror (中国加速)'
                                    : 'HF-Mirror (China CDN)',
                              ),
                              selected:
                                  settings.huggingFaceMirror == 'hf_mirror',
                              onSelected: (_) => state.updateSettings(
                                settings.copyWith(
                                  huggingFaceMirror: 'hf_mirror',
                                ),
                              ),
                            ),
                            ChoiceChip(
                              label: Text(
                                settings.huggingFaceMirror != 'official' &&
                                        settings.huggingFaceMirror !=
                                            'hf_mirror'
                                    ? '${strings.isChinese ? '自定义' : 'Custom'}: ${settings.huggingFaceMirror}'
                                    : (strings.isChinese
                                        ? '自定义镜像...'
                                        : 'Custom Mirror...'),
                              ),
                              selected:
                                  settings.huggingFaceMirror != 'official' &&
                                      settings.huggingFaceMirror != 'hf_mirror',
                              onSelected: (_) => _openCustomMirrorDialog(
                                context,
                                settings,
                                strings,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            label: Text('All (${state.localModels.length})'),
                            selected: _modelFilter == null,
                            onSelected: (_) =>
                                setState(() => _modelFilter = null),
                          ),
                          ...LocalModelKind.values.map(
                            (k) {
                              final count = state.localModels
                                  .where((m) => m.kind == k)
                                  .length;
                              return ChoiceChip(
                                label: Text('${_kindLabel(k)} ($count)'),
                                selected: _modelFilter == k,
                                onSelected: (_) =>
                                    setState(() => _modelFilter = k),
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ...filteredModels.map((model) {
                        final isSelected = state.isModelActive(model);
                        final progress = model.downloadProgress;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: c.elevated,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSelected ? c.accent : c.border,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    model.kind == LocalModelKind.asr
                                        ? Icons.graphic_eq_rounded
                                        : model.kind == LocalModelKind.vad
                                            ? Icons.hearing_rounded
                                            : model.kind ==
                                                    LocalModelKind.diarizer
                                                ? Icons.groups_outlined
                                                : model.kind ==
                                                        LocalModelKind.embedding
                                                    ? Icons.hub_outlined
                                                    : Icons.memory_rounded,
                                    size: 18,
                                    color: c.accent,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${model.name} (${model.family})',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  Text(
                                    model.sizeLabel,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(model.runtimeEngine,
                                        style: const TextStyle(fontSize: 11)),
                                  ),
                                  if (model.isMultiFile)
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                          '${model.artifacts.length} files',
                                          style: const TextStyle(fontSize: 11)),
                                    ),
                                  if (model.isArchive)
                                    const Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text('.tar.gz archive',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  if (model.isInstalled && model.isVerified)
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      avatar: Icon(Icons.verified_outlined,
                                          size: 14,
                                          color: Colors.green.shade700),
                                      label: const Text('SHA-256 Verified',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  if (model.languages.isNotEmpty)
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        model.languages.take(2).join(', '),
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(model.description,
                                  style: Theme.of(context).textTheme.bodySmall),
                              if (model.downloadError != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  model.downloadError!,
                                  style: TextStyle(
                                    color: Colors.red.shade700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              if (progress != null)
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    LinearProgressIndicator(value: progress),
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        Text(
                                          'Downloading ${(progress * 100).round()}%...',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                        const Spacer(),
                                        TextButton(
                                          onPressed: () =>
                                              state.cancelModelDownload(
                                                  model.id),
                                          child: const Text('Cancel'),
                                        ),
                                      ],
                                    ),
                                  ],
                                )
                              else
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (model.isInstalled) ...[
                                      FilledButton.tonal(
                                        onPressed: isSelected
                                            ? null
                                            : () => state
                                                .selectActiveLocalModel(
                                                    model.id),
                                        child: Text(isSelected
                                            ? 'Active (${_kindLabel(model.kind)})'
                                            : 'Use Model'),
                                      ),
                                      OutlinedButton(
                                        onPressed: () =>
                                            state.verifyLocalModel(model),
                                        child: const Text('Verify SHA-256'),
                                      ),
                                      OutlinedButton(
                                        onPressed: state.isBusy
                                            ? null
                                            : () async {
                                                final ok = await _confirmAction(
                                                  context,
                                                  title: 'Remove Local Model',
                                                  message:
                                                      'Remove downloaded files for "${model.name}" from disk?',
                                                  confirmLabel: 'Remove',
                                                );
                                                if (ok) {
                                                  await state
                                                      .deleteLocalModel(model);
                                                }
                                              },
                                        child: const Text('Remove'),
                                      ),
                                    ] else ...[
                                      FilledButton.icon(
                                        onPressed: () =>
                                            state.downloadLocalModel(model),
                                        icon: const Icon(
                                            Icons.download_rounded,
                                            size: 16),
                                        label: const Text('Download'),
                                      ),
                                      if (!isSelected)
                                        OutlinedButton(
                                          onPressed: () =>
                                              state.selectActiveLocalModel(
                                                  model.id),
                                          child: const Text('Select'),
                                        ),
                                    ],
                                  ],
                                ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
                ],
              ),
              const SizedBox(height: 10),

              _SettingsAccordion(
                icon: Icons.cloud_outlined,
                title: strings.isChinese
                    ? '云端 AI 与语音服务商'
                    : 'Cloud AI & Speech Providers',
                subtitle: strings.isChinese
                    ? 'OpenAI、Azure OpenAI、Azure STT、Claude、Gemini、Deepgram'
                    : 'OpenAI, Azure OpenAI, Azure STT, Claude, Gemini & Deepgram',
                children: [
              // AI Providers & Per-Operation Routing + Ollama /api/ps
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
                              'AI Providers & Per-Operation Routing',
                              style: Theme.of(context).textTheme.titleMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonalIcon(
                            onPressed: () => _openProviderDialog(context),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Add Provider'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ...AiOperation.values.map((op) {
                        final rawSelected =
                            settings.operationProviderMap[op.name] ??
                                'builtin-local';
                        final selectedId = state.providers
                                .any((p) => p.id == rawSelected)
                            ? rawSelected
                            : (state.providers.isNotEmpty
                                ? state.providers.first.id
                                : 'builtin-local');
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final dropdown = DropdownButtonFormField<String>(
                                initialValue: selectedId,
                                isExpanded: true,
                                isDense: true,
                                items: state.providers
                                    .map((p) => DropdownMenuItem(
                                          value: p.id,
                                          child: Text(
                                            '${p.name}${p.isLocal ? ' (Local)' : ' (Cloud)'}',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) {
                                    state.updateOperationProvider(op, v);
                                  }
                                },
                              );
                              if (constraints.maxWidth < 460) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(op.label),
                                    const SizedBox(height: 6),
                                    dropdown,
                                  ],
                                );
                              }
                              return Row(
                                children: [
                                  Expanded(child: Text(op.label)),
                                  SizedBox(width: 260, child: dropdown),
                                ],
                              );
                            },
                          ),
                        );
                      }),
                      const Divider(height: 24),
                      ...state.providers.map((provider) {
                        final probe = state.providerProbes[provider.id];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(provider.name,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            '${provider.baseUrl} · model: ${provider.modelId}${probe != null ? '\n${probe.message}' : ''}',
                          ),
                          trailing: Wrap(
                            spacing: 6,
                            children: [
                              OutlinedButton(
                                onPressed: () => state.probeProvider(provider),
                                child: const Text('Test'),
                              ),
                              IconButton(
                                tooltip: 'Edit Provider',
                                onPressed: () => _openProviderDialog(
                                  context,
                                  existing: provider,
                                ),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                              if (provider.id != 'builtin-local')
                                IconButton(
                                  tooltip: 'Remove Provider',
                                  onPressed: state.isBusy
                                      ? null
                                      : () async {
                                          final ok = await _confirmAction(
                                            context,
                                            title: 'Remove AI Provider',
                                            message:
                                                'Remove provider "${provider.name}"? Operations routed to it will fall back to the default local engine.',
                                            confirmLabel: 'Remove',
                                          );
                                          if (ok) {
                                            await state
                                                .deleteProvider(provider.id);
                                          }
                                        },
                                  icon: const Icon(Icons.delete_outline,
                                      size: 18),
                                ),
                            ],
                          ),
                        );
                      }),
                      const Divider(height: 24),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Ollama Loaded Models (/api/ps)',
                              style: Theme.of(context).textTheme.titleSmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: state.refreshOllamaRunningModels,
                            icon: const Icon(Icons.refresh, size: 15),
                            label: const Text('Refresh /api/ps'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (state.ollamaRunningModels.isEmpty)
                        Text(
                          'No Ollama models currently loaded in VRAM/RAM (or Ollama is offline).',
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      else
                        ...state.ollamaRunningModels.map((om) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(om.name,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                'Size: ${om.sizeLabel} · VRAM: ${_formatBytes(om.sizeVramBytes)}',
                              ),
                              trailing: OutlinedButton(
                                onPressed: () =>
                                    state.unloadOllamaModel(om.name),
                                child: const Text('Unload'),
                              ),
                            )),
                    ],
                  ),
                ),
              ),
                ],
              ),
              const SizedBox(height: 10),

              _SettingsAccordion(
                icon: Icons.ios_share_rounded,
                title: strings.isChinese
                    ? '导出、分享与通知'
                    : 'Export, Sharing & Notifications',
                subtitle: strings.isChinese
                    ? '自动导出规则、分享链接与消息通知通道'
                    : 'Auto-export rules, share branding & notification channels',
                children: [
              // Export Destinations, Auto-Export Rules & History
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            strings.isChinese
                                ? '导出目标、自动规则与历史'
                                : 'Export Destinations, Rules & History',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () =>
                                    _openExportDestinationDialog(context),
                                icon: const Icon(Icons.add_link_rounded,
                                    size: 15),
                                label: Text(strings.isChinese
                                    ? '添加目标'
                                    : 'Add Destination'),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: () => _openExportRuleDialog(context),
                                icon: const Icon(Icons.rule_rounded, size: 15),
                                label: Text(
                                    strings.isChinese ? '添加规则' : 'Add Rule'),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Route finished sessions automatically to local folders, Obsidian vaults, or webhooks/Notion/Linear/Slack (remote destinations honor Private AI Mode).',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Text('Destinations (${state.exportDestinations.length})',
                          style: Theme.of(context).textTheme.titleSmall),
                      if (state.exportDestinations.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            'No export destinations configured.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        )
                      else
                        ...state.exportDestinations.map((d) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('${d.name} (${d.kind.name})',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text(d.targetPathOrUrl),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit Destination',
                                    onPressed: () =>
                                        _openExportDestinationDialog(
                                      context,
                                      existing: d,
                                    ),
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 18),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete Destination',
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            final ok = await _confirmAction(
                                              context,
                                              title: 'Delete Export Destination',
                                              message:
                                                  'Delete export destination "${d.name}"?',
                                            );
                                            if (ok) {
                                              await state
                                                  .deleteExportDestination(d.id);
                                            }
                                          },
                                    icon: const Icon(Icons.delete_outline,
                                        size: 18),
                                  ),
                                ],
                              ),
                            )),
                      const Divider(height: 20),
                      Text('Auto-Export Rules (${state.exportRules.length})',
                          style: Theme.of(context).textTheme.titleSmall),
                      if (state.exportRules.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            'No export rules configured.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        )
                      else
                        ...state.exportRules.map((r) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(r.name,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                '${r.format.toUpperCase()} · ${r.anonymize ? 'Anonymized' : 'Full PII'} · ${r.autoOnSessionEnd ? 'Auto on session end' : 'Manual'}',
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit Rule',
                                    onPressed: () => _openExportRuleDialog(
                                      context,
                                      existing: r,
                                    ),
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 18),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete Rule',
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            final ok = await _confirmAction(
                                              context,
                                              title: 'Delete Export Rule',
                                              message:
                                                  'Delete export rule "${r.name}"?',
                                            );
                                            if (ok) {
                                              await state.deleteExportRule(r.id);
                                            }
                                          },
                                    icon: const Icon(Icons.delete_outline,
                                        size: 18),
                                  ),
                                ],
                              ),
                            )),
                      const Divider(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Export History (${state.exportHistory.length})',
                              style: Theme.of(context).textTheme.titleSmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (state.exportHistory.isNotEmpty)
                            TextButton(
                              onPressed: state.isBusy
                                  ? null
                                  : () async {
                                      final ok = await _confirmAction(
                                        context,
                                        title: 'Clear Export History',
                                        message:
                                            'Clear all ${state.exportHistory.length} recorded export log entries? Already exported files remain on disk.',
                                        confirmLabel: 'Clear',
                                      );
                                      if (ok) {
                                        await state.clearExportHistory();
                                      }
                                    },
                              child: const Text('Clear History'),
                            ),
                        ],
                      ),
                      if (state.exportHistory.isEmpty)
                        Text(
                          'No exports recorded yet.',
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      else
                        ...state.exportHistory.take(8).map((h) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                h.status == 'succeeded'
                                    ? Icons.check_circle_outline
                                    : Icons.error_outline,
                                size: 18,
                                color: h.status == 'succeeded'
                                    ? c.decisionGreen
                                    : c.taskRose,
                              ),
                              title: Text(
                                '${h.sessionTitle} (${h.format.toUpperCase()})',
                                style: const TextStyle(fontSize: 13),
                              ),
                              subtitle: Text(
                                '${h.destinationName} · ${h.status} · ${h.outputLocation.isNotEmpty ? h.outputLocation : h.detail}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            )),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Share Branding & Revocable Share Links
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
                              'Share Branding & Revocable Links (${state.shareLinks.length})',
                              style: Theme.of(context).textTheme.titleMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonalIcon(
                            onPressed: () => _openShareBrandingDialog(context),
                            icon: const Icon(Icons.palette_outlined, size: 16),
                            label: const Text('Edit Branding'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Brand: ${settings.shareBranding.brandName}'
                        '${settings.shareBranding.handle.isNotEmpty ? ' (${settings.shareBranding.handle})' : ''} · '
                        'Accent: ${settings.shareBranding.accentHex} · '
                        'Default PII redaction: ${settings.shareBranding.hideParticipantNames ? 'On' : 'Off'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      if (state.shareLinks.isEmpty)
                        Text(
                          'No branded share files published yet. Use "Share" inside any session or note to generate one.',
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      else
                        ...state.shareLinks.take(10).map((link) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                link.revoked
                                    ? Icons.link_off_rounded
                                    : Icons.share_outlined,
                                size: 18,
                                color: link.revoked ? c.inkMuted : c.accent,
                              ),
                              title: Text(
                                '${link.title} (${link.format.toUpperCase()}${link.anonymized ? ', anonymized' : ''})',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  decoration: link.revoked
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              subtitle: Text(
                                link.revoked
                                    ? 'Revoked · local file deleted'
                                    : link.filePath,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: link.revoked
                                  ? const Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text('Revoked',
                                          style: TextStyle(fontSize: 11)),
                                    )
                                  : OutlinedButton(
                                      onPressed: state.isBusy
                                          ? null
                                          : () async {
                                              final ok = await _confirmAction(
                                                context,
                                                title: 'Revoke Share File',
                                                message:
                                                    'Revoke "${link.title}" and delete its local shared file?',
                                                confirmLabel: 'Revoke',
                                              );
                                              if (ok) {
                                                await state
                                                    .revokeShareLink(link.id);
                                              }
                                            },
                                      child: const Text('Revoke'),
                                    ),
                            )),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Notification Channels (Slack, Discord, Telegram, Webhook, System)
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
                              'Notification Channels (${state.notificationChannels.length})',
                              style: Theme.of(context).textTheme.titleMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonalIcon(
                            onPressed: () =>
                                _openNotificationChannelDialog(context),
                            icon: const Icon(
                                Icons.notifications_active_outlined,
                                size: 16),
                            label: const Text('Add Channel'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Deliver session summaries, generated briefs, and calendar reminders via System, Slack, Discord, Telegram, or Webhook. Private AI Mode blocks remote webhooks.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      if (state.notificationChannels.isEmpty)
                        Text(
                          'No notification channels configured.',
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      else
                        ...state.notificationChannels.map((ch) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('${ch.name} (${ch.kind.name})',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                '${ch.endpointOrChatId.isEmpty ? 'Local desktop' : ch.endpointOrChatId}'
                                '${ch.lastStatus.isNotEmpty ? '\nLast: ${ch.lastStatus}' : ''}',
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  OutlinedButton(
                                    onPressed: () =>
                                        state.testNotificationChannel(ch.id),
                                    child: const Text('Test'),
                                  ),
                                  IconButton(
                                    tooltip: 'Edit Channel',
                                    onPressed: () =>
                                        _openNotificationChannelDialog(
                                      context,
                                      existing: ch,
                                    ),
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 18),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete Channel',
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            final ok = await _confirmAction(
                                              context,
                                              title: 'Delete Notification Channel',
                                              message:
                                                  'Delete notification channel "${ch.name}"?',
                                            );
                                            if (ok) {
                                              await state
                                                  .deleteNotificationChannel(
                                                      ch.id);
                                            }
                                          },
                                    icon: const Icon(Icons.delete_outline,
                                        size: 18),
                                  ),
                                ],
                              ),
                            )),
                    ],
                  ),
                ),
              ),
                ],
              ),
              const SizedBox(height: 10),

              _SettingsAccordion(
                icon: Icons.shield_outlined,
                title: strings.isChinese
                    ? '加密保险库、备份同步与开发者 MCP'
                    : 'Vault, Backup, Sync & Developer MCP',
                subtitle: strings.isChinese
                    ? 'PIN 加密、ZIP 备份、WebDAV/局域网同步与 MCP 集成'
                    : 'Encrypted vault, ZIP backup, WebDAV/LAN sync & MCP',
                children: [
              // Local MCP Server (Claude Desktop & Cursor Integration)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            strings.isChinese
                                ? '本地 MCP 服务（AI 代理集成）'
                                : 'Local MCP Server (AI Agent Integration)',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            avatar: Icon(
                              state.mcpServer.isRunning
                                  ? Icons.check_circle_rounded
                                  : Icons.stop_circle_outlined,
                              size: 15,
                              color: state.mcpServer.isRunning
                                  ? c.decisionGreen
                                  : c.inkSecondary,
                            ),
                            label: Text(
                              state.mcpServer.isRunning
                                  ? 'Running :${state.mcpServer.port} (${state.mcpServer.handledRequests} req)'
                                  : 'Stopped (port ${settings.mcpServerPort})',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Loopback-only JSON-RPC 2.0 MCP server (${state.mcpServer.endpointUrl}) + stdio CLI (bin/voxbar_mcp.dart) exposing TalkBar-compatible tools: '
                        '${VoxBarMcpEngine.toolDescriptors.map((t) => '${t.name}/${t.talkbarAlias}').join(', ')}.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (state.mcpServer.isRunning)
                            OutlinedButton.icon(
                              onPressed: state.stopMcpServer,
                              icon: const Icon(Icons.stop_rounded, size: 16),
                              label: const Text('Stop MCP Server'),
                            )
                          else
                            FilledButton.icon(
                              onPressed: () => state.startMcpServer(
                                port: settings.mcpServerPort,
                              ),
                              icon: const Icon(Icons.play_arrow_rounded,
                                  size: 16),
                              label: const Text('Start MCP Server'),
                            ),
                          OutlinedButton.icon(
                            onPressed: () => _openMcpPortDialog(context),
                            icon: const Icon(Icons.settings_ethernet, size: 16),
                            label: Text('Port ${settings.mcpServerPort}'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(
                                  text: state.claudeDesktopMcpConfig,
                                ),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Copied Claude Desktop MCP config JSON.',
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 15),
                            label: const Text('Copy Claude Desktop Config'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: state.cursorMcpConfig),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Copied Cursor MCP config JSON.',
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 15),
                            label: const Text('Copy Cursor Config'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Platform Audio, Auto-Retention, ZIP & JSON Backup, Local Storage
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Platform Audio, Retention & Local Backup',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(
                        '${cap.platformName} · ${cap.explanation}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Local SQLite Vault: ${state.databasePath}',
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 12),
                      ),
                      const Divider(height: 22),
                      Text('Auto-Retention Policies',
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 8),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final trashDropdown = DropdownButtonFormField<int>(
                            initialValue: const [0, 7, 14, 30, 90]
                                    .contains(settings.trashRetentionDays)
                                ? settings.trashRetentionDays
                                : 30,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Auto-Purge Trash After',
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(value: 0, child: Text('Never')),
                              DropdownMenuItem(value: 7, child: Text('7 days')),
                              DropdownMenuItem(
                                  value: 14, child: Text('14 days')),
                              DropdownMenuItem(
                                  value: 30, child: Text('30 days')),
                              DropdownMenuItem(
                                  value: 90, child: Text('90 days')),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                state.updateSettings(
                                  settings.copyWith(trashRetentionDays: v),
                                );
                              }
                            },
                          );
                          final audioDropdown = DropdownButtonFormField<int>(
                            initialValue: const [0, 7, 30, 90, 365]
                                    .contains(settings.audioRetentionDays)
                                ? settings.audioRetentionDays
                                : 0,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Auto-Clean Local Audio After',
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: 0, child: Text('Keep forever')),
                              DropdownMenuItem(value: 7, child: Text('7 days')),
                              DropdownMenuItem(
                                  value: 30, child: Text('30 days')),
                              DropdownMenuItem(
                                  value: 90, child: Text('90 days')),
                              DropdownMenuItem(
                                  value: 365, child: Text('365 days')),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                state.updateSettings(
                                  settings.copyWith(audioRetentionDays: v),
                                );
                              }
                            },
                          );
                          final purgeBtn = OutlinedButton.icon(
                            onPressed: state.applyRetentionPolicies,
                            icon: const Icon(Icons.cleaning_services_outlined,
                                size: 15),
                            label: Text(
                              state.lastAutoPurgedCount > 0
                                  ? 'Purge Now (${state.lastAutoPurgedCount})'
                                  : 'Purge Now',
                            ),
                          );
                          if (constraints.maxWidth < 560) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                trashDropdown,
                                const SizedBox(height: 10),
                                audioDropdown,
                                const SizedBox(height: 10),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: purgeBtn,
                                ),
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: trashDropdown),
                              const SizedBox(width: 12),
                              Expanded(child: audioDropdown),
                              const SizedBox(width: 12),
                              purgeBtn,
                            ],
                          );
                        },
                      ),
                      const Divider(height: 22),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: state.isBusy
                                ? null
                                : () async {
                                    try {
                                      final summary =
                                          await state.exportFullZipBackup();
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'ZIP backup written (${summary.mediaFilesCount} media files, ${(summary.totalBytes / 1024).toStringAsFixed(1)} KB): ${summary.archivePath}',
                                            ),
                                          ),
                                        );
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content:
                                                Text('ZIP export failed: $e'),
                                          ),
                                        );
                                      }
                                    }
                                  },
                            icon: const Icon(Icons.folder_zip_outlined,
                                size: 17),
                            label: const Text('Export Full ZIP Backup'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _importZipBackupDialog(context),
                            icon: const Icon(Icons.unarchive_outlined,
                                size: 17),
                            label: const Text('Restore ZIP Backup'),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () => _exportBackupDialog(context),
                            icon: const Icon(Icons.backup_outlined, size: 17),
                            label: const Text('Export JSON Backup'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _importBackupDialog(context),
                            icon: const Icon(Icons.restore_outlined, size: 17),
                            label: const Text('Restore Backup JSON'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // v5/v6 Card 1: Encrypted Vault, OS Keystore Sealing & .voxvault
              _buildVaultSecurityCard(context),
              const SizedBox(height: 18),

              // v6 Card: Zero-Knowledge Encrypted Sync (WebDAV + LAN Wi-Fi)
              _buildEncryptedSyncCard(context),
              const SizedBox(height: 18),

              // v5 Card 2: Microphone Self-Test
              _buildMicSelfTestCard(context),
              const SizedBox(height: 18),

              // v5 Card 3: Native Desktop & OS Platform Bridges
              _buildNativePlatformCard(context),
              const SizedBox(height: 18),

              // v5 Card 4: Mobile In-Process Local AI Engines (Dart FFI)
              _buildMobileFfiCard(context),
              const SizedBox(height: 18),

              // v5/v6 Card 5: External Export Connectors (Obsidian / Notion / Slack / Teams / Telegram)
              _buildExternalConnectorsCard(context),
              const SizedBox(height: 18),

              // v6 Card: Installed AI Tools & One-Click MCP Config
              _buildInstalledAiToolsCard(context),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVaultSecurityCard(BuildContext context) {
    final c = context.vox;
    final vc = widget.state.vaultConfig;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final hasKeystore = vc.keystoreSealed;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.shield_outlined, size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        strings.vaultCardTitle,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    Chip(
                      label: Text(
                        vc.appLockEnabled
                            ? 'Locked after ${vc.autoLockMinutes}m idle'
                            : 'App Lock Off',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                    if (hasKeystore)
                      Chip(
                        avatar: Icon(Icons.verified_user_outlined,
                            size: 14, color: c.accent),
                        label: Text(
                          strings.vaultKeystoreActive,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Protect local transcripts with a PBKDF2-HMAC-SHA256 passphrase + optional OS biometrics, seal SQLite database at rest with an OS Keystore master key, and export/restore tamper-evident encrypted .voxvault archives.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => _showConfigureVaultDialog(context),
                  icon: const Icon(Icons.key_rounded, size: 16),
                  label: Text(vc.appLockEnabled
                      ? 'Update Vault Passphrase'
                      : 'Enable Vault App Lock'),
                ),
                if (vc.appLockEnabled) ...[
                  OutlinedButton.icon(
                    onPressed: () => widget.state.lockVaultNow(),
                    icon: const Icon(Icons.lock_rounded, size: 16),
                    label: const Text('Lock Now'),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.state.isBusy
                        ? null
                        : () async {
                            final ok = await _confirmAction(
                              context,
                              title: 'Disable Vault App Lock',
                              message:
                                  'Disable passphrase app lock? The app will open without prompting for your passphrase.',
                              confirmLabel: 'Disable Lock',
                            );
                            if (ok) {
                              await widget.state.disableVaultPassphrase();
                            }
                          },
                    icon: const Icon(Icons.lock_open_outlined, size: 16),
                    label: const Text('Disable Lock'),
                  ),
                ],
                FilledButton.tonalIcon(
                  onPressed: () => widget.state.enableKeystoreVaultSealing(),
                  icon: const Icon(Icons.vpn_key_outlined, size: 16),
                  label: Text(strings.vaultKeystoreEnable),
                ),
                OutlinedButton.icon(
                  onPressed: () => widget.state.sealDatabaseNow(),
                  icon: const Icon(Icons.enhanced_encryption_rounded, size: 16),
                  label: Text(strings.vaultSealDbNow),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _showExportVoxVaultDialog(context),
                  icon: const Icon(Icons.enhanced_encryption_outlined, size: 16),
                  label: const Text('Export .voxvault'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showImportVoxVaultDialog(context),
                  icon: const Icon(Icons.no_encryption_gmailerrorred_outlined,
                      size: 16),
                  label: const Text('Restore .voxvault'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEncryptedSyncCard(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final cfg = state.syncPeerConfig;
    final strings = VoxStrings.of(state.settings.uiLocale);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.sync_lock_rounded, size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        strings.syncCardTitle,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                Chip(
                  label: Text(
                    state.lanSyncServerRunning
                        ? 'LAN :${state.lanSyncPort} · ${state.lanSyncPairingCode ?? ""}'
                        : (cfg.lastSyncStatus.isNotEmpty
                            ? cfg.lastSyncStatus
                            : 'Idle'),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              strings.syncCardDesc,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (state.lanSyncServerRunning &&
                state.lanSyncAddresses.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border),
                ),
                child: SelectableText(
                  'LAN Endpoints: ${state.lanSyncAddresses.map((a) => 'http://$a:${state.lanSyncPort}').join('  |  ')}\nPairing Code: ${state.lanSyncPairingCode ?? ''}',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () => _showWebDavSyncDialog(context),
                  icon: const Icon(Icons.cloud_sync_outlined, size: 16),
                  label: Text(strings.syncWebDavTitle),
                ),
                OutlinedButton.icon(
                  onPressed: state.isBusy
                      ? null
                      : () => _showSyncPassphraseDialog(
                            context,
                            title: '${strings.syncWebDavTitle} · ${strings.syncPush}',
                            onSubmit: (pass) =>
                                state.pushEncryptedSyncToWebDav(
                                    passphrase: pass),
                          ),
                  icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                  label: Text('${strings.syncPush} (WebDAV)'),
                ),
                OutlinedButton.icon(
                  onPressed: state.isBusy
                      ? null
                      : () => _showSyncPassphraseDialog(
                            context,
                            title: '${strings.syncWebDavTitle} · ${strings.syncPull}',
                            onSubmit: (pass) =>
                                state.pullEncryptedSyncFromWebDav(
                                    passphrase: pass),
                          ),
                  icon: const Icon(Icons.cloud_download_outlined, size: 16),
                  label: Text('${strings.syncPull} (WebDAV)'),
                ),
                FilledButton.icon(
                  onPressed: state.lanSyncServerRunning
                      ? () => state.stopLanSyncServer()
                      : () => _showSyncPassphraseDialog(
                            context,
                            title: strings.syncStartLanServer,
                            onSubmit: (pass) =>
                                state.startLanSyncServer(passphrase: pass),
                          ),
                  icon: Icon(
                    state.lanSyncServerRunning
                        ? Icons.stop_circle_outlined
                        : Icons.wifi_tethering_rounded,
                    size: 16,
                  ),
                  label: Text(state.lanSyncServerRunning
                      ? strings.syncStopLanServer
                      : strings.syncStartLanServer),
                ),
                OutlinedButton.icon(
                  onPressed: state.isBusy
                      ? null
                      : () => _showLanPeerSyncDialog(context, isPush: true),
                  icon: const Icon(Icons.send_to_mobile_outlined, size: 16),
                  label: Text('${strings.syncPush} (${strings.syncLanTitle})'),
                ),
                OutlinedButton.icon(
                  onPressed: state.isBusy
                      ? null
                      : () => _showLanPeerSyncDialog(context, isPush: false),
                  icon: const Icon(Icons.download_for_offline_outlined,
                      size: 16),
                  label: Text('${strings.syncPull} (${strings.syncLanTitle})'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showWebDavSyncDialog(BuildContext context) async {
    final cfg = widget.state.syncPeerConfig;
    final urlCtrl = TextEditingController(text: cfg.webdavUrl);
    final userCtrl = TextEditingController(text: cfg.webdavUsername);
    final passCtrl = TextEditingController(text: cfg.webdavPassword);
    final remoteCtrl = TextEditingController(text: cfg.webdavRemotePath);
    var enabled = cfg.webdavEnabled;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('WebDAV Encrypted Vault Sync'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Enable WebDAV Sync'),
                      value: enabled,
                      onChanged: (v) => setDialogState(() => enabled = v),
                    ),
                    TextField(
                      controller: urlCtrl,
                      decoration: const InputDecoration(
                        labelText:
                            'WebDAV Base URL (Nextcloud / OwnCloud / Nutstore)',
                        hintText:
                            'https://cloud.example.com/remote.php/dav/files/user',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: userCtrl,
                      decoration: const InputDecoration(labelText: 'Username'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'App Password (stored in OS Keystore)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: remoteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Remote Vault File Path',
                      ),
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
                  await widget.state.saveSyncPeerConfig(
                    cfg.copyWith(
                      webdavEnabled: enabled,
                      webdavUrl: urlCtrl.text.trim(),
                      webdavUsername: userCtrl.text.trim(),
                      webdavPassword: passCtrl.text,
                      webdavRemotePath: remoteCtrl.text.trim().isEmpty
                          ? '/VoxBar/voxbar_sync.voxvault'
                          : remoteCtrl.text.trim(),
                    ),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      urlCtrl.dispose();
      userCtrl.dispose();
      passCtrl.dispose();
      remoteCtrl.dispose();
    }
  }

  Future<void> _showSyncPassphraseDialog(
    BuildContext context, {
    required String title,
    required Future<Object?> Function(String passphrase) onSubmit,
  }) async {
    final passCtrl = TextEditingController();
    String? errorText;
    String? submittedPassphrase;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(title),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'Zero-Knowledge Vault Passphrase (min 4 chars)',
                  errorText: errorText,
                ),
                onChanged: (_) {
                  if (errorText != null) {
                    setDialogState(() => errorText = null);
                  }
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (passCtrl.text.length < 4) {
                    setDialogState(
                        () => errorText = 'Passphrase must be at least 4 characters.');
                    return;
                  }
                  submittedPassphrase = passCtrl.text;
                  Navigator.pop(ctx);
                },
                child: const Text('Continue'),
              ),
            ],
          ),
        ),
      );
    } finally {
      passCtrl.dispose();
    }
    if (submittedPassphrase != null) {
      await onSubmit(submittedPassphrase!);
    }
  }

  Future<void> _showLanPeerSyncDialog(
    BuildContext context, {
    required bool isPush,
  }) async {
    final cfg = widget.state.syncPeerConfig;
    final parsed = Uri.tryParse(cfg.lanPeerUrl);
    final hostCtrl = TextEditingController(
      text: parsed != null && parsed.host.isNotEmpty
          ? parsed.host
          : '192.168.1.10',
    );
    final portCtrl = TextEditingController(
      text: (parsed != null && parsed.hasPort ? parsed.port : cfg.lanServerPort)
          .toString(),
    );
    final codeCtrl = TextEditingController(text: cfg.lanPairingCode);
    final passCtrl = TextEditingController();
    String? errorText;
    String? host;
    int? port;
    String? code;
    String? passphrase;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(
                isPush ? 'Push Vault to LAN Peer' : 'Pull Vault from LAN Peer'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: hostCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Peer LAN IP / Hostname',
                        hintText: '192.168.1.42',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Peer Port'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: codeCtrl,
                      decoration:
                          const InputDecoration(labelText: '6-Digit Pairing Code'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'Vault Encryption Passphrase',
                        errorText: errorText,
                      ),
                      onChanged: (_) {
                        if (errorText != null) {
                          setDialogState(() => errorText = null);
                        }
                      },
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
                onPressed: () {
                  final trimmedHost = hostCtrl.text.trim();
                  final parsedPort = int.tryParse(portCtrl.text.trim());
                  if (trimmedHost.isEmpty) {
                    setDialogState(() => errorText = 'Enter a peer LAN host.');
                    return;
                  }
                  if (parsedPort == null ||
                      parsedPort < 1 ||
                      parsedPort > 65535) {
                    setDialogState(
                        () => errorText = 'Enter a valid port (1–65535).');
                    return;
                  }
                  if (passCtrl.text.length < 4) {
                    setDialogState(
                        () => errorText = 'Passphrase must be at least 4 characters.');
                    return;
                  }
                  host = trimmedHost;
                  port = parsedPort;
                  code = codeCtrl.text.trim();
                  passphrase = passCtrl.text;
                  Navigator.pop(ctx);
                },
                child: Text(isPush ? 'Push' : 'Pull'),
              ),
            ],
          ),
        ),
      );
    } finally {
      hostCtrl.dispose();
      portCtrl.dispose();
      codeCtrl.dispose();
      passCtrl.dispose();
    }

    if (host != null && port != null && passphrase != null) {
      if (isPush) {
        await widget.state.pushEncryptedSyncToLanPeer(
          peerHost: host!,
          peerPort: port!,
          pairingCode: code ?? '',
          passphrase: passphrase!,
        );
      } else {
        await widget.state.pullEncryptedSyncFromLanPeer(
          peerHost: host!,
          peerPort: port!,
          pairingCode: code ?? '',
          passphrase: passphrase!,
        );
      }
    }
  }

  Widget _buildInstalledAiToolsCard(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final tools = state.installedAiTools;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.extension_outlined, size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        strings.aiToolsCardTitle,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                OutlinedButton.icon(
                  onPressed: () => state.refreshInstalledAiTools(),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(strings.aiToolsRefresh),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              strings.aiToolsCardDesc,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (tools.isEmpty)
              Text(
                'Click "${strings.aiToolsRefresh}" to scan installed local AI tools.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: tools.map((tool) {
                  return Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: tool.installed ? c.accentSoft : c.elevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: tool.installed ? c.accent : c.border,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          tool.installed
                              ? Icons.check_circle_outline
                              : Icons.radio_button_unchecked,
                          size: 15,
                          color: tool.installed ? c.accent : c.inkMuted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            tool.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (tool.supportsMcp) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () {
                              final snippet =
                                  state.mcpConfigSnippetForTool(tool.id);
                              Clipboard.setData(ClipboardData(text: snippet));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      'Copied MCP JSON for ${tool.name}'),
                                ),
                              );
                            },
                            child: Text(strings.aiToolsCopyMcp,
                                style: const TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ],
                    ),
                  );
                }).toList(),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showConfigureVaultDialog(BuildContext context) async {
    final passCtrl = TextEditingController();
    final minCtrl = TextEditingController(
      text: widget.state.vaultConfig.autoLockMinutes.toString(),
    );
    var biometric = widget.state.vaultConfig.biometricEnabled;
    String? errorText;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Configure Local Vault Lock'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'Vault Passphrase (min 4 characters)',
                        errorText: errorText,
                      ),
                      onChanged: (_) {
                        if (errorText != null) {
                          setDialogState(() => errorText = null);
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: minCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText:
                            'Auto-lock after idle minutes (0 = manual only)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Allow Biometric Unlock'),
                      subtitle: const Text(
                          'Windows Hello / Face ID / BiometricPrompt'),
                      value: biometric,
                      onChanged: (v) => setDialogState(() => biometric = v),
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
                  if (passCtrl.text.length < 4) {
                    setDialogState(
                        () => errorText = 'Passphrase must be at least 4 characters.');
                    return;
                  }
                  final mins = int.tryParse(minCtrl.text.trim()) ?? 15;
                  await widget.state.enableVaultPassphrase(
                    passphrase: passCtrl.text,
                    biometricEnabled: biometric,
                    autoLockMinutes: mins.clamp(0, 1440),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Save Passphrase'),
              ),
            ],
          ),
        ),
      );
    } finally {
      passCtrl.dispose();
      minCtrl.dispose();
    }
  }

  Future<void> _showExportVoxVaultDialog(BuildContext context) async {
    final pathCtrl = TextEditingController(
      text: '/tmp/voxbar_backup.voxvault',
    );
    final passCtrl = TextEditingController();
    String? errorText;
    String? destinationPath;
    String? passphrase;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Export Encrypted .voxvault Backup'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: pathCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Destination .voxvault path',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'Encryption passphrase (min 4 chars)',
                        errorText: errorText,
                      ),
                      onChanged: (_) {
                        if (errorText != null) {
                          setDialogState(() => errorText = null);
                        }
                      },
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
                onPressed: () {
                  final path = pathCtrl.text.trim();
                  if (path.isEmpty) {
                    setDialogState(() => errorText = 'Enter a destination path.');
                    return;
                  }
                  if (passCtrl.text.length < 4) {
                    setDialogState(
                        () => errorText = 'Passphrase must be at least 4 characters.');
                    return;
                  }
                  destinationPath = path;
                  passphrase = passCtrl.text;
                  Navigator.pop(ctx);
                },
                child: const Text('Encrypt & Export'),
              ),
            ],
          ),
        ),
      );
    } finally {
      pathCtrl.dispose();
      passCtrl.dispose();
    }
    if (destinationPath != null && passphrase != null) {
      try {
        await widget.state.exportEncryptedVaultBackupFile(
          destinationVaultPath: destinationPath!,
          passphrase: passphrase!,
        );
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Export failed: $e')),
          );
        }
      }
    }
  }

  Future<void> _showImportVoxVaultDialog(BuildContext context) async {
    final pathCtrl = TextEditingController(
      text: '/tmp/voxbar_backup.voxvault',
    );
    final passCtrl = TextEditingController();
    String? errorText;
    String? vaultPath;
    String? passphrase;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Restore Encrypted .voxvault Backup'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: pathCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Source .voxvault path',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'Decryption passphrase',
                        errorText: errorText,
                      ),
                      onChanged: (_) {
                        if (errorText != null) {
                          setDialogState(() => errorText = null);
                        }
                      },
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
                onPressed: () {
                  final path = pathCtrl.text.trim();
                  if (path.isEmpty) {
                    setDialogState(() => errorText = 'Enter a source path.');
                    return;
                  }
                  if (passCtrl.text.isEmpty) {
                    setDialogState(() => errorText = 'Enter the decryption passphrase.');
                    return;
                  }
                  vaultPath = path;
                  passphrase = passCtrl.text;
                  Navigator.pop(ctx);
                },
                child: const Text('Decrypt & Restore'),
              ),
            ],
          ),
        ),
      );
    } finally {
      pathCtrl.dispose();
      passCtrl.dispose();
    }
    if (vaultPath != null && passphrase != null) {
      try {
        await widget.state.importEncryptedVaultBackupFile(
          vaultPath: vaultPath!,
          passphrase: passphrase!,
        );
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Restore failed: $e')),
          );
        }
      }
    }
  }

  Widget _buildMicSelfTestCard(BuildContext context) {
    final c = context.vox;
    final res = widget.state.lastMicSelfTest;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.mic_external_on_outlined,
                        size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Microphone Self-Test & Audio Diagnostics',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                FilledButton.tonalIcon(
                  onPressed: widget.state.isBusy
                      ? null
                      : () => widget.state.runMicrophoneSelfTest(),
                  icon: const Icon(Icons.graphic_eq_rounded, size: 16),
                  label: const Text('Run Mic Self-Test'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Samples your active input device for 1.2s, measures RMS/peak levels, and verifies PCM capture readiness before a meeting.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (res != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${res.passed ? "PASS" : "CHECK INPUT"} · ${res.message}',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: res.passed ? c.decisionGreen : c.liveRed,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Peak RMS: ${res.peakRms.toStringAsFixed(4)} · Avg RMS: ${res.averageRms.toStringAsFixed(4)} · Samples: ${res.sampleCount}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNativePlatformCard(BuildContext context) {
    final c = context.vox;
    final caps = widget.state.nativePlatformCaps;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.desktop_windows_outlined, size: 18, color: c.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Desktop Tray, Global Hotkeys & Native OS Audio Bridge',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              caps?.summary ?? 'Native OS capabilities ready.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (caps != null)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    label: Text(
                      'Platform: ${caps.platform}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Chip(
                    label: Text(
                      'System Loopback: ${caps.supportsSystemLoopback ? "Supported" : "Fallback"}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Chip(
                    label: Text(
                      'Background Service: ${caps.supportsBackgroundService ? "Yes" : "No"}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Chip(
                    label: Text(
                      'Global Hotkeys: ${caps.supportsGlobalHotkeys ? "OS Native" : "In-App"}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Chip(
                    label: Text(
                      'Biometrics: ${caps.supportsBiometrics ? "Available" : "Passphrase"}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => widget.state.configureSystemTray(
                    enabled: !widget.state.trayConfigured,
                  ),
                  icon: Icon(
                    widget.state.trayConfigured
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_none_outlined,
                    size: 16,
                  ),
                  label: Text(widget.state.trayConfigured
                      ? 'Disable System Tray'
                      : 'Enable System Tray'),
                ),
                OutlinedButton.icon(
                  onPressed: () => widget.state.registerGlobalHotkey(
                    actionId: 'toggle_recording',
                    shortcut: 'Ctrl+Shift+R',
                  ),
                  icon: const Icon(Icons.keyboard_command_key_rounded,
                      size: 16),
                  label: const Text('Register Hotkeys'),
                ),
                OutlinedButton.icon(
                  onPressed: () => widget.state
                      .setDesktopAutoStart(!widget.state.autoStartEnabled),
                  icon: const Icon(Icons.power_settings_new_rounded, size: 16),
                  label: Text(widget.state.autoStartEnabled
                      ? 'Disable Launch at Login'
                      : 'Enable Launch at Login'),
                ),
              ],
            ),
            if (widget.state.hotkeyStatuses.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...widget.state.hotkeyStatuses.values.map(
                (hk) => Text(
                  '• ${hk.actionId} (${hk.shortcut}): ${hk.registered ? "Registered" : hk.errorMessage}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMobileFfiCard(BuildContext context) {
    final c = context.vox;
    final engines = widget.state.ffiEngineStatuses;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.memory_rounded, size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Mobile In-Process Local AI Engines (Dart FFI)',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                OutlinedButton.icon(
                  onPressed: () => widget.state.refreshMobileFfiEnginesAsync(),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Re-Probe FFI'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Probes bundled native C libraries (llama.cpp, whisper.cpp, sherpa-onnx) via dart:ffi for iOS & Android in-process offline inference.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (engines.isEmpty)
              Text(
                'No FFI engines probed yet. Tap "Re-Probe FFI" to check bundled native libraries.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              ...engines.map(
                (eng) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    eng.libraryLoaded
                        ? Icons.check_circle_outline
                        : Icons.info_outline,
                    size: 18,
                    color: eng.libraryLoaded ? c.decisionGreen : c.inkMuted,
                  ),
                  title: Text(
                    '${eng.engineName} (${eng.platform})',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(eng.message),
                  trailing: Text(
                    eng.libraryLoaded
                        ? '${eng.verifiedSymbols.length} symbol(s)'
                        : 'Not Bundled',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildExternalConnectorsCard(BuildContext context) {
    final c = context.vox;
    final connectors = widget.state.externalConnectorsList;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.hub_outlined, size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'External Export Connectors (${connectors.length})',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _showAddConnectorDialog(context),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add Connector'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Publish meeting summaries & action items to a local Obsidian vault (works offline in Private AI Mode) or to Notion, Slack, Teams, or a custom webhook.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (connectors.isEmpty)
              Text(
                'No external connectors configured yet. Add an Obsidian vault, Notion, Slack, Teams, or Telegram connector above.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              ...connectors.map(
                (conn) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    conn.kind.isLocalOnly
                        ? Icons.folder_outlined
                        : Icons.cloud_upload_outlined,
                    size: 18,
                    color: c.accent,
                  ),
                  title: Text(
                    '${conn.name} (${conn.kind.label})',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${conn.endpointOrPath} · ${conn.lastStatus}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: 'Delete Connector',
                    onPressed: widget.state.isBusy
                        ? null
                        : () async {
                            final ok = await _confirmAction(
                              context,
                              title: 'Delete External Connector',
                              message:
                                  'Delete connector "${conn.name}"? Existing exported notes remain untouched.',
                            );
                            if (ok) {
                              await widget.state
                                  .deleteExternalConnector(conn.id);
                            }
                          },
                    icon: const Icon(Icons.delete_outline, size: 18),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddConnectorDialog(BuildContext context) async {
    var kind = ExternalConnectorKind.obsidian;
    final nameCtrl = TextEditingController();
    final endpointCtrl = TextEditingController();
    final tokenCtrl = TextEditingController();
    final parentCtrl = TextEditingController();
    final folderCtrl = TextEditingController(text: 'VoxBar Meetings');
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    String? telegramProbeStatus;
    var detectedChats = <TelegramChatCandidate>[];

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Add External Export Connector'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<ExternalConnectorKind>(
                      initialValue: kind,
                      decoration:
                          const InputDecoration(labelText: 'Connector Type'),
                      items: ExternalConnectorKind.values
                          .map((k) =>
                              DropdownMenuItem(value: k, child: Text(k.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => kind = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: 'Connector Name',
                        hintText: kind == ExternalConnectorKind.telegram
                            ? 'My Telegram Notes'
                            : 'Team Obsidian Vault',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: endpointCtrl,
                      decoration: InputDecoration(
                        labelText: kind == ExternalConnectorKind.obsidian
                            ? 'Local Obsidian Vault Directory Path'
                            : (kind == ExternalConnectorKind.telegram
                                ? 'Telegram Chat ID (e.g. -1001234567890)'
                                : 'Endpoint / Webhook URL'),
                        hintText: kind == ExternalConnectorKind.obsidian
                            ? '/home/user/ObsidianVault'
                            : (kind == ExternalConnectorKind.telegram
                                ? 'Click Auto-Detect Chats or paste numeric chat_id'
                                : 'https://hooks.slack.com/services/...'),
                      ),
                    ),
                    if (kind == ExternalConnectorKind.obsidian) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: folderCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Subfolder inside Vault',
                        ),
                      ),
                    ],
                    if (kind == ExternalConnectorKind.notion) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: tokenCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Notion Integration Token',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: parentCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Parent Database or Page ID',
                        ),
                      ),
                    ],
                    if (kind == ExternalConnectorKind.telegram) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: tokenCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Telegram Bot Token (from @BotFather)',
                          hintText: '123456789:ABCdef...',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () async {
                              final msg = await widget.state
                                  .probeTelegramBot(tokenCtrl.text.trim());
                              if (!ctx.mounted) return;
                              setDialogState(() => telegramProbeStatus = msg);
                            },
                            icon: const Icon(Icons.verified_outlined, size: 15),
                            label: Text(strings.telegramProbeBot),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () async {
                              final chats = await widget.state
                                  .detectTelegramChats(tokenCtrl.text.trim());
                              if (!ctx.mounted) return;
                              setDialogState(() => detectedChats = chats);
                            },
                            icon: const Icon(Icons.search_rounded, size: 15),
                            label: Text(strings.telegramDetectChats),
                          ),
                        ],
                      ),
                      if (telegramProbeStatus != null) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            telegramProbeStatus!,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                      if (detectedChats.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: detectedChats
                              .map((ch) => ActionChip(
                                    label: Text('${ch.title} (${ch.chatId})'),
                                    onPressed: () {
                                      endpointCtrl.text = ch.chatId;
                                      if (nameCtrl.text.trim().isEmpty) {
                                        nameCtrl.text = ch.title;
                                      }
                                    },
                                  ))
                              .toList(),
                        ),
                      ],
                    ],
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
                      endpointCtrl.text.trim().isEmpty) {
                    return;
                  }
                  final conn = ExternalConnectorRecord(
                    id: 'conn_${DateTime.now().millisecondsSinceEpoch}',
                    kind: kind,
                    name: nameCtrl.text.trim(),
                    endpointOrPath: endpointCtrl.text.trim(),
                    apiToken: tokenCtrl.text.trim(),
                    databaseOrParentId: parentCtrl.text.trim(),
                    channelOrFolder: folderCtrl.text.trim(),
                    createdAt: DateTime.now(),
                  );
                  await widget.state.saveExternalConnector(conn);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Save Connector'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      endpointCtrl.dispose();
      tokenCtrl.dispose();
      parentCtrl.dispose();
      folderCtrl.dispose();
    }
  }
}

class _ModelQuickRow extends StatelessWidget {
  const _ModelQuickRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.ready,
    required this.strings,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool ready;
  final VoxStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final badgeColor = ready ? c.success : c.warning;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Icon(icon, size: 19, color: c.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                ready ? strings.modelReady : strings.modelNeedsSetup,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: badgeColor,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, size: 18, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}

class _SettingsAccordion extends StatelessWidget {
  const _SettingsAccordion({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          leading: Icon(icon, size: 19, color: c.textSecondary),
          title: Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
            ),
          ),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          ),
          children: children,
        ),
      ),
    );
  }
}
