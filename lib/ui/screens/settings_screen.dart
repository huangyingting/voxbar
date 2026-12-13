import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/mcp_server_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_download_progress_view.dart';
import '../widgets/model_setup_sheet.dart';
import '../../l10n/ui_text.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.state,
    this.category,
    this.header = const [],
  });

  final AppState state;

  /// Shows only this category's sections; `null` shows every section.
  final SettingsCategory? category;

  /// Extra widgets rendered above the category's sections.
  final List<Widget> header;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _show(SettingsCategory category) =>
      widget.category == null || widget.category == category;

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
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => VbModalFrame(
          icon: Icons.spellcheck_rounded,
          title: strings.addGlossaryRule,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: srcCtrl,
                autofocus: true,
                label: isZh ? '误识别词 / 原词' : 'Misheard term / source',
                hint: isZh ? '例如：夸克转写' : 'e.g. co here',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: dstCtrl,
                label: isZh ? '替换为（正确术语）' : 'Replace with (canonical term)',
                hint: isZh ? '例如：Cohere Transcribe' : 'e.g. Cohere Transcribe',
              ),
            ],
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: strings.cancel,
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: strings.save,
                onPressed: () async {
                  if (srcCtrl.text.trim().isEmpty ||
                      dstCtrl.text.trim().isEmpty) {
                    return;
                  }
                  await widget.state.meetings.upsertGlossaryReplacement(
                    srcCtrl.text.trim(),
                    dstCtrl.text.trim(),
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
            ],
          ),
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
      text: widget.state.meetings.exportGlossaryBulk(),
    );
    var replaceAll = false;
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 520,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.upload_file_outlined,
            title: strings.bulkGlossaryImport,
            subtitle: isZh ? '每行一条，支持 `原词 -> 正确词`、`原词 = 正确词` 或逗号分隔。' : 'One rule per line: `source -> target`, `source = target`, or `source, target`.',
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbInput(
                  controller: bulkCtrl,
                  minLines: 6,
                  maxLines: 12,
                  hint: 'co here -> Cohere\nllama cpp -> llama.cpp',
                ),
                const SizedBox(height: 12),
                VbSwitchTile(
                  value: replaceAll,
                  onChanged: (v) => setDialogState(() => replaceAll = v),
                  title: isZh
                      ? '覆盖现有全部词条（关闭则增量合并）'
                      : 'Replace all existing rules (off merges)',
                ),
              ],
            ),
            footer: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                VbButton(
                  label: isZh ? '复制全部' : 'Copy All',
                  variant: VbButtonVariant.outline,
                  icon: Icons.copy_rounded,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: bulkCtrl.text));
                    if (ctx.mounted) {
                      VbToast.show(
                        ctx,
                        isZh ? '已复制术语表到剪贴板' : 'Copied glossary to clipboard',
                      );
                    }
                  },
                ),
                VbButton(
                  label: strings.cancel,
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                VbButton(
                  label: strings.save,
                  onPressed: () async {
                    await widget.state.meetings.importGlossaryBulk(
                      bulkCtrl.text,
                      replaceAll: replaceAll,
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                ),
              ],
            ),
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
    LocalModelKind.embedding => tx('Embedding'),
    LocalModelKind.asr => 'ASR',
    LocalModelKind.vad => 'VAD',
    LocalModelKind.diarizer => tx('Diarization'),
    LocalModelKind.speaker => tx('Speaker identity'),
  };

  Future<bool> _confirmAction(
    BuildContext context, {
    required String title,
    required String message,
    String confirmLabel = 'Delete',
  }) {
    return VbConfirmModal.show(
      context,
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      destructive:
          confirmLabel.toLowerCase().contains('delete') ||
          confirmLabel.toLowerCase().contains('remove') ||
          confirmLabel.toLowerCase().contains('clear') ||
          confirmLabel.contains('删除') ||
          confirmLabel.contains('移除') ||
          confirmLabel.contains('清'),
    );
  }

  Future<void> _openRuntimeConfigDialog(BuildContext context) async {
    final s = widget.state.settings;
    final llmUrlCtrl = TextEditingController(text: s.llamaServerUrl);
    final asrUrlCtrl = TextEditingController(text: s.asrServerUrl);
    final embedUrlCtrl = TextEditingController(text: s.embeddingServerUrl);
    final onnxUrlCtrl = TextEditingController(text: s.onnxWorkerUrl);
    final llamaBinCtrl = TextEditingController(text: s.llamaServerPath);
    final asrBinCtrl = TextEditingController(text: s.asrServerPath);
    final ctxCtrl = TextEditingController(text: '${s.localContextSize}');
    final gpuCtrl = TextEditingController(text: '${s.localGpuLayers}');

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 560,
        builder: (ctx) => VbModalFrame(
          icon: Icons.tune_rounded,
          title: tx('Local Runtime Endpoints & Binaries'),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: llmUrlCtrl,
                label: tx('llama-server URL (Local LLM)'),
                hint: 'http://127.0.0.1:8081',
              ),
              const SizedBox(height: 10),
              VbInput(
                controller: asrUrlCtrl,
                label: tx('Speech server URL (crispasr --server)'),
                hint: 'http://127.0.0.1:8082',
              ),
              const SizedBox(height: 10),
              VbInput(
                controller: embedUrlCtrl,
                label: tx('BGE-M3 Embedding Server URL'),
                hint: 'http://127.0.0.1:8083',
              ),
              const SizedBox(height: 10),
              VbInput(
                controller: onnxUrlCtrl,
                label: tx('ONNX Speech Worker URL (SenseVoice/GigaAM)'),
                hint: 'http://127.0.0.1:8084',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: llamaBinCtrl,
                label: tx('llama-server binary path (optional override)'),
                hint: tx('Leave empty for auto-discovery'),
              ),
              const SizedBox(height: 10),
              VbInput(
                controller: asrBinCtrl,
                label: tx('crispasr binary path (optional override)'),
                hint: tx('Leave empty for auto-discovery'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: VbInput(
                      controller: ctxCtrl,
                      keyboardType: TextInputType.number,
                      label: tx('Context Size (-c)'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: VbInput(
                      controller: gpuCtrl,
                      keyboardType: TextInputType.number,
                      label: tx('GPU Layers (-ngl)'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: tx('Cancel'),
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: tx('Save'),
                onPressed: () async {
                  final parsedCtx = int.tryParse(ctxCtrl.text.trim());
                  final parsedGpu = int.tryParse(gpuCtrl.text.trim());
                  final updated = s.copyWith(
                    llamaServerUrl: llmUrlCtrl.text.trim().isEmpty
                        ? s.llamaServerUrl
                        : llmUrlCtrl.text.trim(),
                    asrServerUrl: asrUrlCtrl.text.trim().isEmpty
                        ? s.asrServerUrl
                        : asrUrlCtrl.text.trim(),
                    embeddingServerUrl: embedUrlCtrl.text.trim().isEmpty
                        ? s.embeddingServerUrl
                        : embedUrlCtrl.text.trim(),
                    onnxWorkerUrl: onnxUrlCtrl.text.trim().isEmpty
                        ? s.onnxWorkerUrl
                        : onnxUrlCtrl.text.trim(),
                    llamaServerPath: llamaBinCtrl.text.trim(),
                    asrServerPath: asrBinCtrl.text.trim(),
                    localContextSize: parsedCtx != null && parsedCtx >= 256
                        ? parsedCtx.clamp(256, 131072)
                        : s.localContextSize,
                    localGpuLayers: parsedGpu != null && parsedGpu >= 0
                        ? parsedGpu.clamp(0, 999)
                        : s.localGpuLayers,
                  );
                  await widget.state.settingsController.updateSettings(updated);
                  await widget.state.models.refreshRuntimeStatuses();
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      llmUrlCtrl.dispose();
      asrUrlCtrl.dispose();
      embedUrlCtrl.dispose();
      onnxUrlCtrl.dispose();
      llamaBinCtrl.dispose();
      asrBinCtrl.dispose();
      ctxCtrl.dispose();
      gpuCtrl.dispose();
    }
  }

  Future<void> _openCustomMirrorDialog(
    BuildContext context,
    WorkspaceSettings settings,
    VoxStrings strings,
  ) async {
    final initial =
        settings.huggingFaceMirror == 'official' ||
            settings.huggingFaceMirror == 'hf_mirror'
        ? ''
        : settings.huggingFaceMirror;
    final ctrl = TextEditingController(text: initial);
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 440,
        builder: (ctx) => VbModalFrame(
          icon: Icons.public_rounded,
          title: strings.isChinese
              ? '自定义 Hugging Face 镜像地址'
              : 'Custom Hugging Face Mirror URL',
          body: VbInput(
            controller: ctrl,
            autofocus: true,
            label: strings.isChinese ? '镜像根地址' : 'Mirror origin URL',
            hint: 'https://hf-mirror.com',
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: strings.cancel,
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: strings.isChinese ? '保存' : 'Save',
                onPressed: () async {
                  final value = ctrl.text.trim();
                  await widget.state.settingsController.updateSettings(
                    settings.copyWith(
                      huggingFaceMirror: value.isEmpty ? 'official' : value,
                    ),
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
            ],
          ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.hub_outlined,
            title: existing == null
                ? tx('Add AI Provider')
                : tx('Edit Provider'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbInput(controller: nameCtrl, label: tx('Provider Name')),
                const SizedBox(height: 10),
                Text(
                  tx('Protocol Type'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ctx.vox.inkSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                VbSelect<AiProviderType>(
                  value: selectedType,
                  fullWidth: true,
                  title: tx('Protocol Type'),
                  options: AiProviderType.values
                      .map((t) => VbSelectOption(value: t, label: t.name))
                      .toList(),
                  onChanged: (v) {
                    setDialogState(() {
                      selectedType = v;
                      if (v == AiProviderType.builtInLocal ||
                          v == AiProviderType.ollama) {
                        isLocal = true;
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                VbInput(controller: urlCtrl, label: tx('Base URL')),
                const SizedBox(height: 10),
                VbInput(controller: modelCtrl, label: tx('Model ID')),
                const SizedBox(height: 10),
                VbInput(
                  controller: keyCtrl,
                  obscureText: true,
                  label: tx('API Key (optional for local)'),
                ),
                const SizedBox(height: 10),
                VbSwitchTile(
                  value: isLocal,
                  onChanged: (v) => setDialogState(() => isLocal = v),
                  title: tx('Local / Trusted LAN Provider'),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: existing == null ? tx('Add') : tx('Save'),
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    final baseUrl = urlCtrl.text.trim();
                    if (name.isEmpty || baseUrl.isEmpty) return;
                    final profile = AiProviderProfile(
                      id:
                          existing?.id ??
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
                    await widget.state.settingsController.upsertProvider(
                      profile,
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                ),
              ],
            ),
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
    final json = await widget.state.security.exportWorkspaceBackupJson();
    if (!context.mounted) return;
    await VbModal.show<void>(
      context,
      maxWidth: 580,
      builder: (ctx) => VbModalFrame(
        icon: Icons.data_object_rounded,
        title: tx('Workspace JSON Backup'),
        body: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ctx.vox.elevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ctx.vox.border),
          ),
          child: SelectableText(
            json,
            style: VoxbarTypography.mono(
              fontSize: 11.5,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            VbButton(
              label: tx('Close'),
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            const SizedBox(width: 8),
            VbButton(
              label: tx('Copy JSON'),
              icon: Icons.copy_rounded,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: json));
                if (ctx.mounted) {
                  Navigator.of(ctx).pop();
                  if (context.mounted) {
                    VbToast.show(
                      context,
                      tx('Copied workspace backup JSON to clipboard.'),
                    );
                  }
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _importBackupDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 540,
        builder: (ctx) => VbModalFrame(
          icon: Icons.restore_rounded,
          title: tx('Restore Workspace Backup'),
          body: VbInput(
            controller: ctrl,
            minLines: 6,
            maxLines: 10,
            label: tx('Paste exported VoxBar JSON backup'),
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: tx('Cancel'),
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: tx('Restore'),
                onPressed: () async {
                  final payload = ctrl.text.trim();
                  if (payload.isEmpty) return;
                  try {
                    await widget.state.security.importWorkspaceBackupJson(
                      payload,
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  } catch (e) {
                    if (context.mounted) {
                      VbToast.show(
                        context,
                        '${tx('Restore failed:')} $e',
                        tone: VbTone.danger,
                      );
                    }
                  }
                },
              ),
            ],
          ),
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
    var makeDefault =
        existing?.isDefault ?? widget.state.meetings.identityProfiles.isEmpty;

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.badge_outlined,
            title: existing == null
                ? tx('Add Identity Profile')
                : tx('Edit Identity Profile'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VbInput(controller: nameCtrl, label: tx('Full Name')),
                const SizedBox(height: 10),
                VbInput(controller: roleCtrl, label: tx('Role / Title')),
                const SizedBox(height: 10),
                VbInput(controller: emailCtrl, label: tx('Email')),
                const SizedBox(height: 10),
                VbInput(controller: orgCtrl, label: tx('Organization')),
                const SizedBox(height: 10),
                VbInput(
                  controller: bioCtrl,
                  minLines: 2,
                  maxLines: 4,
                  label: tx('Context Bio (used in AI summaries & chat)'),
                ),
                const SizedBox(height: 10),
                VbSwitchTile(
                  value: makeDefault,
                  onChanged: (v) => setDialogState(() => makeDefault = v),
                  title: tx('Set as Active Default Identity'),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save'),
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty) return;
                    await widget.state.meetings.saveIdentityProfile(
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
                ),
              ],
            ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.drive_file_move_outlined,
            title: existing == null
                ? tx('Add Export Destination')
                : tx('Edit Export Destination'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbInput(controller: nameCtrl, label: tx('Name')),
                const SizedBox(height: 10),
                Text(
                  tx('Destination Kind'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ctx.vox.inkSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                VbSelect<ExportDestinationKind>(
                  value: kind,
                  fullWidth: true,
                  title: tx('Destination Kind'),
                  options: ExportDestinationKind.values
                      .map((k) => VbSelectOption(value: k, label: k.name))
                      .toList(),
                  onChanged: (v) => setDialogState(() => kind = v),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: targetCtrl,
                  label: tx('Local Folder Path or Webhook/API URL'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: authCtrl,
                  obscureText: true,
                  label: tx('Authorization Header / Token (optional)'),
                ),
                const SizedBox(height: 10),
                VbSwitchTile(
                  value: enabled,
                  onChanged: (v) => setDialogState(() => enabled = v),
                  title: tx('Enabled'),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save'),
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty ||
                        targetCtrl.text.trim().isEmpty) {
                      return;
                    }
                    await widget.state.automation.saveExportDestination(
                      id: existing?.id,
                      name: nameCtrl.text.trim(),
                      kind: kind,
                      targetPathOrUrl: targetCtrl.text.trim(),
                      authHeader: authCtrl.text.trim(),
                      enabled: enabled,
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      targetCtrl.dispose();
      authCtrl.dispose();
    }
  }

  Future<void> _openExportRuleDialog(
    BuildContext context, {
    ExportRule? existing,
  }) async {
    final dests = widget.state.automation.exportDestinations;
    if (dests.isEmpty) {
      VbToast.show(context, tx('Add an export destination first.'));
      return;
    }
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    var destId =
        existing != null && dests.any((d) => d.id == existing.destinationId)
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
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.rule_folder_outlined,
            title: existing == null
                ? tx('Add Export Rule')
                : tx('Edit Export Rule'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbInput(controller: nameCtrl, label: tx('Rule Name')),
                const SizedBox(height: 10),
                Text(
                  tx('Destination'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ctx.vox.inkSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                VbSelect<String>(
                  value: destId,
                  fullWidth: true,
                  title: tx('Destination'),
                  options: dests
                      .map(
                        (d) => VbSelectOption(
                          value: d.id,
                          label: '${d.name} (${d.kind.name})',
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => destId = v),
                ),
                const SizedBox(height: 10),
                Text(
                  tx('Format'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ctx.vox.inkSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                VbSelect<String>(
                  value: format,
                  fullWidth: true,
                  title: tx('Format'),
                  options: formats
                      .map(
                        (f) => VbSelectOption(value: f, label: f.toUpperCase()),
                      )
                      .toList(),
                  onChanged: (v) => setDialogState(() => format = v),
                ),
                const SizedBox(height: 8),
                VbSwitchTile(
                  value: anonymize,
                  onChanged: (v) => setDialogState(() => anonymize = v),
                  title: tx('Anonymize PII (redact names/emails)'),
                ),
                VbSwitchTile(
                  value: autoOnEnd,
                  onChanged: (v) => setDialogState(() => autoOnEnd = v),
                  title: tx('Auto-run when session finishes'),
                ),
                VbSwitchTile(
                  value: enabled,
                  onChanged: (v) => setDialogState(() => enabled = v),
                  title: tx('Enabled'),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save'),
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty) return;
                    await widget.state.automation.saveExportRule(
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
                ),
              ],
            ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.palette_outlined,
            title: tx('Branded Share Settings'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VbInput(controller: brandCtrl, label: tx('Brand Name')),
                const SizedBox(height: 10),
                VbInput(
                  controller: handleCtrl,
                  label: tx('Handle / Domain (optional)'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: accentCtrl,
                  label: tx('Accent Hex (e.g. #D97706)'),
                ),
                const SizedBox(height: 10),
                VbInput(controller: footerCtrl, label: tx('Footer Note')),
                const SizedBox(height: 8),
                VbSwitchTile(
                  value: hideNames,
                  onChanged: (v) => setDialogState(() => hideNames = v),
                  title: tx('Anonymize / Hide Participant Names by Default'),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save'),
                  onPressed: () async {
                    await widget.state.automation.updateShareBranding(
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
                ),
              ],
            ),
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
    final endpointCtrl = TextEditingController(
      text: existing?.endpointOrChatId ?? '',
    );
    final tokenCtrl = TextEditingController(text: existing?.secretToken ?? '');
    var kind = existing?.kind ?? NotificationChannelKind.desktop;
    var enabled = existing?.enabled ?? true;
    var onSummary = existing?.notifyOnSessionSummary ?? true;
    var onBrief = existing?.notifyOnBrief ?? true;
    var onReminder = existing?.notifyOnCalendarReminder ?? true;

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.notifications_active_outlined,
            title: existing == null
                ? tx('Add Notification Channel')
                : tx('Edit Notification Channel'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VbInput(controller: nameCtrl, label: tx('Channel Name')),
                const SizedBox(height: 10),
                Text(
                  tx('Channel Type'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ctx.vox.inkSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                VbSelect<NotificationChannelKind>(
                  value: kind,
                  fullWidth: true,
                  title: tx('Channel Type'),
                  options: NotificationChannelKind.values
                      .map((k) => VbSelectOption(value: k, label: k.name))
                      .toList(),
                  onChanged: (v) => setDialogState(() => kind = v),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: endpointCtrl,
                  label: tx('Webhook URL or Telegram Chat ID'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: tokenCtrl,
                  obscureText: true,
                  label: tx('Bot Token / Auth Secret (optional)'),
                ),
                const SizedBox(height: 8),
                VbSwitchTile(
                  value: onSummary,
                  onChanged: (v) => setDialogState(() => onSummary = v),
                  title: tx('Notify on Session Summary'),
                ),
                VbSwitchTile(
                  value: onBrief,
                  onChanged: (v) => setDialogState(() => onBrief = v),
                  title: tx('Notify on Brief Generated'),
                ),
                VbSwitchTile(
                  value: onReminder,
                  onChanged: (v) => setDialogState(() => onReminder = v),
                  title: tx('Notify on Calendar Reminders'),
                ),
                VbSwitchTile(
                  value: enabled,
                  onChanged: (v) => setDialogState(() => enabled = v),
                  title: tx('Enabled'),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save'),
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty) return;
                    await widget.state.automation.saveNotificationChannel(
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
                ),
              ],
            ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => VbModalFrame(
          icon: Icons.folder_zip_outlined,
          title: tx('Restore Full ZIP Backup'),
          body: VbInput(
            controller: pathCtrl,
            label: tx('Path to voxbar_backup_*.zip'),
            hint: '/path/to/voxbar_backup.zip',
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: tx('Cancel'),
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: tx('Restore ZIP'),
                onPressed: () async {
                  final path = pathCtrl.text.trim();
                  if (path.isEmpty) return;
                  try {
                    await widget.state.security.importFullZipBackup(path);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  } catch (e) {
                    if (context.mounted) {
                      VbToast.show(
                        context,
                        '${tx('ZIP restore failed:')} $e',
                        tone: VbTone.danger,
                      );
                    }
                  }
                },
              ),
            ],
          ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 420,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.lan_outlined,
            title: tx('Configure Local MCP Port'),
            body: VbInput(
              controller: portCtrl,
              keyboardType: TextInputType.number,
              label: tx('Loopback Port (127.0.0.1)'),
              hint: '41892',
              errorText: errorText,
              onChanged: (_) {
                if (errorText != null) {
                  setDialogState(() => errorText = null);
                }
              },
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save'),
                  onPressed: () async {
                    final port = int.tryParse(portCtrl.text.trim());
                    if (port == null || port < 1 || port > 65535) {
                      setDialogState(
                        () => errorText = tx('Enter a valid port (1–65535).'),
                      );
                      return;
                    }
                    await widget.state.settingsController.updateSettings(
                      widget.state.settings.copyWith(mcpServerPort: port),
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                ),
              ],
            ),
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
    final hw = state.models.hardwareProfile;
    final rec = state.models.modelRecommendation;
    final filteredModels = _modelFilter == null
        ? state.models.localModels
        : state.models.localModels
              .where((m) => m.kind == _modelFilter)
              .toList();
    final pocketChineseActive =
        settings.pocketMode && settings.uiLocale.startsWith('zh');
    final readiness = state.models.modelReadiness;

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
              ...widget.header,
              if (widget.category == null) ...[
                Text(
                  strings.settingsTitle,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (_show(SettingsCategory.general)) ...[
                Material(
                  color: c.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: c.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: VbSwitchTile(
                          value: settings.privateAiMode,
                          onChanged: state.settingsController.setPrivateAiMode,
                          title: strings.isChinese
                              ? '隐私 AI 模式（100% 本地）'
                              : 'Private AI Mode',
                          subtitle: strings.isChinese
                              ? '仅使用设备本地模型，禁用云端请求'
                              : 'Keep all speech and AI strictly on-device',
                        ),
                      ),
                      Divider(
                        height: 1,
                        indent: 16,
                        endIndent: 16,
                        color: c.border,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.translate_rounded,
                                  size: 18,
                                  color: c.inkSecondary,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  strings.isChinese ? '界面语言' : 'Language',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: c.ink,
                                  ),
                                ),
                              ],
                            ),
                            VbSegmentedControl<String>(
                              compact: true,
                              value: settings.uiLocale.startsWith('zh')
                                  ? 'zh-CN'
                                  : 'en',
                              options: const [
                                VbSegmentOption(value: 'en', label: 'EN'),
                                VbSegmentOption(value: 'zh-CN', label: '中文'),
                              ],
                              onChanged: state.system.setUiLocale,
                            ),
                          ],
                        ),
                      ),
                      Divider(
                        height: 1,
                        indent: 16,
                        endIndent: 16,
                        color: c.border,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.contrast_rounded,
                                  size: 18,
                                  color: c.inkSecondary,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  strings.isChinese ? '外观主题' : 'Theme',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: c.ink,
                                  ),
                                ),
                              ],
                            ),
                            VbSegmentedControl<String>(
                              compact: true,
                              value:
                                  const {
                                    'light',
                                    'dark',
                                    'system',
                                  }.contains(settings.themeMode)
                                  ? settings.themeMode
                                  : 'system',
                              options: [
                                VbSegmentOption(
                                  value: 'system',
                                  label: strings.isChinese ? '自动' : 'Auto',
                                ),
                                VbSegmentOption(
                                  value: 'light',
                                  label: strings.isChinese ? '浅色' : 'Light',
                                ),
                                VbSegmentOption(
                                  value: 'dark',
                                  label: strings.isChinese ? '深色' : 'Dark',
                                ),
                              ],
                              onChanged: (v) =>
                                  state.settingsController.updateSettings(
                                    settings.copyWith(themeMode: v),
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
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
                            Icon(
                              Icons.smartphone_rounded,
                              color: c.accent,
                              size: 20,
                            ),
                            Text(
                              strings.pocketCardTitle,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (pocketChineseActive)
                              Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(
                                  Icons.check_circle_rounded,
                                  size: 15,
                                  color: c.decisionGreen,
                                ),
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
                                await state.system
                                    .applyChineseMobilePocketPreset();
                                if (context.mounted) {
                                  VbToast.show(
                                    context,
                                    VoxStrings.of(state.settings.uiLocale)
                                        .pocketPresetBadge,
                                    tone: VbTone.success,
                                  );
                                }
                              },
                              icon: const Icon(Icons.bolt_rounded, size: 17),
                              label: Text(strings.pocketPresetBtn),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  state.recording.quickStartPocketRecording(),
                              icon: const Icon(Icons.mic_rounded, size: 17),
                              label: Text(strings.pocketStartMic),
                            ),
                          ],
                        ),
                        const Divider(height: 22),
                        VbSwitchTile(
                          value: settings.pocketMode,
                          onChanged: (v) => state.system
                              .updatePocketPreferences(pocketMode: v),
                          title: strings.pocketModeToggle,
                          subtitle: strings.pocketModeSub,
                        ),
                        const SizedBox(height: 6),
                        VbSwitchTile(
                          value: settings.wifiOnlyModelDownloads,
                          onChanged: (v) =>
                              state.system.updatePocketPreferences(
                                wifiOnlyModelDownloads: v,
                              ),
                          title: strings.wifiOnlyToggle,
                          subtitle: strings.wifiOnlySub,
                        ),
                        const SizedBox(height: 6),
                        VbSwitchTile(
                          value: settings.keepScreenAwakeWhileRecording,
                          onChanged: (v) =>
                              state.system.updatePocketPreferences(
                                keepScreenAwakeWhileRecording: v,
                              ),
                          title: strings.keepAwakeToggle,
                          subtitle: strings.keepAwakeSub,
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
                              ? '主题色、更多语言与受信任主机'
                              : 'Accent, more languages & trusted hosts',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 12),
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
                            return VbChip(
                              label: tx(preset.label),
                              dotColor: color,
                              selected: selected,
                              onTap: () => state.settingsController
                                  .setAccentPreset(preset),
                            );
                          }).toList(),
                        ),
                        const Divider(height: 24),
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
                              .map(
                                (h) => VbChip(
                                  label: h,
                                  compact: true,
                                  onDelete: () => state.settingsController
                                      .removeTrustedLocalHost(h),
                                ),
                              )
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
                                  state.settingsController.addTrustedLocalHost(
                                    host,
                                  );
                                  _hostCtrl.clear();
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () {
                                final host = _hostCtrl.text.trim();
                                if (host.isEmpty) return;
                                state.settingsController.addTrustedLocalHost(
                                  host,
                                );
                                _hostCtrl.clear();
                              },
                              child: Text(
                                strings.isChinese ? '添加' : 'Add Host',
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 24),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final langSelect = VbSelect<String>(
                              value:
                                  SupportedLocaleInfo.all.any(
                                    (l) => l.code == settings.uiLocale,
                                  )
                                  ? settings.uiLocale
                                  : 'en',
                              fullWidth: true,
                              searchable: true,
                              title: strings.interfaceLanguageLabel,
                              options: SupportedLocaleInfo.all
                                  .map(
                                    (l) => VbSelectOption(
                                      value: l.code,
                                      label: '${l.nativeName} (${l.label})',
                                    ),
                                  )
                                  .toList(),
                              onChanged: state.system.setUiLocale,
                            );
                            if (constraints.maxWidth < 460) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(strings.interfaceLanguageLabel),
                                  const SizedBox(height: 8),
                                  langSelect,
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
                                SizedBox(width: 240, child: langSelect),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 10),
                        VbSwitchTile(
                          value: settings.keepAudioLocally,
                          onChanged: (v) =>
                              state.settingsController.updateSettings(
                                settings.copyWith(keepAudioLocally: v),
                              ),
                          title: strings.isChinese
                              ? '在本机保留录音文件'
                              : 'Keep recorded audio locally',
                          subtitle: strings.isChinese
                              ? '把 WAV 录音保存在本地工作区，可离线回放和重新转写。'
                              : 'Store WAV recordings inside your local VoxBar workspace folder for offline playback and re-transcription.',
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
                                strings.isChinese
                                    ? '身份资料 (${state.meetings.identityProfiles.length})'
                                    : 'Identity Profiles (${state.meetings.identityProfiles.length})',
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              onPressed: () => _openIdentityDialog(context),
                              icon: const Icon(
                                Icons.person_add_outlined,
                                size: 16,
                              ),
                              label: Text(
                                strings.isChinese ? '添加身份' : 'Add Identity',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          strings.isChinese
                              ? '当前身份的姓名、职位、组织和简介会用于发言人归属、会议纪要和 AI 对话。'
                              : 'Your active identity supplies your name, role, organization, and context bio for meeting attribution, summaries, and AI chat.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        if (state.meetings.identityProfiles.isEmpty)
                          Text(
                            strings.isChinese
                                ? '还没有身份资料。'
                                : 'No identity profiles configured yet.',
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        else
                          ...state.meetings.identityProfiles.map((profile) {
                            final active =
                                state.meetings.activeIdentityProfile?.id ==
                                profile.id;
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
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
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
                                      onPressed: () => state.meetings
                                          .selectIdentityProfile(profile.id),
                                      child: Text(tx('Set Active')),
                                    )
                                  else
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        tx('Active'),
                                        style: TextStyle(fontSize: 11),
                                      ),
                                    ),
                                  IconButton(
                                    tooltip: tx('Edit Identity'),
                                    onPressed: () => _openIdentityDialog(
                                      context,
                                      existing: profile,
                                    ),
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: tx('Delete Identity'),
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            final ok = await _confirmAction(
                                              context,
                                              title: tx(
                                                'Delete Identity Profile',
                                              ),
                                              message: txf(
                                                'Delete "{0}"? Existing sessions keep their transcript text.',
                                                [profile.name],
                                              ),
                                            );
                                            if (ok) {
                                              await state.meetings
                                                  .deleteIdentityProfile(
                                                    profile.id,
                                                  );
                                            }
                                          },
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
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
              ],
              if (_show(SettingsCategory.models)) ...[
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
                        subtitle: readiness.sttModeLabel,
                        ready: readiness.sttReady,
                        strings: strings,
                        onTap: () => ModelSetupSheet.show(
                          context,
                          state,
                          focus: ModelSetupFocus.stt,
                        ),
                      ),
                      Divider(
                        height: 1,
                        indent: 16,
                        endIndent: 16,
                        color: c.border,
                      ),
                      _ModelQuickRow(
                        icon: Icons.auto_awesome_outlined,
                        title: strings.aiModelLabel,
                        subtitle: readiness.llmModeLabel,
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
                                  ? '硬件推荐与本地模型库 (${state.models.localModels.length})'
                                  : 'Hardware Advisor & Local Models (${state.models.localModels.length})',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Chip(
                              label: Text(
                                '${strings.isChinese ? '已安装' : 'Installed'}: ${state.models.localModels.where((m) => m.isInstalled).length}/${state.models.localModels.length} · ${_formatBytes(state.models.totalInstalledModelBytes)}',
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
                                txf('{0} · {1} cores · {2} GB RAM · tier {3}', [
                                  hw.platform,
                                  hw.cpuCores,
                                  hw.estimatedRamGb,
                                  _tierLabel(hw.tierLabel),
                                ]),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${txf('Recommended LLM: {0} · ASR: {1} · VAD: {2} · Diarizer: {3}', [rec.llmModelId, rec.asrModelId, rec.vadModelId, rec.diarizerModelId])}\n${rec.rationale}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        state.system.runHardwareBenchmark(),
                                    icon: const Icon(
                                      Icons.speed_rounded,
                                      size: 15,
                                    ),
                                    label: Text(strings.runHardwareBenchmark),
                                  ),
                                  FilledButton.tonalIcon(
                                    onPressed: () =>
                                        state.system.runHardwareBenchmark(
                                          applyRecommendation: true,
                                        ),
                                    icon: const Icon(
                                      Icons.auto_fix_high_rounded,
                                      size: 15,
                                    ),
                                    label: Text(strings.applyRecommendedStack),
                                  ),
                                ],
                              ),
                              if (state.system.lastHardwareBenchmark !=
                                  null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  '${tx('Last Benchmark')} (${state.system.lastHardwareBenchmark!.tierLabel} · ${state.system.lastHardwareBenchmark!.gpuAccelerator} · '
                                  '${txf('{0}k ops/s', [(state.system.lastHardwareBenchmark!.cpuScoreOpsPerSec / 1000).toStringAsFixed(0)])}):\n'
                                  '${state.system.lastHardwareBenchmark!.summary}',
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
                                style: Theme.of(context).textTheme.bodySmall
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
                                onSelected: (_) =>
                                    state.settingsController.updateSettings(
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
                                onSelected: (_) =>
                                    state.settingsController.updateSettings(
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
                              label: Text(
                                '${tx('All')} (${state.models.localModels.length})',
                              ),
                              selected: _modelFilter == null,
                              onSelected: (_) =>
                                  setState(() => _modelFilter = null),
                            ),
                            ...LocalModelKind.values.map((k) {
                              final count = state.models.localModels
                                  .where((m) => m.kind == k)
                                  .length;
                              return ChoiceChip(
                                label: Text('${_kindLabel(k)} ($count)'),
                                selected: _modelFilter == k,
                                onSelected: (_) =>
                                    setState(() => _modelFilter = k),
                              );
                            }),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ...filteredModels.map((model) {
                          final isSelected = state.models.isModelActive(model);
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
                                                    LocalModelKind.diarizer ||
                                                model.kind ==
                                                    LocalModelKind.speaker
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
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      model.sizeLabel,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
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
                                      label: Text(
                                        model.runtimeEngine,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                    ),
                                    if (model.isMultiFile)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          txf('{0} files', [
                                            model.artifacts.length,
                                          ]),
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                      ),
                                    if (model.isArchive)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          tx('.tar.gz archive'),
                                          style: TextStyle(fontSize: 11),
                                        ),
                                      ),
                                    if (model.isInstalled && model.isVerified)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        avatar: Icon(
                                          Icons.verified_outlined,
                                          size: 14,
                                          color: Colors.green.shade700,
                                        ),
                                        label: Text(
                                          tx('SHA-256 Verified'),
                                          style: TextStyle(fontSize: 11),
                                        ),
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
                                Text(
                                  model.description,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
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
                                  ModelDownloadProgressView(
                                    progress: state.models
                                        .downloadProgressListenable(model.id),
                                    isChinese: state.settings.uiLocale
                                        .startsWith('zh'),
                                    onCancel: () => state.models
                                        .cancelModelDownload(model.id),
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
                                              : () => state.models
                                                    .selectActiveLocalModel(
                                                      model.id,
                                                    ),
                                          child: Text(
                                            isSelected
                                                ? txf('Active ({0})', [
                                                    _kindLabel(model.kind),
                                                  ])
                                                : tx('Use Model'),
                                          ),
                                        ),
                                        OutlinedButton(
                                          onPressed: () => state.models
                                              .verifyLocalModel(model),
                                          child: Text(tx('Verify SHA-256')),
                                        ),
                                        OutlinedButton(
                                          onPressed: state.isBusy
                                              ? null
                                              : () async {
                                                  final ok =
                                                      await _confirmAction(
                                                        context,
                                                        title: tx(
                                                          'Remove Local Model',
                                                        ),
                                                        message: txf(
                                                          'Remove downloaded files for "{0}" from disk?',
                                                          [model.name],
                                                        ),
                                                        confirmLabel: tx(
                                                          'Remove',
                                                        ),
                                                      );
                                                  if (ok) {
                                                    await state.models
                                                        .deleteLocalModel(
                                                          model,
                                                        );
                                                  }
                                                },
                                          child: Text(tx('Remove')),
                                        ),
                                      ] else ...[
                                        FilledButton.icon(
                                          onPressed: () => state.models
                                              .downloadLocalModel(model),
                                          icon: const Icon(
                                            Icons.download_rounded,
                                            size: 16,
                                          ),
                                          label: Text(tx('Download')),
                                        ),
                                        if (!isSelected)
                                          OutlinedButton(
                                            onPressed: () => state.models
                                                .selectActiveLocalModel(
                                                  model.id,
                                                ),
                                            child: Text(tx('Select')),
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
                const SizedBox(height: 16),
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
                                tx('AI Providers & Per-Operation Routing'),
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              onPressed: () => _openProviderDialog(context),
                              icon: Icon(Icons.add, size: 16),
                              label: Text(tx('Add Provider')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ...AiOperation.values.map((op) {
                          final rawSelected =
                              settings.operationProviderMap[op.name] ??
                              'builtin-local';
                          final selectedId =
                              state.providers.any((p) => p.id == rawSelected)
                              ? rawSelected
                              : (state.providers.isNotEmpty
                                    ? state.providers.first.id
                                    : 'builtin-local');
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final dropdown = VbSelect<String>(
                                  value: selectedId,
                                  fullWidth: true,
                                  compact: true,
                                  title: tx(op.label),
                                  options: state.providers
                                      .map(
                                        (p) => VbSelectOption(
                                          value: p.id,
                                          label:
                                              '${p.name} (${p.isLocal ? tx('Local') : tx('Cloud')})',
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) => state.settingsController
                                      .updateOperationProvider(op, v),
                                );
                                if (constraints.maxWidth < 460) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(tx(op.label)),
                                      const SizedBox(height: 6),
                                      dropdown,
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    Expanded(child: Text(tx(op.label))),
                                    SizedBox(width: 260, child: dropdown),
                                  ],
                                );
                              },
                            ),
                          );
                        }),
                        const Divider(height: 24),
                        ...state.providers.map((provider) {
                          final probe = state
                              .settingsController
                              .providerProbes[provider.id];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              provider.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              '${txf('{0} · model: {1}', [provider.baseUrl, provider.modelId])}${probe != null ? '\n${probe.message}' : ''}',
                            ),
                            trailing: Wrap(
                              spacing: 6,
                              children: [
                                OutlinedButton(
                                  onPressed: () => state.settingsController
                                      .probeProvider(provider),
                                  child: Text(tx('Test')),
                                ),
                                IconButton(
                                  tooltip: tx('Edit Provider'),
                                  onPressed: () => _openProviderDialog(
                                    context,
                                    existing: provider,
                                  ),
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 18,
                                  ),
                                ),
                                if (provider.id != 'builtin-local')
                                  IconButton(
                                    tooltip: tx('Remove Provider'),
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            final ok = await _confirmAction(
                                              context,
                                              title: tx('Remove AI Provider'),
                                              message: txf(
                                                'Remove provider "{0}"? Operations routed to it will fall back to the default local engine.',
                                                [provider.name],
                                              ),
                                              confirmLabel: tx('Remove'),
                                            );
                                            if (ok) {
                                              await state.settingsController
                                                  .deleteProvider(provider.id);
                                            }
                                          },
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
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
                                tx('Ollama Loaded Models (/api/ps)'),
                                style: Theme.of(context).textTheme.titleSmall,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: state
                                  .settingsController
                                  .refreshOllamaRunningModels,
                              icon: Icon(Icons.refresh, size: 15),
                              label: Text(tx('Refresh /api/ps')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (state
                            .settingsController
                            .ollamaRunningModels
                            .isEmpty)
                          Text(
                            tx(
                              'No Ollama models currently loaded in VRAM/RAM (or Ollama is offline).',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        else
                          ...state.settingsController.ollamaRunningModels.map(
                            (om) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                om.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '${tx('Size:')} ${om.sizeLabel} · VRAM: ${_formatBytes(om.sizeVramBytes)}',
                              ),
                              trailing: OutlinedButton(
                                onPressed: () => state.settingsController
                                    .unloadOllamaModel(om.name),
                                child: Text(tx('Unload')),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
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
                                  onPressed:
                                      state.models.refreshRuntimeStatuses,
                                  icon: const Icon(Icons.refresh, size: 15),
                                  label: Text(
                                    strings.isChinese ? '检测' : 'Probe',
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      _openRuntimeConfigDialog(context),
                                  icon: const Icon(
                                    Icons.tune_rounded,
                                    size: 15,
                                  ),
                                  label: Text(
                                    strings.isChinese ? '配置' : 'Configure',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          strings.isChinese
                              ? '管理本地 llama-server（LLM 与 BGE-M3 向量）、crispasr 语音识别服务，以及 Python ONNX 语音服务（SenseVoice / GigaAM 语音识别）。'
                              : 'Manage local llama-server (LLM + BGE-M3 embeddings), the crispasr speech server, and the Python ONNX speech worker (SenseVoice/GigaAM ASR).',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        VbSwitchTile(
                          value: settings.autoStartLocalRuntime,
                          onChanged: (v) =>
                              state.settingsController.updateSettings(
                                settings.copyWith(autoStartLocalRuntime: v),
                              ),
                          title: strings.isChinese
                              ? '自动启动已安装的本地推理服务'
                              : 'Auto-start installed local runtimes',
                          subtitle: strings.isChinese
                              ? '上下文：${settings.localContextSize} tokens · GPU 层数：${settings.localGpuLayers}'
                              : 'Context: ${settings.localContextSize} tokens · GPU layers: ${settings.localGpuLayers}',
                        ),
                        const SizedBox(height: 8),
                        ...['llm', 'asr', 'embedding', 'onnx'].map((role) {
                          final st = state.models.runtimeStatuses[role];
                          final running = st?.running ?? false;
                          final roleLabel = switch (role) {
                            'llm' =>
                              strings.isChinese
                                  ? '本地大模型 (llama-server)'
                                  : 'Local LLM (llama-server)',
                            'asr' =>
                              strings.isChinese
                                  ? '本地语音识别服务 (crispasr)'
                                  : 'Local speech recognition (crispasr)',
                            'embedding' =>
                              strings.isChinese
                                  ? 'BGE-M3 向量引擎 (llama-server)'
                                  : 'BGE-M3 Embeddings (llama-server)',
                            'onnx' =>
                              strings.isChinese
                                  ? 'ONNX 语音服务 (VAD / 声纹 / ASR)'
                                  : 'ONNX Speech Worker (VAD / Diarizer / ASR)',
                            _ => role,
                          };
                          final endpoint =
                              st?.endpointUrl ??
                              state.localRuntime.endpointForRole(
                                role,
                                settings,
                              );
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: c.elevated,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: running
                                    ? Colors.green.shade600
                                    : c.border,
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                                        state.models.stopLocalRuntime(role),
                                    child: Text(
                                      strings.isChinese ? '停止' : 'Stop',
                                    ),
                                  )
                                else
                                  FilledButton.tonal(
                                    onPressed: () =>
                                        state.models.startLocalRuntime(role),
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
              ],
              if (_show(SettingsCategory.recording)) ...[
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
                              onPressed: state.recording.refreshAudioDevices,
                              icon: const Icon(Icons.refresh, size: 15),
                              label: Text(
                                strings.isChinese
                                    ? '设备 (${state.recording.audioDevices.length})'
                                    : 'Devices (${state.recording.audioDevices.length})',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        VbSwitchTile(
                          value: settings.compactBarEnabled,
                          onChanged: (v) =>
                              state.settingsController.updateSettings(
                                settings.copyWith(compactBarEnabled: v),
                              ),
                          title: strings.isChinese
                              ? '录音时自动显示迷你悬浮控制条'
                              : 'Auto-show Compact Session Bar HUD',
                          subtitle: strings.isChinese
                              ? '录音时悬浮展示实时字幕、音量电平与快捷控制。'
                              : 'Display floating live captions, meters, and quick controls whenever recording.',
                        ),
                        const SizedBox(height: 10),
                        VbSelect<String>(
                          value: settings.speakerMode,
                          fullWidth: true,
                          title: tx('Speakers'),
                          options: [
                            VbSelectOption(
                              value: 'solo',
                              label: tx('Just me (no speaker separation)'),
                            ),
                            VbSelectOption(
                              value: 'normal',
                              label: tx('Up to 4 speakers'),
                            ),
                            VbSelectOption(
                              value: 'large',
                              label: tx('More than 4 speakers'),
                            ),
                          ],
                          onChanged: (v) =>
                              state.settingsController.updateSettings(
                                settings.copyWith(speakerMode: v),
                              ),
                        ),
                        const SizedBox(height: 8),
                        VbSelect<String>(
                          value: settings.diarizationModel,
                          fullWidth: true,
                          title: tx('Speaker detection model'),
                          options: [
                            VbSelectOption(
                              value: 'auto',
                              label: tx(
                                'Automatic (Sortformer up to 4 speakers, Nemotron 3 for more)',
                              ),
                            ),
                            VbSelectOption(
                              value: 'sortformer',
                              label: tx('Sortformer (4 or 8 speakers)'),
                            ),
                            VbSelectOption(
                              value: 'nemotron3',
                              label: tx('Nemotron 3 (up to 8 speakers)'),
                            ),
                          ],
                          onChanged: (v) =>
                              state.settingsController.updateSettings(
                                settings.copyWith(diarizationModel: v),
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          settings.speakerMode == 'solo'
                              ? tx('Speaker separation is off.')
                              : switch (state.models.activeDiarizerModelId) {
                                  final id? => txf('Using {0}.', [
                                    state.models.liveLocalModelById(id)?.name ??
                                        id,
                                  ]),
                                  null => tx(
                                    'No speaker detection model is installed: download Sortformer or Nemotron 3 under Models to separate speakers.',
                                  ),
                                },
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                strings.isChinese
                                    ? 'VAD 语音能量阈值：${settings.vadSpeechThreshold.toStringAsFixed(3)}'
                                    : 'VAD Energy Threshold: ${settings.vadSpeechThreshold.toStringAsFixed(3)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            Expanded(
                              child: Slider(
                                value: settings.vadSpeechThreshold.clamp(
                                  0.004,
                                  0.08,
                                ),
                                min: 0.004,
                                max: 0.08,
                                onChanged: (v) =>
                                    state.settingsController.updateSettings(
                                      settings.copyWith(vadSpeechThreshold: v),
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
                // v5 Card 2: Microphone Self-Test
                _buildMicSelfTestCard(context),
                const SizedBox(height: 16),
                // Smart Glossary & Domain Term Correction Card
                VbCard(
                  leadingIcon: Icons.spellcheck_rounded,
                  title: strings.smartGlossaryTitle,
                  subtitle: strings.smartGlossaryDesc,
                  trailing: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      VbButton(
                        label: strings.bulkGlossaryImport,
                        icon: Icons.upload_file_outlined,
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.sm,
                        onPressed: () =>
                            _openBulkGlossaryDialog(context, strings),
                      ),
                      VbButton(
                        label: strings.addGlossaryRule,
                        icon: Icons.add_rounded,
                        variant: VbButtonVariant.primary,
                        size: VbButtonSize.sm,
                        onPressed: () =>
                            _openAddGlossaryRuleDialog(context, strings),
                      ),
                    ],
                  ),
                  child: settings.glossaryReplacements.isEmpty
                      ? Text(
                          strings.isChinese
                              ? '尚未添加替换词条。例如配置“夸克转写 -> Cohere Transcribe”后，实时转写与历史会话均可一键自动修正。'
                              : 'No replacement rules yet. Add domain terms (e.g. "co here -> Cohere") to auto-correct live & saved transcripts.',
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      : Wrap(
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
                                  onDeleted: () => state.meetings
                                      .removeGlossaryReplacement(entry.key),
                                ),
                              )
                              .toList(),
                        ),
                ),
                const SizedBox(height: 16),
                // Desktop Meeting Auto-Detector Card
                VbCard(
                  leadingIcon: Icons.videocam_rounded,
                  title: strings.meetingDetectorTitle,
                  subtitle: strings.meetingDetectorDesc,
                  trailing: VbButton(
                    label: strings.isChinese ? '立即检测' : 'Scan Now',
                    icon: Icons.radar_rounded,
                    variant: VbButtonVariant.secondary,
                    size: VbButtonSize.sm,
                    onPressed: () async {
                      final hit = await state.recording
                          .pollMeetingDetectorNow();
                      if (context.mounted) {
                        VbToast.show(
                          context,
                          hit != null
                              ? (strings.isChinese
                                    ? '检测到会议软件：${hit.nameZh}'
                                    : 'Detected meeting app: ${hit.nameEn}')
                              : (strings.isChinese
                                    ? '当前未检测到正在运行的会议软件。'
                                    : 'No active meeting application detected right now.'),
                          tone: hit != null ? VbTone.success : VbTone.neutral,
                        );
                      }
                    },
                  ),
                  child: VbSwitchTile(
                    value: settings.meetingDetectorEnabled,
                    onChanged: (v) =>
                        state.recording.setMeetingDetectorEnabled(v),
                    title: strings.isChinese
                        ? '后台自动侦测 Zoom / Teams / 腾讯会议 / 飞书 / 钉钉'
                        : 'Auto-detect Zoom, Teams, Tencent Meeting, Feishu & DingTalk',
                    subtitle: state.recording.detectedMeetingApp != null
                        ? (strings.isChinese
                              ? '当前检测到：${state.recording.detectedMeetingApp!.nameZh}'
                              : 'Currently detected: ${state.recording.detectedMeetingApp!.nameEn}')
                        : (strings.isChinese
                              ? '检测到会议进程后，顶部将弹出非打扰的一键录制提醒横幅。'
                              : 'Shows a non-intrusive 1-click record banner at the top when a meeting starts.'),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (_show(SettingsCategory.sharing)) ...[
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
                                  icon: const Icon(
                                    Icons.add_link_rounded,
                                    size: 15,
                                  ),
                                  label: Text(
                                    strings.isChinese
                                        ? '添加目标'
                                        : 'Add Destination',
                                  ),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: () =>
                                      _openExportRuleDialog(context),
                                  icon: const Icon(
                                    Icons.rule_rounded,
                                    size: 15,
                                  ),
                                  label: Text(
                                    strings.isChinese ? '添加规则' : 'Add Rule',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tx(
                            'Route finished sessions automatically to local folders, Obsidian vaults, or webhooks/Notion/Linear/Slack (remote destinations honor Private AI Mode).',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '${tx('Destinations')} (${state.automation.exportDestinations.length})',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (state.automation.exportDestinations.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              tx('No export destinations configured.'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          )
                        else
                          ...state.automation.exportDestinations.map(
                            (d) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${d.name} (${d.kind.name})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(d.targetPathOrUrl),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    tooltip: tx('Edit Destination'),
                                    onPressed: () =>
                                        _openExportDestinationDialog(
                                          context,
                                          existing: d,
                                        ),
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: tx('Delete Destination'),
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            final ok = await _confirmAction(
                                              context,
                                              title: tx(
                                                'Delete Export Destination',
                                              ),
                                              message: txf(
                                                'Delete export destination "{0}"?',
                                                [d.name],
                                              ),
                                            );
                                            if (ok) {
                                              await state.automation
                                                  .deleteExportDestination(
                                                    d.id,
                                                  );
                                            }
                                          },
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        const Divider(height: 20),
                        Text(
                          '${tx('Auto-Export Rules')} (${state.automation.exportRules.length})',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (state.automation.exportRules.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              tx('No export rules configured.'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          )
                        else
                          ...state.automation.exportRules.map(
                            (r) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                r.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '${r.format.toUpperCase()} · ${r.anonymize ? tx('Anonymized') : tx('Full PII')} · ${r.autoOnSessionEnd ? tx('Auto on session end') : tx('Manual')}',
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    tooltip: tx('Edit Rule'),
                                    onPressed: () => _openExportRuleDialog(
                                      context,
                                      existing: r,
                                    ),
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: tx('Delete Rule'),
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            final ok = await _confirmAction(
                                              context,
                                              title: tx('Delete Export Rule'),
                                              message: txf(
                                                'Delete export rule "{0}"?',
                                                [r.name],
                                              ),
                                            );
                                            if (ok) {
                                              await state.automation
                                                  .deleteExportRule(r.id);
                                            }
                                          },
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        const Divider(height: 20),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${tx('Export History')} (${state.automation.exportHistory.length})',
                                style: Theme.of(context).textTheme.titleSmall,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (state.automation.exportHistory.isNotEmpty)
                              TextButton(
                                onPressed: state.isBusy
                                    ? null
                                    : () async {
                                        final ok = await _confirmAction(
                                          context,
                                          title: tx('Clear Export History'),
                                          message: txf(
                                            'Clear all {0} recorded export log entries? Already exported files remain on disk.',
                                            [
                                              state
                                                  .automation
                                                  .exportHistory
                                                  .length,
                                            ],
                                          ),
                                          confirmLabel: tx('Clear'),
                                        );
                                        if (ok) {
                                          await state.automation
                                              .clearExportHistory();
                                        }
                                      },
                                child: Text(tx('Clear History')),
                              ),
                          ],
                        ),
                        if (state.automation.exportHistory.isEmpty)
                          Text(
                            tx('No exports recorded yet.'),
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        else
                          ...state.automation.exportHistory
                              .take(8)
                              .map(
                                (h) => ListTile(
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
                                ),
                              ),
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
                                '${tx('Share Branding & Revocable Links')} (${state.automation.shareLinks.length})',
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              onPressed: () =>
                                  _openShareBrandingDialog(context),
                              icon: Icon(Icons.palette_outlined, size: 16),
                              label: Text(tx('Edit Branding')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${tx('Brand:')} ${settings.shareBranding.brandName}'
                          '${settings.shareBranding.handle.isNotEmpty ? ' (${settings.shareBranding.handle})' : ''} · '
                          '${tx('Accent:')} ${settings.shareBranding.accentHex} · '
                          '${tx('Default PII redaction:')} ${settings.shareBranding.hideParticipantNames ? tx('On') : tx('Off')}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        if (state.automation.shareLinks.isEmpty)
                          Text(
                            tx(
                              'No branded share files published yet. Use "Share" inside any session or note to generate one.',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        else
                          ...state.automation.shareLinks
                              .take(10)
                              .map(
                                (link) => ListTile(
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
                                    '${link.title} (${link.format.toUpperCase()}${link.anonymized ? tx(', anonymized') : ''})',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      decoration: link.revoked
                                          ? TextDecoration.lineThrough
                                          : null,
                                    ),
                                  ),
                                  subtitle: Text(
                                    link.revoked
                                        ? tx('Revoked · local file deleted')
                                        : link.filePath,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: link.revoked
                                      ? Chip(
                                          visualDensity: VisualDensity.compact,
                                          label: Text(
                                            tx('Revoked'),
                                            style: TextStyle(fontSize: 11),
                                          ),
                                        )
                                      : OutlinedButton(
                                          onPressed: state.isBusy
                                              ? null
                                              : () async {
                                                  final ok =
                                                      await _confirmAction(
                                                        context,
                                                        title: tx(
                                                          'Revoke Share File',
                                                        ),
                                                        message: txf(
                                                          'Revoke "{0}" and delete its local shared file?',
                                                          [link.title],
                                                        ),
                                                        confirmLabel: tx(
                                                          'Revoke',
                                                        ),
                                                      );
                                                  if (ok) {
                                                    await state.automation
                                                        .revokeShareLink(
                                                          link.id,
                                                        );
                                                  }
                                                },
                                          child: Text(tx('Revoke')),
                                        ),
                                ),
                              ),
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
                                '${tx('Notification Channels')} (${state.automation.notificationChannels.length})',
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
                                size: 16,
                              ),
                              label: Text(tx('Add Channel')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tx(
                            'Deliver session summaries, generated briefs, and calendar reminders via System, Slack, Discord, Telegram, or Webhook. Private AI Mode blocks remote webhooks.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        if (state.automation.notificationChannels.isEmpty)
                          Text(
                            tx('No notification channels configured.'),
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        else
                          ...state.automation.notificationChannels.map(
                            (ch) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${ch.name} (${ch.kind.name})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '${ch.endpointOrChatId.isEmpty ? tx('Local desktop') : ch.endpointOrChatId}'
                                '${ch.lastStatus.isNotEmpty ? '\n${tx('Last:')} ${ch.lastStatus}' : ''}',
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  OutlinedButton(
                                    onPressed: () => state.automation
                                        .testNotificationChannel(ch.id),
                                    child: Text(tx('Test')),
                                  ),
                                  IconButton(
                                    tooltip: tx('Edit Channel'),
                                    onPressed: () =>
                                        _openNotificationChannelDialog(
                                          context,
                                          existing: ch,
                                        ),
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: tx('Delete Channel'),
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            final ok = await _confirmAction(
                                              context,
                                              title: tx(
                                                'Delete Notification Channel',
                                              ),
                                              message: txf(
                                                'Delete notification channel "{0}"?',
                                                [ch.name],
                                              ),
                                            );
                                            if (ok) {
                                              await state.automation
                                                  .deleteNotificationChannel(
                                                    ch.id,
                                                  );
                                            }
                                          },
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (_show(SettingsCategory.privacy)) ...[
                // Platform Audio, Auto-Retention, ZIP & JSON Backup, Local Storage
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tx('Platform Audio, Retention & Local Backup'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${tx(cap.platformLabel)} · ${tx(cap.disclosure)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${tx('Local SQLite Vault:')} ${state.databasePath}',
                          style: VoxbarTypography.mono(
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        const Divider(height: 22),
                        Text(
                          tx('Auto-Retention Policies'),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final trashDropdown = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tx('Auto-Purge Trash After'),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: c.inkSecondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                VbSelect<int>(
                                  value:
                                      const [
                                        0,
                                        7,
                                        14,
                                        30,
                                        90,
                                      ].contains(settings.trashRetentionDays)
                                      ? settings.trashRetentionDays
                                      : 30,
                                  fullWidth: true,
                                  compact: true,
                                  title: tx('Auto-Purge Trash After'),
                                  options: [
                                    VbSelectOption(
                                      value: 0,
                                      label: tx('Never'),
                                    ),
                                    VbSelectOption(
                                      value: 7,
                                      label: tx('7 days'),
                                    ),
                                    VbSelectOption(
                                      value: 14,
                                      label: tx('14 days'),
                                    ),
                                    VbSelectOption(
                                      value: 30,
                                      label: tx('30 days'),
                                    ),
                                    VbSelectOption(
                                      value: 90,
                                      label: tx('90 days'),
                                    ),
                                  ],
                                  onChanged: (v) =>
                                      state.settingsController.updateSettings(
                                        settings.copyWith(
                                          trashRetentionDays: v,
                                        ),
                                      ),
                                ),
                              ],
                            );
                            final audioDropdown = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tx('Auto-Clean Local Audio After'),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: c.inkSecondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                VbSelect<int>(
                                  value:
                                      const [
                                        0,
                                        7,
                                        30,
                                        90,
                                        365,
                                      ].contains(settings.audioRetentionDays)
                                      ? settings.audioRetentionDays
                                      : 0,
                                  fullWidth: true,
                                  compact: true,
                                  title: tx('Auto-Clean Local Audio After'),
                                  options: [
                                    VbSelectOption(
                                      value: 0,
                                      label: tx('Keep forever'),
                                    ),
                                    VbSelectOption(
                                      value: 7,
                                      label: tx('7 days'),
                                    ),
                                    VbSelectOption(
                                      value: 30,
                                      label: tx('30 days'),
                                    ),
                                    VbSelectOption(
                                      value: 90,
                                      label: tx('90 days'),
                                    ),
                                    VbSelectOption(
                                      value: 365,
                                      label: tx('365 days'),
                                    ),
                                  ],
                                  onChanged: (v) =>
                                      state.settingsController.updateSettings(
                                        settings.copyWith(
                                          audioRetentionDays: v,
                                        ),
                                      ),
                                ),
                              ],
                            );
                            final purgeBtn = VbButton(
                              label: state.meetings.lastAutoPurgedCount > 0
                                  ? txf('Purge Now ({0})', [
                                      state.meetings.lastAutoPurgedCount,
                                    ])
                                  : tx('Purge Now'),
                              icon: Icons.cleaning_services_outlined,
                              variant: VbButtonVariant.outline,
                              size: VbButtonSize.sm,
                              onPressed: state.meetings.applyRetentionPolicies,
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
                                        final summary = await state.security
                                            .exportFullZipBackup();
                                        if (context.mounted) {
                                          VbToast.show(
                                            context,
                                            '${txf('ZIP backup written ({0} media files, {1} KB):', [summary.mediaFilesCount, (summary.totalBytes / 1024).toStringAsFixed(1)])} ${summary.archivePath}',
                                            tone: VbTone.success,
                                          );
                                        }
                                      } catch (e) {
                                        if (context.mounted) {
                                          VbToast.show(
                                            context,
                                            '${tx('ZIP export failed:')} $e',
                                            tone: VbTone.danger,
                                          );
                                        }
                                      }
                                    },
                              icon: const Icon(
                                Icons.folder_zip_outlined,
                                size: 17,
                              ),
                              label: Text(tx('Export Full ZIP Backup')),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _importZipBackupDialog(context),
                              icon: const Icon(
                                Icons.unarchive_outlined,
                                size: 17,
                              ),
                              label: Text(tx('Restore ZIP Backup')),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () => _exportBackupDialog(context),
                              icon: Icon(Icons.backup_outlined, size: 17),
                              label: Text(tx('Export JSON Backup')),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _importBackupDialog(context),
                              icon: Icon(Icons.restore_outlined, size: 17),
                              label: Text(tx('Restore Backup JSON')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // v5/v6 Card 1: Encrypted Vault, OS Keystore Sealing & .voxvault
                _buildVaultSecurityCard(context),
                const SizedBox(height: 16),
                // v6 Card: Zero-Knowledge Encrypted Sync (WebDAV + LAN Wi-Fi)
                _buildEncryptedSyncCard(context),
                const SizedBox(height: 16),
              ],
              if (_show(SettingsCategory.integrations)) ...[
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
                                    ? txf('Running :{0} ({1} req)', [
                                        state.mcpServer.port,
                                        state.mcpServer.handledRequests,
                                      ])
                                    : txf('Stopped (port {0})', [
                                        settings.mcpServerPort,
                                      ]),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${txf('Loopback-only JSON-RPC 2.0 MCP server ({0}) + stdio CLI (bin/voxbar_mcp.dart) exposing TalkBar-compatible tools:', [state.mcpServer.endpointUrl])} '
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
                                onPressed: state.automation.stopMcpServer,
                                icon: Icon(Icons.stop_rounded, size: 16),
                                label: Text(tx('Stop MCP Server')),
                              )
                            else
                              FilledButton.icon(
                                onPressed: () =>
                                    state.automation.startMcpServer(
                                      port: settings.mcpServerPort,
                                    ),
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 16,
                                ),
                                label: Text(tx('Start MCP Server')),
                              ),
                            OutlinedButton.icon(
                              onPressed: () => _openMcpPortDialog(context),
                              icon: const Icon(
                                Icons.settings_ethernet,
                                size: 16,
                              ),
                              label: Text(
                                '${tx('Port')} ${settings.mcpServerPort}',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(
                                    text:
                                        state.automation.claudeDesktopMcpConfig,
                                  ),
                                );
                                VbToast.show(
                                  context,
                                  tx('Copied Claude Desktop MCP config JSON.'),
                                  tone: VbTone.success,
                                );
                              },
                              icon: Icon(Icons.copy_rounded, size: 15),
                              label: Text(tx('Copy Claude Desktop Config')),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(
                                    text: state.automation.cursorMcpConfig,
                                  ),
                                );
                                VbToast.show(
                                  context,
                                  tx('Copied Cursor MCP config JSON.'),
                                  tone: VbTone.success,
                                );
                              },
                              icon: Icon(Icons.copy_rounded, size: 15),
                              label: Text(tx('Copy Cursor Config')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // v5/v6 Card 5: External Export Connectors (Obsidian / Notion / Slack / Teams / Telegram)
                _buildExternalConnectorsCard(context),
                const SizedBox(height: 16),
                // v6 Card: Installed AI Tools & One-Click MCP Config
                _buildInstalledAiToolsCard(context),
                const SizedBox(height: 16),
              ],
              if (_show(SettingsCategory.diagnostics)) ...[
                // Native In-Process Local AI Engines (Dart FFI)
                _buildNativeFfiCard(context),
                const SizedBox(height: 16),
                // v5 Card 3: Native Desktop & OS Platform Bridges
                _buildNativePlatformCard(context),
                const SizedBox(height: 16),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVaultSecurityCard(BuildContext context) {
    final c = context.vox;
    final vc = widget.state.security.vaultConfig;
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
                            ? txf('Locks after {0} min idle', [
                                vc.autoLockMinutes,
                              ])
                            : tx('App Lock Off'),
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                    if (hasKeystore)
                      Chip(
                        avatar: Icon(
                          Icons.verified_user_outlined,
                          size: 14,
                          color: c.accent,
                        ),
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
              tx(
                'Protect local transcripts with a PBKDF2-HMAC-SHA256 passphrase + optional OS biometrics, seal SQLite database at rest with an OS Keystore master key, and export/restore tamper-evident encrypted .voxvault archives.',
              ),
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
                  label: Text(
                    vc.appLockEnabled
                        ? tx('Update Vault Passphrase')
                        : tx('Enable Vault App Lock'),
                  ),
                ),
                if (vc.appLockEnabled) ...[
                  OutlinedButton.icon(
                    onPressed: () => widget.state.security.lockVaultNow(),
                    icon: Icon(Icons.lock_rounded, size: 16),
                    label: Text(tx('Lock Now')),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.state.isBusy
                        ? null
                        : () async {
                            final ok = await _confirmAction(
                              context,
                              title: tx('Disable Vault App Lock'),
                              message: tx(
                                'Disable passphrase app lock? The app will open without prompting for your passphrase.',
                              ),
                              confirmLabel: tx('Disable Lock'),
                            );
                            if (ok) {
                              await widget.state.security
                                  .disableVaultPassphrase();
                            }
                          },
                    icon: Icon(Icons.lock_open_outlined, size: 16),
                    label: Text(tx('Disable Lock')),
                  ),
                ],
                FilledButton.tonalIcon(
                  onPressed: () =>
                      widget.state.security.enableKeystoreVaultSealing(),
                  icon: const Icon(Icons.vpn_key_outlined, size: 16),
                  label: Text(strings.vaultKeystoreEnable),
                ),
                OutlinedButton.icon(
                  onPressed: () => widget.state.security.sealDatabaseNow(),
                  icon: const Icon(Icons.enhanced_encryption_rounded, size: 16),
                  label: Text(strings.vaultSealDbNow),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _showExportVoxVaultDialog(context),
                  icon: Icon(Icons.enhanced_encryption_outlined, size: 16),
                  label: Text(tx('Export .voxvault')),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showImportVoxVaultDialog(context),
                  icon: const Icon(
                    Icons.no_encryption_gmailerrorred_outlined,
                    size: 16,
                  ),
                  label: Text(tx('Restore .voxvault')),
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
    final cfg = state.security.syncPeerConfig;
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
                    state.security.lanSyncServerRunning
                        ? 'LAN :${state.security.lanSyncPort} · ${state.security.lanSyncPairingCode ?? ""}'
                        : (cfg.lastSyncStatus.isNotEmpty
                              ? tx(cfg.lastSyncStatus)
                              : tx('Idle')),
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
            if (state.security.lanSyncServerRunning &&
                state.security.lanSyncAddresses.isNotEmpty) ...[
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
                  '${tx('LAN Endpoints:')} ${state.security.lanSyncAddresses.map((a) => 'http://$a:${state.security.lanSyncPort}').join('  |  ')}\n${tx('Pairing Code:')} ${state.security.lanSyncPairingCode ?? ''}',
                  style: VoxbarTypography.mono(fontWeight: FontWeight.w400),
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
                          title:
                              '${strings.syncWebDavTitle} · ${strings.syncPush}',
                          onSubmit: (pass) => state.security
                              .pushEncryptedSyncToWebDav(passphrase: pass),
                        ),
                  icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                  label: Text('${strings.syncPush} (WebDAV)'),
                ),
                OutlinedButton.icon(
                  onPressed: state.isBusy
                      ? null
                      : () => _showSyncPassphraseDialog(
                          context,
                          title:
                              '${strings.syncWebDavTitle} · ${strings.syncPull}',
                          onSubmit: (pass) => state.security
                              .pullEncryptedSyncFromWebDav(passphrase: pass),
                        ),
                  icon: const Icon(Icons.cloud_download_outlined, size: 16),
                  label: Text('${strings.syncPull} (WebDAV)'),
                ),
                FilledButton.icon(
                  onPressed: state.security.lanSyncServerRunning
                      ? () => state.security.stopLanSyncServer()
                      : () => _showSyncPassphraseDialog(
                          context,
                          title: strings.syncStartLanServer,
                          onSubmit: (pass) => state.security.startLanSyncServer(
                            passphrase: pass,
                          ),
                        ),
                  icon: Icon(
                    state.security.lanSyncServerRunning
                        ? Icons.stop_circle_outlined
                        : Icons.wifi_tethering_rounded,
                    size: 16,
                  ),
                  label: Text(
                    state.security.lanSyncServerRunning
                        ? strings.syncStopLanServer
                        : strings.syncStartLanServer,
                  ),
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
                  icon: const Icon(
                    Icons.download_for_offline_outlined,
                    size: 16,
                  ),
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
    final cfg = widget.state.security.syncPeerConfig;
    final urlCtrl = TextEditingController(text: cfg.webdavUrl);
    final userCtrl = TextEditingController(text: cfg.webdavUsername);
    final passCtrl = TextEditingController(text: cfg.webdavPassword);
    final remoteCtrl = TextEditingController(text: cfg.webdavRemotePath);
    var enabled = cfg.webdavEnabled;
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.cloud_sync_outlined,
            title: tx('WebDAV Encrypted Vault Sync'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VbSwitchTile(
                  title: tx('Enable WebDAV Sync'),
                  value: enabled,
                  onChanged: (v) => setDialogState(() => enabled = v),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: urlCtrl,
                  label: tx(
                    'WebDAV Base URL (Nextcloud / OwnCloud / Nutstore)',
                  ),
                  hint: 'https://cloud.example.com/remote.php/dav/files/user',
                ),
                const SizedBox(height: 10),
                VbInput(controller: userCtrl, label: tx('Username')),
                const SizedBox(height: 10),
                VbInput(
                  controller: passCtrl,
                  obscureText: true,
                  label: tx('App Password (stored in OS Keystore)'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: remoteCtrl,
                  label: tx('Remote Vault File Path'),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save'),
                  onPressed: () async {
                    await widget.state.security.saveSyncPeerConfig(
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
                ),
              ],
            ),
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
      await VbModal.show<void>(
        context,
        maxWidth: 440,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.key_rounded,
            title: title,
            body: VbInput(
              controller: passCtrl,
              obscureText: true,
              autofocus: true,
              label: tx('Zero-Knowledge Vault Passphrase (min 4 chars)'),
              errorText: errorText,
              onChanged: (_) {
                if (errorText != null) {
                  setDialogState(() => errorText = null);
                }
              },
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Continue'),
                  onPressed: () {
                    if (passCtrl.text.length < 4) {
                      setDialogState(
                        () => errorText = tx(
                          'Passphrase must be at least 4 characters.',
                        ),
                      );
                      return;
                    }
                    submittedPassphrase = passCtrl.text;
                    Navigator.pop(ctx);
                  },
                ),
              ],
            ),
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
    final cfg = widget.state.security.syncPeerConfig;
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
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.wifi_tethering_rounded,
            title: isPush
                ? tx('Push Vault to LAN Peer')
                : tx('Pull Vault from LAN Peer'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VbInput(
                  controller: hostCtrl,
                  label: tx('Peer LAN IP / Hostname'),
                  hint: '192.168.1.42',
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: portCtrl,
                  keyboardType: TextInputType.number,
                  label: tx('Peer Port'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: codeCtrl,
                  label: tx('6-Digit Pairing Code'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: passCtrl,
                  obscureText: true,
                  label: tx('Vault Encryption Passphrase'),
                  errorText: errorText,
                  onChanged: (_) {
                    if (errorText != null) {
                      setDialogState(() => errorText = null);
                    }
                  },
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: isPush ? tx('Push') : tx('Pull'),
                  onPressed: () {
                    final trimmedHost = hostCtrl.text.trim();
                    final parsedPort = int.tryParse(portCtrl.text.trim());
                    if (trimmedHost.isEmpty) {
                      setDialogState(
                        () => errorText = tx('Enter a peer LAN host.'),
                      );
                      return;
                    }
                    if (parsedPort == null ||
                        parsedPort < 1 ||
                        parsedPort > 65535) {
                      setDialogState(
                        () => errorText = tx('Enter a valid port (1–65535).'),
                      );
                      return;
                    }
                    if (passCtrl.text.length < 4) {
                      setDialogState(
                        () => errorText = tx(
                          'Passphrase must be at least 4 characters.',
                        ),
                      );
                      return;
                    }
                    host = trimmedHost;
                    port = parsedPort;
                    code = codeCtrl.text.trim();
                    passphrase = passCtrl.text;
                    Navigator.pop(ctx);
                  },
                ),
              ],
            ),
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
        await widget.state.security.pushEncryptedSyncToLanPeer(
          peerHost: host!,
          peerPort: port!,
          pairingCode: code ?? '',
          passphrase: passphrase!,
        );
      } else {
        await widget.state.security.pullEncryptedSyncFromLanPeer(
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
    final tools = state.automation.installedAiTools;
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
                  onPressed: () => state.automation.refreshInstalledAiTools(),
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
                txf('Click "{0}" to scan installed local AI tools.', [
                  strings.aiToolsRefresh,
                ]),
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: tools.map((tool) {
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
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
                                horizontal: 6,
                                vertical: 2,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () {
                              final snippet = state.automation
                                  .mcpConfigSnippetForTool(tool.id);
                              Clipboard.setData(ClipboardData(text: snippet));
                              VbToast.show(
                                context,
                                '${tx('Copied MCP JSON for')} ${tool.name}',
                                tone: VbTone.success,
                              );
                            },
                            child: Text(
                              strings.aiToolsCopyMcp,
                              style: const TextStyle(fontSize: 11.5),
                            ),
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
      text: widget.state.security.vaultConfig.autoLockMinutes.toString(),
    );
    var biometric = widget.state.security.vaultConfig.biometricEnabled;
    String? errorText;
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.lock_outline_rounded,
            title: tx('Configure Local Vault Lock'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VbInput(
                  controller: passCtrl,
                  obscureText: true,
                  label: tx('Vault Passphrase (min 4 characters)'),
                  errorText: errorText,
                  onChanged: (_) {
                    if (errorText != null) {
                      setDialogState(() => errorText = null);
                    }
                  },
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: minCtrl,
                  keyboardType: TextInputType.number,
                  label: tx('Auto-lock after idle minutes (0 = manual only)'),
                ),
                const SizedBox(height: 10),
                VbSwitchTile(
                  title: tx('Allow Biometric Unlock'),
                  subtitle: tx('Windows Hello / Face ID / BiometricPrompt'),
                  value: biometric,
                  onChanged: (v) => setDialogState(() => biometric = v),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save Passphrase'),
                  onPressed: () async {
                    if (passCtrl.text.length < 4) {
                      setDialogState(
                        () => errorText = tx(
                          'Passphrase must be at least 4 characters.',
                        ),
                      );
                      return;
                    }
                    final mins = int.tryParse(minCtrl.text.trim()) ?? 15;
                    await widget.state.security.enableVaultPassphrase(
                      passphrase: passCtrl.text,
                      biometricEnabled: biometric,
                      autoLockMinutes: mins.clamp(0, 1440),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      passCtrl.dispose();
      minCtrl.dispose();
    }
  }

  Future<void> _showExportVoxVaultDialog(BuildContext context) async {
    final pathCtrl = TextEditingController(text: '/tmp/voxbar_backup.voxvault');
    final passCtrl = TextEditingController();
    String? errorText;
    String? destinationPath;
    String? passphrase;
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.enhanced_encryption_outlined,
            title: tx('Export Encrypted .voxvault Backup'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VbInput(
                  controller: pathCtrl,
                  label: tx('Destination .voxvault path'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: passCtrl,
                  obscureText: true,
                  label: tx('Encryption passphrase (min 4 chars)'),
                  errorText: errorText,
                  onChanged: (_) {
                    if (errorText != null) {
                      setDialogState(() => errorText = null);
                    }
                  },
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Encrypt & Export'),
                  onPressed: () {
                    final path = pathCtrl.text.trim();
                    if (path.isEmpty) {
                      setDialogState(
                        () => errorText = tx('Enter a destination path.'),
                      );
                      return;
                    }
                    if (passCtrl.text.length < 4) {
                      setDialogState(
                        () => errorText = tx(
                          'Passphrase must be at least 4 characters.',
                        ),
                      );
                      return;
                    }
                    destinationPath = path;
                    passphrase = passCtrl.text;
                    Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      pathCtrl.dispose();
      passCtrl.dispose();
    }
    if (destinationPath != null && passphrase != null) {
      try {
        await widget.state.security.exportEncryptedVaultBackupFile(
          destinationVaultPath: destinationPath!,
          passphrase: passphrase!,
        );
      } catch (e) {
        if (context.mounted) {
          VbToast.show(
            context,
            '${tx('Export failed:')} $e',
            tone: VbTone.danger,
          );
        }
      }
    }
  }

  Future<void> _showImportVoxVaultDialog(BuildContext context) async {
    final pathCtrl = TextEditingController(text: '/tmp/voxbar_backup.voxvault');
    final passCtrl = TextEditingController();
    String? errorText;
    String? vaultPath;
    String? passphrase;
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.lock_open_rounded,
            title: tx('Restore Encrypted .voxvault Backup'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VbInput(
                  controller: pathCtrl,
                  label: tx('Source .voxvault path'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: passCtrl,
                  obscureText: true,
                  label: tx('Decryption passphrase'),
                  errorText: errorText,
                  onChanged: (_) {
                    if (errorText != null) {
                      setDialogState(() => errorText = null);
                    }
                  },
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Decrypt & Restore'),
                  onPressed: () {
                    final path = pathCtrl.text.trim();
                    if (path.isEmpty) {
                      setDialogState(
                        () => errorText = tx('Enter a source path.'),
                      );
                      return;
                    }
                    if (passCtrl.text.isEmpty) {
                      setDialogState(
                        () =>
                            errorText = tx('Enter the decryption passphrase.'),
                      );
                      return;
                    }
                    vaultPath = path;
                    passphrase = passCtrl.text;
                    Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      pathCtrl.dispose();
      passCtrl.dispose();
    }
    if (vaultPath != null && passphrase != null) {
      try {
        await widget.state.security.importEncryptedVaultBackupFile(
          vaultPath: vaultPath!,
          passphrase: passphrase!,
        );
      } catch (e) {
        if (context.mounted) {
          VbToast.show(
            context,
            '${tx('Restore failed:')} $e',
            tone: VbTone.danger,
          );
        }
      }
    }
  }

  Widget _buildMicSelfTestCard(BuildContext context) {
    final c = context.vox;
    final res = widget.state.recording.lastMicSelfTest;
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
                    Icon(
                      Icons.mic_external_on_outlined,
                      size: 18,
                      color: c.accent,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        tx('Microphone Self-Test & Audio Diagnostics'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                FilledButton.tonalIcon(
                  onPressed: widget.state.isBusy
                      ? null
                      : () => widget.state.recording.runMicrophoneSelfTest(),
                  icon: Icon(Icons.graphic_eq_rounded, size: 16),
                  label: Text(tx('Run Mic Self-Test')),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tx(
                'Samples your active input device for 1.2s, measures RMS/peak levels, and verifies PCM capture readiness before a meeting.',
              ),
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
                      txf('Peak RMS {0} · avg RMS {1} · {2} samples', [
                        res.peakRms.toStringAsFixed(4),
                        res.averageRms.toStringAsFixed(4),
                        res.sampleCount,
                      ]),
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
    final caps = widget.state.system.nativePlatformCaps;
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
                    tx('Desktop Tray, Global Hotkeys & Native OS Audio Bridge'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tx(caps?.summary ?? 'Native OS capabilities ready.'),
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
                      '${tx('Platform:')} ${caps.platform}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Chip(
                    label: Text(
                      '${tx('System Loopback:')} ${tx(caps.supportsSystemLoopback ? "Supported" : "Fallback")}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Chip(
                    label: Text(
                      '${tx('Background Service:')} ${tx(caps.supportsBackgroundService ? "Yes" : "No")}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Chip(
                    label: Text(
                      '${tx('Global Hotkeys:')} ${tx(caps.supportsGlobalHotkeys ? "OS Native" : "In-App")}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Chip(
                    label: Text(
                      '${tx('Biometrics:')} ${tx(caps.supportsBiometrics ? "Available" : "Passphrase")}',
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
                  onPressed: () => widget.state.system.configureSystemTray(
                    enabled: !widget.state.system.trayConfigured,
                  ),
                  icon: Icon(
                    widget.state.system.trayConfigured
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_none_outlined,
                    size: 16,
                  ),
                  label: Text(
                    widget.state.system.trayConfigured
                        ? tx('Disable System Tray')
                        : tx('Enable System Tray'),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => widget.state.system.registerGlobalHotkey(
                    actionId: 'toggle_recording',
                    shortcut: 'Ctrl+Shift+R',
                  ),
                  icon: const Icon(
                    Icons.keyboard_command_key_rounded,
                    size: 16,
                  ),
                  label: Text(tx('Register Hotkeys')),
                ),
                OutlinedButton.icon(
                  onPressed: () => widget.state.system.setDesktopAutoStart(
                    !widget.state.system.autoStartEnabled,
                  ),
                  icon: const Icon(Icons.power_settings_new_rounded, size: 16),
                  label: Text(
                    widget.state.system.autoStartEnabled
                        ? tx('Disable Launch at Login')
                        : tx('Enable Launch at Login'),
                  ),
                ),
              ],
            ),
            if (widget.state.system.hotkeyStatuses.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...widget.state.system.hotkeyStatuses.values.map(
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

  Widget _buildNativeFfiCard(BuildContext context) {
    final c = context.vox;
    final engines = widget.state.models.ffiEngineStatuses;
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
                        tx('Native In-Process Local AI Engines (Dart FFI)'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      widget.state.models.refreshNativeFfiEnginesAsync(),
                  icon: Icon(Icons.refresh_rounded, size: 16),
                  label: Text(tx('Re-Probe FFI')),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tx(
                'Probes bundled native C libraries (voxbar_crispasr, voxbar_sherpa, voxbar_llm) via dart:ffi for in-process offline inference.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (engines.isEmpty)
              Text(
                tx(
                  'No FFI engines probed yet. Tap "Re-Probe FFI" to check bundled native libraries.',
                ),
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
                        ? txf('{0} symbol(s)', [eng.verifiedSymbols.length])
                        : tx('Not Bundled'),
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
    final connectors = widget.state.automation.externalConnectorsList;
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
                        '${tx('External Export Connectors')} (${connectors.length})',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _showAddConnectorDialog(context),
                  icon: Icon(Icons.add_rounded, size: 16),
                  label: Text(tx('Add Connector')),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tx(
                'Publish meeting summaries & action items to a local Obsidian vault (works offline in Private AI Mode) or to Notion, Slack, Teams, or a custom webhook.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (connectors.isEmpty)
              Text(
                tx(
                  'No external connectors configured yet. Add an Obsidian vault, Notion, Slack, Teams, or Telegram connector above.',
                ),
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
                    tooltip: tx('Delete Connector'),
                    onPressed: widget.state.isBusy
                        ? null
                        : () async {
                            final ok = await _confirmAction(
                              context,
                              title: tx('Delete External Connector'),
                              message: txf(
                                'Delete connector "{0}"? Existing exported notes remain untouched.',
                                [conn.name],
                              ),
                            );
                            if (ok) {
                              await widget.state.automation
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
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            icon: Icons.cable_rounded,
            title: tx('Add External Export Connector'),
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx('Connector Type'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ctx.vox.inkSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                VbSelect<ExternalConnectorKind>(
                  value: kind,
                  fullWidth: true,
                  title: tx('Connector Type'),
                  options: ExternalConnectorKind.values
                      .map((k) => VbSelectOption(value: k, label: tx(k.label)))
                      .toList(),
                  onChanged: (v) => setDialogState(() => kind = v),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: nameCtrl,
                  label: tx('Connector Name'),
                  hint: kind == ExternalConnectorKind.telegram
                      ? tx('My Telegram Notes')
                      : tx('Team Obsidian Vault'),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: endpointCtrl,
                  label: kind == ExternalConnectorKind.obsidian
                      ? tx('Local Obsidian Vault Directory Path')
                      : (kind == ExternalConnectorKind.telegram
                            ? tx('Telegram Chat ID (e.g. -1001234567890)')
                            : tx('Endpoint / Webhook URL')),
                  hint: kind == ExternalConnectorKind.obsidian
                      ? '/home/user/ObsidianVault'
                      : (kind == ExternalConnectorKind.telegram
                            ? tx(
                                'Click Auto-Detect Chats or paste numeric chat_id',
                              )
                            : 'https://hooks.slack.com/services/...'),
                ),
                if (kind == ExternalConnectorKind.obsidian) ...[
                  const SizedBox(height: 10),
                  VbInput(
                    controller: folderCtrl,
                    label: tx('Subfolder inside Vault'),
                  ),
                ],
                if (kind == ExternalConnectorKind.notion) ...[
                  const SizedBox(height: 10),
                  VbInput(
                    controller: tokenCtrl,
                    obscureText: true,
                    label: tx('Notion Integration Token'),
                  ),
                  const SizedBox(height: 10),
                  VbInput(
                    controller: parentCtrl,
                    label: tx('Parent Database or Page ID'),
                  ),
                ],
                if (kind == ExternalConnectorKind.telegram) ...[
                  const SizedBox(height: 10),
                  VbInput(
                    controller: tokenCtrl,
                    obscureText: true,
                    label: tx('Telegram Bot Token (from @BotFather)'),
                    hint: '123456789:ABCdef...',
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      VbButton(
                        label: strings.telegramProbeBot,
                        icon: Icons.verified_outlined,
                        variant: VbButtonVariant.outline,
                        size: VbButtonSize.sm,
                        onPressed: () async {
                          final msg = await widget.state.automation
                              .probeTelegramBot(tokenCtrl.text.trim());
                          if (!ctx.mounted) return;
                          setDialogState(() => telegramProbeStatus = msg);
                        },
                      ),
                      VbButton(
                        label: strings.telegramDetectChats,
                        icon: Icons.search_rounded,
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.sm,
                        onPressed: () async {
                          final chats = await widget.state.automation
                              .detectTelegramChats(tokenCtrl.text.trim());
                          if (!ctx.mounted) return;
                          setDialogState(() => detectedChats = chats);
                        },
                      ),
                    ],
                  ),
                  if (telegramProbeStatus != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      telegramProbeStatus!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  if (detectedChats.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: detectedChats
                          .map(
                            (ch) => VbChip(
                              label: '${ch.title} (${ch.chatId})',
                              compact: true,
                              onTap: () {
                                endpointCtrl.text = ch.chatId;
                                if (nameCtrl.text.trim().isEmpty) {
                                  nameCtrl.text = ch.title;
                                }
                              },
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ],
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save Connector'),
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
                    await widget.state.automation.saveExternalConnector(conn);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ],
            ),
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
    final badgeColor = ready ? c.decisionGreen : c.followUpAmber;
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
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.inkSecondary),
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
            Icon(Icons.chevron_right_rounded, size: 18, color: c.inkMuted),
          ],
        ),
      ),
    );
  }
}

/// Hardware tier without the repeated "(N cores · ~X GB)" suffix, translated.
String _tierLabel(String tier) {
  final i = tier.indexOf(' (');
  return tx(i > 0 ? tier.substring(0, i) : tier);
}
