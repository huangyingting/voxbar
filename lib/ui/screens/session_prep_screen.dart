import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class SessionPrepScreen extends StatefulWidget {
  const SessionPrepScreen({
    super.key,
    required this.state,
    required this.session,
  });

  final AppState state;
  final SessionRecord session;

  @override
  State<SessionPrepScreen> createState() => _SessionPrepScreenState();
}

class _SessionPrepScreenState extends State<SessionPrepScreen> {
  late TextEditingController _prepController;
  Timer? _saveDebounce;
  String? _pendingSessionId;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _prepController = TextEditingController(text: widget.session.prepNotes);
  }

  @override
  void didUpdateWidget(covariant SessionPrepScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.id != widget.session.id) {
      _flushPendingSave();
      _prepController.text = widget.session.prepNotes;
    }
  }

  void _scheduleSave(String sessionId, String value) {
    _pendingSessionId = sessionId;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 400), () {
      _pendingSessionId = null;
      widget.state.updateSessionPrepNotes(sessionId, value);
    });
  }

  void _flushPendingSave() {
    final pendingId = _pendingSessionId;
    _saveDebounce?.cancel();
    _saveDebounce = null;
    _pendingSessionId = null;
    if (pendingId != null) {
      widget.state.updateSessionPrepNotes(pendingId, _prepController.text);
    }
  }

  @override
  void dispose() {
    _flushPendingSave();
    _prepController.dispose();
    super.dispose();
  }

  Future<void> _startRecording() async {
    if (_starting || widget.state.isBusy) return;
    setState(() => _starting = true);
    try {
      _saveDebounce?.cancel();
      _pendingSessionId = null;
      await widget.state
          .updateSessionPrepNotes(widget.session.id, _prepController.text);
      await widget.state.startRecordingFromPrep(widget.session.id);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final session = widget.session;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final relatedCards = state.knowledgeCards
        .where((k) =>
            session.projectId == null ||
            k.projectId == session.projectId ||
            k.isPinned)
        .take(5)
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: strings.isChinese ? '返回' : 'Back',
                    onPressed: () {
                      _flushPendingSave();
                      state.closeSessionSubView();
                    },
                    icon: const Icon(Icons.arrow_back),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          session.title,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        Text(
                          session.scheduledFor != null
                              ? (strings.isChinese
                                  ? '日程：${DateFormat('MM/dd HH:mm').format(session.scheduledFor!)} · ${session.audioMode.label}'
                                  : 'Scheduled for ${DateFormat('EEE, MMM d · HH:mm').format(session.scheduledFor!)} · ${session.audioMode.label}')
                              : (strings.isChinese
                                  ? '会前准备 · ${session.audioMode.label}'
                                  : 'Session Prep · ${session.audioMode.label}'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed:
                        (_starting || state.isBusy) ? null : _startRecording,
                    icon: const Icon(Icons.fiber_manual_record, size: 14),
                    label: Text(
                      strings.isChinese ? '开始录制' : 'Start Recording',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 760;
                  final editor = Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                strings.isChinese
                                    ? '议程与会前备注'
                                    : 'Agenda & Prep Notes',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const Spacer(),
                              TextButton.icon(
                                onPressed: () {
                                  _saveDebounce?.cancel();
                                  _pendingSessionId = null;
                                  state.updateSessionPrepNotes(
                                      session.id, _prepController.text);
                                },
                                icon: const Icon(Icons.save_outlined, size: 16),
                                label: Text(strings.save),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _prepController,
                            maxLines: 14,
                            onChanged: (v) => _scheduleSave(session.id, v),
                            decoration: InputDecoration(
                              hintText: strings.isChinese
                                  ? '- 回顾 Q3 里程碑\n- 确认本地大模型默认配置\n- 待讨论问题...'
                                  : '- Review Q3 milestones\n- Confirm local LLM defaults\n- Open questions...',
                            ),
                          ),
                        ],
                      ),
                    ),
                  );

                  final contextPanel = Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            strings.isChinese
                                ? '相关本地记忆卡'
                                : 'Relevant Local Knowledge',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            strings.isChinese
                                ? '会议中提及相关话题时会自动在实时面板浮现。'
                                : 'These cards will auto-surface live when mentioned.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          if (relatedCards.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                strings.isChinese
                                    ? '当前项目暂无记忆卡，录音后会自动提取。'
                                    : 'No related memory cards yet. They will populate from sessions.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ...relatedCards.map((card) => Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(
                                  color: c.elevated,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: c.border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      card.title,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      card.body,
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              )),
                        ],
                      ),
                    ),
                  );

                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: editor),
                        const SizedBox(width: 16),
                        Expanded(flex: 2, child: contextPanel),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      editor,
                      const SizedBox(height: 16),
                      contextPanel,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
