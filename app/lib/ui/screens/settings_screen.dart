import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/device_kind.dart';
import '../../services/mcp_server_service.dart';
import '../../services/speaker_pipeline.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../settings/destination_editor.dart';
import '../workspace/workspace_session_modals.dart';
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
  /// Unloads local models from memory after a while unused.
  Widget _idleUnloadCard(BuildContext context) {
    final state = widget.state;
    return VbCard(
      leadingIcon: Icons.memory_rounded,
      title: tx('Free idle models'),
      subtitle: tx(
        'Unload local models from memory after a while unused (an LLM takes 1–5 GB); they reload automatically when needed',
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: VbSegmentedControl<int>(
          value: switch (state.settings.modelIdleUnloadMinutes) {
            0 => 0,
            <= 2 => 1,
            <= 10 => 5,
            _ => 15,
          },
          options: [
            VbSegmentOption(value: 1, label: tx('1 min')),
            VbSegmentOption(value: 5, label: tx('5 min')),
            VbSegmentOption(value: 15, label: tx('15 min')),
            VbSegmentOption(value: 0, label: tx('Never')),
          ],
          onChanged: (m) => state.settingsController.updateSettings(
            state.settings.copyWith(modelIdleUnloadMinutes: m),
          ),
        ),
      ),
    );
  }

  bool _show(SettingsCategory category) =>
      widget.category == null || widget.category == category;

  final _hostCtrl = TextEditingController();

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

  Future<void> _openProviderDialog(
    BuildContext context, {
    AiProviderProfile? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final urlCtrl = TextEditingController(
      text: existing?.baseUrl ?? 'https://api.openai.com/v1',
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
                  options: [
                    for (final t in AiProviderType.values)
                      // VoxBar Cloud is built in, not added.
                      if (t != AiProviderType.voxbarCloud ||
                          selectedType == AiProviderType.voxbarCloud)
                        VbSelectOption(value: t, label: t.name),
                  ],
                  onChanged: (v) => setDialogState(() => selectedType = v),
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
    final pocketChineseActive =
        settings.pocketMode && settings.uiLocale.startsWith('zh');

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
                            // Every interface language in one place.
                            SizedBox(
                              width: 220,
                              child: VbSelect<String>(
                                value:
                                    SupportedLocaleInfo.all.any(
                                      (l) => l.code == settings.uiLocale,
                                    )
                                    ? settings.uiLocale
                                    : 'en',
                                fullWidth: true,
                                searchable: true,
                                title: strings.isChinese ? '界面语言' : 'Language',
                                options: SupportedLocaleInfo.all
                                    .map(
                                      (l) => VbSelectOption(
                                        value: l.code,
                                        label: '${l.nativeName} (${l.label})',
                                      ),
                                    )
                                    .toList(),
                                onChanged: state.system.setUiLocale,
                              ),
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
                // Pocket mode, Wi-Fi-only downloads, screen awake while
                // recording: phone settings.
                if (DeviceKind.isPhone) ...[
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
                ],
                // Appearance & 9 Accent Color Presets + Privacy
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.isChinese ? '主题色' : 'Accent color',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 12),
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
              if (_show(SettingsCategory.models))
                // Speech and the VoxBar Cloud account are above; AI
                // providers and memory use stay here.
                VbCollapsibleSection(
                  title: tx('Advanced'),
                  subtitle: tx('AI providers and routing, memory use'),
                  leadingIcon: Icons.tune_rounded,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _idleUnloadCard(context),
                      const SizedBox(height: 16),
                      // Local AI servers on this machine or the LAN are
                      // trusted under Private AI Mode.
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                strings.isChinese
                                    ? '受信任的本机 / 局域网主机'
                                    : 'Trusted local / LAN hosts',
                                style: Theme.of(context).textTheme.titleMedium,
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
                                        state.settingsController
                                            .addTrustedLocalHost(host);
                                        _hostCtrl.clear();
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    onPressed: () {
                                      final host = _hostCtrl.text.trim();
                                      if (host.isEmpty) return;
                                      state.settingsController
                                          .addTrustedLocalHost(host);
                                      _hostCtrl.clear();
                                    },
                                    child: Text(
                                      strings.isChinese ? '添加' : 'Add Host',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      // AI Providers & Per-Operation Routing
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
                                      tx(
                                        'AI Providers & Per-Operation Routing',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton.tonalIcon(
                                    onPressed: () =>
                                        _openProviderDialog(context),
                                    icon: Icon(Icons.add, size: 16),
                                    label: Text(tx('Add Provider')),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              ...AiOperation.values.map((op) {
                                final rawSelected =
                                    settings.operationProviderMap[op.name] ??
                                    AppCatalogs.voxbarCloudProviderId;
                                final selectedId =
                                    state.providers.any(
                                      (p) => p.id == rawSelected,
                                    )
                                    ? rawSelected
                                    : (state.providers.isNotEmpty
                                          ? state.providers.first.id
                                          : AppCatalogs.voxbarCloudProviderId);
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
                                        onChanged: (v) => state
                                            .settingsController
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
                                        onPressed: () => state
                                            .settingsController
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
                                      if (provider.id !=
                                          AppCatalogs.voxbarCloudProviderId)
                                        IconButton(
                                          tooltip: tx('Remove Provider'),
                                          onPressed: state.isBusy
                                              ? null
                                              : () async {
                                                  final ok =
                                                      await _confirmAction(
                                                        context,
                                                        title: tx(
                                                          'Remove AI Provider',
                                                        ),
                                                        message: txf(
                                                          'Remove provider "{0}"? Operations routed to it will fall back to the default local engine.',
                                                          [provider.name],
                                                        ),
                                                        confirmLabel: tx(
                                                          'Remove',
                                                        ),
                                                      );
                                                  if (ok) {
                                                    await state
                                                        .settingsController
                                                        .deleteProvider(
                                                          provider.id,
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
                  ),
                ),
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
                        // A phone keeps recording controls in the
                        // notification and the lock screen.
                        if (DeviceKind.isComputer) ...[
                          const SizedBox(height: 10),
                          VbSwitchTile(
                            value: settings.compactBarEnabled,
                            onChanged: (v) =>
                                state.settingsController.updateSettings(
                                  settings.copyWith(compactBarEnabled: v),
                                ),
                            title: strings.isChinese
                                ? '录音时在其他页面显示迷你控制条'
                                : 'Show the compact bar on other pages',
                            subtitle: strings.isChinese
                                ? '离开正在录音的笔记时，悬浮显示实时字幕、音量和快捷控制。'
                                : 'While recording, a floating bar with live captions, levels and controls appears when you leave the note.',
                          ),
                        ],
                        const SizedBox(height: 10),
                        // Presets first: where the user records, not
                        // thresholds.
                        VbSelect<String>(
                          label: tx('Where you record'),
                          value: settings.recordingEnvironment,
                          fullWidth: true,
                          options: [
                            VbSelectOption(
                              value: 'quiet',
                              label: tx('Quiet room'),
                            ),
                            VbSelectOption(
                              value: 'normal',
                              label: tx('Meeting room or call'),
                            ),
                            VbSelectOption(
                              value: 'noisy',
                              label: tx('Noisy place (café, open office)'),
                            ),
                            VbSelectOption(
                              value: 'far',
                              label: tx('Far from the speaker (lecture hall)'),
                            ),
                          ],
                          onChanged: (v) =>
                              state.settingsController.updateSettings(
                                settings.copyWith(recordingEnvironment: v),
                              ),
                        ),
                        if (!(state.models
                                .liveLocalModelById(sileroVadModelId)
                                ?.isInstalled ??
                            false)) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  // Silero VAD finds speech by itself; without
                                  // it, a loudness threshold does.
                                  tx('Speech sensitivity (without Silero VAD)'),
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
                                        settings.copyWith(
                                          vadSpeechThreshold: v,
                                        ),
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ],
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
                VbCard(
                  leadingIcon: Icons.notifications_active_outlined,
                  title: strings.isChinese ? '会议提醒' : 'Meeting reminders',
                  subtitle: strings.isChinese ? '日历会议开始前提醒你，一键开始记录。' : 'A notification as a calendar meeting starts, with a Record button.',
                  child: VbSwitchTile(
                    value: settings.meetingRemindersEnabled,
                    onChanged: (v) => state.settingsController.updateSettings(
                      settings.copyWith(meetingRemindersEnabled: v),
                    ),
                    title: strings.isChinese
                        ? '会议开始时提醒'
                        : 'Remind me when a meeting starts',
                    subtitle: strings.isChinese ? '按每个会议设置的提前时间提醒（默认提前 5 分钟）。' : 'At each meeting\'s reminder time (5 minutes before by default).',
                  ),
                ),
                const SizedBox(height: 16),
                // Call detection (desktop: phones hand the microphone and
                // the call audio to the call app, so VoxBar can't record a
                // call there anyway).
                if (DeviceKind.isComputer &&
                    state.meetingDetector.isSupportedPlatform) ...[
                  VbCard(
                    leadingIcon: Icons.videocam_rounded,
                    title: strings.meetingDetectorTitle,
                    subtitle: strings.meetingDetectorDesc,
                    trailing: VbButton(
                      label: strings.isChinese ? '立即检测' : 'Check now',
                      icon: Icons.radar_rounded,
                      variant: VbButtonVariant.secondary,
                      size: VbButtonSize.sm,
                      onPressed: () async {
                        final hit = await state.meetingDetector
                            .detectActiveMeetings();
                        final call = hit.firstOrNull;
                        if (context.mounted) {
                          VbToast.show(
                            context,
                            call != null
                                ? (strings.isChinese
                                      ? '通话进行中：${call.nameZh}'
                                      : 'Call in progress: ${call.nameEn}')
                                : (strings.isChinese
                                      ? '现在没有通话。'
                                      : 'No call right now.'),
                            tone: call != null
                                ? VbTone.success
                                : VbTone.neutral,
                          );
                        }
                      },
                    ),
                    child: VbSwitchTile(
                      value: settings.meetingDetectorEnabled,
                      onChanged: (v) =>
                          state.recording.setMeetingDetectorEnabled(v),
                      title: strings.isChinese
                          ? '通话开始时提示记笔记'
                          : 'Offer to take notes when a call starts',
                      subtitle: state.recording.detectedMeetingApp != null
                          ? (strings.isChinese
                                ? '通话进行中：${state.recording.detectedMeetingApp!.nameZh}'
                                : 'Call in progress: ${state.recording.detectedMeetingApp!.nameEn}')
                          : (strings.isChinese
                                ? '只打开软件不会提示；进入通话才提示（会议软件在用麦克风，或你静音旁听时在播放通话声音）。通话结束约一分钟后自动停止录音。'
                                : 'Opening an app does not count, joining a call does (the app uses the microphone, or plays the call while you are muted). Recording stops about a minute after the call ends.'),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
              if (_show(SettingsCategory.connections)) ...[
                _buildDestinationsCard(context),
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
                // AI agents and tools on this computer (MCP); a phone runs
                // no local servers.
                if (DeviceKind.isComputer) ...[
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
                                      text: state
                                          .automation
                                          .claudeDesktopMcpConfig,
                                    ),
                                  );
                                  VbToast.show(
                                    context,
                                    tx(
                                      'Copied Claude Desktop MCP config JSON.',
                                    ),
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
                  // v6 Card: Installed AI Tools & One-Click MCP Config
                  _buildInstalledAiToolsCard(context),
                  const SizedBox(height: 16),
                ],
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
                          tx('Storage & retention'),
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
                        const SizedBox(height: 10),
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
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _buildBackupCard(context),
                const SizedBox(height: 16),
                // v5/v6 Card 1: Encrypted Vault, OS Keystore Sealing & .voxvault
                _buildVaultSecurityCard(context),
                const SizedBox(height: 16),
                // v6 Card: Zero-Knowledge Encrypted Sync (WebDAV + LAN Wi-Fi)
                _buildEncryptedSyncCard(context),
                const SizedBox(height: 16),
              ],
              if (_show(SettingsCategory.diagnostics)) ...[
                // Native In-Process Speech Engines (Dart FFI)
                _buildNativeFfiCard(context),
                const SizedBox(height: 16),
                // Tray, global hotkeys, launch at login: computers only.
                if (DeviceKind.isComputer) ...[
                  _buildNativePlatformCard(context),
                  const SizedBox(height: 16),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Places meeting notes are sent to (by hand from a note's Share menu, or
  /// by an automation after each meeting), with the recent history.
  Widget _buildDestinationsCard(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final automation = state.automation;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tx('Destinations'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                VbButton(
                  label: tx('Add destination'),
                  icon: Icons.add_rounded,
                  variant: VbButtonVariant.secondary,
                  size: VbButtonSize.sm,
                  onPressed: () => DestinationEditor.show(context, state),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tx(
                'Folders, Obsidian, Notion, Slack, Teams, Telegram, webhooks or a desktop notification. Send a note from its Share menu, or every meeting with an automation (Skills › Automations).',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (automation.destinations.isEmpty)
              Text(
                tx('No destinations yet.'),
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              for (final d in automation.destinations)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    destinationIcon(d.kind),
                    size: 20,
                    color: d.enabled ? c.olive : c.inkMuted,
                  ),
                  title: Text(
                    d.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    [
                      destinationKindLabel(d.kind),
                      if (d.lastStatus.isNotEmpty) d.lastStatus,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      VbSwitch(
                        value: d.enabled,
                        onChanged: (v) =>
                            automation.saveDestination(d.copyWith(enabled: v)),
                      ),
                      VbMenuButton<String>(
                        icon: Icons.more_horiz_rounded,
                        tooltip: tx('More'),
                        items: [
                          VbMenuItem(
                            value: 'edit',
                            label: tx('Edit'),
                            icon: Icons.edit_outlined,
                          ),
                          VbMenuItem(
                            value: 'test',
                            label: tx('Test'),
                            icon: Icons.network_check_rounded,
                          ),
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
                              await DestinationEditor.show(
                                context,
                                state,
                                destination: d,
                              );
                            case 'test':
                              await automation.testDestination(d);
                            case 'delete':
                              final ok = await _confirmAction(
                                context,
                                title: tx('Delete destination'),
                                message: txf(
                                  'Delete "{0}"? Automations stop sending to it.',
                                  [d.name],
                                ),
                              );
                              if (ok) await automation.deleteDestination(d.id);
                          }
                        },
                      ),
                    ],
                  ),
                ),
            if (automation.exportHistory.isNotEmpty) ...[
              const Divider(height: 22),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tx('Recently sent'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  TextButton(
                    onPressed: automation.clearExportHistory,
                    child: Text(tx('Clear')),
                  ),
                ],
              ),
              for (final h in automation.exportHistory.take(5))
                ListTile(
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
                    '${h.sessionTitle} → ${h.destinationName}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    h.outputLocation.isNotEmpty ? h.outputLocation : h.detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// One backup: everything (notes, settings, recordings) in a single file,
  /// encrypted when a password is given.
  Widget _buildBackupCard(BuildContext context) {
    final state = widget.state;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tx('Backup'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              tx(
                'One file with your notes, documents, settings and recordings. Add a password to encrypt it.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                VbButton(
                  label: tx('Back up now'),
                  icon: Icons.backup_outlined,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
                  onPressed: state.isBusy ? null : () => _backUp(context),
                ),
                VbButton(
                  label: tx('Restore from backup'),
                  icon: Icons.restore_outlined,
                  variant: VbButtonVariant.secondary,
                  size: VbButtonSize.sm,
                  onPressed: state.isBusy ? null : () => _restore(context),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _backUp(BuildContext context) async {
    final password = TextEditingController();
    try {
      final go = await VbModal.show<bool>(
        context,
        maxWidth: 440,
        builder: (ctx) => VbModalFrame(
          title: tx('Back up now'),
          icon: Icons.backup_outlined,
          body: VbInput(
            controller: password,
            label: tx('Password (optional)'),
            hint: tx('Leave empty for an unencrypted backup'),
            obscureText: true,
          ),
          actions: [
            VbButton(
              label: tx('Cancel'),
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
            VbButton(
              label: tx('Back up'),
              variant: VbButtonVariant.primary,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      );
      if (go != true) return;
      final summary = await widget.state.security.backUp(
        password: password.text,
      );
      if (context.mounted) {
        await Clipboard.setData(ClipboardData(text: summary.archivePath));
        if (context.mounted) {
          VbToast.show(
            context,
            txf('Backed up to {0} (path copied).', [summary.archivePath]),
            tone: VbTone.success,
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        VbToast.show(context, '$e', tone: VbTone.danger);
      }
    } finally {
      password.dispose();
    }
  }

  Future<void> _restore(BuildContext context) async {
    final path = TextEditingController();
    final password = TextEditingController();
    try {
      final go = await VbModal.show<bool>(
        context,
        maxWidth: 480,
        builder: (ctx) => VbModalFrame(
          title: tx('Restore from backup'),
          subtitle: tx('Replaces what is on this device with the backup.'),
          icon: Icons.restore_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: path,
                label: tx('Backup file'),
                hint: '…/voxbar_backup_20261213.zip',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: password,
                label: tx('Password (if it has one)'),
                obscureText: true,
              ),
            ],
          ),
          actions: [
            VbButton(
              label: tx('Cancel'),
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
            VbButton(
              label: tx('Restore'),
              variant: VbButtonVariant.danger,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      );
      if (go != true || path.text.trim().isEmpty) return;
      await widget.state.security.restoreBackup(
        path.text.trim(),
        password: password.text,
      );
    } catch (e) {
      if (context.mounted) {
        VbToast.show(context, '$e', tone: VbTone.danger);
      }
    } finally {
      path.dispose();
      password.dispose();
    }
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
                // The computer receives; a phone pushes to it.
                if (DeviceKind.isComputer)
                  FilledButton.icon(
                    onPressed: state.security.lanSyncServerRunning
                        ? () => state.security.stopLanSyncServer()
                        : () => _showSyncPassphraseDialog(
                            context,
                            title: strings.syncStartLanServer,
                            onSubmit: (pass) => state.security
                                .startLanSyncServer(passphrase: pass),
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
                // The tray (menu bar) and global hotkeys on computers.
                if (Platform.isWindows ||
                    Platform.isMacOS ||
                    Platform.isLinux) ...[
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
                      // ⌃⌥R on a Mac: ⌘⇧R reloads pages in browsers.
                      shortcut: Platform.isMacOS
                          ? 'Control+Option+R'
                          : 'Ctrl+Shift+R',
                    ),
                    icon: const Icon(
                      Icons.keyboard_command_key_rounded,
                      size: 16,
                    ),
                    label: Text(tx('Register Hotkeys')),
                  ),
                ],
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
                        tx('Native In-Process Speech Engines (Dart FFI)'),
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
}
