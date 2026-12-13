import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/speaker_pipeline.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../foundation/state_selector.dart';
import '../screens/settings_screen.dart';
import '../widgets/model_setup_sheet.dart';
import '../workspace/cloud_ai.dart';
import '../workspace/workspace_diagnostics_sheet.dart';

class _CategoryInfo {
  const _CategoryInfo(
    this.category,
    this.icon,
    this.titleZh,
    this.titleEn,
    this.subtitleZh,
    this.subtitleEn,
  );

  final SettingsCategory category;
  final IconData icon;
  final String titleZh;
  final String titleEn;
  final String subtitleZh;
  final String subtitleEn;

  String title(bool zh) => zh ? titleZh : titleEn;
  String subtitle(bool zh) => zh ? subtitleZh : subtitleEn;
}

const _categories = [
  _CategoryInfo(
    SettingsCategory.general,
    Icons.tune_rounded,
    '常规',
    'General',
    '语言、外观、口袋模式、身份资料',
    'Language, appearance, pocket mode, profiles',
  ),
  _CategoryInfo(
    SettingsCategory.models,
    Icons.memory_rounded,
    '语音与模型',
    'Speech & models',
    '本地模型下载、云端 API 与 AI 服务商',
    'On-device models, cloud APIs, AI providers',
  ),
  _CategoryInfo(
    SettingsCategory.recording,
    Icons.mic_none_rounded,
    '录音与转写',
    'Recording',
    '音频设备、实时字幕、专有词表、会议检测',
    'Audio devices, live captions, glossary, meeting detection',
  ),
  _CategoryInfo(
    SettingsCategory.sharing,
    Icons.ios_share_rounded,
    '导出与通知',
    'Export & notify',
    '自动导出、分享样式、消息通知渠道',
    'Auto-export, share branding, notification channels',
  ),
  _CategoryInfo(
    SettingsCategory.privacy,
    Icons.shield_outlined,
    '隐私与数据',
    'Privacy & data',
    '录音保留、备份恢复、加密保险箱、同步',
    'Retention, backup, encrypted vault, sync',
  ),
  _CategoryInfo(
    SettingsCategory.integrations,
    Icons.extension_outlined,
    '集成',
    'Integrations',
    'MCP 服务、第三方连接器、已安装的 AI 工具',
    'MCP server, connectors, installed AI tools',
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
  /// On narrow layouts: whether the category content is shown instead of
  /// the category list.
  bool _showingDetail = false;

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    return StateSelector<List<Object?>>(
      listenable: state.shell,
      selector: () => [state.shell.settingsCategory],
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
          if (!_showingDetail) {
            return _CategoryList(
              zh: zh,
              selected: null,
              onSelect: (category) {
                state.shell.setSettingsCategory(category);
                setState(() => _showingDetail = true);
              },
            );
          }
          final info = _categories.firstWhere((c) => c.category == current);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 12, 0),
                child: Row(
                  children: [
                    VbIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: zh ? '返回设置' : 'Back to settings',
                      onPressed: () => setState(() => _showingDetail = false),
                    ),
                    const SizedBox(width: 4),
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
                ),
              ),
              Expanded(child: _content(context, current, zh)),
            ],
          );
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
        ];
      case SettingsCategory.models:
        return [
          _ActionCard(
            icon: Icons.auto_fix_high_rounded,
            title: zh ? '快速配置' : 'Quick setup',
            subtitle: zh ? '按设备性能推荐并一键下载语音和 AI 模型，或填写云端密钥' : 'Get device-matched speech & AI models in one tap, or add a cloud key',
            actions: [
              VbButton(
                label: zh ? '打开模型向导' : 'Open model setup',
                icon: Icons.download_rounded,
                variant: VbButtonVariant.primary,
                size: VbButtonSize.sm,
                onPressed: () => ModelSetupSheet.show(context, state),
              ),
            ],
          ),
          CloudAiSettingsCard(state: state),
          _ActionCard(
            icon: Icons.memory_rounded,
            title: zh ? '空闲时释放模型' : 'Free idle models',
            subtitle: zh ? '本地模型闲置一段时间后从内存卸载（大模型约占 1–5 GB），下次使用时自动重新加载' : 'Unload local models from memory after a while unused (an LLM takes 1–5 GB); they reload automatically when needed',
            actions: [
              VbSegmentedControl<int>(
                value: switch (state.settings.modelIdleUnloadMinutes) {
                  0 => 0,
                  <= 2 => 1,
                  <= 10 => 5,
                  _ => 15,
                },
                options: [
                  VbSegmentOption(value: 1, label: zh ? '1 分钟' : '1 min'),
                  VbSegmentOption(value: 5, label: zh ? '5 分钟' : '5 min'),
                  VbSegmentOption(value: 15, label: zh ? '15 分钟' : '15 min'),
                  VbSegmentOption(value: 0, label: zh ? '从不' : 'Never'),
                ],
                onChanged: (m) => state.settingsController.updateSettings(
                  state.settings.copyWith(modelIdleUnloadMinutes: m),
                ),
              ),
            ],
          ),
        ];
      case SettingsCategory.recording:
        final mode =
            state.settings.defaultAudioMode == AudioSourceMode.microphone
            ? AudioSourceMode.microphone
            : AudioSourceMode.micAndSystem;
        return [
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
                ? '低功耗：不显示边说边出的实时字幕、减少 CPU 线程，最终文字照常生成。适合笔记本用电池或较旧的电脑'
                : 'Low power: no word-by-word live captions and fewer CPU threads; final text is still produced. Good on battery or older PCs',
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
        ];
      case SettingsCategory.diagnostics:
        return [
          _ActionCard(
            icon: Icons.bug_report_outlined,
            title: zh ? '诊断面板' : 'Diagnostics panel',
            subtitle: zh ? '查看实时音频、转写管线、引擎错误和日志 (Ctrl+Shift+D)' : 'Live audio, transcription pipeline, engine errors and logs (Ctrl+Shift+D)',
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
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onSelect(info.category),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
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
                            borderRadius: BorderRadius.circular(8),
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
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink,
                                ),
                              ),
                              Text(
                                info.subtitle(zh),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(info.icon, size: 22, color: c.olive),
              const SizedBox(width: 10),
              Text(
                info.title(zh),
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: c.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            info.subtitle(zh),
            style: TextStyle(fontSize: 13, color: c.inkSecondary),
          ),
        ],
      ),
    );
  }
}

extension on _SettingsPageState {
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
        borderRadius: BorderRadius.circular(14),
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
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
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
