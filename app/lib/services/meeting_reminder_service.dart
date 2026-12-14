import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/domain_models.dart';
import 'external_connectors_service.dart';

/// What the user picked on a VoxBar notification.
class MeetingReminderResponse {
  const MeetingReminderResponse({
    this.eventId,
    this.noteId,
    this.record = false,
  });

  /// A meeting reminder's calendar event.
  final String? eventId;

  /// The note of a "notes ready" notification.
  final String? noteId;

  /// The Record action (else the notification itself was tapped).
  final bool record;
}

/// Reminds the user of calendar meetings as they are about to start, with
/// a Record action:
/// - phones: notifications scheduled with the OS, so they arrive with
///   VoxBar closed (a phone can't detect a call, and can't record one it is
///   on, but it can be ready when an in-person meeting starts);
/// - desktops: VoxBar is usually running (in the tray), so a timer shows a
///   system notification when a meeting is due.
class MeetingReminderService {
  MeetingReminderService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  /// The user picked a reminder while VoxBar was running.
  void Function(MeetingReminderResponse response)? onResponse;

  static bool get _mobile => Platform.isAndroid || Platform.isIOS;

  static const String _recordAction = 'record';
  static const String _category = 'meeting_reminder';

  /// Scheduled at most this far ahead (iOS keeps up to 64 pending).
  static const Duration _horizon = Duration(days: 7);
  static const int _maxScheduled = 30;
  static const int _firstId = 7100;

  bool _ready = false;
  Timer? _desktopTimer;
  List<CalendarEventRecord> _events = const [];

  /// A line from each meeting's prep brief, by event id.
  Map<String, String> _briefs = const {};
  bool _chinese = false;
  final Set<String> _desktopShown = {};

