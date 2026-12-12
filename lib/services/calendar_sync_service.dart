import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../models/domain_models.dart';
import 'ai_router_service.dart';

class CalendarSyncOutcome {
  const CalendarSyncOutcome({
    required this.account,
    required this.events,
    required this.syncedCount,
    required this.message,
  });

  final CalendarAccountRecord account;
  final List<CalendarEventRecord> events;
  final int syncedCount;
  final String message;
}

/// Live calendar synchronization service supporting:
/// - Google Calendar REST API v3 (OAuth Bearer token)
/// - Microsoft Graph Outlook Calendar API (OAuth Bearer token)
/// - CalDAV (`REPORT` calendar-query with Basic/Bearer auth + ICS parsing)
/// - Direct `.ics` subscription feed URLs
///
/// Strictly enforces VoxBar's Private AI Mode firewall: when
/// [settings.privateAiMode] is enabled, all outbound calendar network calls are
/// blocked unless the endpoint targets localhost/127.0.0.1.
class CalendarSyncService {
  CalendarSyncService({http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  final http.Client _http;
  static const _uuid = Uuid();
  static const Duration _httpTimeout = Duration(seconds: 20);

  void dispose() {
    _http.close();
  }

  static bool _isLoopbackEndpoint(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == 'localhost' || host == '127.0.0.1' || host == '::1';
  }

  static Uri _validateEndpoint(String endpoint, String provider) {
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw ArgumentError('$provider requires a valid http(s) endpoint URL.');
    }
    return uri;
  }

  Future<http.Response> _getWithRetry(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final resp = await _http
            .get(uri, headers: headers)
            .timeout(_httpTimeout);
        if (attempt == 0 &&
            (resp.statusCode == 429 || resp.statusCode >= 500)) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        return resp;
      } catch (e) {
        lastError = e;
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        rethrow;
      }
    }
    throw StateError('Calendar HTTP GET failed: $lastError');
  }

  /// Syncs upcoming events from [account] within `[now - pastDays, now + futureDays]`.
  Future<CalendarSyncOutcome> syncAccount({
    required CalendarAccountRecord account,
    required WorkspaceSettings settings,
    int pastDays = 3,
    int futureDays = 30,
  }) async {
    final endpoint = _resolvedEndpoint(account);
    if (settings.privateAiMode && !_isLoopbackEndpoint(endpoint)) {
      throw PrivateAiBlockedException('Calendar Sync (${account.displayName})');
    }

    final now = DateTime.now().toUtc();
    final timeMin = now.subtract(Duration(days: pastDays));
    final timeMax = now.add(Duration(days: futureDays));

    late List<CalendarEventRecord> events;
    switch (account.provider) {
      case CalendarSyncProvider.google:
        events = await _syncGoogleCalendar(
          account: account,
          endpoint: endpoint,
          timeMin: timeMin,
          timeMax: timeMax,
        );
      case CalendarSyncProvider.outlook:
        events = await _syncMicrosoftGraph(
          account: account,
          endpoint: endpoint,
          timeMin: timeMin,
          timeMax: timeMax,
        );
      case CalendarSyncProvider.caldav:
        events = await _syncCalDav(
          account: account,
          endpoint: endpoint,
          timeMin: timeMin,
          timeMax: timeMax,
        );
      case CalendarSyncProvider.icsUrl:
        events = await _syncIcsFeed(account: account, endpoint: endpoint);
    }

    final updatedAccount = account.copyWith(
      lastSyncedAt: DateTime.now(),
      lastSyncStatus: 'Synced ${events.length} event(s)',
    );
    return CalendarSyncOutcome(
      account: updatedAccount,
      events: events,
      syncedCount: events.length,
      message: 'Synced ${events.length} event(s) from ${account.displayName}.',
    );
  }

  String _resolvedEndpoint(CalendarAccountRecord account) {
    if (account.serverUrl.trim().isNotEmpty) {
      return account.serverUrl.trim();
    }
    switch (account.provider) {
      case CalendarSyncProvider.google:
        final calId = Uri.encodeComponent(
          account.calendarPath.isEmpty ? 'primary' : account.calendarPath,
        );
        return 'https://www.googleapis.com/calendar/v3/calendars/$calId/events';
      case CalendarSyncProvider.outlook:
        return 'https://graph.microsoft.com/v1.0/me/calendarView';
      case CalendarSyncProvider.caldav:
      case CalendarSyncProvider.icsUrl:
        return account.serverUrl.trim();
    }
  }

  Future<List<CalendarEventRecord>> _syncGoogleCalendar({
    required CalendarAccountRecord account,
    required String endpoint,
    required DateTime timeMin,
    required DateTime timeMax,
  }) async {
    final baseUri = _validateEndpoint(endpoint, 'Google Calendar');
    final uri = baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'singleEvents': 'true',
        'orderBy': 'startTime',
        'timeMin': timeMin.toIso8601String(),
        'timeMax': timeMax.toIso8601String(),
        'maxResults': '100',
      },
    );
    final resp = await _getWithRetry(
      uri,
      headers: {
        if (account.accessToken.isNotEmpty)
          'Authorization': 'Bearer ${account.accessToken}',
        'Accept': 'application/json',
      },
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Google Calendar sync failed (${resp.statusCode}): ${resp.body}',
      );
    }

    final decodedRaw = jsonDecode(resp.body);
    if (decodedRaw is! Map) {
      throw StateError('Google Calendar returned unexpected JSON payload.');
    }
    final decoded = Map<String, dynamic>.from(decodedRaw);
    final items = (decoded['items'] as List? ?? const []);
    final out = <CalendarEventRecord>[];
    for (final raw in items) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final startMap = map['start'] as Map?;
      final endMap = map['end'] as Map?;
      final startStr = (startMap?['dateTime'] ?? startMap?['date'])?.toString();
      final endStr = (endMap?['dateTime'] ?? endMap?['date'])?.toString();
      final start = startStr != null ? DateTime.tryParse(startStr) : null;
      final end = endStr != null ? DateTime.tryParse(endStr) : null;
      if (start == null) continue;

      final attendees = <String>[
        for (final a in (map['attendees'] as List? ?? const []))
          if (a is Map && (a['displayName'] ?? a['email']) != null)
            (a['displayName']?.toString().trim().isNotEmpty == true
                ? a['displayName'].toString().trim()
                : a['email'].toString().trim()),
      ];

      var conferenceUri = '';
      final conf = map['conferenceData'];
      if (conf is Map && conf['entryPoints'] is List) {
        for (final ep in (conf['entryPoints'] as List)) {
          if (ep is Map && ep['uri'] != null) {
            final candidate = ep['uri'].toString().trim();
            if (candidate.startsWith('http://') ||
                candidate.startsWith('https://')) {
              conferenceUri = candidate;
              if (ep['entryPointType'] == 'video') break;
            }
          }
        }
      }

      final meetingUrl = _extractMeetingUrl(
        map['hangoutLink']?.toString() ?? conferenceUri,
        map['location']?.toString() ?? '',
        map['description']?.toString() ?? '',
      );

      out.add(
        CalendarEventRecord(
          id: 'gcal_${account.id}_${map['id'] ?? _uuid.v4()}',
          title: (map['summary']?.toString().trim().isNotEmpty == true)
              ? map['summary'].toString().trim()
              : 'Untitled Event',
          startsAt: start.toLocal(),
          endsAt: (end ?? start.add(const Duration(minutes: 30))).toLocal(),
          meetingUrl: meetingUrl,
          attendees: attendees,
          notes: map['description']?.toString() ?? '',
          source: 'google',
          reminderMinutes: account.reminderMinutesBefore,
          createdAt: DateTime.now(),
        ),
      );
    }
    return out;
  }

  Future<List<CalendarEventRecord>> _syncMicrosoftGraph({
    required CalendarAccountRecord account,
    required String endpoint,
    required DateTime timeMin,
    required DateTime timeMax,
  }) async {
    final baseUri = _validateEndpoint(endpoint, 'Microsoft Outlook');
    final uri = baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'startDateTime': timeMin.toIso8601String(),
        'endDateTime': timeMax.toIso8601String(),
        r'$top': '100',
      },
    );
    final resp = await _getWithRetry(
      uri,
      headers: {
        if (account.accessToken.isNotEmpty)
          'Authorization': 'Bearer ${account.accessToken}',
        'Accept': 'application/json',
        'Prefer': 'outlook.timezone="UTC"',
      },
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Microsoft Outlook sync failed (${resp.statusCode}): ${resp.body}',
      );
    }

    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final items = (decoded['value'] as List? ?? const []);
    final out = <CalendarEventRecord>[];
    for (final raw in items) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final startStr = (map['start'] as Map?)?['dateTime']?.toString();
      final endStr = (map['end'] as Map?)?['dateTime']?.toString();
      final start = startStr != null
          ? DateTime.tryParse(
              startStr.endsWith('Z') ? startStr : '${startStr}Z',
            )
          : null;
      final end = endStr != null
          ? DateTime.tryParse(endStr.endsWith('Z') ? endStr : '${endStr}Z')
          : null;
      if (start == null) continue;

      final attendees = <String>[
        for (final a in (map['attendees'] as List? ?? const []))
          if (a is Map && a['emailAddress'] is Map)
            ((a['emailAddress']['name']?.toString().trim().isNotEmpty == true)
                ? a['emailAddress']['name'].toString().trim()
                : (a['emailAddress']['address']?.toString().trim() ?? '')),
      ]..removeWhere((e) => e.isEmpty);

      final onlineMeeting = map['onlineMeeting'] as Map?;
      final bodyPreview = map['bodyPreview']?.toString() ?? '';
      final meetingUrl = _extractMeetingUrl(
        onlineMeeting?['joinUrl']?.toString() ?? '',
        map['onlineMeetingUrl']?.toString() ?? '',
        bodyPreview,
      );

      out.add(
        CalendarEventRecord(
          id: 'msgraph_${account.id}_${map['id'] ?? _uuid.v4()}',
          title: (map['subject']?.toString().trim().isNotEmpty == true)
              ? map['subject'].toString().trim()
              : 'Untitled Outlook Meeting',
          startsAt: start.toLocal(),
          endsAt: (end ?? start.add(const Duration(minutes: 30))).toLocal(),
          meetingUrl: meetingUrl,
          attendees: attendees,
          notes: bodyPreview,
          source: 'outlook',
          reminderMinutes: account.reminderMinutesBefore,
          createdAt: DateTime.now(),
        ),
      );
    }
    return out;
  }

  Future<List<CalendarEventRecord>> _syncCalDav({
    required CalendarAccountRecord account,
    required String endpoint,
    required DateTime timeMin,
    required DateTime timeMax,
  }) async {
    final startUtc = _formatIcsUtc(timeMin);
    final endUtc = _formatIcsUtc(timeMax);
    final reportBody =
        '''<?xml version="1.0" encoding="utf-8" ?>
<C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
  <D:prop>
    <D:getetag/>
    <C:calendar-data/>
  </D:prop>
  <C:filter>
    <C:comp-filter name="VCALENDAR">
      <C:comp-filter name="VEVENT">
        <C:time-range start="$startUtc" end="$endUtc"/>
      </C:comp-filter>
    </C:comp-filter>
  </C:filter>
</C:calendar-query>''';

    final req = http.Request('REPORT', _validateEndpoint(endpoint, 'CalDAV'))
      ..headers['Content-Type'] = 'application/xml; charset=utf-8'
      ..headers['Depth'] = '1'
      ..body = reportBody;

    if (account.username.isNotEmpty &&
        (account.appPassword.isNotEmpty || account.accessToken.isNotEmpty)) {
      final secret = account.appPassword.isNotEmpty
          ? account.appPassword
          : account.accessToken;
      final basic = base64Encode(utf8.encode('${account.username}:$secret'));
      req.headers['Authorization'] = 'Basic $basic';
    } else if (account.accessToken.isNotEmpty) {
      req.headers['Authorization'] = 'Bearer ${account.accessToken}';
    }

    final streamed = await _http.send(req).timeout(_httpTimeout);
    final resp = await http.Response.fromStream(streamed).timeout(_httpTimeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'CalDAV REPORT failed (${resp.statusCode}): ${resp.body}',
      );
    }

    // Extract all <calendar-data> blocks (with optional namespace prefix and CDATA).
    final calDataRegex = RegExp(
      r'<[^>]*calendar-data[^>]*>(.*?)</[^>]*calendar-data>',
      dotAll: true,
      caseSensitive: false,
    );
    final blocks = calDataRegex.allMatches(resp.body).map((m) {
      var raw = (m.group(1) ?? '').trim();
      if (raw.startsWith('<![CDATA[') && raw.endsWith(']]>')) {
        raw = raw.substring(9, raw.length - 3);
      }
      return _unescapeXml(raw);
    }).toList();

    if (blocks.isEmpty && resp.body.contains('BEGIN:VEVENT')) {
      return parseIcsEvents(
        resp.body,
        accountId: account.id,
        providerLabel: 'caldav',
        reminderMinutes: account.reminderMinutesBefore,
      );
    }

    final all = <CalendarEventRecord>[];
    for (final block in blocks) {
      all.addAll(
        parseIcsEvents(
          block,
          accountId: account.id,
          providerLabel: 'caldav',
          reminderMinutes: account.reminderMinutesBefore,
        ),
      );
    }
    return all;
  }

  Future<List<CalendarEventRecord>> _syncIcsFeed({
    required CalendarAccountRecord account,
    required String endpoint,
  }) async {
    final resp = await _getWithRetry(
      _validateEndpoint(endpoint, 'ICS Feed'),
      headers: {
        if (account.accessToken.isNotEmpty)
          'Authorization': 'Bearer ${account.accessToken}',
      },
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError('ICS feed fetch failed (${resp.statusCode}).');
    }
    return parseIcsEvents(
      resp.body,
      accountId: account.id,
      providerLabel: 'ics',
      reminderMinutes: account.reminderMinutesBefore,
    );
  }

  static String _unescapeIcsText(String value) {
    return value
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\,', ',')
        .replaceAll(r'\;', ';')
        .replaceAll(r'\\', r'\');
  }

  /// Parses RFC 5545 `VEVENT` blocks from an `.ics` payload.
  List<CalendarEventRecord> parseIcsEvents(
    String ics, {
    required String accountId,
    String providerLabel = 'ICS',
    int reminderMinutes = 10,
  }) {
    // Unfold RFC 5545 folded lines (CRLF/LF followed by space or tab).
    final unfolded = ics
        .replaceAll('\r\n', '\n')
        .replaceAll(RegExp(r'\n[ \t]'), '');
    final blocks = unfolded.split('BEGIN:VEVENT');
    final events = <CalendarEventRecord>[];

    for (var i = 1; i < blocks.length; i++) {
      final body = blocks[i].split('END:VEVENT').first;
      String? uid;
      String summary = 'Untitled Event';
      String description = '';
      String location = '';
      String explicitUrl = '';
      DateTime? start;
      DateTime? end;
      final attendees = <String>[];

      for (final rawLine in body.split('\n')) {
        final line = rawLine.trim();
        if (line.isEmpty || !line.contains(':')) continue;
        final colonIdx = line.indexOf(':');
        final keyPart = line.substring(0, colonIdx).toUpperCase();
        final value = line.substring(colonIdx + 1).trim();

        if (keyPart == 'UID') {
          uid = value;
        } else if (keyPart.startsWith('SUMMARY')) {
          summary = _unescapeIcsText(value).replaceAll('\n', ' ');
        } else if (keyPart.startsWith('DESCRIPTION')) {
          description = _unescapeIcsText(value);
        } else if (keyPart.startsWith('LOCATION')) {
          location = _unescapeIcsText(value);
        } else if (keyPart == 'URL' || keyPart.startsWith('URL;')) {
          explicitUrl = value;
        } else if (keyPart.startsWith('DTSTART')) {
          start = _parseIcsDate(value);
        } else if (keyPart.startsWith('DTEND')) {
          end = _parseIcsDate(value);
        } else if (keyPart.startsWith('ATTENDEE')) {
          final cnMatch = RegExp(r'CN=([^;:]+)').firstMatch(keyPart);
          final cleanedMail = value.replaceFirst(
            RegExp(r'^mailto:', caseSensitive: false),
            '',
          );
          final label = cnMatch?.group(1)?.replaceAll('"', '').trim();
          attendees.add(
            (label != null && label.isNotEmpty) ? label : cleanedMail,
          );
        }
      }

      if (start == null) continue;
      final meetingUrl = _extractMeetingUrl(explicitUrl, location, description);
      events.add(
        CalendarEventRecord(
          id: 'ics_${accountId}_${uid ?? _uuid.v4()}',
          title: summary,
          startsAt: start.toLocal(),
          endsAt: (end ?? start.add(const Duration(minutes: 30))).toLocal(),
          location: location,
          meetingUrl: meetingUrl,
          attendees: attendees,
          notes: description,
          source: providerLabel,
          reminderMinutes: reminderMinutes,
          createdAt: DateTime.now(),
        ),
      );
    }
    return events;
  }

  /// Returns upcoming calendar events starting within [withinMinutes] that do
  /// not yet have a prep brief generated.
  List<CalendarEventRecord> findEventsDueForAutoPrep({
    required List<CalendarEventRecord> events,
    required List<MeetingPrepRecord> existingPreps,
    DateTime? now,
    int defaultWindowMinutes = 15,
  }) {
    final current = now ?? DateTime.now();
    final preppedEventIds = existingPreps
        .map((p) => p.calendarEventId)
        .whereType<String>()
        .toSet();
    return events.where((e) {
      if (preppedEventIds.contains(e.id)) return false;
      final window = e.reminderMinutes > defaultWindowMinutes
          ? e.reminderMinutes
          : defaultWindowMinutes;
      final diff = e.startsAt.difference(current).inMinutes;
      return diff >= -5 && diff <= window;
    }).toList();
  }

  DateTime? _parseIcsDate(String raw) {
    final cleaned = raw.trim();
    final full = RegExp(r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z?)$')
        .firstMatch(cleaned);
    if (full != null) {
      final y = int.parse(full.group(1)!);
      final mo = int.parse(full.group(2)!);
      final d = int.parse(full.group(3)!);
      final h = int.parse(full.group(4)!);
      final mi = int.parse(full.group(5)!);
      final s = int.parse(full.group(6)!);
      return full.group(7) == 'Z'
          ? DateTime.utc(y, mo, d, h, mi, s)
          : DateTime(y, mo, d, h, mi, s);
    }
    final dateOnly = RegExp(r'^(\d{4})(\d{2})(\d{2})$').firstMatch(cleaned);
    if (dateOnly != null) {
      return DateTime(
        int.parse(dateOnly.group(1)!),
        int.parse(dateOnly.group(2)!),
        int.parse(dateOnly.group(3)!),
      );
    }
    return DateTime.tryParse(cleaned);
  }

  String _formatIcsUtc(DateTime dt) {
    final u = dt.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${u.year}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
  }

  String _extractMeetingUrl(String a, String b, String c) {
    final combined = '$a $b $c';
    final match = RegExp(
      r'https?://(?:meet\.google\.com|teams\.microsoft\.com|[\w.-]*zoom\.us|[\w.-]*webex\.com|whereby\.com)/[^\s<>")\]]+',
      caseSensitive: false,
    ).firstMatch(combined);
    if (match != null) return match.group(0)!;
    if (a.startsWith('http://') || a.startsWith('https://')) return a;
    return '';
  }

  String _unescapeXml(String input) {
    return input
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'");
  }
}
