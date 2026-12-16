import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../data/third_party_notices.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/device_kind.dart';
import '../../services/speaker_pipeline.dart';
import '../../services/transcription_languages.dart';
import '../../services/update_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../components/vb_native.dart';
import '../foundation/state_selector.dart';
import '../screens/settings_screen.dart';
import '../widgets/model_setup_sheet.dart';
import '../workspace/cloud_ai.dart';
import '../workspace/workspace_diagnostics_sheet.dart';
import '../widgets/report_problem.dart';
import '../../services/usage_stats.dart';

class _CategoryInfo {
  const _CategoryInfo(
    this.category,
    this.icon,
    this.titleZh,
    this.titleEn,
    this.subtitleZh,
    this.subtitleEn, {
    this.phoneSubtitleZh,
    this.phoneSubtitleEn,
  });

  final SettingsCategory category;
  final IconData icon;
  final String titleZh;
  final String titleEn;
  final String subtitleZh;
  final String subtitleEn;

  /// What the category holds on a phone, where computer-only settings are
  /// left out.
  final String? phoneSubtitleZh;
  final String? phoneSubtitleEn;

  String title(bool zh) => zh ? titleZh : titleEn;
  String subtitle(bool zh) => DeviceKind.isPhone
      ? ((zh ? phoneSubtitleZh : phoneSubtitleEn) ??
            (zh ? subtitleZh : subtitleEn))
      : (zh ? subtitleZh : subtitleEn);
}

const _categories = [
  _CategoryInfo(
    SettingsCategory.general,
    Icons.tune_rounded,
    '常规',
    'General',
    '语言、外观、身份资料',
    'Language, appearance, profiles',
    phoneSubtitleZh: '语言、外观、口袋模式、身份资料',
    phoneSubtitleEn: 'Language, appearance, pocket mode, profiles',
  ),
  _CategoryInfo(
    SettingsCategory.models,
    Icons.memory_rounded,
    '语音与模型',
    'Speech & models',
    '语音模型、VoxBar Cloud 账户与 AI 服务商',
    'Speech models, VoxBar Cloud account, AI providers',
  ),
  _CategoryInfo(
    SettingsCategory.recording,
    Icons.mic_none_rounded,
    '录音与转写',
    'Recording',
    '音频设备、实时字幕、专有词表、会议检测',
    'Audio devices, live captions, glossary, meeting detection',
    phoneSubtitleZh: '实时字幕、专有词表、会议提醒',
    phoneSubtitleEn: 'Live captions, glossary, meeting reminders',
  ),
  _CategoryInfo(
    SettingsCategory.connections,
    Icons.hub_outlined,
    '连接',
    'Connections',
    '发送目标、分享页面、MCP 与 AI 工具',
    'Destinations, share pages, MCP and AI tools',
    phoneSubtitleZh: '发送目标、分享页面',
    phoneSubtitleEn: 'Destinations, share pages',
  ),
  _CategoryInfo(
    SettingsCategory.privacy,
    Icons.shield_outlined,
    '隐私与数据',
    'Privacy & data',
    '保留期限、备份、应用锁、同步',
    'Retention, backup, app lock, sync',
  ),
  _CategoryInfo(
    SettingsCategory.diagnostics,
    Icons.monitor_heart_outlined,
    '诊断',
    'Diagnostics',
    '引擎状态、平台能力、日志与排障',
    'Engine status, platform capabilities, logs',
  ),
];

