import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/device_benchmark_service.dart';
import '../../services/model_download_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import 'model_download_progress_view.dart';
import '../../l10n/ui_text.dart';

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

  /// Presents the centered model setup modal. Returns `true` if the user
  /// chose to proceed (either after configuring/downloading or tapping continue).
  static Future<bool> show(
    BuildContext context,
    AppState state, {
    ModelSetupFocus focus = ModelSetupFocus.both,
    bool allowContinueAnyway = false,
    String? continueLabel,
  }) async {
    final result = await VbModal.show<bool>(
      context,
      maxWidth: 620,
      maxHeightFraction: 0.88,
      builder: (ctx) => ModelSetupSheet(
        state: state,
        focus: focus,
        continueLabel: continueLabel,
        onContinueAnyway: allowContinueAnyway
            ? () => Navigator.of(ctx).pop(true)
            : null,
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
  bool _showSttKey = false;
  bool _showLlmKey = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    final s = widget.state.settings;
    if (s.sttBackendMode != 'local') {
      _selectedSttMode = s.sttBackendMode;
    }
    _syncSttControllers();
    final activeProvId = widget.state.models.activeLlmProviderId;
    final currentProv = widget.state.providers
        .cast<AiProviderProfile?>()
        .firstWhere(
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

  CloudSttPreset get _currentSttPreset =>
      AppCatalogs.cloudSttPresets.firstWhere(
        (p) => p.mode == _selectedSttMode,
        orElse: () => AppCatalogs.cloudSttPresets.first,
      );

  CloudLlmPreset get _currentLlmPreset =>
      AppCatalogs.cloudLlmPresets.firstWhere(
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
      _sttModelCtrl.text =
          s.sttBackendMode == preset.mode && s.cloudSttModel.isNotEmpty
          ? s.cloudSttModel
          : preset.defaultModel;
      _sttEndpointCtrl.text =
          s.sttBackendMode == preset.mode && s.cloudSttEndpoint.isNotEmpty
          ? s.cloudSttEndpoint
          : preset.defaultEndpoint;
    }
  }

  void _syncLlmControllers() {
    final preset = _currentLlmPreset;
    final existing = widget.state.providers
        .cast<AiProviderProfile?>()
        .firstWhere((p) => p?.id == preset.id, orElse: () => null);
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
    final tt = Theme.of(context).textTheme;

    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final readiness = state.models.modelReadiness;
        return Container(
          color: c.paper,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Modal header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            strings.modelSetupTitle,
                            style: tt.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            strings.modelSetupSubtitle,
                            style: tt.bodySmall?.copyWith(
                              color: c.inkSecondary,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    VbIconButton(
                      icon: Icons.close_rounded,
                      tooltip: zh ? '关闭' : 'Close',
                      onPressed: () => Navigator.of(context).maybePop(false),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: c.border),
              // Scrollable body
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      VbSegmentedControl<int>(
                        value: _tab,
                        expand: true,
                        options: [
                          VbSegmentOption<int>(
                            value: 0,
                            label: strings.onDeviceDefault,
                            icon: Icons.smartphone_rounded,
                          ),
                          VbSegmentOption<int>(
                            value: 1,
                            label: strings.cloudModels,
                            icon: Icons.cloud_outlined,
                          ),
                        ],
                        onChanged: (next) {
                          setState(() {
                            _tab = next;
                            _statusMessage = null;
                          });
                        },
                      ),
                      const SizedBox(height: 16),
                      if (_tab == 0)
                        _buildOnDeviceTab(
                          context,
                          state,
                          strings,
                          readiness,
                          zh,
                        )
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
                            color: c.decisionGreen.withAlpha(24),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: c.decisionGreen.withAlpha(70),
                            ),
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
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: c.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (widget.onContinueAnyway != null)
                      VbButton(
                        label:
                            widget.continueLabel ??
                            strings.continueWithoutModel,
                        variant: VbButtonVariant.ghost,
                        onPressed: widget.onContinueAnyway,
                      ),
                    VbButton(
                      label: zh ? '完成' : 'Done',
                      variant: VbButtonVariant.primary,
                      onPressed: () => Navigator.of(context).maybePop(true),
                    ),
                  ],
                ),
              ),
            ],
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
    final allAsr = state.models.localModels
        .where((m) => m.kind == LocalModelKind.asr)
        .toList();
    final allLlm = state.models.localModels
        .where((m) => m.kind == LocalModelKind.llm)
        .toList();

    final primaryAsr =
        state.models.liveLocalModelById(readiness.recommendedAsrModelId) ??
        (allAsr.isNotEmpty
            ? allAsr.first
            : AppCatalogs.localModels.firstWhere(
                (m) => m.kind == LocalModelKind.asr,
              ));
    final primaryLlm =
        state.models.liveLocalModelById(readiness.recommendedLlmModelId) ??
        (allLlm.isNotEmpty
            ? allLlm.first
            : AppCatalogs.localModels.firstWhere(
                (m) => m.kind == LocalModelKind.llm,
              ));

    final extraAsr = allAsr.where((m) => m.id != primaryAsr.id).toList();
    final extraLlm = allLlm.where((m) => m.id != primaryLlm.id).toList();

    final showStt = widget.focus != ModelSetupFocus.llm;
    final showLlm = widget.focus != ModelSetupFocus.stt;
    final colors = context.voxColors;

    // The download runs on a background worker isolate. This dialog can be
    // closed at any time; the download keeps going (with progress in
    // Settings → Models) unless the user taps Cancel.
    Future<void> handleDownload(LocalModelSpec spec) async {
      await state.models.downloadLocalModel(spec);
      final live = state.models.liveLocalModelById(spec.id) ?? spec;
      if (!live.isInstalled) return;
      await state.models.activateLocalModel(live.id, warmUp: true);
      if (mounted) {
        setState(() {
          _statusMessage =
              state.models.lastLocalModelActivationNote ??
              (zh
                  ? '已下载并激活本地模型 ${spec.name}'
                  : 'Downloaded and activated ${spec.name}');
        });
      }
    }

    Future<void> handleActivate(LocalModelSpec spec) async {
      await state.models.activateLocalModel(spec.id, warmUp: true);
      if (mounted) {
        setState(() {
          _statusMessage =
              state.models.lastLocalModelActivationNote ??
              (zh
                  ? '已启用本地模型 ${spec.name}'
                  : 'Active local model: ${spec.name}');
        });
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VbDeviceBenchmarkCard(
          report: state.models.deviceBenchmark,
          isRunning: state.models.benchmarkRunning,
          isChinese: zh,
          onRerun: () => state.models.runDeviceBenchmark(),
          onApplyRecommended: () async {
            await state.models.applyBenchmarkRecommendation();
            if (!mounted) return;
            final bench = state.models.deviceBenchmark;
            setState(() {
              _statusMessage = bench != null && bench.isHybridRecommended
                  ? (zh
                        ? '已应用混合建议：本地语音转写 + 云端 AI（你仍可随时手动切换本地 LLM）'
                        : 'Applied Hybrid profile: Local ASR + Cloud AI (local LLM remains manually selectable anytime)')
                  : (zh
                        ? '已应用当前设备的推荐本地模型组合'
                        : 'Applied benchmark-recommended local models');
            });
          },
          onSwitchToCloudLlmTab: () => setState(() => _tab = 1),
        ),
        if ((showStt &&
                !readiness.sttEngineReady &&
                readiness.sttEngineHint.isNotEmpty) ||
            (showLlm &&
                !readiness.llmEngineReady &&
                readiness.llmEngineHint.isNotEmpty)) ...[
          const SizedBox(height: 10),
          VbSurface(
            tone: VbTone.warning,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: colors.followUpAmber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    [
                      if (showStt &&
                          !readiness.sttEngineReady &&
                          readiness.sttEngineHint.isNotEmpty)
                        readiness.sttEngineHint,
                      if (showLlm &&
                          !readiness.llmEngineReady &&
                          readiness.llmEngineHint.isNotEmpty)
                        readiness.llmEngineHint,
                    ].join('\n'),
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.4,
                      color: colors.inkSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (showStt) ...[
          _OnDeviceModelRow(
            title: strings.speechModelLabel,
            spec: primaryAsr,
            zh: zh,
            isActive:
                state.settings.sttBackendMode == 'local' &&
                state.settings.activeAsrModelId == primaryAsr.id,
            isWarmingUp: state.models.warmingUpModelId == primaryAsr.id,
            fit: state.models.modelFitFor(primaryAsr.id),
            progress: state.models.downloadProgressListenable(primaryAsr.id),
            onDownload: () => handleDownload(primaryAsr),
            onCancelDownload: () =>
                state.models.cancelModelDownload(primaryAsr.id),
            onSelectActive: () => handleActivate(primaryAsr),
          ),
          if (extraAsr.isNotEmpty) ...[
            const SizedBox(height: 8),
            VbCollapsibleSection(
              title: zh
                  ? '更多本地语音模型 (${extraAsr.length})'
                  : 'More local speech models (${extraAsr.length})',
              subtitle: zh ? 'Whisper / SenseVoice / 离线语音识别，所有平台统一引擎' : 'Whisper / SenseVoice on-device models (unified cross-platform FFI)',
              leadingIcon: Icons.graphic_eq_rounded,
              child: Column(
                children: [
                  for (var i = 0; i < extraAsr.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _OnDeviceModelRow(
                      title: extraAsr[i].runtimeEngine,
                      spec: extraAsr[i],
                      zh: zh,
                      isActive:
                          state.settings.sttBackendMode == 'local' &&
                          state.settings.activeAsrModelId == extraAsr[i].id,
                      isWarmingUp:
                          state.models.warmingUpModelId == extraAsr[i].id,
                      fit: state.models.modelFitFor(extraAsr[i].id),
                      progress: state.models.downloadProgressListenable(
                        extraAsr[i].id,
                      ),
                      onDownload: () => handleDownload(extraAsr[i]),
                      onCancelDownload: () =>
                          state.models.cancelModelDownload(extraAsr[i].id),
                      onSelectActive: () => handleActivate(extraAsr[i]),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
        if (showStt && showLlm) const SizedBox(height: 12),
        if (showLlm) ...[
          _OnDeviceModelRow(
            title: strings.aiModelLabel,
            spec: primaryLlm,
            zh: zh,
            isActive:
                state.models.activeLlmProviderId == 'builtin-local' &&
                state.settings.activeLocalModelId == primaryLlm.id,
            isWarmingUp: state.models.warmingUpModelId == primaryLlm.id,
            fit: state.models.modelFitFor(primaryLlm.id),
            progress: state.models.downloadProgressListenable(primaryLlm.id),
            onDownload: () => handleDownload(primaryLlm),
            onCancelDownload: () =>
                state.models.cancelModelDownload(primaryLlm.id),
            onSelectActive: () => handleActivate(primaryLlm),
          ),
          if (extraLlm.isNotEmpty) ...[
            const SizedBox(height: 8),
            VbCollapsibleSection(
              title: zh
                  ? '更多本地 AI 模型 (${extraLlm.length})'
                  : 'More local LLM models (${extraLlm.length})',
              subtitle: zh ? '全尺寸 GGUF 模型均可手动下载和切换，绝不锁定远程' : 'All GGUF models remain manually downloadable & selectable anytime',
              leadingIcon: Icons.memory_rounded,
              child: Column(
                children: [
                  for (var i = 0; i < extraLlm.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _OnDeviceModelRow(
                      title: extraLlm[i].runtimeEngine,
                      spec: extraLlm[i],
                      zh: zh,
                      isActive:
                          state.models.activeLlmProviderId == 'builtin-local' &&
                          state.settings.activeLocalModelId == extraLlm[i].id,
                      isWarmingUp:
                          state.models.warmingUpModelId == extraLlm[i].id,
                      fit: state.models.modelFitFor(extraLlm[i].id),
                      progress: state.models.downloadProgressListenable(
                        extraLlm[i].id,
                      ),
                      onDownload: () => handleDownload(extraLlm[i]),
                      onCancelDownload: () =>
                          state.models.cancelModelDownload(extraLlm[i].id),
                      onSelectActive: () => handleActivate(extraLlm[i]),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
        const SizedBox(height: 12),
        if (readiness.sttIsCloud || readiness.llmIsCloud)
          VbButton(
            label: zh ? '恢复全部为端侧本地模型' : 'Switch All Back to On-Device',
            icon: Icons.shield_outlined,
            variant: VbButtonVariant.outline,
            fullWidth: true,
            onPressed: () async {
              await state.models.useOnDeviceDefaultModels(
                enablePrivateAi: true,
              );
              if (mounted) {
                setState(() {
                  _statusMessage = zh
                      ? '已恢复全部端侧默认模型'
                      : 'Switched back to built-in on-device defaults';
                });
              }
            },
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
    final c = context.voxColors;
    final tt = Theme.of(context).textTheme;
    final showStt = widget.focus != ModelSetupFocus.llm;
    final showLlm = widget.focus != ModelSetupFocus.stt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showStt) ...[
          Text(
            strings.speechModelLabel,
            style: tt.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in AppCatalogs.cloudSttPresets)
                VbChip(
                  label: preset.name,
                  selected: _selectedSttMode == preset.mode,
                  onTap: () {
                    setState(() {
                      _selectedSttMode = preset.mode;
                      _syncSttControllers();
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          VbCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _currentSttPreset.subtitle,
                  style: tt.bodySmall?.copyWith(color: c.inkSecondary),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: _sttKeyCtrl,
                  obscureText: !_showSttKey,
                  label: _currentSttPreset.mode == 'azure'
                      ? (zh ? 'Azure Speech 订阅密钥' : 'Azure Speech Key')
                      : 'API Key',
                  suffix: VbIconButton(
                    tooltip: _showSttKey
                        ? (zh ? '隐藏密钥' : 'Hide key')
                        : (zh ? '显示密钥' : 'Show key'),
                    icon: _showSttKey
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 28,
                    iconSize: 16,
                    onPressed: () => setState(() => _showSttKey = !_showSttKey),
                  ),
                ),
                const SizedBox(height: 10),
                if (_currentSttPreset.requiresRegion) ...[
                  VbInput(
                    controller: _azureRegionCtrl,
                    label: zh
                        ? 'Azure 区域 (例如 eastus / eastasia)'
                        : 'Azure Region (e.g. eastus, westus2)',
                  ),
                  const SizedBox(height: 10),
                ] else ...[
                  VbInput(
                    controller: _sttModelCtrl,
                    label: zh ? '转写模型' : 'STT Model',
                  ),
                  const SizedBox(height: 10),
                ],
                VbCollapsibleSection(
                  title: zh ? '自定义端点 (可选)' : 'Custom Endpoint (Optional)',
                  leadingIcon: Icons.link_rounded,
                  child: VbInput(
                    controller: _sttEndpointCtrl,
                    label: tx('Endpoint URL'),
                  ),
                ),
                const SizedBox(height: 10),
                VbButton(
                  label: zh ? '保存并启用语音模型' : 'Save Cloud STT',
                  icon: Icons.check_rounded,
                  variant: VbButtonVariant.secondary,
                  loading: _savingCloud,
                  fullWidth: true,
                  onPressed: _savingCloud
                      ? null
                      : () async {
                          if (_sttKeyCtrl.text.trim().isEmpty) {
                            setState(() {
                              _statusMessage = zh
                                  ? '请先输入有效的语音服务 API Key'
                                  : 'Please enter a valid Speech API key first';
                            });
                            return;
                          }
                          setState(() => _savingCloud = true);
                          try {
                            await state.models.configureCloudSttPreset(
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
                ),
              ],
            ),
          ),
        ],
        if (showStt && showLlm) const SizedBox(height: 18),
        if (showLlm) ...[
          Text(
            strings.aiModelLabel,
            style: tt.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in AppCatalogs.cloudLlmPresets)
                VbChip(
                  label: preset.name,
                  selected: _selectedLlmPresetId == preset.id,
                  onTap: () {
                    setState(() {
                      _selectedLlmPresetId = preset.id;
                      _syncLlmControllers();
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          VbCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _currentLlmPreset.subtitle,
                  style: tt.bodySmall?.copyWith(color: c.inkSecondary),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: _llmKeyCtrl,
                  obscureText: !_showLlmKey,
                  label: tx('API Key'),
                  suffix: VbIconButton(
                    tooltip: _showLlmKey
                        ? (zh ? '隐藏密钥' : 'Hide key')
                        : (zh ? '显示密钥' : 'Show key'),
                    icon: _showLlmKey
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 28,
                    iconSize: 16,
                    onPressed: () => setState(() => _showLlmKey = !_showLlmKey),
                  ),
                ),
                const SizedBox(height: 10),
                VbInput(
                  controller: _llmModelCtrl,
                  label: _currentLlmPreset.modelLabel,
                ),
                const SizedBox(height: 10),
                if (_currentLlmPreset.providerType ==
                        AiProviderType.azureOpenAi ||
                    _currentLlmPreset.endpointHint != null)
                  VbInput(
                    controller: _llmEndpointCtrl,
                    label: tx('Endpoint URL'),
                    hint: _currentLlmPreset.endpointHint,
                  )
                else
                  VbCollapsibleSection(
                    title: zh ? '高级端点 URL (可选)' : 'Base URL (Optional)',
                    leadingIcon: Icons.link_rounded,
                    child: VbInput(
                      controller: _llmEndpointCtrl,
                      label: tx('Base URL'),
                    ),
                  ),
                const SizedBox(height: 10),
                VbButton(
                  label: zh ? '保存并启用 AI 模型' : 'Save Cloud AI',
                  icon: Icons.check_rounded,
                  variant: VbButtonVariant.secondary,
                  loading: _savingCloud,
                  fullWidth: true,
                  onPressed: _savingCloud
                      ? null
                      : () async {
                          if (_llmKeyCtrl.text.trim().isEmpty) {
                            setState(() {
                              _statusMessage = zh ? '请先输入有效的 AI 模型 API Key' : 'Please enter a valid AI model API key first';
                            });
                            return;
                          }
                          setState(() => _savingCloud = true);
                          try {
                            await state.models.configureCloudLlmPreset(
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
                ),
              ],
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
    required this.progress,
    required this.onDownload,
    required this.onCancelDownload,
    required this.onSelectActive,
    this.isActive = false,
    this.isWarmingUp = false,
    this.fit,
  });

  final String title;
  final LocalModelSpec spec;
  final bool zh;
  final ValueListenable<ModelDownloadProgress?> progress;
  final VoidCallback onDownload;
  final VoidCallback onCancelDownload;
  final VoidCallback onSelectActive;
  final bool isActive;
  final bool isWarmingUp;
  final ModelFitAssessment? fit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final colors = context.voxColors;
    final downloaded = spec.isInstalled;
    final downloading = spec.downloadProgress != null && !downloaded;

    final Widget actionWidget;
    if (isWarmingUp) {
      actionWidget = SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2, color: colors.olive),
      );
    } else if (downloaded) {
      actionWidget = VbButton(
        label: isActive ? (zh ? '已启用' : 'Active') : (zh ? '已下载 · 使用' : 'Use'),
        variant: isActive ? VbButtonVariant.secondary : VbButtonVariant.outline,
        size: VbButtonSize.sm,
        onPressed: onSelectActive,
      );
    } else if (downloading) {
      actionWidget = Icon(
        Icons.downloading_rounded,
        size: 20,
        color: colors.olive,
      );
    } else {
      actionWidget = VbButton(
        label: zh ? '下载' : 'Download',
        icon: Icons.download_rounded,
        variant: VbButtonVariant.primary,
        size: VbButtonSize.sm,
        onPressed: onDownload,
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isActive ? colors.oliveSoft.withAlpha(165) : colors.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isActive ? colors.oliveBorder : colors.border,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackAction = constraints.maxWidth < 360;
          final infoColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: tt.labelMedium?.copyWith(
                      color: colors.inkSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (fit != null) VbModelFitBadge(fit: fit!, isChinese: zh),
                  if (isActive && downloaded)
                    VbStatusBadge(
                      label: zh ? '使用中' : 'Active',
                      tone: VbTone.success,
                      showDot: true,
                      compact: true,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${spec.name} · ${spec.sizeLabel}',
                style: tt.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.ink,
                ),
              ),
            ],
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (stackAction) ...[
                infoColumn,
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerRight, child: actionWidget),
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: infoColumn),
                    const SizedBox(width: 10),
                    actionWidget,
                  ],
                ),
              if (fit != null && fit!.summaryZh.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  zh ? fit!.summaryZh : fit!.summaryEn,
                  style: tt.bodySmall?.copyWith(
                    color: colors.inkSecondary,
                    fontSize: 11.5,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (downloading) ...[
                const SizedBox(height: 10),
                ModelDownloadProgressView(
                  progress: progress,
                  isChinese: zh,
                  onCancel: onCancelDownload,
                ),
              ],
              if (spec.downloadError != null &&
                  spec.downloadError!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  spec.downloadError!,
                  style: tt.bodySmall?.copyWith(color: cs.error),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
