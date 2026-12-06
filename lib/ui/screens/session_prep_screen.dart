import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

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

  @override
  void initState() {
    super.initState();
    _prepController = TextEditingController(text: widget.session.prepNotes);
  }

  @override
  void didUpdateWidget(covariant SessionPrepScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.id != widget.session.id) {
      _prepController.text = widget.session.prepNotes;
    }
  }

  @override
  void dispose() {
    _prepController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final session = widget.session;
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
                    onPressed: state.closeSessionSubView,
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
                              ? 'Scheduled for ${DateFormat('EEE, MMM d · HH:mm').format(session.scheduledFor!)} · ${session.audioMode.label}'
                              : 'Session Prep · ${session.audioMode.label}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () async {
                      await state.updateSessionPrepNotes(
                          session.id, _prepController.text);
                      await state.startRecordingFromPrep(session.id);
                    },
                    icon: const Icon(Icons.fiber_manual_record, size: 14),
                    label: const Text('Start Recording'),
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
                              Text('Agenda & Prep Notes',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const Spacer(),
                              TextButton.icon(
                                onPressed: () => state.updateSessionPrepNotes(
                                    session.id, _prepController.text),
                                icon: const Icon(Icons.save_outlined, size: 16),
                                label: const Text('Save'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _prepController,
                            maxLines: 14,
                            onChanged: (v) =>
                                state.updateSessionPrepNotes(session.id, v),
                            decoration: const InputDecoration(
                              hintText:
                                  '- Review Q3 milestones\n- Confirm local LLM defaults\n- Open questions...',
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
                          Text('Relevant Local Knowledge',
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 4),
                          Text(
                            'These cards will auto-surface live when mentioned.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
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