/// Settings organised into a handful of clearly named categories instead of
/// one long page of collapsed accordions.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.state});

  final AppState state;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    return StateSelector<List<Object?>>(
      listenable: state.shell,
      selector: () => [
        state.shell.settingsCategory,
        state.shell.settingsPageOpen,
      ],
      builder: (context, _, _) => LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 820;
          final zh = state.settings.uiLocale.startsWith('zh');
          final current = state.shell.settingsCategory;
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 260,
                  child: _CategoryList(
                    zh: zh,
                    selected: current,
                    onSelect: state.shell.setSettingsCategory,
                  ),
                ),
                VerticalDivider(width: 1, color: context.vox.border),
                Expanded(child: _content(context, current, zh)),
              ],
            );
          }
          final list = _CategoryList(
            zh: zh,
            selected: null,
            onSelect: state.shell.setSettingsCategory,
          );
          final info = _categories.firstWhere((c) => c.category == current);
          final page = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 12, 0),
                child: Row(
                  children: [
                    VbIconButton(
                      icon: VbNative.backIcon,
                      tooltip: zh ? '返回设置' : 'Back to settings',
                      onPressed: state.shell.closeSettingsPage,
                    ),
                    const SizedBox(width: 4),
                    if (VbNative.isPhone(context))
                      // Back to "Settings"; the page's large title follows.
                      GestureDetector(
                        onTap: state.shell.closeSettingsPage,
                        child: Text(
                          zh ? '设置' : 'Settings',
                          style: TextStyle(
                            fontSize: 16,
                            color: VbNative.isIOS
                                ? context.vox.olive
                                : context.vox.ink,
                          ),
                        ),
                      )
                    else ...[
                      Icon(info.icon, size: 18, color: context.vox.olive),
                      const SizedBox(width: 8),
                      Text(
                        info.title(zh),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(child: _content(context, current, zh)),
            ],
          );
          // A phone: the page slides over the list (with the iOS swipe
          // back), as in the system settings.
          if (VbNative.isPhone(context)) {
            return Navigator(
              pages: [
                MaterialPage<void>(
                  key: const ValueKey('settings-list'),
                  child: Material(color: context.vox.canvas, child: list),
                ),
                if (state.shell.settingsPageOpen)
                  MaterialPage<void>(
                    key: ValueKey('settings-${current.name}'),
                    child: Material(color: context.vox.canvas, child: page),
                  ),
              ],
              onDidRemovePage: (p) {
                if (p.key != const ValueKey('settings-list')) {
                  state.shell.closeSettingsPage();
                }
              },
            );
          }
          return state.shell.settingsPageOpen ? page : list;
        },
      ),
    );
  }

  Widget _content(BuildContext context, SettingsCategory category, bool zh) {
    final info = _categories.firstWhere((c) => c.category == category);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => SettingsScreen(
        key: ValueKey(category),
        state: state,
        category: category,
        header: [
          _CategoryHeader(info: info, zh: zh),
          ..._extras(context, category, zh),
        ],
      ),
    );
  }

  /// The statistics as they would be sent now.
  void _showUsagePayload(BuildContext context) {
    final stats = UsageStats.instance;
    final text = stats == null || !stats.enabled
        ? tx(
            'Nothing is counted or sent while this is off. Turn it on to see what is counted.',
          )
        : const JsonEncoder.withIndent('  ').convert(
            stats.payload(preset: state.models.activeModelPresetId ?? ''),
          );
    VbModal.show<void>(
      context,
      maxWidth: 640,
      builder: (ctx) => VbModalFrame(
        title: tx("What's sent"),
        icon: Icons.insights_outlined,
        onClose: () => Navigator.of(ctx).pop(),
        body: SelectableText(
          text,
          style: VoxbarTypography.mono(
            fontSize: VbFont.caption,
            color: ctx.vox.ink,
          ),
        ),
      ),
    );
  }

  List<Widget> _extras(
    BuildContext context,
    SettingsCategory category,
    bool zh,
  ) {
    switch (category) {
      case SettingsCategory.general:
        return [
          _ActionCard(
            icon: Icons.school_outlined,
            title: zh ? '新手引导' : 'Getting started',
            subtitle: zh
                ? '重新运行设置向导，或让各页面的使用提示再次出现'
                : 'Re-run the setup wizard or show page tips again',
            actions: [
              VbButton(
                label: zh ? '打开设置向导' : 'Open setup wizard',
                icon: Icons.play_circle_outline_rounded,
                variant: VbButtonVariant.secondary,
                size: VbButtonSize.sm,
                onPressed: state.openOnboardingTour,
              ),
              VbButton(
                label: zh ? '重新显示提示' : 'Show tips again',
                icon: Icons.lightbulb_outline_rounded,
                variant: VbButtonVariant.ghost,
                size: VbButtonSize.sm,
                onPressed: state.settingsController.resetHints,
              ),
            ],
          ),
          if (state.system.hasSampleData)
            _ActionCard(
              icon: Icons.cleaning_services_outlined,
              title: zh ? '示例内容' : 'Sample content',
              subtitle: zh ? '演示用的会议、笔记、联系人和日程。你自己创建的内容不受影响' : 'Demo meetings, notes, contacts and events. Your own content is not affected',
              actions: [
                VbButton(
                  label: zh ? '清除示例内容' : 'Remove samples',
                  icon: Icons.delete_sweep_outlined,
                  variant: VbButtonVariant.secondary,
                  size: VbButtonSize.sm,
                  onPressed: () async {
                    final ok = await VbConfirmModal.show(
                      context,
                      title: zh ? '清除示例内容？' : 'Remove sample content?',
                      message: zh ? '将删除所有演示会议、笔记、联系人、日程和听写记录。此操作无法撤销。' : 'All demo meetings, notes, contacts, events and dictations will be deleted. This cannot be undone.',
                      confirmLabel: zh ? '清除' : 'Remove',
                      destructive: true,
                    );
                    if (ok) await state.system.clearSampleData();
                  },
                ),
              ],
            ),
          _AboutCard(state: state, zh: zh),
        ];
      case SettingsCategory.models:
        return [_PresetCard(state: state), CloudAiSettingsCard(state: state)];
      case SettingsCategory.recording:
        final mode =
            state.settings.defaultAudioMode == AudioSourceMode.microphone
            ? AudioSourceMode.microphone
            : AudioSourceMode.micAndSystem;
        return [
          // A phone records the room with its microphone.
          if (DeviceKind.isComputer)
            _ActionCard(
              icon: Icons.settings_voice_outlined,
              title: zh ? '默认录制哪些声音' : 'Default audio to record',
              subtitle: zh ? '线上会议建议同时录制系统声音，才能录到对方说话' : 'For online meetings include system audio to capture other participants',
              actions: [
                VbSegmentedControl<AudioSourceMode>(
                  value: mode,
                  options: [
                    VbSegmentOption(
                      value: AudioSourceMode.micAndSystem,
                      label: zh ? '麦克风 + 系统声音' : 'Mic + system',
                      icon: Icons.groups_outlined,
                    ),
                    VbSegmentOption(
                      value: AudioSourceMode.microphone,
                      label: zh ? '仅麦克风' : 'Microphone',
                      icon: Icons.mic_none_rounded,
                    ),
                  ],
                  onChanged: (m) => state.settingsController.updateSettings(
                    state.settings.copyWith(defaultAudioMode: m),
                  ),
                ),
              ],
            ),
          _ActionCard(
            icon: Icons.battery_saver_outlined,
            title: zh ? '转写性能' : 'Transcription performance',
            subtitle: zh
                ? '低功耗：不显示边说边出的实时字幕，说话人稍晚标出，CPU 用量少约三分之一，最终文字照常生成。适合用电池或较旧的设备'
                : 'Low power: no word-by-word live captions and speakers are named a little later, for about a third less CPU; final text is still produced. Good on battery or older devices',
            actions: [
              VbSegmentedControl<bool>(
                value: state.settings.lowPowerMode,
                options: [
                  VbSegmentOption(
                    value: false,
                    label: zh ? '标准' : 'Standard',
                    icon: Icons.speed_rounded,
                  ),
                  VbSegmentOption(
                    value: true,
                    label: zh ? '低功耗' : 'Low power',
                    icon: Icons.eco_outlined,
                  ),
                ],
                onChanged: (v) => state.settingsController.updateSettings(
                  state.settings.copyWith(lowPowerMode: v),
                ),
              ),
            ],
          ),
          _speakersCard(zh),
          _accuracyCard(),
        ];
      case SettingsCategory.privacy:
        return [
          _ActionCard(
            icon: Icons.insights_outlined,
            title: tx('Share anonymous usage statistics'),
            subtitle: tx(
              'Once a week: the app version and platform, how many recordings worked or failed, crashes, how fast speech recognition runs, and which features are used. No notes, transcripts, audio, names or emails. Off unless you turn it on.',
            ),
            actions: [
              VbSwitch(
                value: state.settings.shareUsageStats,
                onChanged: (v) => state.settingsController.updateSettings(
                  state.settings.copyWith(shareUsageStats: v),
                ),
              ),
              VbButton(
                label: tx("See what's sent"),
                icon: Icons.visibility_outlined,
                variant: VbButtonVariant.ghost,
                size: VbButtonSize.sm,
                onPressed: () => _showUsagePayload(context),
              ),
            ],
          ),
        ];
      case SettingsCategory.diagnostics:
        return [
          _ActionCard(
            icon: Icons.bug_report_outlined,
            title: zh ? '诊断面板' : 'Diagnostics panel',
            subtitle:
                (zh
                    ? '查看实时音频、转写管线、引擎错误和日志'
                    : 'Live audio, transcription pipeline, engine errors and logs') +
                (DeviceKind.isComputer ? ' (Ctrl+Shift+D)' : ''),
            actions: [
              VbButton(
                label: zh ? '打开诊断面板' : 'Open diagnostics',
                icon: Icons.open_in_new_rounded,
                variant: VbButtonVariant.secondary,
                size: VbButtonSize.sm,
                onPressed: () => WorkspaceDiagnosticsSheet.show(context, state),
              ),
            ],
          ),
          _ActionCard(
            icon: Icons.support_agent_rounded,
            title: tx('Report a problem'),
            subtitle: tx(
              'Tell the VoxBar team what went wrong, with a diagnostic report (no notes, transcripts or audio). You get a reference to quote.',
            ),
            actions: [
              VbButton(
                label: tx('Report a problem'),
                icon: Icons.send_rounded,
                variant: VbButtonVariant.secondary,
                size: VbButtonSize.sm,
                onPressed: () => ReportProblemSheet.show(context, state),
              ),
            ],
          ),
        ];
      default:
        return const [];
    }
  }
}

