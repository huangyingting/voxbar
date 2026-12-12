import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_setup_sheet.dart';
import 'workspace_diagnostics_sheet.dart';

/// Folded, minimalist settings sheet keeping configuration out of the main
/// notepad workspace while making models, meeting detection, audio, language,
/// and privacy 1-tap.
class WorkspaceSettingsSheet extends StatefulWidget {
  const WorkspaceSettingsSheet({
    super.key,
    required this.state,
    this.onOpenFullSettings,
  });

  final AppState state;
  final VoidCallback? onOpenFullSettings;

  static Future<void> show(
    BuildContext context,
    AppState state, {
    VoidCallback? onOpenFullSettings,
  }) {
    return VbModal.show<void>(
      context,
      maxWidth: 620,
      maxHeightFraction: 0.88,
      builder: (_) => WorkspaceSettingsSheet(
        state: state,
        onOpenFullSettings: onOpenFullSettings,
      ),
    );
  }

  @override
  State<WorkspaceSettingsSheet> createState() => _WorkspaceSettingsSheetState();
}

class _WorkspaceSettingsSheetState extends State<WorkspaceSettingsSheet> {
  bool _scanningMeetings = false;
  String? _scanFeedback;

  Future<void> _scanMeetingsNow(bool isZh) async {
    if (_scanningMeetings) return;
    setState(() {
      _scanningMeetings = true;
      _scanFeedback = isZh ? '正在扫描运行中的会议软件…' : 'Scanning running meeting apps…';
    });
    try {
      await widget.state.pollMeetingDetectorNow();
      if (!mounted) return;
      final detected = widget.state.detectedMeetingApp;
      setState(() {
        _scanFeedback = detected != null
            ? (isZh
                ? '已检测到 ${detected.nameZh}'
                : 'Detected ${detected.nameEn}')
            : (isZh
                ? '未检测到正在运行的会议软件'
                : 'No running meeting apps found');
      });
    } finally {
      if (mounted) setState(() => _scanningMeetings = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final colors = context.voxColors;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final strings = VoxStrings.of(state.settings.uiLocale);
        final isZh = state.settings.uiLocale.startsWith('zh');
        final readiness = state.modelReadiness;

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.navSettings,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  VbIconButton(
                    icon: Icons.close_rounded,
                    tooltip: isZh ? '关闭' : 'Close',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.border),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                children: [
                  _SectionLabel(isZh ? 'AI 与语音模型' : 'AI & SPEECH MODELS'),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    child: InkWell(
                      onTap: () => ModelSetupSheet.show(context, state),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: readiness.allReady
                                    ? colors.decisionGreen.withAlpha(24)
                                    : colors.oliveSoft,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(
                                readiness.allReady
                                    ? Icons.check_circle_rounded
                                    : Icons.tune_rounded,
                                size: 18,
                                color: readiness.allReady
                                    ? colors.decisionGreen
                                    : colors.olive,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    isZh
                                        ? '本地模型与云端 API'
                                        : 'On-Device & Cloud Models',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: colors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    readiness.allReady
                                        ? '${readiness.llmModeLabel} · ${readiness.sttModeLabel}'
                                        : (isZh
                                            ? '下载本地模型或配置 OpenAI / Azure 语音'
                                            : 'Download on-device models or connect OpenAI / Azure Speech'),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: colors.inkSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: colors.inkMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _SectionLabel(isZh ? '自动会议检测' : 'MEETING DETECTION'),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    child: Column(
                      children: [
                        VbSwitchTile(
                          value: state.settings.meetingDetectorEnabled,
                          onChanged: (v) => state.setMeetingDetectorEnabled(v),
                          title: isZh
                              ? '自动检测会议软件'
                              : 'Auto-detect meeting apps',
                          subtitle: isZh
                              ? '检测到 Teams、Zoom、腾讯会议、飞书、钉钉或 Webex 时提醒一键记录'
                              : 'Prompt to record when Teams, Zoom, Tencent Meeting, Feishu, DingTalk, or Webex runs',
                        ),
                        Divider(height: 1, color: colors.border),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.radar_rounded,
                                size: 18,
                                color: colors.olive,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      state.detectedMeetingApp != null
                                          ? (isZh
                                              ? '当前检测到：${state.detectedMeetingApp!.nameZh}'
                                              : 'Detected: ${state.detectedMeetingApp!.nameEn}')
                                          : (isZh
                                              ? '立即扫描运行中的会议软件'
                                              : 'Scan for running meeting apps now'),
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        color: colors.ink,
                                      ),
                                    ),
                                    if (_scanFeedback != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        _scanFeedback!,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colors.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              VbButton(
                                label: isZh ? '扫描' : 'Scan',
                                variant: VbButtonVariant.secondary,
                                size: VbButtonSize.sm,
                                loading: _scanningMeetings,
                                onPressed: _scanningMeetings
                                    ? null
                                    : () => _scanMeetingsNow(isZh),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _SectionLabel(isZh ? '录音与音频源' : 'AUDIO CAPTURE'),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              Text(
                                isZh ? '默认音源' : 'Default source',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: colors.ink,
                                ),
                              ),
                              VbSelect<AudioSourceMode>(
                                value: state.settings.defaultAudioMode ==
                                        AudioSourceMode.uploadedFile
                                    ? AudioSourceMode.micAndSystem
                                    : state.settings.defaultAudioMode,
                                options: [
                                  VbSelectOption(
                                    value: AudioSourceMode.micAndSystem,
                                    label: isZh
                                        ? '麦克风 + 系统音频'
                                        : 'Mic + System',
                                    icon: Icons.hearing_rounded,
                                  ),
                                  VbSelectOption(
                                    value: AudioSourceMode.microphone,
                                    label: isZh
                                        ? '仅麦克风'
                                        : 'Microphone only',
                                    icon: Icons.mic_none_rounded,
                                  ),
                                  VbSelectOption(
                                    value: AudioSourceMode.systemAudio,
                                    label: isZh
                                        ? '仅系统音频'
                                        : 'System audio only',
                                    icon: Icons.volume_up_outlined,
                                  ),
                                ],
                                onChanged: (mode) {
                                  state.updateSettings(
                                    state.settings
                                        .copyWith(defaultAudioMode: mode),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 1, color: colors.border),
                        VbSwitchTile(
                          value: state.settings.privateAiMode,
                          onChanged: (v) => state.setPrivateAiMode(v),
                          title: isZh
                              ? '仅限本地 AI 隐私模式'
                              : 'On-device only privacy',
                          subtitle: isZh
                              ? '绝不将音频或笔记发送到云端'
                              : 'Never send audio or notes to cloud APIs',
                        ),
                        Divider(height: 1, color: colors.border),
                        VbSwitchTile(
                          value: state.settings.pocketMode,
                          onChanged: (v) => state.updateSettings(
                            state.settings.copyWith(pocketMode: v),
                          ),
                          title: isZh
                              ? '口袋模式（现场会议）'
                              : 'Pocket mode (in-person)',
                          subtitle: isZh
                              ? '仅用麦克风录音，适合面对面沟通'
                              : 'Mic-only capture for in-person conversations',
                        ),
                        Divider(height: 1, color: colors.border),
                        VbSwitchTile(
                          value: state.settings.keepAudioLocally,
                          onChanged: (v) => state.updateSettings(
                            state.settings.copyWith(keepAudioLocally: v),
                          ),
                          title: isZh
                              ? '保留本地录音文件 (WAV)'
                              : 'Keep local WAV recordings',
                          subtitle: isZh
                              ? '每次录音都会保存本地 16kHz WAV，支持回放、排查与重新转写'
                              : 'Save a local 16kHz WAV per session for playback, troubleshooting, and re-transcription',
                        ),
                        if (state.settings.keepAudioLocally) ...[
                          Divider(height: 1, color: colors.border),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              alignment: WrapAlignment.spaceBetween,
                              children: [
                                Text(
                                  isZh ? '本地录音保留周期' : 'Audio retention',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: colors.ink,
                                  ),
                                ),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    VbSelect<int>(
                                      value: const [0, 7, 30, 90].contains(
                                              state.settings.audioRetentionDays)
                                          ? state.settings.audioRetentionDays
                                          : 0,
                                      options: [
                                        VbSelectOption(
                                          value: 0,
                                          label: isZh ? '永久保留' : 'Forever',
                                        ),
                                        VbSelectOption(
                                          value: 7,
                                          label: isZh ? '7 天' : '7 days',
                                        ),
                                        VbSelectOption(
                                          value: 30,
                                          label: isZh ? '30 天' : '30 days',
                                        ),
                                        VbSelectOption(
                                          value: 90,
                                          label: isZh ? '90 天' : '90 days',
                                        ),
                                      ],
                                      onChanged: (days) => state.updateSettings(
                                        state.settings
                                            .copyWith(audioRetentionDays: days),
                                      ),
                                    ),
                                    VbButton(
                                      label: isZh ? '录音目录' : 'Folder',
                                      icon: Icons.folder_open_rounded,
                                      variant: VbButtonVariant.ghost,
                                      size: VbButtonSize.sm,
                                      onPressed: () =>
                                          state.openRecordingsFolder(),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _SectionLabel(isZh ? '调试与日志' : 'DIAGNOSTICS & LOGS'),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isZh
                                ? '实时查看 PCM 音频帧、VAD 触发状态、STT/FFI 引擎错误、停止耗时与录音 WAV 检查。'
                                : 'Inspect live PCM frames, VAD gating, STT/FFI errors, Stop timings, and saved WAV files.',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: colors.inkMuted,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              VbButton(
                                label: isZh
                                    ? '打开调试追踪面板'
                                    : 'Open Debug & Tracing',
                                icon: Icons.bug_report_outlined,
                                variant: VbButtonVariant.secondary,
                                size: VbButtonSize.sm,
                                onPressed: () {
                                  Navigator.of(context).maybePop();
                                  WorkspaceDiagnosticsSheet.show(
                                    context,
                                    state,
                                    sessionId: state.activeLiveSessionId ??
                                        state.selectedSessionId,
                                  );
                                },
                              ),
                              VbButton(
                                label: isZh ? '打开日志目录' : 'Logs Folder',
                                icon: Icons.folder_outlined,
                                variant: VbButtonVariant.ghost,
                                size: VbButtonSize.sm,
                                onPressed: () =>
                                    state.openDiagnosticsLogsFolder(),
                              ),
                              VbButton(
                                label: isZh ? '打开录音目录' : 'Recordings Folder',
                                icon: Icons.audiotrack_outlined,
                                variant: VbButtonVariant.ghost,
                                size: VbButtonSize.sm,
                                onPressed: () => state.openRecordingsFolder(),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _SectionLabel(isZh ? '外观与语言' : 'APPEARANCE & LANGUAGE'),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              Text(
                                isZh ? '界面语言' : 'Language',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: colors.ink,
                                ),
                              ),
                              VbSelect<String>(
                                value: const ['en', 'zh-CN', 'zh-TW']
                                        .contains(state.settings.uiLocale)
                                    ? state.settings.uiLocale
                                    : 'en',
                                options: const [
                                  VbSelectOption(value: 'en', label: 'English'),
                                  VbSelectOption(value: 'zh-CN', label: '简体中文'),
                                  VbSelectOption(value: 'zh-TW', label: '繁體中文'),
                                ],
                                onChanged: (loc) => state.setUiLocale(loc),
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 1, color: colors.border),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isZh ? '主题模式' : 'Theme',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: colors.ink,
                                ),
                              ),
                              const SizedBox(height: 10),
                              VbSegmentedControl<String>(
                                value: state.settings.themeMode,
                                options: [
                                  VbSegmentOption(
                                    value: 'system',
                                    label: isZh ? '自动' : 'Auto',
                                    icon: Icons.brightness_auto_rounded,
                                  ),
                                  VbSegmentOption(
                                    value: 'light',
                                    label: isZh ? '浅色' : 'Light',
                                    icon: Icons.light_mode_outlined,
                                  ),
                                  VbSegmentOption(
                                    value: 'dark',
                                    label: isZh ? '深色' : 'Dark',
                                    icon: Icons.dark_mode_outlined,
                                  ),
                                ],
                                onChanged: (mode) => state.setThemeMode(mode),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onOpenFullSettings != null) ...[
                    const SizedBox(height: 20),
                    _SettingsCard(
                      child: InkWell(
                        onTap: () {
                          Navigator.of(context).maybePop();
                          widget.onOpenFullSettings!();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.settings_applications_outlined,
                                color: colors.olive,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isZh
                                          ? '打开完整高级设置'
                                          : 'Open Full Workspace Settings',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: colors.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      isZh
                                          ? '本地引擎诊断、存储路径、词典、快捷键与全部选项'
                                          : 'Native FFI diagnostics, storage, glossary, hotkeys & all controls',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: colors.inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                Icons.open_in_new_rounded,
                                size: 16,
                                color: colors.inkMuted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.9,
        color: colors.inkMuted,
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Material(
      color: colors.canvas,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
