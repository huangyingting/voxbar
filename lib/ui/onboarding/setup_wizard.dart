import 'package:material_ui/material_ui.dart';

import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_download_progress_view.dart';
import '../widgets/model_setup_sheet.dart';

/// First-run guided setup: language → how speech becomes text → how to
/// record → ready. Every step can be skipped; everything chosen here can be
/// changed later in Settings, where the wizard can also be reopened.
class SetupWizard extends StatefulWidget {
  const SetupWizard({super.key, required this.state});

  final AppState state;

  static Future<void> show(BuildContext context, AppState state) async {
    await VbModal.show<void>(
      context,
      maxWidth: 580,
      maxHeightFraction: 0.92,
      barrierDismissible: false,
      builder: (_) => SetupWizard(state: state),
    );
  }

  @override
  State<SetupWizard> createState() => _SetupWizardState();
}

class _SetupWizardState extends State<SetupWizard> {
  int _step = 0;
  bool _keepSamples = true;

  AppState get state => widget.state;
  bool get zh => state.settings.uiLocale.startsWith('zh');

  static const _stepIcons = [
    Icons.waving_hand_outlined,
    Icons.record_voice_over_outlined,
    Icons.mic_none_rounded,
    Icons.check_circle_outline_rounded,
  ];

  List<String> get _stepLabels => zh
      ? const ['欢迎', '语音识别', '录音', '完成']
      : const ['Welcome', 'Speech', 'Recording', 'Done'];