  /// Sets up the plugin; returns the reminder that launched the app, if
  /// one did.
  Future<MeetingReminderResponse?> init({required bool chinese}) async {
    _chinese = chinese;
    if (!_mobile) {
      _desktopTimer ??= Timer.periodic(
        const Duration(seconds: 30),
        (_) => _desktopTick(DateTime.now()),
      );
      return null;
    }
    try {
      await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings(
            '@drawable/ic_stat_voxbar',
          ),
          iOS: DarwinInitializationSettings(
            // Asked for when there is a meeting to remind of, not at launch.
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
            notificationCategories: [
              DarwinNotificationCategory(
                _category,
                actions: [
                  DarwinNotificationAction.plain(
                    _recordAction,
                    chinese ? '开始记录' : 'Record',
                    options: {DarwinNotificationActionOption.foreground},
                  ),
                ],
              ),
            ],
          ),
        ),
        onDidReceiveNotificationResponse: (r) {
          final response = _parse(r);
          if (response != null) onResponse?.call(response);
        },
      );
      _ready = true;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final r = launch?.notificationResponse;
      return launch?.didNotificationLaunchApp == true && r != null
          ? _parse(r)
          : null;
    } catch (_) {
      return null; // Reminders are best effort.
    }
  }

  static MeetingReminderResponse? _parse(NotificationResponse r) {
    final payload = r.payload;
    if (payload == null || payload.isEmpty) return null;
    if (payload.startsWith(_notePrefix)) {
      return MeetingReminderResponse(
        noteId: payload.substring(_notePrefix.length),
      );
    }
    return MeetingReminderResponse(
      eventId: payload,
      record: r.actionId == _recordAction,
    );
  }

  static const String _notePrefix = 'note:';
  static const int _notesReadyId = 7099;

  /// Phones: tells the user a meeting's notes are written, when that
  /// happened with VoxBar in the background (the phone went back in the
  /// pocket after the meeting).
  Future<void> notifyNotesReady({
    required String sessionId,
    required String title,
  }) async {
    if (!_mobile || !_ready) return;
    try {
      await _plugin.show(
        id: _notesReadyId,
        title: _chinese ? '纪要已生成' : 'Notes ready',
        body: title,
        payload: '$_notePrefix$sessionId',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'notes_ready',
            _chinese ? '纪要完成' : 'Notes ready',
            channelDescription: _chinese
                ? '会议结束后纪要生成完毕时提醒'
                : 'When a meeting\'s notes are written',
          ),
          iOS: const DarwinNotificationDetails(),
        ),
      );
    } catch (_) {
      // Best effort.
    }
  }

  /// When [event]'s reminder is due: its reminder time before it starts.
  static DateTime remindAt(CalendarEventRecord event) => event.startsAt
      .subtract(Duration(minutes: event.reminderMinutes.clamp(0, 120)));

  /// The meetings to remind of after [now], soonest first.
  static List<CalendarEventRecord> upcoming(
    List<CalendarEventRecord> events,
    DateTime now,
  ) =>
      events
          .where(
            (e) =>
                e.occurrenceStatus == 'scheduled' &&
                remindAt(e).isAfter(now) &&
                e.startsAt.isBefore(now.add(_horizon)),
          )
          .toList()
        ..sort((a, b) => a.startsAt.compareTo(b.startsAt));

  /// Reminds of [events] (replacing earlier reminders); none when
  /// [enabled] is false.
  Future<void> schedule(
    List<CalendarEventRecord> events, {
    required bool enabled,
    required bool chinese,
    Map<String, String> briefs = const {},
    DateTime? now,
  }) async {
    _chinese = chinese;
    _events = enabled ? events : const [];
    _briefs = briefs;
    if (!_mobile || !_ready) return;
    try {
      await _plugin.cancelAllPendingNotifications();
      final due = upcoming(_events, now ?? DateTime.now()).take(_maxScheduled);
      if (due.isEmpty) return;
      if (!await _askPermission()) return;
      var id = _firstId;
      for (final e in due) {
        await _plugin.zonedSchedule(
          id: id++,
          scheduledDate: tz.TZDateTime.from(remindAt(e), tz.UTC),
          title: e.title,
          body: _body(e),
          payload: e.id,
          // Inexact is fine a few minutes ahead, and needs no special
          // alarm permission.
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              'meeting_reminders',
              chinese ? '会议提醒' : 'Meeting reminders',
              channelDescription: chinese
                  ? '日历会议开始前提醒，可一键开始记录'
                  : 'Calendar meetings about to start, with a Record button',
              importance: Importance.high,
              priority: Priority.high,
              category: AndroidNotificationCategory.event,
              actions: [
                AndroidNotificationAction(
                  _recordAction,
                  chinese ? '开始记录' : 'Record',
                  showsUserInterface: true,
                  cancelNotification: true,
                ),
              ],
            ),
            iOS: const DarwinNotificationDetails(categoryIdentifier: _category),
          ),
        );
      }
    } catch (_) {
      // Reminders are best effort.
    }
  }

  Future<bool> _askPermission() async {
    if (Platform.isAndroid) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await android?.requestNotificationsPermission() ?? true;
    }
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    return await ios?.requestPermissions(alert: true, sound: true) ?? false;
  }

  String _body(CalendarEventRecord e) {
    final time = DateFormat('HH:mm').format(e.startsAt);
    final String start;
    if (!_mobile) {
      start = _chinese
          ? '$time 开始 · 打开 VoxBar 随会记笔记'
          : 'Starts at $time · Open VoxBar to take notes';
    } else {
      start = _chinese
          ? '$time 开始 · 点「开始记录」随会记笔记'
          : 'Starts at $time · Tap Record to take notes';
    }
    final brief = _briefs[e.id];
    return brief == null || brief.isEmpty ? start : '$start\n$brief';
  }

  /// The line of a prep brief worth seeing in a reminder: its first point.
  static String briefLine(String markdown) {
    for (final raw in markdown.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final text = line
          .replaceFirst(RegExp(r'^([-*+]|\d+[.)])\s+'), '')
          .replaceAll(RegExp(r'\*\*|__|`'), '')
          .trim();
      if (text.isEmpty) continue;
      return text.length <= 140 ? text : '${text.substring(0, 139)}…';
    }
    return '';
  }

  /// Desktop: shows a reminder once when a meeting is due.
  void _desktopTick(DateTime now) {
    for (final e in _events) {
      if (e.occurrenceStatus != 'scheduled') continue;
      final at = remindAt(e);
      if (now.isBefore(at) ||
          !now.isBefore(e.startsAt.add(const Duration(minutes: 5)))) {
        continue;
      }
      if (!_desktopShown.add(e.id)) continue;
      unawaited(
        ExternalConnectorsService.sendDesktopNotification(e.title, _body(e)),
      );
    }
  }

  void dispose() {
    _desktopTimer?.cancel();
  }
}
