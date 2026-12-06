import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class CalendarScreen extends StatelessWidget {
  const CalendarScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final fmt = DateFormat('EEE, MMM d · HH:mm');

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(strings.calendarTitle,
                    style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 4),
                Text(
                  'Track recurring series, import/export ICS calendars, and launch prepped sessions in one click.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _showImportIcsDialog(context),
                  icon: const Icon(Icons.file_upload_outlined, size: 17),
                  label: const Text('Import ICS'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final ics = state.exportCalendarIcs();
                    await Clipboard.setData(ClipboardData(text: ics));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text('Copied iCalendar (.ics) to clipboard.')),
                      );
                    }
                  },
                  icon: const Icon(Icons.file_download_outlined, size: 17),
                  label: const Text('Export ICS'),
                ),
                FilledButton.icon(
                  onPressed: () => _showAddEventDialog(context),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('New Event'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Live Calendar Accounts (Google / Microsoft Outlook / CalDAV / ICS)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sync_rounded, size: 18, color: c.accent),
                        const SizedBox(width: 8),
                        Text(
                          'Live Calendar Sync (${state.calendarAccounts.length})',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: state.isBusy
                              ? null
                              : () async {
                                  final created =
                                      await state.runDueAutoMeetingPreps();
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(created.isEmpty
                                            ? 'No upcoming meetings within 15m need a new prep brief.'
                                            : 'Generated ${created.length} pre-meeting prep brief(s).'),
                                      ),
                                    );
                                  }
                                },
                          icon: const Icon(Icons.auto_awesome_outlined,
                              size: 16),
                          label: const Text('Run Auto-Prep'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () =>
                              _showAddCalendarAccountDialog(context),
                          icon: const Icon(Icons.add_link_rounded, size: 16),
                          label: const Text('Connect Calendar'),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Connect Google Calendar, Microsoft Outlook/Graph, CalDAV, or a live ICS subscription URL. Blocked automatically when Private AI Mode is enabled.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (state.calendarAccounts.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ...state.calendarAccounts.map((acc) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.calendar_month_outlined,
                            size: 18, color: c.accent),
                        title: Text(
                          '${acc.displayName} (${acc.provider.label})',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          acc.lastSyncStatus.isNotEmpty
                              ? '${acc.lastSyncStatus}${acc.serverUrl.isNotEmpty ? ' · ${acc.serverUrl}' : ''}'
                              : (acc.lastSyncedAt != null
                                  ? 'Last synced ${DateFormat('MMM d HH:mm').format(acc.lastSyncedAt!)} · ${acc.serverUrl}'
                                  : acc.serverUrl),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            OutlinedButton.icon(
                              onPressed: state.isBusy
                                  ? null
                                  : () async {
                                      try {
                                        await state.syncCalendarAccount(acc);
                                      } catch (e) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                  'Calendar sync failed: $e'),
                                            ),
                                          );
                                        }
                                      }
                                    },
                              icon: const Icon(Icons.refresh_rounded, size: 15),
                              label: const Text('Sync'),
                            ),
                            IconButton(
                              tooltip: 'Remove Account',
                              onPressed: state.isBusy
                                  ? null
                                  : () => state.deleteCalendarAccount(acc.id),
                              icon:
                                  const Icon(Icons.delete_outline, size: 18),
                            ),
                          ],
                        ),
                      )),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),

        if (state.calendarSeries.isNotEmpty) ...[
          Text('Recurring Series',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: state.calendarSeries.map((ser) {
              return SizedBox(
                width: 280,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.repeat_rounded,
                                size: 17, color: c.accent),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(ser.name,
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${ser.cadence} · Template: ${state.templateById(ser.defaultTemplateId).name}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (ser.defaultAttendees.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            ser.defaultAttendees.join(', '),
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 22),
        ],

        Text('Scheduled Events (${state.calendarEvents.length})',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        if (state.calendarEvents.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No events yet. Add an event or paste an .ics calendar feed.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          ...state.calendarEvents.map((ev) => Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(ev.title,
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 3),
                          Text(
                            '${fmt.format(ev.startsAt)} (${ev.durationMinutes}m)${ev.location.isNotEmpty ? " · ${ev.location}" : ""}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (ev.attendees.isNotEmpty)
                            Text(
                              'Attendees: ${ev.attendees.join(", ")}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          if (ev.snoozedUntil != null &&
                              ev.snoozedUntil!.isAfter(DateTime.now())) ...[
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.snooze_rounded,
                                    size: 14, color: c.accent),
                                const SizedBox(width: 4),
                                Text(
                                  'Snoozed until ${DateFormat('HH:mm').format(ev.snoozedUntil!)}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                InkWell(
                                  onTap: () =>
                                      state.clearCalendarEventSnooze(ev.id),
                                  child: Text(
                                    'Clear',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: c.inkSecondary,
                                      decoration: TextDecoration.underline,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            children: ['scheduled', 'completed', 'cancelled']
                                .map(
                                  (status) => ChoiceChip(
                                    label: Text(
                                      status,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    selected: ev.occurrenceStatus == status,
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (_) =>
                                        state.updateCalendarOccurrenceStatus(
                                      eventId: ev.id,
                                      status: status,
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => state.snoozeCalendarEvent(
                              ev.id,
                              const Duration(minutes: 15),
                            ),
                            icon: const Icon(Icons.snooze_rounded, size: 15),
                            label: const Text('Snooze 15m'),
                          ),
                          OutlinedButton(
                            onPressed: () => state.snoozeCalendarEvent(
                              ev.id,
                              const Duration(hours: 1),
                            ),
                            child: const Text('1h'),
                          ),
                          if (state.activeSessions.length >= 2)
                            OutlinedButton.icon(
                              onPressed: state.isBusy
                                  ? null
                                  : () {
                                      final fromId = ev.linkedSessionId ??
                                          state.activeSessions[1].id;
                                      final toId =
                                          state.activeSessions.first.id;
                                      if (fromId == toId) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                                'Event is already linked to the latest session.'),
                                          ),
                                        );
                                        return;
                                      }
                                      state.carryOverPendingTasks(
                                        fromSessionId: fromId,
                                        toSessionId: toId,
                                      );
                                    },
                              icon: const Icon(Icons.forward_to_inbox_outlined,
                                  size: 16),
                              label: const Text('Carry Over'),
                            ),
                          OutlinedButton.icon(
                            onPressed: state.isBusy
                                ? null
                                : () async {
                                    final existing =
                                        state.prepBriefForEvent(ev.id);
                                    final brief = existing ??
                                        await state
                                            .generateMeetingPrepForEvent(ev);
                                    if (context.mounted) {
                                      _showPrepBriefDialog(context, ev, brief);
                                    }
                                  },
                            icon: Icon(
                              state.prepBriefForEvent(ev.id) != null
                                  ? Icons.auto_awesome_rounded
                                  : Icons.auto_awesome_outlined,
                              size: 16,
                            ),
                            label: Text(state.prepBriefForEvent(ev.id) != null
                                ? 'View Prep Brief'
                                : 'Prep Brief'),
                          ),
                          OutlinedButton.icon(
                            onPressed: state.isBusy
                                ? null
                                : () => state.startSessionFromCalendarEvent(
                                      ev.id,
                                      startImmediately: false,
                                    ),
                            icon: const Icon(Icons.assignment_outlined,
                                size: 16),
                            label: const Text('Prep Session'),
                          ),
                          FilledButton.icon(
                            onPressed: state.isBusy
                                ? null
                                : () => state.startSessionFromCalendarEvent(
                                      ev.id,
                                      startImmediately: true,
                                    ),
                            icon: const Icon(Icons.mic_rounded, size: 16),
                            label: const Text('Record Now'),
                          ),
                          IconButton(
                            tooltip: 'Delete Event',
                            onPressed: state.isBusy
                                ? null
                                : () => state.deleteCalendarEvent(ev.id),
                            icon: const Icon(Icons.delete_outline, size: 18),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              )),
      ],
    );
  }

  Future<void> _showAddEventDialog(BuildContext context) async {
    final titleCtrl = TextEditingController();
    final locCtrl = TextEditingController(text: 'Local / Zoom');
    final attCtrl = TextEditingController(text: 'Maya Chen, Daniel Brooks');
    final notesCtrl = TextEditingController();

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('New Calendar Event'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Meeting title'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: locCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Location / Link'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: attCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Attendees (comma-separated)'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Prep notes'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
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
              child: const Text('Save'),
            ),
          ],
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Import iCalendar (.ics)'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: TextField(
              controller: ctrl,
              minLines: 6,
              maxLines: 10,
              decoration: const InputDecoration(
                hintText: 'Paste VCALENDAR / VEVENT content...',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final text = ctrl.text.trim();
                if (text.isEmpty) return;
                await state.importIcsContent(text);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Import'),
            ),
          ],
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
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Connect Live Calendar Account'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<CalendarSyncProvider>(
                      initialValue: provider,
                      decoration: const InputDecoration(labelText: 'Provider'),
                      items: CalendarSyncProvider.values
                          .map((p) =>
                              DropdownMenuItem(value: p, child: Text(p.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDialogState(() => provider = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Display Name',
                        hintText: 'Work Calendar',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: urlCtrl,
                      decoration: InputDecoration(
                        labelText: 'Endpoint / Feed URL',
                        hintText: provider == CalendarSyncProvider.google
                            ? 'https://www.googleapis.com/calendar/v3/calendars/primary/events'
                            : provider == CalendarSyncProvider.outlook
                                ? 'https://graph.microsoft.com/v1.0/me/calendarView'
                                : 'https://calendar.example.com/feed.ics',
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (provider == CalendarSyncProvider.caldav) ...[
                      TextField(
                        controller: userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Username (optional)',
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: tokenCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: provider == CalendarSyncProvider.caldav
                            ? 'Password / App Password'
                            : 'OAuth Bearer Token (optional for public ICS)',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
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
                child: const Text('Save Account'),
              ),
            ],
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
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.auto_awesome_rounded, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Pre-Meeting Prep: ${event.title}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600, maxHeight: 460),
          child: SingleChildScrollView(
            child: SelectableText(
              brief.summaryMarkdown,
              style: const TextStyle(height: 1.45),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: brief.summaryMarkdown),
              );
              if (ctx.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Copied prep brief markdown.')),
                );
              }
            },
            child: const Text('Copy Markdown'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              final refreshed = await state.generateMeetingPrepForEvent(event);
              if (context.mounted) {
                _showPrepBriefDialog(context, event, refreshed);
              }
            },
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Regenerate'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
