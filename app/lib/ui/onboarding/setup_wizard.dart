import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/device_kind.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_preset_picker.dart';
import '../widgets/model_setup_sheet.dart';
import '../workspace/cloud_ai.dart';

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

  /// Anonymous usage statistics: off unless the user turns them on.
  bool _shareStats = false;

  AppState get state => widget.state;
  bool get zh => state.settings.uiLocale.startsWith('zh');

  static const _allStepIcons = [
    Icons.waving_hand_outlined,
    Icons.record_voice_over_outlined,
    Icons.auto_awesome_outlined,
    Icons.mic_none_rounded,
    Icons.check_circle_outline_rounded,
  ];

  /// The steps shown, by index into [_allStepIcons]. A phone records the
  /// room with its microphone (it can't record a call it is on), so the
  /// "online or in person" step is skipped.
  static List<int> get _shownSteps =>
      DeviceKind.isPhone ? const [0, 1, 2, 4] : const [0, 1, 2, 3, 4];

  List<IconData> get _stepIcons => [
    for (final i in _shownSteps) _allStepIcons[i],
  ];

  List<String> get _stepLabels {
    final all = zh
        ? const ['欢迎', '语音识别', 'AI 纪要', '录音', '完成']
        : const ['Welcome', 'Speech', 'AI notes', 'Recording', 'Done'];
    return [for (final i in _shownSteps) all[i]];
  }

  Future<void> _finish() async {
    if (!_keepSamples && state.system.hasSampleData) {
      await state.system.clearSampleData();
    }
    if (_shareStats != state.settings.shareUsageStats) {
      await state.settingsController.updateSettings(
        state.settings.copyWith(shareUsageStats: _shareStats),
      );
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
                  child: switch (_shownSteps[_step]) {
                    0 => _welcomeStep(context),
                    1 => _speechStep(context),
                    2 => _aiStep(context),
                    3 => _recordingStep(context),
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
                if (_step < _stepIcons.length - 1)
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
          style: TextStyle(
            fontSize: VbFont.bodyStrong,
            height: 1.5,
            color: c.inkSecondary,
          ),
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
                    borderRadius: BorderRadius.circular(VbRadius.md),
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
                          fontSize: VbFont.reading,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        body,
                        style: TextStyle(
                          fontSize: VbFont.label,
                          color: c.inkSecondary,
                        ),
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
                  style: TextStyle(fontSize: VbFont.bodyStrong, color: c.ink),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(
          context,
          zh ? '选一套适合这台设备的模型' : 'Pick the models for this device',
          zh ? 'VoxBar 会在后台下载并配置好语音识别、说话人区分和 AI 纪要，全部在本机运行，免费、离线、隐私。' : 'VoxBar downloads and sets up speech recognition, speaker separation and AI notes in the background. Everything runs on this device: free, offline and private.',
        ),
        ModelPresetPicker(
          state: state,
          onUseCloud: () => ModelSetupSheet.show(context, state, cloud: true),
        ),
        const SizedBox(height: 12),
        Text(
          zh ? '暂时不想设置？直接点「下一步」，之后可在 设置 › 语音与模型 中完成。' : 'Not now? Just press Next — you can finish this later in Settings › Speech & models.',
          style: TextStyle(fontSize: VbFont.small, color: c.inkMuted),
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
      ],
    );
  }

  Widget _aiStep(BuildContext context) {
    final c = context.vox;
    final readiness = state.models.modelReadiness;
    final cloud = state.cloud;
    final private = state.settings.privateAiMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(
          context,
          zh ? 'AI 纪要' : 'AI notes',
          zh ? '会后自动整理纪要、决策和待办，还可以就会议内容提问。由 VoxBar Cloud 提供，录音和语音识别仍留在本机。' : 'Summaries, decisions and action items after every meeting, and answers about what was said. VoxBar Cloud writes them; audio and speech recognition stay on this device.',
        ),
        _OptionCard(
          icon: Icons.auto_awesome_rounded,
          title: 'VoxBar Cloud',
          badge: zh ? '免费开始' : 'Free to start',
          selected: !private,
          body: cloud.signedIn
              ? (zh
                    ? '已登录 ${cloud.account?.email ?? ''}'
                    : 'Signed in as ${cloud.account?.email ?? ''}')
              : readiness.llmReady
              ? (zh
                    ? '使用你自己的密钥：${readiness.llmModeLabel}'
                    : 'Using your own key: ${readiness.llmModeLabel}')
              : (zh
                    ? '登录或创建一个免费账户即可使用 AI 纪要。'
                    : 'Sign in or create a free account to get AI notes.'),
          onTap: private
              ? () => state.settingsController.setPrivateAiMode(false)
              : null,
        ),
        if (!private && !readiness.llmReady) ...[
          const SizedBox(height: 10),
          VbButton(
            label: zh ? '登录或创建账户' : 'Sign in or create account',
            icon: Icons.login_rounded,
            variant: VbButtonVariant.accent,
            onPressed: () => CloudAi.setUpAi(context, state),
          ),
        ],
        const SizedBox(height: 16),
        VbSwitchTile(
          title: zh ? '只在本机处理（隐私模式）' : 'Keep everything on this device',
          subtitle: zh
              ? '不使用云端 AI；纪要只做基础整理'
              : 'No cloud AI: notes get a basic on-device summary',
          value: private,
          onChanged: (v) => state.settingsController.setPrivateAiMode(v),
        ),
        const SizedBox(height: 8),
        Text(
          zh ? '暂时不想设置？直接点「下一步」。' : 'Not now? Just press Next.',
          style: TextStyle(fontSize: VbFont.small, color: c.inkMuted),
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
                  ? '未登录 VoxBar Cloud，纪要只做基础整理'
                  : 'Not signed in to VoxBar Cloud: basic on-device notes'),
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
                          fontSize: VbFont.bodyStrong,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                      Text(
                        detail,
                        style: TextStyle(
                          fontSize: VbFont.label,
                          color: c.inkSecondary,
                        ),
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
        VbSwitchTile(
          title: tx('Share anonymous usage statistics'),
          subtitle: tx(
            'Helps make VoxBar better: weekly counts of recordings, crashes and features used, never your notes, transcripts or audio. You can change this in Settings › Privacy.',
          ),
          value: _shareStats,
          onChanged: (v) => setState(() => _shareStats = v),
        ),
        const SizedBox(height: 6),
        // Keyboard shortcuts mean nothing on a phone.
        if (DeviceKind.isComputer)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.elevated,
              borderRadius: BorderRadius.circular(VbRadius.md),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.keyboard_rounded,
                      size: 16,
                      color: c.inkSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      zh ? '常用快捷键' : 'Handy shortcuts',
                      style: TextStyle(
                        fontSize: VbFont.label,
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
                            style: TextStyle(
                              fontSize: VbFont.small,
                              color: c.inkSecondary,
                            ),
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
          style: TextStyle(fontSize: VbFont.small, color: c.inkMuted),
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
              ? c.onAccent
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
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final bool selected;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Material(
      color: selected ? c.oliveSoft.withAlpha(120) : c.surface,
      borderRadius: BorderRadius.circular(VbRadius.lg),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(VbRadius.lg),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(VbRadius.lg),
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
                            fontSize: VbFont.reading,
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
                        fontSize: VbFont.label,
                        height: 1.45,
                        color: c.inkSecondary,
                      ),
                    ),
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
