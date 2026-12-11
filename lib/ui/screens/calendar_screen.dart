import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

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
              title: strings.calendarTitle,
              subtitle:
                  'Track recurring series, import/export ICS calendars, and launch prepped sessions in one click.',
              icon: Icons.calendar_today_outlined,
              actions: [
                VbButton(
                  label: 'Import ICS',
                  icon: Icons.file_upload_outlined,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: () => _showImportIcsDialog(context),
                ),
                VbButton(
                  label: 'Export ICS',
                  icon: Icons.file_download_outlined,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: () async {
                    final ics = state.exportCalendarIcs();
                    await Clipboard.setData(ClipboardData(text: ics));
                    if (context.mounted) {
                      VbToast.show(
                        context,
                        'Copied iCalendar (.ics) to clipboard.',
                      );
                    }
                  },
                ),
                VbButton(
                  label: 'New Event',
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
              title: 'Live Calendar Sync (${state.calendarAccounts.length})',
              subtitle:
                  'Connect Google Calendar, Microsoft Outlook/Graph, CalDAV, or a live ICS subscription URL. Blocked automatically when Private AI Mode is enabled.',
              leadingIcon: Icons.sync_rounded,
              trailing: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  VbButton(
                    label: 'Run Auto-Prep',
                    icon: Icons.auto_awesome_outlined,
                    variant: VbButtonVariant.outline,
                    size: VbButtonSize.sm,
                    onPressed: state.isBusy
                        ? null
                        : () async {
                            final created =
                                await state.runDueAutoMeetingPreps();
                            if (context.mounted) {
                              VbToast.show(
                                context,
                                created.isEmpty
                                    ? 'No upcoming meetings within 15m need a new prep brief.'
                                    : 'Generated ${created.length} pre-meeting prep brief(s).',
                              );
                            }
                          },
                  ),
                  VbButton(
                    label: 'Connect Calendar',
                    icon: Icons.add_link_rounded,
                    variant: VbButtonVariant.accent,
                    size: VbButtonSize.sm,
                    onPressed: () => _showAddCalendarAccountDialog(context),
                  ),
                ],
              ),
              child: state.calendarAccounts.isEmpty
                  ? const SizedBox.shrink()
                  : Column(
                      children: state.calendarAccounts.map((acc) {
                        final syncText = acc.lastSyncStatus.isNotEmpty
                            ? '${acc.lastSyncStatus}${acc.serverUrl.isNotEmpty ? ' · ${acc.serverUrl}' : ''}'
                            : (acc.lastSyncedAt != null
                                ? 'Last synced ${DateFormat('MMM d HH:mm').format(acc.lastSyncedAt!)} · ${acc.serverUrl}'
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
                                constraints:
                                    const BoxConstraints(maxWidth: 460),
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
                                    label: 'Sync',
                                    icon: Icons.refresh_rounded,
                                    variant: VbButtonVariant.outline,
                                    size: VbButtonSize.xs,
                                    onPressed: state.isBusy
                                        ? null
                                        : () async {
                                            try {
                                              await state
                                                  .syncCalendarAccount(acc);
                                            } catch (e) {
                                              if (context.mounted) {
                                                VbToast.show(
                                                  context,
                                                  'Calendar sync failed: $e',
                                                  tone: VbTone.danger,
                                                );
                                              }
                                            }
                                          },
                                  ),
                                  VbIconButton(
                                    tooltip: 'Remove Account',
                                    icon: Icons.delete_outline,
                                    size: 30,
                                    iconSize: 16,
                                    onPressed: state.isBusy
                                        ? null
                                        : () =>
                                            state.deleteCalendarAccount(acc.id),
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

            if (state.calendarSeries.isNotEmpty) ...[
              Text(
                'Recurring Series',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
              ),
              const SizedBox(height: 10),
              VbResponsiveGrid(
                minItemWidth: 260,
                children: state.calendarSeries.map((ser) {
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
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${ser.cadence} · Template: ${state.templateById(ser.defaultTemplateId).name}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: c.inkSecondary),
                        ),
                        if (ser.defaultAttendees.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            ser.defaultAttendees.join(', '),
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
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
              'Scheduled Events (${state.calendarEvents.length})',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
            ),
            const SizedBox(height: 10),
            if (state.calendarEvents.isEmpty)
              const VbEmptyState(
                icon: Icons.event_available_outlined,
                title: 'No events yet',
                subtitle: 'Add an event or paste an .ics calendar feed.',
              )
            else
              ...state.calendarEvents.map(
                (ev) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: VbCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.start,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 480),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ev.title,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: c.ink,
                                        ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${fmt.format(ev.startsAt)} (${ev.durationMinutes}m)${ev.location.isNotEmpty ? " · ${ev.location}" : ""}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: c.inkSecondary),
                                  ),
                                  if (ev.attendees.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      'Attendees: ${ev.attendees.join(", ")}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: c.inkMuted),
                                    ),
                                  ],
                                  if (ev.snoozedUntil != null &&
                                      ev.snoozedUntil!
                                          .isAfter(DateTime.now())) ...[
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 8,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        VbStatusBadge(
                                          label:
                                              'Snoozed until ${DateFormat('HH:mm').format(ev.snoozedUntil!)}',
                                          tone: VbTone.warning,
                                          icon: Icons.snooze_rounded,
                                          compact: true,
                                        ),
                                        VbButton(
                                          label: 'Clear',
                                          variant: VbButtonVariant.ghost,
                                          size: VbButtonSize.xs,
                                          onPressed: () => state
                                              .clearCalendarEventSnooze(ev.id),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: ['scheduled', 'completed', 'cancelled']
                                  .map(
                                    (status) => VbChip(
                                      label: status,
                                      selected: ev.occurrenceStatus == status,
                                      onTap: () => state
                                          .updateCalendarOccurrenceStatus(
                                        eventId: ev.id,
                                        status: status,
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            VbButton(
                              label: 'Record Now',
                              icon: Icons.mic_rounded,
                              variant: VbButtonVariant.primary,
                              size: VbButtonSize.sm,
                              onPressed: state.isBusy
                                  ? null
                                  : () => state.startSessionFromCalendarEvent(
                                        ev.id,
                                        startImmediately: true,
                                      ),
                            ),
                            VbButton(
                              label: 'Prep Session',
                              icon: Icons.assignment_outlined,
                              variant: VbButtonVariant.outline,
                              size: VbButtonSize.sm,
                              onPressed: state.isBusy
                                  ? null
                                  : () => state.startSessionFromCalendarEvent(
                                        ev.id,
                                        startImmediately: false,
                                      ),
                            ),
                            VbButton(
                              label: state.prepBriefForEvent(ev.id) != null
                                  ? 'View Prep Brief'
                                  : 'Prep Brief',
                              icon: state.prepBriefForEvent(ev.id) != null
                                  ? Icons.auto_awesome_rounded
                                  : Icons.auto_awesome_outlined,
                              variant: VbButtonVariant.outline,
                              size: VbButtonSize.sm,
                              onPressed: state.isBusy
                                  ? null
                                  : () async {
                                      final existing =
                                          state.prepBriefForEvent(ev.id);
                                      final brief = existing ??
                                          await state
                                              .generateMeetingPrepForEvent(ev);
                                      if (context.mounted) {
                                        _showPrepBriefDialog(
                                            context, ev, brief);
                                      }
                                    },
                            ),
                            VbButton(
                              label: 'Snooze 15m',
                              icon: Icons.snooze_rounded,
                              variant: VbButtonVariant.ghost,
                              size: VbButtonSize.sm,
                              onPressed: () => state.snoozeCalendarEvent(
                                ev.id,
                                const Duration(minutes: 15),
                              ),
                            ),
                            VbButton(
                              label: '1h',
                              variant: VbButtonVariant.ghost,
                              size: VbButtonSize.sm,
                              onPressed: () => state.snoozeCalendarEvent(
                                ev.id,
                                const Duration(hours: 1),
                              ),
                            ),
                            if (state.activeSessions.length >= 2)
                              VbButton(
                                label: 'Carry Over',
                                icon: Icons.forward_to_inbox_outlined,
                                variant: VbButtonVariant.ghost,
                                size: VbButtonSize.sm,
                                onPressed: state.isBusy
                                    ? null
                                    : () {
                                        final fromId = ev.linkedSessionId ??
                                            state.activeSessions[1].id;
                                        final toId =
                                            state.activeSessions.first.id;
                                        if (fromId == toId) {
                                          VbToast.show(
                                            context,
                                            'Event is already linked to the latest session.',
                                          );
                                          return;
                                        }
                                        state.carryOverPendingTasks(
                                          fromSessionId: fromId,
                                          toSessionId: toId,
                                        );
                                      },
                              ),
                            VbIconButton(
                              tooltip: 'Delete Event',
                              icon: Icons.delete_outline,
                              size: 32,
                              iconSize: 17,
                              onPressed: state.isBusy
                                  ? null
                                  : () => state.deleteCalendarEvent(ev.id),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddEventDialog(BuildContext context) async {
    final titleCtrl = TextEditingController();
    final locCtrl = TextEditingController(text: 'Local / Zoom');
    final attCtrl = TextEditingController(text: 'Maya Chen, Daniel Brooks');
    final notesCtrl = TextEditingController();

    try {
      await VbModal.show<void>(
        context,
        maxWidth: 460,
        builder: (ctx) => VbModalFrame(
          title: 'New Calendar Event',
          subtitle: 'Schedule a meeting and prepare a VoxBar session.',
          icon: Icons.event_outlined,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VbInput(
                controller: titleCtrl,
                label: 'Meeting title',
                hint: 'e.g. Q2 Roadmap Sync',
                autofocus: true,
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: locCtrl,
                label: 'Location / Link',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: attCtrl,
                label: 'Attendees (comma-separated)',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: notesCtrl,
                label: 'Prep notes',
                minLines: 2,
                maxLines: 4,
              ),
            ],
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: 'Cancel',
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.pop(ctx),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: 'Save',
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  if (titleCtrl.text.trim().isEmpty) return;
                  final start = DateTime.now().add(const Duration(hours: 1));
                  await state.addCalendarEvent(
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
      text:
          'BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:Architecture Review\nDTSTART:20260601T150000Z\nDTEND:20260601T154500Z\nLOCATION:Meet\nEND:VEVENT\nEND:VCALENDAR',
    );
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => VbModalFrame(
          title: 'Import iCalendar (.ics)',
          subtitle: 'Paste VCALENDAR / VEVENT content to add events locally.',
          icon: Icons.file_upload_outlined,
          body: VbInput(
            controller: ctrl,
            minLines: 6,
            maxLines: 10,
            hint: 'Paste VCALENDAR / VEVENT content...',
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: 'Cancel',
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.pop(ctx),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: 'Import',
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  final text = ctrl.text.trim();
                  if (text.isEmpty) return;
                  await state.importIcsContent(text);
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
            title: 'Connect Live Calendar Account',
            subtitle: 'Sync upcoming meetings from Google, Outlook, CalDAV, or ICS.',
            icon: Icons.add_link_rounded,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VbSelect<CalendarSyncProvider>(
                  label: 'Provider',
                  value: provider,
                  title: 'Calendar Provider',
                  options: CalendarSyncProvider.values
                      .map((p) => VbSelectOption(value: p, label: p.label))
                      .toList(),
                  onChanged: (v) => setDialogState(() => provider = v),
                ),
                const SizedBox(height: 12),
                VbInput(
                  controller: nameCtrl,
                  label: 'Display Name',
                  hint: 'Work Calendar',
                ),
                const SizedBox(height: 12),
                VbInput(
                  controller: urlCtrl,
                  label: 'Endpoint / Feed URL',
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
                    label: 'Username (optional)',
                  ),
                  const SizedBox(height: 12),
                ],
                VbInput(
                  controller: tokenCtrl,
                  obscureText: true,
                  label: provider == CalendarSyncProvider.caldav
                      ? 'Password / App Password'
                      : 'OAuth Bearer Token (optional for public ICS)',
                ),
              ],
            ),
            footer: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                VbButton(
                  label: 'Cancel',
                  variant: VbButtonVariant.ghost,
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 8),
                VbButton(
                  label: 'Save Account',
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
                    await state.saveCalendarAccount(account);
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
        title: 'Pre-Meeting Prep: ${event.title}',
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
              label: 'Copy Markdown',
              icon: Icons.copy_outlined,
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: brief.summaryMarkdown),
                );
                if (ctx.mounted) {
                  VbToast.show(context, 'Copied prep brief markdown.');
                }
              },
            ),
            VbButton(
              label: 'Regenerate',
              icon: Icons.refresh_rounded,
              variant: VbButtonVariant.outline,
              size: VbButtonSize.sm,
              onPressed: () async {
                Navigator.pop(ctx);
                final refreshed =
                    await state.generateMeetingPrepForEvent(event);
                if (context.mounted) {
                  _showPrepBriefDialog(context, event, refreshed);
                }
              },
            ),
            VbButton(
              label: 'Close',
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
