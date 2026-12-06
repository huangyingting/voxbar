import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class OnboardingTourDialog extends StatefulWidget {
  const OnboardingTourDialog({super.key, required this.state});

  final AppState state;

  static Future<void> show(BuildContext context, AppState state) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => OnboardingTourDialog(state: state),
    );
  }

  @override
  State<OnboardingTourDialog> createState() => _OnboardingTourDialogState();
}

class _OnboardingTourDialogState extends State<OnboardingTourDialog> {
  int _step = 0;
  bool _finishing = false;

  static const _stepsEn = [
    (
      icon: Icons.graphic_eq_rounded,
      title: 'Welcome to VoxBar',
      subtitle: 'Local-first meeting intelligence & dictation workspace',
      body:
          'Capture dual-channel audio (your microphone + system/meeting output for Teams, Google Meet, and Zoom), transcribe in real time, and organize everything across workspaces, projects, and topics.',
      bullets: [
        '100% SQLite FTS5 local storage — zero required cloud account',
        'Compact Session Bar HUD & Floating Dictation Overlay',
        'Multi-workspace isolation with Trash & full ZIP Backup/Restore',
      ],
    ),
    (
      icon: Icons.shield_outlined,
      title: 'Private AI Mode & Local Models',
      subtitle: 'On-device Whisper, Sherpa, Qwen, Llama, Gemma & BGE-M3',
      body:
          'Enable Private AI Mode to hard-block every remote LLM, webhook, and notification request. Use the Hardware Advisor in Settings to pick the best local speech and chat models for your RAM and GPU.',
      bullets: [
        '21 TalkBar 0.3.7 local models ready for one-click download',
        'Adaptive CPU/GPU compute mode + auto-retention schedules',
        'Works offline with llama.cpp, Whisper, and Ollama runtimes',
      ],
    ),
    (
      icon: Icons.auto_awesome_outlined,
      title: 'Knowledge Graph, Notes AI & Grounded Chat',
      subtitle: 'Turn every session into verifiable organizational memory',
      body:
          'Review AI-extracted Decisions, Risks, People, and Action Items with lifecycle states, run custom Note AI commands and Session Templates, and query everything from the Global Floating Chat Drawer.',
      bullets: [
        'Speaker rename/merge & transcript turn split/merge/revision history',
        'Automated task carry-over between recurring meetings',
        'Branded HTML/Markdown sharing with speaker anonymization',
      ],
    ),
    (
      icon: Icons.hub_outlined,
      title: 'Local MCP Server & Automation',
      subtitle: 'Connect Claude Desktop, Cursor, and external workflows',
      body:
          'Start the built-in loopback MCP server (or stdio CLI) in Settings to let external AI coding assistants safely query your sessions, transcripts, knowledge cards, and tasks locally.',
      bullets: [
        '7 JSON-RPC 2.0 MCP tools on 127.0.0.1 with copyable client configs',
        'Export rules to Obsidian, Notion, Slack, Discord, and Email',
        'Replay this tour anytime from Settings → Appearance & Localization',
      ],
    ),
  ];

  static const _stepsZh = [
    (
      icon: Icons.graphic_eq_rounded,
      title: '欢迎使用 VoxBar',
      subtitle: '本地优先的会议智能与语音听写工作台',
      body:
          '双声道采集麦克风与系统会议音频（支持 Teams、Google Meet、Zoom），实时转写，并按工作区、项目与主题系统整理。',
      bullets: [
        '100% SQLite FTS5 本地存储，无需强制登录云端账号',
        '悬浮录制条与快捷听写浮窗，随时随地一键记录',
        '多工作区隔离、回收站保护与完整 ZIP 备份/恢复',
      ],
    ),
    (
      icon: Icons.shield_outlined,
      title: '隐私 AI 模式与本地模型',
      subtitle: '端侧运行 Whisper、Sherpa、Qwen、Llama、Gemma 与 BGE-M3',
      body:
          '开启隐私 AI 模式后将强制拦截所有远程 LLM、Webhook 与通知请求。可在“设置”中使用硬件顾问按内存/显卡挑选最适合的本地模型。',
      bullets: [
        '内置 21 个本地模型目录，支持一键下载与校验',
        '自适应 CPU/GPU 计算模式与自动留存策略',
        '离线兼容 llama.cpp、Whisper 与 Ollama 运行时',
      ],
    ),
    (
      icon: Icons.auto_awesome_outlined,
      title: '知识图谱、AI 笔记与有据对话',
      subtitle: '将每场会议沉淀为可追溯的团队记忆',
      body:
          '审核 AI 提取的决策、风险、人物与行动项，运行自定义笔记 AI 指令和会议模板，并在全局对话抽屉中随时检索提问。',
      bullets: [
        '支持说话人重命名/合并、转写拆分/合并与版本历史',
        '周期会议未完成任务自动结转',
        '品牌化 HTML/Markdown 分享与说话人匿名脱敏',
      ],
    ),
    (
      icon: Icons.hub_outlined,
      title: '本地 MCP 服务与自动化',
      subtitle: '连接 Claude Desktop、Cursor 与外部工作流',
      body:
          '在设置中启动本地回环 MCP 服务（或 stdio CLI），让外部 AI 编程助手安全查询本地会话、转写、知识卡片与任务。',
      bullets: [
        '7 个 127.0.0.1 JSON-RPC 2.0 MCP 工具并附客户端配置模板',
        '支持同步导出到 Obsidian、Notion、Slack、Discord 与邮件',
        '随时可在“设置 → 外观与语言”中重新打开本引导',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final zh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    final steps = zh ? _stepsZh : _stepsEn;
    final current = steps[_step];
    final isLast = _step == steps.length - 1;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(current.icon, color: c.accent, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          current.title,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          current.subtitle,
                          style: TextStyle(fontSize: 12.5, color: c.inkMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: zh ? '跳过引导' : 'Skip tour',
                    onPressed: _finish,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                current.body,
                style: TextStyle(fontSize: 13.5, color: c.ink, height: 1.45),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: current.bullets
                      .map(
                        (b) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.check_circle_outline,
                                  size: 15, color: c.accent),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  b,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: c.inkSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Row(
                    children: [
                      ...List.generate(
                        steps.length,
                        (i) => Container(
                          width: i == _step ? 20 : 7,
                          height: 7,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: BoxDecoration(
                            color: i == _step ? c.accent : c.border,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${_step + 1}/${steps.length}',
                        style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                      ),
                    ],
                  ),
                  const Spacer(),
                  if (_step > 0)
                    TextButton(
                      onPressed: () => setState(() => _step--),
                      child: Text(zh ? '上一步' : 'Back'),
                    )
                  else
                    TextButton(
                      onPressed: _finish,
                      child: Text(zh ? '跳过' : 'Skip'),
                    ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _finishing
                        ? null
                        : (isLast
                            ? _finish
                            : () => setState(() => _step++)),
                    child: Text(
                      isLast
                          ? (zh ? '开始使用' : 'Get Started')
                          : (zh ? '下一步' : 'Next'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _finish() async {
    if (_finishing) return;
    _finishing = true;
    await widget.state.completeOnboardingTour();
    if (mounted) Navigator.of(context).pop();
  }
}
