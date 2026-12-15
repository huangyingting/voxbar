import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/ai_capabilities.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import 'subject_page.dart';

IconData subjectIcon(String kind) => switch (kind) {
  SubjectKind.customer => Icons.storefront_outlined,
  SubjectKind.course => Icons.school_outlined,
  SubjectKind.project => Icons.flag_outlined,
  SubjectKind.hiring => Icons.badge_outlined,
  SubjectKind.research => Icons.manage_search_rounded,
  _ => Icons.folder_outlined,
};

/// What the meeting is about: its subject (opens the subject's page), or the
/// subject its notes saw, to add it to with one tap.
class NoteSubjectChip extends StatelessWidget {
  const NoteSubjectChip({
    super.key,
    required this.state,
    required this.session,
  });

  final AppState state;
  final SessionRecord session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state.subjects, state.meetings]),
      builder: (context, _) {
        final zh = state.isZh;
        final c = context.vox;
        final folder = state.meetings.projectById(session.projectId);
        if (folder != null && folder.isSubject) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: VbChip(
                icon: subjectIcon(folder.kind),
                label:
                    '${SubjectKind.label(folder.kind, zh: zh)} · ${folder.name}',
                onTap: () => SubjectPage.open(context, state, folder.id),
              ),
            ),
          );
        }
        final current = state.meetings.getSessionById(session.id) ?? session;
        final suggestion = state.subjects.suggestionFor(current);
        if (suggestion == null) return const SizedBox.shrink();
        final kind = SubjectKind.label(suggestion.kind, zh: zh);
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
            decoration: BoxDecoration(
              color: c.oliveSoft.withAlpha(120),
              borderRadius: BorderRadius.circular(VbRadius.md),
              border: Border.all(color: c.oliveBorder),
            ),
            child: Row(
              children: [
                Icon(subjectIcon(suggestion.kind), size: 16, color: c.olive),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    suggestion.isNew
                        ? txf('New {0}: "{1}"? Keep its meetings together.', [
                            kind.toLowerCase(),
                            suggestion.name,
                          ])
                        : txf('Add to {0} "{1}"?', [
                            kind.toLowerCase(),
                            suggestion.folder!.name,
                          ]),
                    style: TextStyle(fontSize: VbFont.body, color: c.ink),
                  ),
                ),
                VbButton(
                  label: suggestion.isNew ? tx('Create') : tx('Add'),
                  variant: VbButtonVariant.secondary,
                  size: VbButtonSize.xs,
                  onPressed: () => state.subjects.acceptSuggestion(session.id),
                ),
                VbIconButton(
                  icon: Icons.close_rounded,
                  size: 28,
                  iconSize: 15,
                  tooltip: tx('Not now'),
                  onPressed: () => state.subjects.dismissSuggestion(session.id),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The outputs to make next from this meeting (a follow-up email, CRM
/// update, flashcards…), and an offer to make one automatically when the
/// user always does.
class NextOutputsStrip extends StatelessWidget {
  const NextOutputsStrip({
    super.key,
    required this.state,
    required this.session,
    required this.onRun,
    required this.onMore,
  });

  final AppState state;
  final SessionRecord session;
  final ValueChanged<String> onRun;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state.automation, state.meetings]),
      builder: (context, _) {
        final c = context.vox;
        final current = state.meetings.getSessionById(session.id) ?? session;
        final next = state.automation.nextOutputs(current);
        final offer = state.automation.automationOffer(current);
        if (next.isEmpty && offer == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (next.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    tx('Next:'),
                    style: TextStyle(
                      fontSize: VbFont.label,
                      fontWeight: FontWeight.w600,
                      color: c.inkMuted,
                    ),
                  ),
                  for (final o in next)
                    if (state.automation.skillById(o.skillId) case final skill?)
                      VbButton(
                        label: tx(skill.name),
                        icon: _outputIcon(skill.id),
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.xs,
                        tooltip: o.reason.isEmpty
                            ? tx(skill.description)
                            : o.reason,
                        onPressed: state.isBusy ? null : () => onRun(skill.id),
                      ),
                  VbButton(
                    label: tx('More…'),
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.xs,
                    onPressed: onMore,
                  ),
                ],
              ),
            if (offer != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Icon(Icons.bolt_rounded, size: 16, color: c.olive),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        txf('Make "{0}" after every {1} meeting?', [
                          tx(
                            state.automation.skillById(offer.skillId)?.name ??
                                '',
                          ),
                          SubjectKind.label(
                            offer.kind,
                            zh: state.isZh,
                          ).toLowerCase(),
                        ]),
                        style: TextStyle(
                          fontSize: VbFont.label,
                          color: c.inkSecondary,
                        ),
                      ),
                    ),
                    VbButton(
                      label: tx('Yes'),
                      variant: VbButtonVariant.secondary,
                      size: VbButtonSize.xs,
                      onPressed: () =>
                          state.automation.acceptAutomationOffer(offer),
                    ),
                    VbButton(
                      label: tx('No'),
                      variant: VbButtonVariant.ghost,
                      size: VbButtonSize.xs,
                      onPressed: () =>
                          state.automation.dismissAutomationOffer(offer),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  static IconData _outputIcon(String id) => switch (id) {
    'skill_followup_email' => Icons.mail_outline_rounded,
    'out_formal_minutes' => Icons.gavel_rounded,
    'out_crm_update' => Icons.storefront_outlined,
    'out_study_notes' => Icons.menu_book_outlined,
    'out_flashcards' => Icons.style_outlined,
    'out_quiz' => Icons.quiz_outlined,
    'out_scorecard' => Icons.fact_check_outlined,
    'out_quotes' => Icons.format_quote_rounded,
    'out_chapters' => Icons.bookmarks_outlined,
    _ => Icons.auto_awesome_outlined,
  };
}

