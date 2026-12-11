import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_setup_sheet.dart';

/// Folded, minimalist settings sheet keeping configuration out of the main
/// notepad workspace while making models, meeting detection, audio, language,
/// and privacy 1-tap.
class GranolaSettingsSheet extends StatefulWidget {
  const GranolaSettingsSheet({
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
    final colors = context.voxColors;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: colors.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => FractionallySizedBox(
        heightFactor: 0.84,
        child: GranolaSettingsSheet(
          state: state,
          onOpenFullSettings: onOpenFullSettings,
        ),
      ),
    );
  }

  @override
  State<GranolaSettingsSheet> createState() => _GranolaSettingsSheetState();
}

class _GranolaSettingsSheetState extends State<GranolaSettingsSheet> {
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
              padding: const EdgeInsets.fromLTRB(20, 4, 16, 12),
              child: Row(
                children: [
                  Text(
                    strings.navSettings,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: colors.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.border),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  _SectionLabel(isZh ? 'AI 与语音模型' : 'AI & SPEECH MODELS'),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      leading: Icon(
                        readiness.allReady
                            ? Icons.check_circle_rounded
                            : Icons.tune_rounded,
                        color: readiness.allReady
                            ? colors.decisionGreen
                            : colors.olive,
                      ),
                      title: Text(
                        isZh ? '本地模型与云端 API' : 'On-Device & Cloud Models',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                        ),
                      ),
                      subtitle: Text(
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
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: colors.inkMuted,
                      ),
                      onTap: () => ModelSetupSheet.show(context, state),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _SectionLabel(isZh ? '自动会议检测' : 'MEETING DETECTION'),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    child: Column(
                      children: [
                        SwitchListTile(
                          value: state.settings.meetingDetectorEnabled,
                          onChanged: (v) => state.setMeetingDetectorEnabled(v),
                          title: Text(
                            isZh
                                ? '自动检测会议软件'
                                : 'Auto-detect meeting apps',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: colors.ink,
                            ),
                          ),
                          subtitle: Text(
                            isZh
                                ? '检测到 Teams、Zoom、腾讯会议、飞书、钉钉或 Webex 时提醒一键记录'
                                : 'Prompt to record when Teams, Zoom, Tencent Meeting, Feishu, DingTalk, or Webex runs',
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.inkMuted,
                            ),
                          ),
                        ),
                        Divider(height: 1, color: colors.border),
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 2,
                          ),
                          leading: Icon(
                            Icons.radar_rounded,
                            size: 18,
                            color: colors.olive,
                          ),
                          title: Text(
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
                          subtitle: _scanFeedback != null
                              ? Text(
                                  _scanFeedback!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.inkSecondary,
                                  ),
                                )
                              : null,
                          trailing: TextButton(
                            onPressed: _scanningMeetings
                                ? null
                                : () => _scanMeetingsNow(isZh),
                            child: _scanningMeetings
                                ? SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: colors.olive,
                                    ),
                                  )
                                : Text(isZh ? '扫描' : 'Scan'),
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
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  isZh ? '默认音源' : 'Default source',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: colors.ink,
                                  ),
                                ),
                              ),
                              DropdownButton<AudioSourceMode>(
                                value: state.settings.defaultAudioMode ==
                                        AudioSourceMode.uploadedFile
                                    ? AudioSourceMode.micAndSystem
                                    : state.settings.defaultAudioMode,
                                underline: const SizedBox.shrink(),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: colors.olive,
                                ),
                                items: [
                                  DropdownMenuItem(
                                    value: AudioSourceMode.micAndSystem,
                                    child: Text(
                                      isZh ? '麦克风 + 系统音频' : 'Mic + System',
                                    ),
                                  ),
                                  DropdownMenuItem(
                                    value: AudioSourceMode.microphone,
                                    child: Text(
                                      isZh ? '仅麦克风' : 'Microphone only',
                                    ),
                                  ),
                                  DropdownMenuItem(
                                    value: AudioSourceMode.systemAudio,
                                    child: Text(
                                      isZh ? '仅系统音频' : 'System audio only',
                                    ),
                                  ),
                                ],
                                onChanged: (mode) {
                                  if (mode == null) return;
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
                        SwitchListTile(
                          value: state.settings.privateAiMode,
                          onChanged: (v) => state.setPrivateAiMode(v),
                          title: Text(
                            isZh ? '仅限本地 AI 隐私模式' : 'On-device only privacy',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: colors.ink,
                            ),
                          ),
                          subtitle: Text(
                            isZh
                                ? '绝不将音频或笔记发送到云端'
                                : 'Never send audio or notes to cloud APIs',
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.inkMuted,
                            ),
                          ),
                        ),
                        Divider(height: 1, color: colors.border),
                        SwitchListTile(
                          value: state.settings.pocketMode,
                          onChanged: (v) => state.updateSettings(
                            state.settings.copyWith(pocketMode: v),
                          ),
                          title: Text(
                            isZh ? '口袋模式（现场会议）' : 'Pocket mode (in-person)',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: colors.ink,
                            ),
                          ),
                          subtitle: Text(
                            isZh
                                ? '仅用麦克风录音，适合面对面沟通'
                                : 'Mic-only capture for in-person conversations',
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.inkMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _SectionLabel(isZh ? '外观与语言' : 'APPEARANCE & LANGUAGE'),
                  const SizedBox(height: 8),
                  _SettingsCard(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  isZh ? '界面语言' : 'Language',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: colors.ink,
                                  ),
                                ),
                              ),
                              DropdownButton<String>(
                                value: const ['en', 'zh-CN', 'zh-TW']
                                        .contains(state.settings.uiLocale)
                                    ? state.settings.uiLocale
                                    : 'en',
                                underline: const SizedBox.shrink(),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: colors.olive,
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'en',
                                    child: Text('English'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'zh-CN',
                                    child: Text('简体中文'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'zh-TW',
                                    child: Text('繁體中文'),
                                  ),
                                ],
                                onChanged: (loc) {
                                  if (loc == null) return;
                                  state.setUiLocale(loc);
                                },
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
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: colors.ink,
                                ),
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: SegmentedButton<String>(
                                  showSelectedIcon: false,
                                  style: SegmentedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  segments: [
                                    ButtonSegment(
                                      value: 'system',
                                      label: Text(isZh ? '自动' : 'Auto'),
                                    ),
                                    ButtonSegment(
                                      value: 'light',
                                      label: Text(isZh ? '浅色' : 'Light'),
                                    ),
                                    ButtonSegment(
                                      value: 'dark',
                                      label: Text(isZh ? '深色' : 'Dark'),
                                    ),
                                  ],
                                  selected: {state.settings.themeMode},
                                  onSelectionChanged: (set) {
                                    if (set.isEmpty) return;
                                    state.setThemeMode(set.first);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onOpenFullSettings != null) ...[
                    const SizedBox(height: 20),
                    VbSurface(
                      backgroundColor: colors.canvas,
                      padding: EdgeInsets.zero,
                      child: ListTile(
                        leading: Icon(
                          Icons.settings_applications_outlined,
                          color: colors.olive,
                        ),
                        title: Text(
                          isZh ? '打开完整高级设置' : 'Open Full Workspace Settings',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                        subtitle: Text(
                          isZh
                              ? '本地引擎诊断、存储路径、词典、快捷键与全部选项'
                              : 'Native FFI diagnostics, storage, glossary, hotkeys & all controls',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.inkMuted,
                          ),
                        ),
                        trailing: Icon(
                          Icons.open_in_new_rounded,
                          size: 16,
                          color: colors.inkMuted,
                        ),
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onOpenFullSettings!();
                        },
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
