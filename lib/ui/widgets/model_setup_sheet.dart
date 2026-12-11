import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

enum ModelSetupFocus { stt, llm, both }

/// Minimalist mobile-style bottom sheet shown when a user enables recording or
/// AI chat without a downloaded on-device model or configured cloud model — or
/// whenever they tap the compact model status pill.
///
/// Design philosophy: keep the main screen uncluttered; fold model downloads
/// and cloud API forms cleanly into a 2-tab sheet (On-Device Default | Cloud).
class ModelSetupSheet extends StatefulWidget {
  const ModelSetupSheet({
    super.key,
    required this.state,
    this.focus = ModelSetupFocus.both,
    this.onContinueAnyway,
    this.continueLabel,
  });

  final AppState state;
  final ModelSetupFocus focus;
  final VoidCallback? onContinueAnyway;
  final String? continueLabel;

  /// Presents the minimalist model setup sheet. Returns `true` if the user
  /// chose to proceed (either after configuring/downloading or tapping continue).
  static Future<bool> show(
    BuildContext context,
    AppState state, {
    ModelSetupFocus focus = ModelSetupFocus.both,
    bool allowContinueAnyway = false,
    String? continueLabel,
  }) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: ModelSetupSheet(
          state: state,
          focus: focus,
          continueLabel: continueLabel,
          onContinueAnyway: allowContinueAnyway
              ? () => Navigator.of(ctx).pop(true)
              : null,
        ),
      ),
    );
    return result ?? false;
  }

  @override
  State<ModelSetupSheet> createState() => _ModelSetupSheetState();
}

class _ModelSetupSheetState extends State<ModelSetupSheet> {
  // 0 = On-Device (Default), 1 = Cloud Models
  int _tab = 0;

  // Selected Cloud STT & LLM presets inside the Cloud tab
  String _selectedSttMode = 'openai';
  String _selectedLlmPresetId = 'openai-byok';

  final _sttKeyCtrl = TextEditingController();
  final _sttModelCtrl = TextEditingController();
  final _sttEndpointCtrl = TextEditingController();
  final _azureRegionCtrl = TextEditingController();

  final _llmKeyCtrl = TextEditingController();
  final _llmModelCtrl = TextEditingController();
  final _llmEndpointCtrl = TextEditingController();