/// The notes' key facts, each with when it was said.
class KeyFactsList extends StatelessWidget {
  const KeyFactsList({
    super.key,
    required this.state,
    required this.session,
    required this.facts,
  });

  final AppState state;
  final SessionRecord session;
  final List<KeyFact> facts;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final f in facts)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 62,
                  child: Text(
                    f.seconds > 0
                        ? AiCapabilities.clock(f.seconds)
                              .replaceAll(RegExp(r'[\[\]]'), '')
                        : '',
                    style: VoxbarTypography.mono(
                      fontSize: VbFont.small,
                      color: c.inkMuted,
                    ),
                  ),
                ),
                Expanded(
                  child: SelectableText(
                    f.text,
                    style: TextStyle(fontSize: 14.5, height: 1.5, color: c.ink),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The brief prepared for this meeting, folded away once it has notes.
class PrepBriefCard extends StatefulWidget {
  const PrepBriefCard({
    super.key,
    required this.markdown,
    this.initiallyOpen = false,
  });

  final String markdown;
  final bool initiallyOpen;

  @override
  State<PrepBriefCard> createState() => _PrepBriefCardState();
}

class _PrepBriefCardState extends State<PrepBriefCard> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: c.oliveSoft.withAlpha(90),
        borderRadius: BorderRadius.circular(VbRadius.lg),
        border: Border.all(color: c.oliveBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(VbRadius.lg),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
              child: Row(
                children: [
                  Icon(Icons.assignment_outlined, size: 17, color: c.olive),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tx('Brief for this meeting'),
                      style: TextStyle(
                        fontSize: VbFont.body,
                        fontWeight: FontWeight.w600,
                        color: c.ink,
                      ),
                    ),
                  ),
                  Icon(
                    _open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: c.inkMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: VbMarkdownText(
                widget.markdown,
                fontSize: VbFont.bodyStrong,
              ),
            ),
        ],
      ),
    );
  }
}
