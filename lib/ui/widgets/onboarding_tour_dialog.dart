import 'package:material_ui/material_ui.dart';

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

  static const _steps = [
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

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final current = _steps[_step];
    final isLast = _step == _steps.length - 1;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Padding(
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
                    tooltip: 'Skip tour',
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
                    children: List.generate(
                      _steps.length,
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
                  ),
                  const Spacer(),
                  if (_step > 0)
                    TextButton(
                      onPressed: () => setState(() => _step--),
                      child: const Text('Back'),
                    )
                  else
                    TextButton(
                      onPressed: _finish,
                      child: const Text('Skip'),
                    ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: isLast
                        ? _finish
                        : () => setState(() => _step++),
                    child: Text(isLast ? 'Get Started' : 'Next'),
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
    await widget.state.completeOnboardingTour();
    if (mounted) Navigator.of(context).pop();
  }
}