  Future<void> _finish() async {
    if (!_keepSamples && state.system.hasSampleData) {
      await state.system.clearSampleData();
    }
    await state.completeOnboardingTour();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
            child: Row(
              children: [
                for (var i = 0; i < _stepIcons.length; i++) ...[
                  if (i > 0)
                    Expanded(
                      child: Container(
                        height: 2,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        color: i <= _step ? c.olive : c.border,
                      ),
                    ),
                  _StepDot(
                    icon: _stepIcons[i],
                    label: _stepLabels[i],
                    state: i < _step
                        ? _DotState.done
                        : i == _step
                        ? _DotState.current
                        : _DotState.upcoming,
                  ),
                ],
                const SizedBox(width: 8),
                VbIconButton(
                  icon: Icons.close_rounded,
                  tooltip: zh ? '跳过引导' : 'Skip setup',
                  onPressed: _finish,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: c.border),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: KeyedSubtree(
                  key: ValueKey(_step),
                  child: switch (_step) {
                    0 => _welcomeStep(context),
                    1 => _speechStep(context),
                    2 => _recordingStep(context),
                    _ => _doneStep(context),
                  },
                ),
              ),
            ),
          ),
          Divider(height: 1, color: c.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            child: Row(
              children: [
                if (_step > 0)
                  VbButton(
                    label: zh ? '上一步' : 'Back',
                    icon: Icons.arrow_back_rounded,
                    variant: VbButtonVariant.ghost,
                    onPressed: () => setState(() => _step--),
                  ),
                const Spacer(),
                if (_step < 3)
                  VbButton(
                    label: zh ? '下一步' : 'Next',
                    variant: VbButtonVariant.primary,
                    onPressed: () => setState(() => _step++),
                  )
                else
                  VbButton(
                    label: zh ? '开始使用' : 'Get started',
                    icon: Icons.arrow_forward_rounded,
                    variant: VbButtonVariant.primary,
                    onPressed: _finish,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _title(BuildContext context, String title, String subtitle) {
    final c = context.vox;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: c.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          style: TextStyle(fontSize: 13.5, height: 1.5, color: c.inkSecondary),
        ),
        const SizedBox(height: 18),
      ],
    );
  }

  Widget _welcomeStep(BuildContext context) {
    final c = context.vox;
    final features = zh
        ? const [
            (Icons.mic_rounded, '录音并实时转写', '会议、访谈、课堂，说话的同时就能看到文字'),
            (Icons.auto_awesome_rounded, 'AI 整理纪要和待办', '自动提炼要点、决策和行动项，可随时提问'),
            (Icons.lock_outline_rounded, '数据留在本机', '默认使用本地模型，录音与笔记不上传'),
          ]
        : const [
            (
              Icons.mic_rounded,
              'Record & transcribe live',
              'Meetings, interviews, lectures — see words as they are spoken',
            ),
            (
              Icons.auto_awesome_rounded,
              'AI notes and tasks',
              'Key points, decisions and action items, plus Q&A on any meeting',
            ),
            (
              Icons.lock_outline_rounded,
              'Your data stays on this device',
              'On-device models by default; audio and notes are not uploaded',
            ),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(
          context,
          zh ? '欢迎使用 VoxBar' : 'Welcome to VoxBar',
          zh ? '花 1 分钟完成 3 个简单设置，就可以开始记录第一场会议。' : 'Three quick choices (about a minute) and you are ready to record your first meeting.',
        ),
        for (final (icon, title, body) in features)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: c.oliveSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 19, color: c.olive),
                ),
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
                        body,
                        style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.translate_rounded, size: 18, color: c.inkSecondary),
                const SizedBox(width: 8),
                Text(
                  zh ? '界面语言' : 'Language',
                  style: TextStyle(fontSize: 13.5, color: c.ink),
                ),
              ],
            ),
            VbSegmentedControl<String>(
              value: zh ? 'zh-CN' : 'en',
              options: const [
                VbSegmentOption(value: 'zh-CN', label: '中文'),
                VbSegmentOption(value: 'en', label: 'English'),
              ],
              onChanged: (locale) => state.system.setUiLocale(locale),
            ),
          ],
        ),
      ],
    );
  }

  Widget _speechStep(BuildContext context) {
    final c = context.vox;
    final readiness = state.models.modelReadiness;
    final spec = state.models.liveLocalModelById(
      readiness.recommendedAsrModelId,
    );
    final cloud = readiness.sttIsCloud && readiness.sttReady;
    final installed = spec?.isInstalled ?? false;
    final downloading =
        spec != null && state.models.isModelDownloading(spec.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(
          context,
          zh ? '语音怎样变成文字？' : 'How should speech become text?',
          zh ? '录音需要一个语音识别引擎。推荐在本机运行：免费、离线、隐私。' : 'Recording needs a speech-recognition engine. On-device is recommended: free, offline, and private.',
        ),
        _OptionCard(
          icon: Icons.computer_rounded,
          title: zh ? '在本机识别（推荐）' : 'On this device (recommended)',
          badge: zh ? '隐私 · 离线' : 'Private · Offline',
          selected: !cloud,
          body: spec == null
              ? (zh ? '正在评估设备…' : 'Checking this device…')
              : zh
              ? '为这台设备推荐：${spec.name}（${spec.sizeLabel}），另加语音检测与声纹识别模型（27 MB）。下载在后台进行，可以先继续。'
              : 'Recommended for this device: ${spec.name} (${spec.sizeLabel}), plus speech detection and voice recognition (27 MB). It downloads in the background — you can continue.',
          footer: spec == null
              ? null
              : installed
              ? Row(
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: c.decisionGreen,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      zh ? '已下载，可以使用' : 'Downloaded and ready',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.decisionGreen,
                      ),
                    ),
                  ],
                )
              : downloading
              ? ModelDownloadProgressView(
                  progress: state.models.downloadProgressListenable(spec.id),
                  isChinese: zh,
                  onCancel: () => state.models.cancelModelDownload(spec.id),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    VbButton(
                      label: zh
                          ? '下载 ${spec.sizeLabel}'
                          : 'Download ${spec.sizeLabel}',
                      icon: Icons.download_rounded,
                      variant: VbButtonVariant.primary,
                      size: VbButtonSize.sm,
                      onPressed: () async {
                        await state.models.downloadLocalModel(spec);
                        final live = state.models.liveLocalModelById(spec.id);
                        if (live?.isInstalled ?? false) {
                          await state.models.activateLocalModel(
                            spec.id,
                            warmUp: false,
                          );
                        }
                        await state.models.downloadSpeechHelpers();
                      },
                    ),
                    VbButton(
                      label: zh ? '选择其他模型' : 'Choose another',
                      variant: VbButtonVariant.ghost,
                      size: VbButtonSize.sm,
                      onPressed: () => ModelSetupSheet.show(
                        context,
                        state,
                        focus: ModelSetupFocus.stt,
                      ),
                    ),
                  ],
                ),
        ),
        if (!readiness.sttIsCloud &&
            installed &&
            !readiness.sttEngineReady &&
            readiness.sttEngineHint.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            readiness.sttEngineHint,
            style: TextStyle(fontSize: 12, color: c.followUpAmber),
          ),
        ],
        const SizedBox(height: 10),
        _OptionCard(
          icon: Icons.cloud_outlined,
          title: zh ? '使用云端服务' : 'Use a cloud service',
          badge: zh ? '需 API 密钥' : 'API key required',
          selected: cloud,
          body: zh ? 'OpenAI、Azure、Groq、Deepgram 等。识别快、准确，但音频会发送到服务商。' : 'OpenAI, Azure, Groq, Deepgram and more. Fast and accurate, but audio is sent to the provider.',
          footer: VbButton(
            label: cloud
                ? (zh ? '已配置 · 修改' : 'Configured · Edit')
                : (zh ? '填写 API 密钥' : 'Enter API key'),
            icon: Icons.key_rounded,
            variant: VbButtonVariant.outline,
            size: VbButtonSize.sm,
            onPressed: () => ModelSetupSheet.show(
              context,
              state,
              focus: ModelSetupFocus.stt,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          zh ? '暂时不想设置？直接点「下一步」，之后可在 设置 › 语音与模型 中完成。' : 'Not now? Just press Next — you can finish this later in Settings › Speech & models.',
          style: TextStyle(fontSize: 12, color: c.inkMuted),
        ),
      ],
    );
  }

  Widget _recordingStep(BuildContext context) {
    final mode = state.settings.defaultAudioMode == AudioSourceMode.microphone
        ? AudioSourceMode.microphone
        : AudioSourceMode.micAndSystem;
    Future<void> setMode(AudioSourceMode m) => state.settingsController
        .updateSettings(state.settings.copyWith(defaultAudioMode: m));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(
          context,
          zh ? '你通常在什么场景录音？' : 'Where do you usually record?',
          zh ? '这决定默认录制哪些声音，每次录音时也可以临时切换。' : 'This picks which audio is captured by default; you can switch per recording.',
        ),
        _OptionCard(
          icon: Icons.groups_outlined,
          title: zh ? '线上会议' : 'Online meetings',
          badge: zh ? '麦克风 + 系统声音' : 'Mic + system audio',
          selected: mode == AudioSourceMode.micAndSystem,
          body: zh ? 'Teams、Zoom、腾讯会议等：同时录下你的声音和对方的声音，并区分说话人。' : 'Teams, Zoom, Meet: records you and the other participants, keeping speakers apart.',
          onTap: () => setMode(AudioSourceMode.micAndSystem),
        ),
        const SizedBox(height: 10),
        _OptionCard(
          icon: Icons.mic_none_rounded,
          title: zh ? '面对面 / 自己说' : 'In person / just me',
          badge: zh ? '仅麦克风' : 'Microphone only',
          selected: mode == AudioSourceMode.microphone,
          body: zh
              ? '现场会议、访谈、课堂或口述备忘。'
              : 'In-room meetings, interviews, lectures, or voice memos.',
          onTap: () => setMode(AudioSourceMode.microphone),
        ),
        const SizedBox(height: 16),
        VbSwitchTile(
          title: zh ? '仅使用本地 AI（隐私模式）' : 'On-device AI only (privacy mode)',
          subtitle: zh
              ? '开启后音频和笔记绝不发送到任何云端服务'
              : 'When on, audio and notes are never sent to any cloud service',
          value: state.settings.privateAiMode,
          onChanged: (v) => state.settingsController.setPrivateAiMode(v),
        ),
      ],
    );
  }

  Widget _doneStep(BuildContext context) {
    final c = context.vox;
    final readiness = state.models.modelReadiness;
    final asrSpec = state.models.liveLocalModelById(
      readiness.recommendedAsrModelId,
    );
    final downloading =
        asrSpec != null && state.models.isModelDownloading(asrSpec.id);
    final rows = [
      (
        readiness.sttReady
            ? Icons.check_circle_rounded
            : downloading
            ? Icons.downloading_rounded
            : Icons.error_outline_rounded,
        readiness.sttReady
            ? c.decisionGreen
            : downloading
            ? c.questionBlue
            : c.followUpAmber,
        zh ? '语音识别' : 'Speech recognition',
        readiness.sttReady
            ? readiness.sttModeLabel
            : downloading
            ? (zh
                  ? '后台下载中，完成后自动启用'
                  : 'Downloading — enabled automatically when done')
            : (zh
                  ? '未设置，录音暂时不会转写'
                  : 'Not set up — recordings will not be transcribed yet'),
      ),
      (
        readiness.llmReady
            ? Icons.check_circle_rounded
            : Icons.info_outline_rounded,
        readiness.llmReady ? c.decisionGreen : c.inkMuted,
        zh ? 'AI 纪要与问答' : 'AI notes & Q&A',
        readiness.llmReady
            ? readiness.llmModeLabel
            : (zh
                  ? '可选，稍后在 设置 › 语音与模型 中添加'
                  : 'Optional — add later in Settings › Speech & models'),
      ),
      (
        state.settings.privateAiMode
            ? Icons.lock_rounded
            : Icons.lock_open_rounded,
        state.settings.privateAiMode ? c.decisionGreen : c.inkMuted,
        zh ? '隐私模式' : 'Privacy mode',
        state.settings.privateAiMode
            ? (zh ? '已开启，仅本地处理' : 'On — on-device processing only')
            : (zh ? '已关闭，可使用云端服务' : 'Off — cloud services allowed'),
      ),
    ];
    final shortcuts = zh
        ? const [
            ('Ctrl+N', '新建笔记并录音'),
            ('Ctrl+K', '搜索笔记'),
            ('Ctrl+J', '打开 AI 助手'),
          ]
        : const [
            ('Ctrl+N', 'New note & record'),
            ('Ctrl+K', 'Search notes'),
            ('Ctrl+J', 'Open AI assistant'),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(
          context,
          zh ? '一切就绪' : 'You are all set',
          zh ? '点「开始使用」，然后在笔记页点「新建笔记」开始第一次录音。' : 'Press Get started, then “New note” on the Notes page to record for the first time.',
        ),
        for (final (icon, color, title, detail) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 20, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                      Text(
                        detail,
                        style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (state.system.hasSampleData) ...[
          VbSwitchTile(
            title: zh ? '保留示例内容' : 'Keep sample content',
            subtitle: zh ? '几条演示会议、笔记和日程，帮你快速了解各项功能；关闭则从空白开始' : 'A few demo meetings, notes and events to explore the features — turn off to start blank',
            value: _keepSamples,
            onChanged: (v) => setState(() => _keepSamples = v),
          ),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.elevated,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.keyboard_rounded, size: 16, color: c.inkSecondary),
                  const SizedBox(width: 6),
                  Text(
                    zh ? '常用快捷键' : 'Handy shortcuts',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  for (final (key, label) in shortcuts)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: c.border),
                          ),
                          child: Text(
                            key,
                            style: VoxbarTypography.mono(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: c.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          label,
                          style: TextStyle(fontSize: 12, color: c.inkSecondary),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          zh
              ? '随时可以在 设置 › 常规 中重新打开本引导。'
              : 'You can reopen this guide any time from Settings › General.',
          style: TextStyle(fontSize: 12, color: c.inkMuted),
        ),
      ],
    );
  }
}