class _CategoryList extends StatelessWidget {
  const _CategoryList({
    required this.zh,
    required this.selected,
    required this.onSelect,
  });

  final bool zh;
  final SettingsCategory? selected;
  final ValueChanged<SettingsCategory> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      color: c.canvas,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            child: Text(
              zh ? '设置' : 'Settings',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: c.ink,
              ),
            ),
          ),
          for (final info in _categories)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Material(
                color: selected == info.category
                    ? c.surface
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(VbRadius.md),
                child: InkWell(
                  borderRadius: BorderRadius.circular(VbRadius.md),
                  onTap: () => onSelect(info.category),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(VbRadius.md),
                      border: Border.all(
                        color: selected == info.category
                            ? c.oliveBorder
                            : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: selected == info.category
                                ? c.oliveSoft
                                : c.elevated,
                            borderRadius: BorderRadius.circular(VbRadius.sm),
                          ),
                          child: Icon(info.icon, size: 18, color: c.olive),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                info.title(zh),
                                style: TextStyle(
                                  fontSize: VbFont.bodyStrong,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink,
                                ),
                              ),
                              Text(
                                info.subtitle(zh),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: VbFont.caption,
                                  color: c.inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (selected == null)
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: c.inkMuted,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.info, required this.zh});

  final _CategoryInfo info;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    // A phone: just the large title, as system settings pages show it.
    final phone = VbNative.isPhone(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (!phone) ...[
                Icon(info.icon, size: 22, color: c.olive),
                const SizedBox(width: 10),
              ],
              Text(
                info.title(zh),
                style: TextStyle(
                  fontSize: phone ? 28 : 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: c.ink,
                ),
              ),
            ],
          ),
          if (!phone) ...[
            const SizedBox(height: 4),
            Text(
              info.subtitle(zh),
              style: TextStyle(fontSize: VbFont.body, color: c.inkSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

extension on _SettingsPageState {
  /// What makes transcripts more accurate.
  Widget _accuracyCard() {
    final settings = state.settings;
    void update(WorkspaceSettings next) =>
        state.settingsController.updateSettings(next);
    Widget row(
      String title,
      String subtitle,
      bool value,
      ValueChanged<bool> on,
    ) => VbSwitchTile(
      title: title,
      subtitle: subtitle,
      value: value,
      onChanged: on,
    );
    return _ActionCard(
      icon: Icons.spellcheck_rounded,
      title: tx('Transcript accuracy'),
      subtitle: tx(
        'These help the most in real meetings, where people speak away from the microphone.',
      ),
      actions: [
        row(
          tx('Raise quiet speech'),
          tx(
            "Speech recorded across a room is raised so it isn't missed. The recording stays as it was.",
          ),
          settings.speechGain,
          (v) => update(settings.copyWith(speechGain: v)),
        ),
        row(
          tx('Favour known words and names'),
          tx(
            "The glossary's spellings and the names of the meeting's people and of voices you named are preferred where they fit (Cohere Transcribe models).",
          ),
          settings.asrHotwords,
          (v) => update(settings.copyWith(asrHotwords: v)),
        ),
        if (!DeviceKind.isComputer)
          row(
            tx("Use the phone's voice processing"),
            tx(
              "Records through the phone's echo cancelling and noise suppression for calls, often on a low-power audio chip. Whether it helps transcripts depends on the phone: try it in a noisy place.",
            ),
            settings.platformVoiceProcessing,
            (v) => update(settings.copyWith(platformVoiceProcessing: v)),
          ),
      ],
    );
  }

  /// How many people a recording separates, and with which model.
  Widget _speakersCard(bool zh) {
    final settings = state.settings;
    final models = state.models;
    final solo = settings.speakerMode == 'solo';
    final large = settings.speakerMode == 'large';
    final active = models.activeDiarizerModelId;
    // What to download when no speaker model fits the choice.
    final wanted = switch (settings.diarizationModel) {
      'nemotron3' => nemotronModelId,
      'sortformer' => large ? sortformer8ModelId : sortformer4ModelId,
      _ => large ? nemotronModelId : sortformer4ModelId,
    };
    final wantedSpec = models.liveLocalModelById(wanted);
    final downloading = models.isModelDownloading(wanted);
    return _ActionCard(
      icon: Icons.record_voice_over_outlined,
      title: tx('Speakers'),
      subtitle: solo
          ? tx('Speaker separation is off.')
          : active != null
          ? txf('Telling voices apart with {0}.', [
              models.liveLocalModelById(active)?.name ?? active,
            ])
          : tx('Download a speaker model to tell voices apart.'),
      actions: [
        VbSegmentedControl<String>(
          value: settings.speakerMode,
          options: [
            VbSegmentOption(
              value: 'solo',
              label: tx('Just me'),
              icon: Icons.person_outline_rounded,
            ),
            VbSegmentOption(
              value: 'normal',
              label: tx('Up to 4'),
              icon: Icons.people_outline_rounded,
            ),
            VbSegmentOption(
              value: 'large',
              label: tx('More than 4'),
              icon: Icons.groups_outlined,
            ),
          ],
          onChanged: (v) => state.settingsController.updateSettings(
            settings.copyWith(speakerMode: v),
          ),
        ),
        if (!solo)
          SizedBox(
            width: 340,
            child: VbSelect<String>(
              value: settings.diarizationModel,
              fullWidth: true,
              compact: true,
              title: tx('Speaker detection model'),
              options: [
                VbSelectOption(
                  value: 'auto',
                  label: tx(
                    'Automatic (Sortformer up to 4, Nemotron 3 for more)',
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
              onChanged: (v) => state.settingsController.updateSettings(
                settings.copyWith(diarizationModel: v),
              ),
            ),
          ),
        if (!solo && active == null && wantedSpec != null)
          VbButton(
            label: downloading
                ? tx('Downloading…')
                : txf('Download {0}', [wantedSpec.name]),
            icon: Icons.download_rounded,
            variant: VbButtonVariant.accent,
            size: VbButtonSize.sm,
            loading: downloading,
            onPressed: downloading
                ? null
                : () => models.downloadLocalModel(wantedSpec),
          ),
      ],
    );
  }
}

/// The main model choice: one preset for everything on this device.
class _PresetCard extends StatelessWidget {
  const _PresetCard({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(VbRadius.xl),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tx('How VoxBar runs on this device'),
            style: TextStyle(
              fontSize: VbFont.title,
              fontWeight: FontWeight.w700,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            tx(
              'Pick one and VoxBar downloads and sets up speech recognition and speaker separation. They run on this device, offline.',
            ),
            style: TextStyle(fontSize: VbFont.label, color: c.inkSecondary),
          ),
          const SizedBox(height: 14),
          SpeechSetupPanel(state: state),
          const SizedBox(height: 16),
          _MeetingLanguages(state: state),
        ],
      ),
    );
  }
}

/// The languages meetings are transcribed in: the system's and English by
/// default, the first used when the language is unclear.
class _MeetingLanguages extends StatelessWidget {
  const _MeetingLanguages({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return ListenableBuilder(
      listenable: state.settingsController,
      builder: (context, _) {
        final settings = state.settings;
        final chosen = TranscriptionLanguages.parse(
          settings.transcriptionLanguage,
        );
        void save(List<String> codes) =>
            state.settingsController.updateSettings(
              settings.copyWith(
                transcriptionLanguage: TranscriptionLanguages.format(codes),
              ),
            );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx('Languages spoken in your meetings'),
              style: TextStyle(
                fontSize: VbFont.bodyStrong,
                fontWeight: FontWeight.w600,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              chosen.isEmpty
                  ? tx('Any language is detected automatically.')
                  : tx(
                      'Speech is transcribed in these languages; the first is used when unsure.',
                    ),
              style: TextStyle(fontSize: VbFont.small, color: c.inkSecondary),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final entry in TranscriptionLanguages.names.entries)
                  VbChip(
                    label: entry.value,
                    selected: chosen.contains(entry.key),
                    compact: true,
                    onTap: () => save(
                      !chosen.contains(entry.key)
                          ? [...chosen, entry.key]
                          : [
                              for (final c in chosen)
                                if (c != entry.key) c,
                            ],
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The running version, and whether to hear about newer ones.
class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.state, required this.zh});

  final AppState state;
  final bool zh;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state.updates, state.settingsController]),
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final c = context.vox;
    final updates = state.updates;
    final version = updates.currentVersion.isEmpty
        ? (zh ? '开发版' : 'development build')
        : updates.currentVersion;
    final update = updates.available;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(VbRadius.xl),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  zh ? 'VoxBar 版本 $version' : 'VoxBar version $version',
                  style: TextStyle(
                    fontSize: VbFont.bodyStrong,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
              ),
              if (update != null)
                VbButton(
                  label: zh
                      ? '下载 ${update.version}'
                      : 'Download ${update.version}',
                  icon: Icons.system_update_alt_rounded,
                  variant: VbButtonVariant.secondary,
                  size: VbButtonSize.sm,
                  onPressed: updates.download,
                ),
            ],
          ),
          if (UpdateService.supported)
            VbSwitchTile(
              padding: const EdgeInsets.fromLTRB(0, 8, 6, 2),
              title: zh ? '有新版本时告诉我' : 'Tell me when a new version is out',
              subtitle: zh
                  ? '每天在 GitHub 上查看一次，不发送任何个人信息。'
                  : 'Checks GitHub once a day; nothing about you is sent.',
              value: state.settings.checkForUpdates,
              onChanged: (v) async {
                await state.settingsController.updateSettings(
                  state.settings.copyWith(checkForUpdates: v),
                );
                if (v) await updates.check(force: true);
              },
            ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                VbButton(
                  label: tx('Privacy policy'),
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.sm,
                  onPressed: () => updates.openUrl(LegalLinks.privacy(zh: zh)),
                ),
                VbButton(
                  label: tx('Terms of service'),
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.sm,
                  onPressed: () => updates.openUrl(LegalLinks.terms(zh: zh)),
                ),
                VbButton(
                  label: tx('Open-source licenses'),
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.sm,
                  onPressed: () => showLicensePage(
                    context: context,
                    applicationName: 'VoxBar',
                    applicationVersion: version,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(VbRadius.xl),
        border: Border.all(color: c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.olive),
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
                  subtitle,
                  style: TextStyle(
                    fontSize: VbFont.label,
                    color: c.inkSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 6, children: actions),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
