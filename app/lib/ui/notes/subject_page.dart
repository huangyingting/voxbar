import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../components/vb_native.dart';
import '../workspace/cloud_ai.dart';
import 'note_outputs.dart';

/// One subject (a customer, course, project, hiring role or research study,
/// or any folder): where things stand, what to make from all its meetings,
/// open items, people, the timeline and the next meeting.
class SubjectPage extends StatelessWidget {
  const SubjectPage({super.key, required this.state, required this.projectId});

  final AppState state;
  final String projectId;

  static Future<void> open(
    BuildContext context,
    AppState state,
    String projectId,
  ) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SubjectPage(state: state, projectId: projectId),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        state.meetings,
        state.subjects,
        state.tasks,
        state.automation,
        state.calendar,
        state.knowledge,
        state.docs,
      ]),
      builder: (context, _) {
        final folder = state.meetings.projectById(projectId);
        final c = context.vox;
        if (folder == null) {
          return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
        }
        final zh = state.isZh;
        final sessions = state.subjects.sessionsIn(folder.id).reversed.toList();
        final openItems = state.subjects.openItemsOf(folder.id);
        final upcoming = [
          for (final e in state.calendar.upcomingCalendarEvents)
            if (state.subjects.subjectForEvent(e)?.id == folder.id) e,
        ];
        final outputs = state.automation.workspaceSkillsFor(folder);
        final people = _people(folder, sessions);
        final docs = [
          for (final d in state.docs.activeNotes)
            if (d.projectId == folder.id) d,
        ];
        // Meetings and the documents made from them, newest first.
        final timeline = <(DateTime, String, String, String)>[
          for (final s in sessions)
            (s.createdAt, s.id, s.title, s.summary?.overview ?? ''),
          for (final d in docs)
            (d.createdAt, d.id, d.title, _firstLine(d.content)),
        ]..sort((a, b) => b.$1.compareTo(a.$1));
        return Scaffold(
          backgroundColor: c.canvas,
          appBar: AppBar(
            backgroundColor: c.canvas,
            elevation: 0,
            leading: IconButton(
              icon: Icon(VbNative.backIcon),
              tooltip: tx('Back'),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            title: Row(
              children: [
                Icon(subjectIcon(folder.kind), size: 20, color: c.olive),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    folder.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: VbFont.heading,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              VbIconButton(
                icon: Icons.tune_rounded,
                tooltip: tx('Kind, company and format'),
                onPressed: () => _editSubject(context, folder),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        [
                          SubjectKind.label(folder.kind, zh: zh),
                          txf('{0} meetings', [sessions.length]),
                          if (folder.organizationId != null)
                            ?state.knowledge.organizations
                                .where((o) => o.id == folder.organizationId)
                                .firstOrNull
                                ?.name,
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: VbFont.body,
                          color: c.inkMuted,
                        ),
                      ),
                      const SizedBox(height: 14),
                      _StateCard(state: state, folder: folder),
                      if (upcoming.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _NextMeetingCard(state: state, event: upcoming.first),
                      ],
                      if (outputs.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _Heading(tx('Make from all its meetings')),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final skill in outputs.take(6))
                              VbButton(
                                label: tx(skill.name),
                                icon: Icons.auto_awesome_outlined,
                                variant: VbButtonVariant.secondary,
                                size: VbButtonSize.sm,
                                tooltip: tx(skill.description),
                                onPressed: state.isBusy || sessions.isEmpty
                                    ? null
                                    : () => _runOutput(context, skill.id),
                              ),
                            VbButton(
                              label: tx('Ask about it'),
                              icon: Icons.forum_outlined,
                              variant: VbButtonVariant.ghost,
                              size: VbButtonSize.sm,
                              onPressed: sessions.isEmpty
                                  ? null
                                  : () => _ask(context, folder, sessions),
                            ),
                          ],
                        ),
                      ],
                      if (openItems.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _Heading(txf('Open items ({0})', [openItems.length])),
                        for (final item in openItems.take(12))
                          _OpenItemRow(state: state, item: item),
                      ],
                      if (people.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _Heading(tx('People')),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final p in people)
                              VbChip(
                                label: p,
                                icon: Icons.person_outline_rounded,
                                compact: true,
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 18),
                      _Heading(tx('Timeline')),
                      if (timeline.isEmpty)
                        Text(
                          tx(
                            'No meetings here yet. Meetings added to this folder appear here.',
                          ),
                          style: TextStyle(
                            fontSize: VbFont.body,
                            color: c.inkMuted,
                          ),
                        ),
                      for (final (date, id, title, detail) in timeline)
                        _TimelineRow(
                          date: date,
                          title: title,
                          detail: detail,
                          document: docs.any((d) => d.id == id),
                          onTap: () {
                            state.shell.openNote(id);
                            Navigator.of(context).maybePop();
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _firstLine(String markdown) => markdown
      .split('\n')
      .map((l) => l.replaceFirst(RegExp(r'^[#>*\-\s]+'), '').trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');

  List<String> _people(Project folder, List<SessionRecord> sessions) {
    final names = <String>{};
    if (folder.organizationId != null) {
      final org = state.knowledge.organizations
          .where((o) => o.id == folder.organizationId)
          .firstOrNull;
      for (final c in state.knowledge.contacts) {
        if (org != null &&
            c.company.trim().toLowerCase() == org.name.trim().toLowerCase()) {
          names.add(c.name);
        }
      }
    }
    final me = state.settings.userName.trim().toLowerCase();
    for (final s in sessions.take(20)) {
      for (final sp in s.speakers) {
        final n = sp.name.trim();
        if (n.isEmpty || n.toLowerCase() == me || sp.id == 'sp_you') continue;
        if (RegExp(r'^(Speaker \d+|Others|Guest|You|说话人 ?\d+)$').hasMatch(n)) {
          continue;
        }
        names.add(n);
      }
    }
    return names.take(16).toList();
  }

  Future<void> _runOutput(BuildContext context, String skillId) async {
    if (!await CloudAi.ensureAi(context, state)) return;
    final doc = await state.automation.runWorkspaceSkill(
      skillId,
      projectId: projectId,
    );
    if (doc != null && context.mounted) {
      state.shell.openNote(doc.id);
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _ask(
    BuildContext context,
    Project folder,
    List<SessionRecord> sessions,
  ) async {
    await state.chat.createChatThread(
      title: txf('About {0}', [folder.name]),
      attachedSessionIds: [for (final s in sessions.take(40)) s.id],
      includeAllKnowledge: false,
    );
    state.shell.goTo(AppDestination.ask);
    if (context.mounted) Navigator.of(context).maybePop();
  }

  Future<void> _editSubject(BuildContext context, Project folder) async {
    final zh = state.isZh;
    final kind = await VbPickerModal.show<String>(
      context,
      title: tx('What is this folder about?'),
      selectedValue: folder.kind,
      options: [
        for (final k in SubjectKind.all)
          VbSelectOption<String>(
            value: k,
            label: SubjectKind.label(k, zh: zh),
            icon: subjectIcon(k),
          ),
      ],
    );
    if (kind == null || !context.mounted) return;
    var updated = folder.copyWith(kind: kind);
    if (kind == SubjectKind.customer) {
      final orgs = state.knowledge.organizations;
      final orgId = await VbPickerModal.show<String>(
        context,
        title: tx('Which company?'),
        selectedValue: folder.organizationId ?? '',
        options: [
          VbSelectOption<String>(
            value: '__new__',
            label: txf('New company "{0}"', [folder.name]),
            icon: Icons.add_business_outlined,
          ),
          for (final o in orgs)
            VbSelectOption<String>(
              value: o.id,
              label: o.name,
              subtitle: o.website,
              icon: Icons.business_outlined,
            ),
        ],
      );
      if (!context.mounted) return;
      if (orgId == '__new__') {
        final org = await state.knowledge.createOrganization(name: folder.name);
        updated = updated.copyWith(organizationId: org.id);
      } else if (orgId != null && orgId.isNotEmpty) {
        updated = updated.copyWith(organizationId: orgId);
      }
    }
    if (!context.mounted) return;
    final format = await VbPickerModal.show<String>(
      context,
      title: tx('Notes format for this folder'),
      selectedValue: updated.pinnedFormatId,
      options: [
        for (final f in [
          AppCatalogs.adaptiveFormat,
          ...state.meetings.sessionTemplates,
        ])
          VbSelectOption<String>(
            value: f.id,
            label: tx(f.name),
            subtitle: tx(f.description),
            icon: Icons.auto_awesome_mosaic_outlined,
          ),
      ],
    );
    if (format != null) updated = updated.copyWith(pinnedFormatId: format);
    await state.meetings.saveProject(updated);
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: VbFont.caption,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.7,
        color: context.vox.inkMuted,
      ),
    ),
  );
}

class _StateCard extends StatelessWidget {
  const _StateCard({required this.state, required this.folder});
  final AppState state;
  final Project folder;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final refreshing = state.subjects.isRefreshing(folder.id);
    final updated = folder.stateUpdatedAt;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(VbRadius.xl),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tx('Where things stand'),
                  style: TextStyle(
                    fontSize: VbFont.reading,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
              ),
              if (updated != null)
                Text(
                  DateFormat('MMM d, HH:mm').format(updated),
                  style: TextStyle(fontSize: VbFont.caption, color: c.inkMuted),
                ),
              VbIconButton(
                icon: Icons.refresh_rounded,
                tooltip: tx('Update from its meetings'),
                onPressed: refreshing
                    ? null
                    : () async {
                        if (!await CloudAi.ensureAi(context, state)) return;
                        final ok = await state.subjects.refreshState(folder.id);
                        if (!ok && context.mounted) {
                          VbToast.show(
                            context,
                            tx(
                              'Could not update: no meeting notes here yet, or no AI.',
                            ),
                            tone: VbTone.warning,
                          );
                        }
                      },
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (refreshing)
            const LinearProgressIndicator(minHeight: 2)
          else if (folder.state.isEmpty)
            Text(
              folder.isSubject
                  ? tx(
                      'A short picture of where things stand appears here after its meetings have notes.',
                    )
                  : tx(
                      'Choose what this folder is about (a customer, course, project…) to keep track of where things stand.',
                    ),
              style: TextStyle(
                fontSize: VbFont.body,
                color: c.inkMuted,
                height: 1.5,
              ),
            )
          else ...[
            SelectableText(
              folder.state,
              style: TextStyle(fontSize: 14.5, height: 1.6, color: c.ink),
            ),
            if (folder.stateHighlights.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final h in folder.stateHighlights)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 7, right: 8),
                        child: Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: c.olive,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          h,
                          style: TextStyle(
                            fontSize: VbFont.bodyStrong,
                            height: 1.5,
                            color: c.inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

class _NextMeetingCard extends StatelessWidget {
  const _NextMeetingCard({required this.state, required this.event});
  final AppState state;
  final CalendarEventRecord event;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final brief = state.calendar.prepBriefForEvent(event.id);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
      decoration: BoxDecoration(
        color: c.oliveSoft.withAlpha(110),
        borderRadius: BorderRadius.circular(VbRadius.xl),
        border: Border.all(color: c.oliveBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.event_outlined, size: 18, color: c.olive),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${tx('Next meeting')}: ${event.title} · '
                  '${DateFormat('EEE MMM d, HH:mm').format(event.startsAt)}',
                  style: TextStyle(
                    fontSize: VbFont.bodyStrong,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
              ),
              VbButton(
                label: brief == null ? tx('Prepare') : tx('Update brief'),
                icon: Icons.auto_awesome_outlined,
                variant: VbButtonVariant.secondary,
                size: VbButtonSize.xs,
                onPressed: () async {
                  await state.calendar.generateMeetingPrepForEvent(event);
                },
              ),
            ],
          ),
          if (brief != null) ...[
            const SizedBox(height: 8),
            VbMarkdownText(brief.summaryMarkdown, fontSize: VbFont.bodyStrong),
          ],
        ],
      ),
    );
  }
}

class _OpenItemRow extends StatelessWidget {
  const _OpenItemRow({required this.state, required this.item});
  final AppState state;
  final ActionItem item;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final question = item.kind == ActionItemKind.question;
    return InkWell(
      onTap: question ? null : () => state.tasks.toggleActionItemDone(item),
      borderRadius: BorderRadius.circular(VbRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              question
                  ? Icons.help_outline_rounded
                  : Icons.check_box_outline_blank_rounded,
              size: 18,
              color: c.inkMuted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                [
                  item.title,
                  if (item.owner.trim().isNotEmpty) item.owner,
                  if (item.dueDate != null)
                    DateFormat('MMM d').format(item.dueDate!),
                ].join(' · '),
                style: TextStyle(
                  fontSize: VbFont.reading,
                  height: 1.45,
                  color: c.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.date,
    required this.title,
    required this.detail,
    required this.document,
    required this.onTap,
  });
  final DateTime date;
  final String title;
  final String detail;
  final bool document;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(VbRadius.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 74,
              child: Text(
                DateFormat('MMM d').format(date),
                style: VoxbarTypography.mono(
                  fontSize: VbFont.small,
                  color: c.inkMuted,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 1, right: 8),
              child: Icon(
                document
                    ? Icons.description_outlined
                    : Icons.graphic_eq_rounded,
                size: 16,
                color: c.inkMuted,
              ),
            ),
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
                  if (detail.isNotEmpty)
                    Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: VbFont.body,
                        height: 1.45,
                        color: c.inkSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