enum _DotState { done, current, upcoming }

class _StepDot extends StatelessWidget {
  const _StepDot({
    required this.icon,
    required this.label,
    required this.state,
  });

  final IconData icon;
  final String label;
  final _DotState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final active = state != _DotState.upcoming;
    return Tooltip(
      message: label,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: state == _DotState.current
              ? c.olive
              : state == _DotState.done
              ? c.oliveSoft
              : c.elevated,
          shape: BoxShape.circle,
          border: Border.all(color: active ? c.olive : c.border),
        ),
        child: Icon(
          state == _DotState.done ? Icons.check_rounded : icon,
          size: 16,
          color: state == _DotState.current
              ? Colors.white
              : active
              ? c.olive
              : c.inkMuted,
        ),
      ),
    );
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.selected,
    this.badge,
    this.footer,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final bool selected;
  final String? badge;
  final Widget? footer;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Material(
      color: selected ? c.oliveSoft.withAlpha(120) : c.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? c.olive : c.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 22, color: selected ? c.olive : c.inkSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        if (badge != null)
                          VbStatusBadge(
                            label: badge!,
                            tone: selected ? VbTone.accent : VbTone.neutral,
                            compact: true,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      body,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: c.inkSecondary,
                      ),
                    ),
                    if (footer != null) ...[
                      const SizedBox(height: 10),
                      footer!,
                    ],
                  ],
                ),
              ),
              if (onTap != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    size: 20,
                    color: selected ? c.olive : c.inkMuted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