  bool _savingCloud = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    final s = widget.state.settings;
    if (s.sttBackendMode != 'local') {
      _selectedSttMode = s.sttBackendMode;
    }
    _syncSttControllers();
    final activeProvId = widget.state.activeLlmProviderId;
    final currentProv = widget.state.providers.cast<AiProviderProfile?>().firstWhere(
          (p) => p?.id == activeProvId && p?.isLocal == false,
          orElse: () => null,
        );
    if (currentProv != null &&
        AppCatalogs.cloudLlmPresets.any((p) => p.id == currentProv.id)) {
      _selectedLlmPresetId = currentProv.id;
    }
    _syncLlmControllers();
  }

  @override
  void dispose() {
    _sttKeyCtrl.dispose();
    _sttModelCtrl.dispose();
    _sttEndpointCtrl.dispose();
    _azureRegionCtrl.dispose();
    _llmKeyCtrl.dispose();
    _llmModelCtrl.dispose();
    _llmEndpointCtrl.dispose();
    super.dispose();
  }

  CloudSttPreset get _currentSttPreset => AppCatalogs.cloudSttPresets.firstWhere(
        (p) => p.mode == _selectedSttMode,
        orElse: () => AppCatalogs.cloudSttPresets.first,
      );

  CloudLlmPreset get _currentLlmPreset => AppCatalogs.cloudLlmPresets.firstWhere(
        (p) => p.id == _selectedLlmPresetId,
        orElse: () => AppCatalogs.cloudLlmPresets.first,
      );

  void _syncSttControllers() {
    final s = widget.state.settings;
    final preset = _currentSttPreset;
    if (preset.mode == 'azure') {
      _sttKeyCtrl.text = s.azureSpeechKey;
      _azureRegionCtrl.text = s.azureSpeechRegion.isEmpty
          ? preset.defaultRegion
          : s.azureSpeechRegion;
      _sttEndpointCtrl.text = s.azureSpeechEndpoint;
      _sttModelCtrl.text = preset.defaultModel;
    } else {
      _sttKeyCtrl.text = s.cloudSttApiKey;
      _sttModelCtrl.text = s.sttBackendMode == preset.mode &&
              s.cloudSttModel.isNotEmpty
          ? s.cloudSttModel
          : preset.defaultModel;
      _sttEndpointCtrl.text = s.sttBackendMode == preset.mode &&
              s.cloudSttEndpoint.isNotEmpty
          ? s.cloudSttEndpoint
          : preset.defaultEndpoint;
    }
  }

  void _syncLlmControllers() {
    final preset = _currentLlmPreset;
    final existing = widget.state.providers.cast<AiProviderProfile?>().firstWhere(
          (p) => p?.id == preset.id,
          orElse: () => null,
        );
    _llmKeyCtrl.text = existing?.apiKey ?? '';
    _llmModelCtrl.text = (existing != null && existing.modelId.isNotEmpty)
        ? existing.modelId
        : preset.defaultModelId;
    _llmEndpointCtrl.text = (existing != null && existing.baseUrl.isNotEmpty)
        ? existing.baseUrl
        : preset.defaultBaseUrl;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final zh = strings.isChinese;
    final c = context.vox;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final readiness = state.modelReadiness;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
            maxWidth: 560,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  strings.modelSetupTitle,
                  style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  strings.modelSetupSubtitle,
                  style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                // Minimal 2-segment toggle: On-Device Default | Cloud Models
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment<int>(
                      value: 0,
                      icon: const Icon(Icons.smartphone_rounded, size: 18),
                      label: Text(strings.onDeviceDefault),
                    ),
                    ButtonSegment<int>(
                      value: 1,
                      icon: const Icon(Icons.cloud_outlined, size: 18),
                      label: Text(strings.cloudModels),
                    ),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (sel) {
                    setState(() {
                      _tab = sel.first;
                      _statusMessage = null;
                    });
                  },
                ),
                const SizedBox(height: 18),
                if (_tab == 0)
                  _buildOnDeviceTab(context, state, strings, readiness, zh)
                else
                  _buildCloudTab(context, state, strings, zh),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: c.decisionGreen.withAlpha(28),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: tt.bodySmall?.copyWith(
                        color: c.decisionGreen,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    if (widget.onContinueAnyway != null)
                      Expanded(
                        child: TextButton(
                          onPressed: widget.onContinueAnyway,
                          child: Text(
                            widget.continueLabel ??
                                strings.continueWithoutModel,
                          ),
                        ),
                      ),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: Text(zh ? '完成' : 'Done'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOnDeviceTab(
    BuildContext context,
    AppState state,
    VoxStrings strings,
    ModelReadinessReport readiness,
    bool zh,
  ) {
    final asrSpec = state.liveLocalModelById(readiness.recommendedAsrModelId) ??
        state.localModels.firstWhere(
          (m) => m.kind == LocalModelKind.asr,
          orElse: () => AppCatalogs.localModels.firstWhere(
            (m) => m.kind == LocalModelKind.asr,
          ),
        );
    final llmSpec = state.liveLocalModelById(readiness.recommendedLlmModelId) ??
        state.localModels.firstWhere(
          (m) => m.kind == LocalModelKind.llm,
          orElse: () => AppCatalogs.localModels.firstWhere(
            (m) => m.kind == LocalModelKind.llm,
          ),
        );

    final showStt = widget.focus != ModelSetupFocus.llm;
    final showLlm = widget.focus != ModelSetupFocus.stt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showStt)
          _OnDeviceModelRow(
            title: strings.speechModelLabel,
            spec: asrSpec,
            zh: zh,
            onDownload: () async {
              await state.useOnDeviceDefaultModels(enablePrivateAi: true);
              await state.downloadLocalModel(asrSpec);
              if (mounted) {
                setState(() {
                  _statusMessage = zh
                      ? '已选择并准备端侧语音模型 ${asrSpec.name}'
                      : 'Selected on-device STT ${asrSpec.name}';
                });
              }
            },
            onSelectActive: () async {
              await state.updateSettings(
                state.settings.copyWith(
                  sttBackendMode: 'local',
                  activeAsrModelId: asrSpec.id,
                ),
              );
              if (mounted) {
                setState(() {
                  _statusMessage = zh
                      ? '已切换为端侧语音模型 ${asrSpec.name}'
                      : 'Using on-device STT ${asrSpec.name}';
                });
              }
            },
          ),
        if (showStt && showLlm) const SizedBox(height: 12),
        if (showLlm)
          _OnDeviceModelRow(
            title: strings.aiModelLabel,
            spec: llmSpec,
            zh: zh,
            onDownload: () async {
              await state.useOnDeviceDefaultModels(enablePrivateAi: true);
              await state.downloadLocalModel(llmSpec);
              if (mounted) {
                setState(() {
                  _statusMessage = zh
                      ? '已选择并准备端侧 AI 模型 ${llmSpec.name}'
                      : 'Selected on-device AI ${llmSpec.name}';
                });
              }
            },
            onSelectActive: () async {
              await state.useOnDeviceDefaultModels(enablePrivateAi: true);
              await state.updateSettings(
                state.settings.copyWith(
                  activeLocalModelId: llmSpec.id,
                ),
              );
              if (mounted) {
                setState(() {
                  _statusMessage = zh
                      ? '已切换为端侧 AI 模型 ${llmSpec.name}'
                      : 'Using on-device AI ${llmSpec.name}';
                });
              }
            },
          ),
        const SizedBox(height: 12),
        if (readiness.sttIsCloud || readiness.llmIsCloud)
          OutlinedButton.icon(
            onPressed: () async {
              await state.useOnDeviceDefaultModels(enablePrivateAi: true);
              if (mounted) {
                setState(() {
                  _statusMessage = zh
                      ? '已恢复全部端侧默认模型'
                      : 'Switched back to built-in on-device defaults';
                });
              }
            },
            icon: const Icon(Icons.shield_outlined, size: 18),
            label: Text(
              zh ? '恢复全部为端侧本地模型' : 'Switch All Back to On-Device',
            ),
          ),
      ],
    );
  }

  Widget _buildCloudTab(
    BuildContext context,
    AppState state,
    VoxStrings strings,
    bool zh,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final showStt = widget.focus != ModelSetupFocus.llm;
    final showLlm = widget.focus != ModelSetupFocus.stt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showStt) ...[
          Text(
            strings.speechModelLabel,
            style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in AppCatalogs.cloudSttPresets)
                ChoiceChip(
                  label: Text(preset.name),
                  selected: _selectedSttMode == preset.mode,
                  onSelected: (_) {
                    setState(() {
                      _selectedSttMode = preset.mode;
                      _syncSttControllers();
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          Material(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _currentSttPreset.subtitle,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _sttKeyCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: _currentSttPreset.mode == 'azure'
                        ? (zh ? 'Azure Speech 订阅密钥' : 'Azure Speech Key')
                        : 'API Key',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                if (_currentSttPreset.requiresRegion) ...[
                  TextField(
                    controller: _azureRegionCtrl,
                    decoration: InputDecoration(
                      labelText: zh
                          ? 'Azure 区域 (例如 eastus / eastasia)'
                          : 'Azure Region (e.g. eastus, westus2)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                ] else ...[
                  TextField(
                    controller: _sttModelCtrl,
                    decoration: InputDecoration(
                      labelText: zh ? '转写模型' : 'STT Model',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    zh ? '自定义端点 (可选)' : 'Custom Endpoint (Optional)',
                    style: tt.bodySmall,
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TextField(
                        controller: _sttEndpointCtrl,
                        decoration: InputDecoration(
                          labelText: zh ? 'Endpoint URL' : 'Endpoint URL',
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: _savingCloud
                      ? null
                      : () async {
                          setState(() => _savingCloud = true);
                          try {
                            await state.configureCloudSttPreset(
                              mode: _selectedSttMode,
                              apiKey: _sttKeyCtrl.text,
                              model: _sttModelCtrl.text,
                              endpoint: _sttEndpointCtrl.text,
                              azureRegion: _azureRegionCtrl.text,
                            );
                            if (mounted) {
                              setState(() {
                                _statusMessage = zh
                                    ? '已启用云端语音：${_currentSttPreset.name}'
                                    : 'Enabled ${_currentSttPreset.name}';
                              });
                            }
                          } finally {
                            if (mounted) setState(() => _savingCloud = false);
                          }
                        },
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: Text(zh ? '保存并启用语音模型' : 'Save Cloud STT'),
                ),
              ],
            ),
            ),
          ),
        ],
        if (showStt && showLlm) const SizedBox(height: 18),
        if (showLlm) ...[
          Text(
            strings.aiModelLabel,
            style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in AppCatalogs.cloudLlmPresets)
                ChoiceChip(
                  label: Text(preset.name),
                  selected: _selectedLlmPresetId == preset.id,
                  onSelected: (_) {
                    setState(() {
                      _selectedLlmPresetId = preset.id;
                      _syncLlmControllers();
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          Material(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _currentLlmPreset.subtitle,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _llmKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'API Key',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _llmModelCtrl,
                  decoration: InputDecoration(
                    labelText: _currentLlmPreset.modelLabel,
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                if (_currentLlmPreset.providerType ==
                        AiProviderType.azureOpenAi ||
                    _currentLlmPreset.endpointHint != null)
                  TextField(
                    controller: _llmEndpointCtrl,
                    decoration: InputDecoration(
                      labelText: 'Endpoint URL',
                      hintText: _currentLlmPreset.endpointHint,
                      isDense: true,
                    ),
                  )
                else
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      zh ? '高级端点 URL (可选)' : 'Base URL (Optional)',
                      style: tt.bodySmall,
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TextField(
                          controller: _llmEndpointCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Base URL',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: _savingCloud
                      ? null
                      : () async {
                          setState(() => _savingCloud = true);
                          try {
                            await state.configureCloudLlmPreset(
                              preset: _currentLlmPreset,
                              apiKey: _llmKeyCtrl.text,
                              baseUrl: _llmEndpointCtrl.text,
                              modelId: _llmModelCtrl.text,
                            );
                            if (mounted) {
                              setState(() {
                                _statusMessage = zh
                                    ? '已启用云端 AI：${_currentLlmPreset.name}'
                                    : 'Enabled ${_currentLlmPreset.name}';
                              });
                            }
                          } finally {
                            if (mounted) setState(() => _savingCloud = false);
                          }
                        },
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: Text(zh ? '保存并启用 AI 模型' : 'Save Cloud AI'),
                ),
              ],
            ),
            ),
          ),
        ],
      ],
    );
  }
}

class _OnDeviceModelRow extends StatelessWidget {
  const _OnDeviceModelRow({
    required this.title,
    required this.spec,
    required this.zh,
    required this.onDownload,
    required this.onSelectActive,
  });

  final String title;
  final LocalModelSpec spec;
  final bool zh;
  final VoidCallback onDownload;
  final VoidCallback onSelectActive;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final downloaded = spec.isInstalled;
    final progress = spec.downloadProgress;
    final downloading = progress != null && !downloaded;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.32),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: tt.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${spec.name} · ${spec.sizeLabel}',
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (downloaded)
                FilledButton.tonal(
                  onPressed: onSelectActive,
                  child: Text(zh ? '已下载 · 使用' : 'Use'),
                )
              else if (downloading)
                Text(
                  '${(progress * 100).round()}%',
                  style: tt.labelLarge?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w700,
                  ),
                )
              else
                FilledButton.icon(
                  onPressed: onDownload,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(zh ? '下载' : 'Download'),
                ),
            ],
          ),
          if (downloading) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: progress > 0 ? progress : null),
            ),
          ],
          if (spec.downloadError != null && spec.downloadError!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              spec.downloadError!,
              style: tt.bodySmall?.copyWith(color: cs.error),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}
