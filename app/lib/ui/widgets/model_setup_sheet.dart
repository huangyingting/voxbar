import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../data/third_party_notices.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/device_benchmark_service.dart';
import '../../services/model_download_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import 'model_download_progress_view.dart';
import 'model_preset_picker.dart';
import '../../l10n/ui_text.dart';

/// Speech setup in a modal: shown when recording needs a speech model, and
/// from the "Set up" prompts. The same [SpeechSetupPanel] is Settings ›
/// Speech & models, so there is one place to set up speech.
class ModelSetupSheet extends StatelessWidget {
  const ModelSetupSheet({
    super.key,
    required this.state,
    this.onContinueAnyway,
    this.continueLabel,
    this.cloud = false,
  });

  final AppState state;
  final VoidCallback? onContinueAnyway;
  final String? continueLabel;

  /// Opens with cloud speech-to-text expanded.
  final bool cloud;

  /// Returns `true` if the user chose to go on (after setting up, or with
  /// "continue anyway").
  static Future<bool> show(
    BuildContext context,
    AppState state, {
    bool allowContinueAnyway = false,
    String? continueLabel,
    bool cloud = false,
  }) async {
    final result = await VbModal.show<bool>(
      context,
      maxWidth: 620,
      maxHeightFraction: 0.88,
      builder: (ctx) => ModelSetupSheet(
        state: state,
        continueLabel: continueLabel,
        cloud: cloud,
        onContinueAnyway: allowContinueAnyway
            ? () => Navigator.of(ctx).pop(true)
            : null,
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final strings = VoxStrings.of(state.settings.uiLocale);
    final zh = strings.isChinese;
    final c = context.vox;
    final tt = Theme.of(context).textTheme;
    return Container(
      color: c.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
                        zh ? '语音识别' : 'Speech recognition',
                        style: tt.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        zh ? '选一套语音模型，录音时就能实时转成文字。' : 'Pick a speech setup so recordings turn into text as you talk.',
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
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
              child: SpeechSetupPanel(state: state, cloud: cloud),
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
                if (onContinueAnyway != null)
                  VbButton(
                    label: continueLabel ?? strings.continueWithoutModel,
                    variant: VbButtonVariant.ghost,
                    onPressed: onContinueAnyway,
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
  }
}

/// Everything about speech recognition, simplest first: the presets, then
/// (folded away) each model with the device check, and speech-to-text with
/// your own cloud key.
class SpeechSetupPanel extends StatefulWidget {
  const SpeechSetupPanel({super.key, required this.state, this.cloud = false});

  final AppState state;

  /// Starts with cloud speech-to-text expanded.
  final bool cloud;

  @override
  State<SpeechSetupPanel> createState() => _SpeechSetupPanelState();
}

class _SpeechSetupPanelState extends State<SpeechSetupPanel> {
  late bool _showCloud = widget.cloud;
  String _sttMode = 'openai';
  final _sttKey = TextEditingController();
  final _sttModel = TextEditingController();
  final _sttEndpoint = TextEditingController();
  final _azureRegion = TextEditingController();
  bool _saving = false;
  bool _showKey = false;
  String? _status;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    final s = state.settings;
    if (s.sttBackendMode != 'local') {
      _sttMode = s.sttBackendMode;
      _showCloud = true;
    }
    _syncStt();
  }

  @override
  void dispose() {
    _sttKey.dispose();
    _sttModel.dispose();
    _sttEndpoint.dispose();
    _azureRegion.dispose();
    super.dispose();
  }

  CloudSttPreset get _preset => AppCatalogs.cloudSttPresets.firstWhere(
    (p) => p.mode == _sttMode,
    orElse: () => AppCatalogs.cloudSttPresets.first,
  );

  void _syncStt() {
    final s = state.settings;
    final preset = _preset;
    if (preset.mode == 'azure') {
      _sttKey.text = s.azureSpeechKey;
      _azureRegion.text = s.azureSpeechRegion.isEmpty
          ? preset.defaultRegion
          : s.azureSpeechRegion;
      _sttEndpoint.text = s.azureSpeechEndpoint;
      _sttModel.text = preset.defaultModel;
    } else {
      _sttKey.text = s.cloudSttApiKey;
      _sttModel.text =
          s.sttBackendMode == preset.mode && s.cloudSttModel.isNotEmpty
          ? s.cloudSttModel
          : preset.defaultModel;
      _sttEndpoint.text =
          s.sttBackendMode == preset.mode && s.cloudSttEndpoint.isNotEmpty
          ? s.cloudSttEndpoint
          : preset.defaultEndpoint;
    }
  }

  void _say(String message) {
    if (mounted) setState(() => _status = message);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final strings = VoxStrings.of(state.settings.uiLocale);
    final zh = strings.isChinese;
    final c = context.vox;
    final readiness = state.models.modelReadiness;
    final models = state.models;

    Future<void> download(LocalModelSpec spec) async {
      await models.downloadLocalModel(spec);
      final live = models.liveLocalModelById(spec.id) ?? spec;
      if (!live.isInstalled) return;
      await models.activateLocalModel(live.id, warmUp: true);
      _say(
        models.lastLocalModelActivationNote ??
            (zh ? '已下载并启用 ${spec.name}' : 'Downloaded and using ${spec.name}'),
      );
    }

    Future<void> activate(LocalModelSpec spec) async {
      await models.activateLocalModel(spec.id, warmUp: true);
      _say(
        models.lastLocalModelActivationNote ??
            (zh ? '已启用 ${spec.name}' : 'Using ${spec.name}'),
      );
    }

    Widget row(LocalModelSpec spec, String title) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: _OnDeviceModelRow(
        title: title,
        spec: spec,
        zh: zh,
        isActive: spec.kind == LocalModelKind.asr
            ? state.settings.sttBackendMode == 'local' &&
                  models.isModelActive(spec)
            : models.isModelActive(spec),
        isWarmingUp: models.warmingUpModelId == spec.id,
        fit: models.modelFitFor(spec.id),
        progress: models.downloadProgressListenable(spec.id),
        onDownload: () => download(spec),
        onCancelDownload: () => models.cancelModelDownload(spec.id),
        onSelectActive: () => activate(spec),
        onRemove: spec.kind == LocalModelKind.vad
            ? null
            : () => models.deleteLocalModel(spec),
      ),
    );

    String kindTitle(LocalModelKind kind) => switch (kind) {
      LocalModelKind.asr => strings.speechModelLabel,
      LocalModelKind.diarizer => zh ? '说话人区分' : 'Speaker separation',
      LocalModelKind.speaker => zh ? '声纹识别' : 'Voice identity',
      LocalModelKind.vad => zh ? '语音检测' : 'Voice activity',
      LocalModelKind.denoiser => zh ? '嘈杂环境' : 'Noisy places',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ModelPresetPicker(
          state: state,
          onUseCloud: () => setState(() => _showCloud = true),
        ),
        const SizedBox(height: 14),
        VbCollapsibleSection(
          title: zh ? '单独选择语音模型' : 'Choose speech models individually',
          subtitle: zh
              ? '设备评测、每个模型的下载与切换、下载源'
              : 'Device check, each model, download source',
          leadingIcon: Icons.tune_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VbDeviceBenchmarkCard(
                report: models.deviceBenchmark,
                isRunning: models.benchmarkRunning,
                isChinese: zh,
                onRerun: () => models.runDeviceBenchmark(),
                onApplyRecommended: () async {
                  await models.applyBenchmarkRecommendation();
                  _say(
                    zh
                        ? '已应用当前设备的推荐语音模型'
                        : 'Applied the recommended speech model',
                  );
                },
              ),
              if (!readiness.sttEngineReady &&
                  readiness.sttEngineHint.isNotEmpty) ...[
                const SizedBox(height: 10),
                VbSurface(
                  tone: VbTone.warning,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Text(
                    readiness.sttEngineHint,
                    style: TextStyle(
                      fontSize: VbFont.caption,
                      height: 1.4,
                      color: c.inkSecondary,
                    ),
                  ),
                ),
              ],
              for (final kind in const [
                LocalModelKind.asr,
                LocalModelKind.diarizer,
                LocalModelKind.speaker,
                LocalModelKind.denoiser,
              ])
                for (final spec in models.localModels.where(
                  (m) => m.kind == kind,
                ))
                  row(spec, kindTitle(kind)),
              const SizedBox(height: 12),
              _MirrorPicker(state: state, zh: zh),
            ],
          ),
        ),
        const SizedBox(height: 10),
        VbCollapsibleSection(
          key: ValueKey(_showCloud),
          initiallyExpanded: _showCloud,
          title: zh ? '云端语音识别（自带密钥）' : 'Cloud speech-to-text (your own key)',
          subtitle: readiness.sttIsCloud
              ? readiness.sttModeLabel
              : (zh
                    ? 'OpenAI、Azure、Groq、Deepgram 或自建服务'
                    : 'OpenAI, Azure, Groq, Deepgram or your own server'),
          leadingIcon: Icons.cloud_outlined,
          child: _cloudForm(context, zh),
        ),
        if (_status != null) ...[
          const SizedBox(height: 12),
          VbSurface(
            tone: VbTone.success,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Text(
              _status!,
              style: TextStyle(
                fontSize: VbFont.small,
                color: c.decisionGreen,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _cloudForm(BuildContext context, bool zh) {
    final c = context.vox;
    final tt = Theme.of(context).textTheme;
    final readiness = state.models.modelReadiness;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in AppCatalogs.cloudSttPresets)
              VbChip(
                label: preset.name,
                selected: _sttMode == preset.mode,
                onTap: () => setState(() {
                  _sttMode = preset.mode;
                  _syncStt();
                }),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          _preset.subtitle,
          style: tt.bodySmall?.copyWith(color: c.inkSecondary),
        ),
        const SizedBox(height: 10),
        VbInput(
          controller: _sttKey,
          obscureText: !_showKey,
          label: _preset.mode == 'azure'
              ? (zh ? 'Azure Speech 订阅密钥' : 'Azure Speech key')
              : tx('API Key'),
          suffix: VbIconButton(
            tooltip: _showKey
                ? (zh ? '隐藏密钥' : 'Hide key')
                : (zh ? '显示密钥' : 'Show key'),
            icon: _showKey
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            size: 28,
            iconSize: 16,
            onPressed: () => setState(() => _showKey = !_showKey),
          ),
        ),
        const SizedBox(height: 10),
        if (_preset.requiresRegion)
          VbInput(
            controller: _azureRegion,
            label: zh ? 'Azure 区域（例如 eastus）' : 'Azure region (e.g. eastus)',
          )
        else
          VbInput(controller: _sttModel, label: zh ? '转写模型' : 'Model'),
        const SizedBox(height: 10),
        VbInput(controller: _sttEndpoint, label: tx('Endpoint URL')),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: VbButton(
                label: zh ? '保存并使用' : 'Save and use',
                icon: Icons.check_rounded,
                variant: VbButtonVariant.secondary,
                loading: _saving,
                fullWidth: true,
                onPressed: _saving
                    ? null
                    : () async {
                        if (_sttKey.text.trim().isEmpty &&
                            _preset.mode != 'custom') {
                          _say(zh ? '请先输入 API 密钥' : 'Enter an API key first');
                          return;
                        }
                        setState(() => _saving = true);
                        try {
                          await state.models.configureCloudSttPreset(
                            mode: _sttMode,
                            apiKey: _sttKey.text,
                            model: _sttModel.text,
                            endpoint: _sttEndpoint.text,
                            azureRegion: _azureRegion.text,
                          );
                          _say(
                            zh
                                ? '已使用云端语音识别：${_preset.name}'
                                : 'Using ${_preset.name}',
                          );
                        } finally {
                          if (mounted) setState(() => _saving = false);
                        }
                      },
              ),
            ),
            if (readiness.sttIsCloud) ...[
              const SizedBox(width: 8),
              VbButton(
                label: zh ? '改回本机识别' : 'Back to on-device',
                variant: VbButtonVariant.ghost,
                onPressed: () async {
                  await state.models.useOnDeviceSpeech();
                  _say(
                    zh
                        ? '已改回本机语音识别'
                        : 'Speech-to-text runs on this device again',
                  );
                },
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// Where models download from (a mirror helps in mainland China).
class _MirrorPicker extends StatelessWidget {
  const _MirrorPicker({required this.state, required this.zh});

  final AppState state;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final current = state.settings.huggingFaceMirror;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          zh ? '下载源：' : 'Download from:',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        for (final (value, label) in [
          (
            'official',
            zh ? '官方 (huggingface.co)' : 'Official (huggingface.co)',
          ),
          ('hf_mirror', zh ? 'HF-Mirror（中国加速）' : 'HF-Mirror (China)'),
        ])
          VbChip(
            label: label,
            compact: true,
            selected: current == value,
            onTap: () => state.settingsController.updateSettings(
              state.settings.copyWith(huggingFaceMirror: value),
            ),
          ),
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
    this.onRemove,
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
  final VoidCallback? onRemove;
  final bool isActive;
  final bool isWarmingUp;
  final ModelFitAssessment? fit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final colors = context.vox;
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
      actionWidget = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          VbButton(
            label: isActive
                ? (zh ? '已启用' : 'Active')
                : (zh ? '已下载 · 使用' : 'Use'),
            variant: isActive
                ? VbButtonVariant.secondary
                : VbButtonVariant.outline,
            size: VbButtonSize.sm,
            onPressed: onSelectActive,
          ),
          if (onRemove != null)
            VbMenuButton<String>(
              icon: Icons.more_vert_rounded,
              tooltip: zh ? '更多' : 'More',
              items: [
                VbMenuItem(
                  value: 'remove',
                  label: zh ? '删除模型文件' : 'Remove download',
                  icon: Icons.delete_outline,
                  destructive: true,
                ),
              ],
              onSelected: (_) => onRemove!(),
            ),
        ],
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
        borderRadius: BorderRadius.circular(VbRadius.lg),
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
                    fontSize: VbFont.caption,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (ThirdPartyNotices.forModel(spec.id) case final notice?) ...[
                const SizedBox(height: 4),
                Text(
                  '${zh ? '许可' : 'License'}: ${notice.license}',
                  style: tt.bodySmall?.copyWith(
                    color: colors.inkMuted,
                    fontSize: VbFont.caption,
                  ),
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
