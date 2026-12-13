import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

class CalendarScreen extends StatelessWidget {
  const CalendarScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final fmt = DateFormat('EEE, MMM d · HH:mm');

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1020),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          children: [
            VbPageHeader(
              // The page already pads the header.
              padding: const EdgeInsets.only(bottom: 12),
              title: strings.calendarTitle,
              subtitle: tx(
                'Track recurring series, import/export ICS calendars, and launch prepped sessions in one click.',
              ),
              icon: Icons.calendar_today_outlined,
              actions: [
                VbButton(
                  label: tx('Import ICS'),
                  icon: Icons.file_upload_outlined,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: () => _showImportIcsDialog(context),
                ),
                VbButton(
                  label: tx('Export ICS'),
                  icon: Icons.file_download_outlined,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: () async {
                    final ics = state.calendar.exportCalendarIcs();
                    await Clipboard.setData(ClipboardData(text: ics));
                    if (context.mounted) {
                      VbToast.show(
                        context,
                        tx('Copied iCalendar (.ics) to clipboard.'),
                      );
                    }
                  },
                ),
                VbButton(
                  label: tx('New Event'),
                  icon: Icons.add_rounded,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
                  onPressed: () => _showAddEventDialog(context),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Live Calendar Accounts
            VbCard(
              title:
                  '${tx('Live Calendar Sync')} (${state.calendar.calendarAccounts.length})',
              subtitle: tx(
                'Connect Google Calendar, Microsoft Outlook/Graph, CalDAV, or a live ICS subscription URL. Blocked automatically when Private AI Mode is enabled.',
              ),
              leadingIcon: Icons.sync_rounded,
              trailing: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  VbButton(
                    label: tx('Run Auto-Prep'),
                    icon: Icons.auto_awesome_outlined,
                    variant: VbButtonVariant.outline,
                    size: VbButtonSize.sm,
                    onPressed: state.isBusy
                        ? null
                        : () async {
                            final created = await state.calendar
                                .runDueAutoMeetingPreps();
                            if (context.mounted) {
                              VbToast.show(
                                context,
                                created.isEmpty
                                    ? tx(
                                        'No upcoming meetings within 15m need a new prep brief.',
                                      )
                                    : txf(
                                        'Generated {0} pre-meeting prep brief(s).',
                                        [created.length],
                                      ),
                              );
                            }
                          },
                  ),
                  VbButton(
                    label: tx('Connect Calendar'),
                    icon: Icons.add_link_rounded,
                    variant: VbButtonVariant.accent,
                    size: VbButtonSize.sm,
                    onPressed: () => _showAddCalendarAccountDialog(context),
                  ),
                ],
              ),
              child: state.calendar.calendarAccounts.isEmpty
                  ? const SizedBox.shrink()
                  : Column(
                      children: state.calendar.calendarAccounts.map((acc) {
                        final syncText = acc.lastSyncStatus.isNotEmpty
                            ? '${tx(acc.lastSyncStatus)}${acc.serverUrl.isNotEmpty ? ' · ${acc.serverUrl}' : ''}'
                            : (acc.lastSyncedAt != null
                                  ? '${tx('Last synced')} ${DateFormat('MMM d HH:mm').format(acc.lastSyncedAt!)} · ${acc.serverUrl}'
                                  : acc.serverUrl);
                        return Container(
                          margin: const EdgeInsets.only(top: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: c.elevated,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: c.border),
                          ),
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 460,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.calendar_month_outlined,
                                      size: 18,
                                      color: c.accent,
                                    ),
                                    const SizedBox(width: 10),
                                    Flexible(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${acc.displayName} (${acc.provider.label})',
                                            style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              color: c.ink,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          if (syncText.isNotEmpty)
                                            Text(
                                              syncText,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(color: c.inkMuted),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Wrap(
                                spacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  VbButton(
                                    label: tx('Sync'),
                                    icon: Icons.refresh_rounded,
                                    variant: VbButtonVariant.outline,
                                    size: VbButtonSize.xs,
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            try {
                                              await state.calendar
                                                  .syncCalendarAccount(acc);
                                            } catch (e) {
                                              if (context.mounted) {
                                                VbToast.show(
                                                  context,
                                                  '${tx('Calendar sync failed:')} $e',
                                                  tone: VbTone.danger,
                                                );
                                              }
                                            }
                                          },
                                  ),
                                  VbIconButton(
                                    tooltip: tx('Remove Account'),
                                    icon: Icons.delete_outline,
                                    size: 30,
                                    iconSize: 16,
                                    onPressed: state.isBusy
                                        ? null
                                        : () => state.calendar
                                              .deleteCalendarAccount(acc.id),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
            ),
            const SizedBox(height: 20),

            if (state.calendar.calendarSeries.isNotEmpty) ...[
              Text(
                tx('Recurring Series'),
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700, color: c.ink),
              ),
              const SizedBox(height: 10),
              VbResponsiveGrid(
                minItemWidth: 260,
                children: state.calendar.calendarSeries.map((ser) {
                  return VbCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.repeat_rounded,
                              size: 16,
                              color: c.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                ser.name,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          txf('{0} · Template: {1}', [
                            tx(ser.cadence),
                            tx(
                              state.meetings
                                  .templateById(ser.defaultTemplateId)
                                  .name,
                            ),
                          ]),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: c.inkSecondary),
                        ),
                        if (ser.participantIds.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            ser.participantIds.join(', '),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: c.inkMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 22),
            ],

            Text(
              '${tx('Scheduled Events')} (${state.calendar.calendarEvents.length})',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700, color: c.ink),
            ),
            const SizedBox(height: 10),
            if (state.calendar.calendarEvents.isEmpty)
              VbEmptyState(
                icon: Icons.event_available_outlined,
                title: tx('No events yet'),
                subtitle: tx('Add an event or paste an .ics calendar feed.'),
              )
            else
              ...state.calendar.calendarEvents.map(
                (ev) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _eventCard(context, ev, fmt),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Compact event row: date tile, details, one primary action ("Record
  /// now") and a ⋯ menu for preparation, snoozing, status and deletion.
  Widget _eventCard(
    BuildContext context,
    CalendarEventRecord ev,
    DateFormat fmt,
  ) {
    final c = context.vox;
    final theme = Theme.of(context);
    final brief = state.calendar.prepBriefForEvent(ev.id);
    final snoozed =
        ev.snoozedUntil != null && ev.snoozedUntil!.isAfter(DateTime.now());
    final status = ev.occurrenceStatus;
    final dimmed = status == 'cancelled' || status == 'skipped';
    final canCarryOver = state.meetings.activeSessions.length >= 2;

    Future<void> openBrief() async {
      final b = brief ?? await state.calendar.generateMeetingPrepForEvent(ev);
      if (context.mounted) _showPrepBriefDialog(context, ev, b);
    }

    void carryOver() {
      final fromId = ev.linkedSessionId ?? state.meetings.activeSessions[1].id;
      final toId = state.meetings.activeSessions.first.id;
      if (fromId == toId) {
        VbToast.show(
          context,
          tx('Event is already linked to the latest session.'),
        );
        return;
      }
      state.tasks.carryOverPendingTasks(
        fromSessionId: fromId,
        toSessionId: toId,
      );
    }

    final menu = VbMenuButton<String>(
      outlined: true,
      onSelected: (action) {
        if (state.isBusy && action != 'snooze15' && action != 'snooze60') {
          return;
        }
        switch (action) {
          case 'prep':
            state.calendar.startSessionFromCalendarEvent(
              ev.id,
              startImmediately: false,
            );
          case 'brief':
            openBrief();
          case 'snooze15':
            state.calendar.snoozeCalendarEvent(
              ev.id,
              const Duration(minutes: 15),
            );
          case 'snooze60':
            state.calendar.snoozeCalendarEvent(ev.id, const Duration(hours: 1));
          case 'unsnooze':
            state.calendar.clearCalendarEventSnooze(ev.id);
          case 'carry':
            carryOver();
          case 'scheduled':
          case 'skipped':
          case 'cancelled':
            state.calendar.updateCalendarOccurrenceStatus(
              eventId: ev.id,
              status: action,
            );
          case 'delete':
            state.calendar.deleteCalendarEvent(ev.id);
        }
      },
      items: [
        VbMenuItem(
          value: 'prep',
          label: tx('Prep Session'),
          icon: Icons.assignment_outlined,
          subtitle: tx('Create the note now, record later'),
        ),
        VbMenuItem(
          value: 'brief',
          label: brief != null ? tx('View Prep Brief') : tx('Prep Brief'),
          icon: Icons.auto_awesome_outlined,
        ),
        if (canCarryOver)
          VbMenuItem(
            value: 'carry',
            label: tx('Carry Over Pending Tasks'),
            icon: Icons.forward_to_inbox_outlined,
          ),
        VbMenuItem(
          value: 'snooze15',
          label: tx('Snooze 15m'),
          icon: Icons.snooze_rounded,
          dividerBefore: true,
        ),
        VbMenuItem(
          value: 'snooze60',
          label: tx('Snooze 1h'),
          icon: Icons.snooze_rounded,
        ),
        if (snoozed)
          VbMenuItem(
            value: 'unsnooze',
            label: tx('Clear snooze'),
            icon: Icons.alarm_on_rounded,
          ),
        if (status != 'scheduled')
          VbMenuItem(
            value: 'scheduled',
            label: tx('Mark as scheduled'),
            icon: Icons.event_available_outlined,
            dividerBefore: true,
          ),
        if (status != 'skipped')
          VbMenuItem(
            value: 'skipped',
            label: tx('Skip this occurrence'),
            icon: Icons.redo_rounded,
            dividerBefore: status == 'scheduled',
          ),
        if (status != 'cancelled')
          VbMenuItem(
            value: 'cancelled',
            label: tx('Mark as cancelled'),
            icon: Icons.event_busy_outlined,
          ),
        VbMenuItem(
          value: 'delete',
          label: tx('Delete Event'),
          icon: Icons.delete_outline,
          destructive: true,
          dividerBefore: true,
        ),
      ],
    );

    final dateTile = Container(
      width: 52,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: dimmed ? c.elevated : c.oliveSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: dimmed ? c.border : c.oliveBorder),
      ),
      child: Column(
        children: [
          Text(
            UiText.isChinese
                ? '${ev.startsAt.month}月'
                : DateFormat.MMM().format(ev.startsAt),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: dimmed ? c.inkMuted : c.olive,
            ),
          ),
          Text(
            '${ev.startsAt.day}',
            style: TextStyle(
              fontSize: 20,
              height: 1.1,
              fontWeight: FontWeight.w700,
              color: dimmed ? c.inkMuted : c.ink,
            ),
          ),
          Text(
            DateFormat.Hm().format(ev.startsAt),
            style: TextStyle(fontSize: 11, color: c.inkSecondary),
          ),
        ],
      ),
    );

    final meta = [
      txf('{0} min', [ev.durationMinutes]),
      if (ev.location.isNotEmpty) ev.location,
      if (ev.attendees.isNotEmpty) ev.attendees.join(', '),
    ].join(' · ');

    final badges = <Widget>[
      if (status == 'cancelled')
        VbStatusBadge(
          label: tx('Cancelled'),
          tone: VbTone.danger,
          icon: Icons.event_busy_outlined,
          compact: true,
        ),
      if (status == 'skipped')
        VbStatusBadge(
          label: tx('Skipped'),
          tone: VbTone.neutral,
          icon: Icons.redo_rounded,
          compact: true,
        ),
      if (snoozed)
        VbStatusBadge(
          label:
              '${tx('Snoozed until')} ${DateFormat('HH:mm').format(ev.snoozedUntil!)}',
          tone: VbTone.warning,
          icon: Icons.snooze_rounded,
          compact: true,
        ),
      if (brief != null)
        VbStatusBadge(
          label: tx('Prep ready'),
          tone: VbTone.success,
          icon: Icons.auto_awesome_rounded,
          compact: true,
        ),
      if (ev.linkedSessionId != null)
        VbStatusBadge(
          label: tx('Note linked'),
          tone: VbTone.info,
          icon: Icons.link_rounded,
          compact: true,
        ),
    ];

    return VbCard(
      padding: const EdgeInsets.all(12),
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 460;
          final VoidCallback? onRecord = state.isBusy || dimmed
              ? null
              : () => state.calendar.startSessionFromCalendarEvent(
                  ev.id,
                  startImmediately: true,
                );
          final Widget record = narrow
              ? VbIconButton(
                  icon: Icons.mic_rounded,
                  tooltip: tx('Record Now'),
                  size: 34,
                  iconSize: 18,
                  outlined: true,
                  onPressed: onRecord,
                )
              : VbButton(
                  label: tx('Record Now'),
                  icon: Icons.mic_rounded,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.sm,
                  onPressed: onRecord,
                );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              dateTile,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ev.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: dimmed ? c.inkMuted : c.ink,
                        decoration: status == 'cancelled'
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.inkSecondary,
                      ),
                    ),
                    if (badges.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(spacing: 6, runSpacing: 6, children: badges),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              record,
              const SizedBox(width: 6),
              menu,
            ],
          );
        },
      ),
    );
  }

  Future<void> _showAddEventDialog(BuildContext context) async {
    final titleCtrl = TextEditingController();
    final locCtrl = TextEditingController(text: tx('Local / Zoom'));
    final attCtrl = TextEditingController(text: 'Maya Chen, Daniel Brooks');
    final notesCtrl = TextEditingController();

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => VbModalFrame(
          title: tx('New Calendar Event'),
          subtitle: tx('Schedule a meeting and prepare a VoxBar session.'),
          icon: Icons.event_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VbInput(
                controller: titleCtrl,
                label: tx('Meeting title'),
                hint: tx('e.g. Q2 Roadmap Sync'),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              VbInput(controller: locCtrl, label: tx('Location / Link')),
              const SizedBox(height: 12),
              VbInput(
                controller: attCtrl,
                label: tx('Attendees (comma-separated)'),
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: notesCtrl,
                label: tx('Prep notes'),
                minLines: 2,
                maxLines: 4,
              ),
            ],
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: tx('Cancel'),
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.pop(ctx),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: tx('Save'),
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  if (titleCtrl.text.trim().isEmpty) return;
                  final start = DateTime.now().add(const Duration(hours: 1));
                  await state.calendar.addCalendarEvent(
                    title: titleCtrl.text.trim(),
                    startsAt: start,
                    endsAt: start.add(const Duration(minutes: 45)),
                    location: locCtrl.text.trim(),
                    attendees: attCtrl.text
                        .split(',')
                        .map((s) => s.trim())
                        .where((s) => s.isNotEmpty)
                        .toList(),
                    notes: notesCtrl.text.trim(),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      titleCtrl.dispose();
      locCtrl.dispose();
      attCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  Future<void> _showImportIcsDialog(BuildContext context) async {
    final ctrl = TextEditingController(
      text: 'BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:Architecture Review\nDTSTART:20260601T150000Z\nDTEND:20260601T154500Z\nLOCATION:Meet\nEND:VEVENT\nEND:VCALENDAR',
    );
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => VbModalFrame(
          title: tx('Import iCalendar (.ics)'),
          subtitle: tx(
            'Paste VCALENDAR / VEVENT content to add events locally.',
          ),
          icon: Icons.file_upload_outlined,
          body: VbInput(
            controller: ctrl,
            minLines: 6,
            maxLines: 10,
            hint: tx('Paste VCALENDAR / VEVENT content...'),
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: tx('Cancel'),
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.pop(ctx),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: tx('Import'),
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  final text = ctrl.text.trim();
                  if (text.isEmpty) return;
                  await state.calendar.importIcsContent(text);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _showAddCalendarAccountDialog(BuildContext context) async {
    var provider = CalendarSyncProvider.icsUrl;
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final tokenCtrl = TextEditingController();
    final userCtrl = TextEditingController();

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => VbModalFrame(
            title: tx('Connect Live Calendar Account'),
            subtitle: tx(
              'Sync upcoming meetings from Google, Outlook, CalDAV, or ICS.',
            ),
            icon: Icons.add_link_rounded,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VbSelect<CalendarSyncProvider>(
                  label: tx('Provider'),
                  value: provider,
                  title: tx('Calendar Provider'),
                  options: CalendarSyncProvider.values
                      .map((p) => VbSelectOption(value: p, label: tx(p.label)))
                      .toList(),
                  onChanged: (v) => setDialogState(() => provider = v),
                ),
                const SizedBox(height: 12),
                VbInput(
                  controller: nameCtrl,
                  label: tx('Display Name'),
                  hint: tx('Work Calendar'),
                ),
                const SizedBox(height: 12),
                VbInput(
                  controller: urlCtrl,
                  label: tx('Endpoint / Feed URL'),
                  hint: provider == CalendarSyncProvider.google
                      ? 'https://www.googleapis.com/calendar/v3/calendars/primary/events'
                      : provider == CalendarSyncProvider.outlook
                      ? 'https://graph.microsoft.com/v1.0/me/calendarView'
                      : 'https://calendar.example.com/feed.ics',
                ),
                const SizedBox(height: 12),
                if (provider == CalendarSyncProvider.caldav) ...[
                  VbInput(
                    controller: userCtrl,
                    label: tx('Username (optional)'),
                  ),
                  const SizedBox(height: 12),
                ],
                VbInput(
                  controller: tokenCtrl,
                  obscureText: true,
                  label: provider == CalendarSyncProvider.caldav
                      ? tx('Password / App Password')
                      : tx('OAuth Bearer Token (optional for public ICS)'),
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: tx('Cancel'),
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: tx('Save Account'),
                  variant: VbButtonVariant.primary,
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty ||
                        urlCtrl.text.trim().isEmpty) {
                      return;
                    }
                    final account = CalendarAccountRecord(
                      id: 'cal_acc_${DateTime.now().millisecondsSinceEpoch}',
                      provider: provider,
                      displayName: nameCtrl.text.trim(),
                      serverUrl: urlCtrl.text.trim(),
                      accessToken: tokenCtrl.text.trim(),
                      username: userCtrl.text.trim(),
                      createdAt: DateTime.now(),
                    );
                    await state.calendar.saveCalendarAccount(account);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
      urlCtrl.dispose();
      tokenCtrl.dispose();
      userCtrl.dispose();
    }
  }

  void _showPrepBriefDialog(
    BuildContext context,
    CalendarEventRecord event,
    MeetingPrepRecord brief,
  ) {
    VbModal.show<void>(
      context,
      maxWidth: 620,
      builder: (ctx) => VbModalFrame(
        title: '${tx('Pre-Meeting Prep:')} ${event.title}',
        icon: Icons.auto_awesome_rounded,
        body: SelectableText(
          brief.summaryMarkdown,
          style: const TextStyle(height: 1.5, fontSize: 14),
        ),
        footer: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: [
            VbButton(
              label: tx('Copy Markdown'),
              icon: Icons.copy_outlined,
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: brief.summaryMarkdown),
                );
                if (ctx.mounted) {
                  VbToast.show(context, tx('Copied prep brief markdown.'));
                }
              },
            ),
            VbButton(
              label: tx('Regenerate'),
              icon: Icons.refresh_rounded,
              variant: VbButtonVariant.outline,
              size: VbButtonSize.sm,
              onPressed: () async {
                Navigator.pop(ctx);
                final refreshed = await state.calendar
                    .generateMeetingPrepForEvent(event);
                if (context.mounted) {
                  _showPrepBriefDialog(context, event, refreshed);
                }
              },
            ),
            VbButton(
              label: tx('Close'),
              variant: VbButtonVariant.primary,
              size: VbButtonSize.sm,
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
  }
}
