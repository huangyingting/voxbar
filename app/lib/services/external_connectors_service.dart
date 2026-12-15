import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:intl/intl.dart';

import '../models/domain_models.dart';
import 'ai_router_service.dart';
import 'export_service.dart';
import 'diagnostics_service.dart';
import 'op_trace.dart';

class ConnectorPublishResult {
  const ConnectorPublishResult({
    required this.connectorId,
    required this.kind,
    required this.success,
    required this.destinationRef,
    required this.message,
  });

  final String connectorId;
  final DestinationKind kind;
  final bool success;
  final String destinationRef;
  final String message;
}

/// Sends meeting notes to a [Destination]:
/// - **Folder**: writes an export file (Markdown, HTML, JSON, SRT or text).
/// - **Desktop notification**: a system notification that the notes are ready.
/// - **Obsidian Local Vault**: writes rich Markdown files with YAML frontmatter,
///   tags, action checkboxes, and `[[wikilinks]]` for contacts/topics (100% local,
///   works even when Private AI Mode is ON).
/// - **Notion API**: creates a Notion page under a configured parent database or
///   page via `POST /v1/pages` (blocked by Private AI Mode unless loopback).
/// - **Slack Incoming Webhook**: posts Block Kit summary & action items.
/// - **Microsoft Teams Webhook**: posts Adaptive/MessageCard summary & tasks.
/// - **Custom Webhook**: posts structured JSON payload.
class ExternalConnectorsService {
  ExternalConnectorsService({http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const Duration _httpTimeout = Duration(seconds: 20);

  void dispose() {
    _http.close();
  }

  static bool _isLoopback(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final h = uri.host.toLowerCase();
    return h == 'localhost' || h == '127.0.0.1' || h == '::1';
  }

  static Uri _validateHttpUrl(String raw, String label) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw ArgumentError('$label requires a valid http(s) URL.');
    }
    return uri;
  }

  static String _escapeYamlDoubleQuoted(String input) {
    return input
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ');
  }

  static String _escapeTelegramMarkdown(String input) {
    return input
        .replaceAll(r'\', r'\\')
        .replaceAll('_', r'\_')
        .replaceAll('*', r'\*')
        .replaceAll('[', r'\[')
        .replaceAll('`', r'\`');
  }

  static String _safeSlug(String input) {
    final cleaned = input
        .replaceAll(RegExp(r'[^\w\u4E00-\u9FFF\u3400-\u4DBF\s-]+'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '-');
    if (cleaned.length > 80) return cleaned.substring(0, 80);
    return cleaned;
  }

  Future<ConnectorPublishResult> publishSession({
    required Destination connector,
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
    required List<ContactRecord> contacts,
    required WorkspaceSettings settings,
    bool anonymize = false,
  }) => OpTrace.run('destinations', 'publish ${connector.kind.name}', (
    span,
  ) async {
    final result = await _publishSession(
      connector: connector,
      session: session,
      turns: turns,
      actionItems: actionItems,
      contacts: contacts,
      settings: settings,
      anonymize: anonymize,
    );
    if (!result.success) {
      span.fail('not_sent');
      span.attrs['detail'] = _shorten(
        DiagnosticsService.redact(result.message),
        160,
      );
    }
    return result;
  }, attrs: {'session': session.id});

  Future<ConnectorPublishResult> _publishSession({
    required Destination connector,
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
    required List<ContactRecord> contacts,
    required WorkspaceSettings settings,
    bool anonymize = false,
  }) async {
    if (connector.kind == DestinationKind.folder) {
      return _publishToFolder(
        connector: connector,
        session: session,
        turns: turns,
        actionItems: actionItems,
        anonymize: anonymize,
        names: [for (final c in contacts) c.name],
      );
    }
    if (connector.kind == DestinationKind.desktop) {
      return _notifyDesktop(connector, session);
    }
    if (connector.kind == DestinationKind.obsidian) {
      return _publishToObsidian(
        connector: connector,
        session: session,
        turns: turns,
        actionItems: actionItems,
        contacts: contacts,
      );
    }

    final endpoint = _resolveEndpoint(connector);
    if (settings.privateAiMode && !_isLoopback(endpoint)) {
      throw PrivateAiBlockedException(
        '${connector.kind.label} (${connector.name})',
      );
    }

    switch (connector.kind) {
      case DestinationKind.notion:
        return _publishToNotion(
          connector: connector,
          endpoint: endpoint,
          session: session,
          turns: turns,
          actionItems: actionItems,
        );
      case DestinationKind.slack:
        return _publishToSlack(
          connector: connector,
          endpoint: endpoint,
          session: session,
          actionItems: actionItems,
        );
      case DestinationKind.teams:
        return _publishToTeams(
          connector: connector,
          endpoint: endpoint,
          session: session,
          actionItems: actionItems,
        );
      case DestinationKind.telegram:
        return _publishToTelegram(
          connector: connector,
          endpoint: endpoint,
          session: session,
          actionItems: actionItems,
        );
      case DestinationKind.webhook:
        return _publishToCustomWebhook(
          connector: connector,
          endpoint: endpoint,
          session: session,
          turns: turns,
          actionItems: actionItems,
        );
      case DestinationKind.obsidian:
      case DestinationKind.folder:
      case DestinationKind.desktop:
        throw StateError('Handled above');
    }
  }

  String _resolveEndpoint(Destination connector) {
    if (connector.endpointOrPath.trim().isNotEmpty) {
      return connector.endpointOrPath.trim();
    }
    if (connector.kind == DestinationKind.notion) {
      return 'https://api.notion.com/v1/pages';
    }
    if (connector.kind == DestinationKind.telegram) {
      return 'https://api.telegram.org/bot${connector.apiToken.trim()}/sendMessage';
    }
    return connector.endpointOrPath.trim();
  }

  Future<ConnectorPublishResult> _publishToFolder({
    required Destination connector,
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
    required bool anonymize,
    required List<String> names,
  }) async {
    final folder = connector.endpointOrPath.trim();
    if (folder.isEmpty) throw ArgumentError('Choose a folder first.');
    final format = ExportFormat.values.firstWhere(
      (f) => f.name == connector.format,
      orElse: () => ExportFormat.markdown,
    );
    final content = ExportService.exportSession(
      session: session,
      turns: turns,
      actionItems: actionItems,
      format: format,
      anonymize: anonymize,
      extraPeopleNames: anonymize ? names : const [],
    );
    final dir = Directory(folder);
    await dir.create(recursive: true);
    final slug = _safeSlug(session.title);
    final stamp = DateFormat('yyyyMMdd-HHmm').format(session.createdAt);
    final file = File(
      p.join(
        dir.path,
        '${stamp}_${slug.isEmpty ? session.id : slug}.${ExportService.extensionFor(format)}',
      ),
    );
    await file.writeAsString(content);
    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: DestinationKind.folder,
      success: true,
      destinationRef: file.path,
      message: 'Saved ${p.basename(file.path)}.',
    );
  }

  Future<ConnectorPublishResult> _notifyDesktop(
    Destination connector,
    SessionRecord session,
  ) async {
    final overview = session.summary?.overview.trim() ?? '';
    await sendDesktopNotification(
      session.title,
      overview.isEmpty
          ? 'The meeting notes are ready.'
          : _shorten(overview, 240),
    );
    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: DestinationKind.desktop,
      success: true,
      destinationRef: 'desktop',
      message: 'Notified on this computer.',
    );
  }

  static String _shorten(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max)}…';

  /// A system notification (notify-send on Linux, osascript on macOS);
  /// elsewhere the app's own message is enough.
  static Future<void> sendDesktopNotification(String title, String body) async {
    try {
      if (Platform.isWindows) {
        // A tray notification (a toast on Windows 10/11); clicking it
        // brings VoxBar to the front.
        await const MethodChannel('com.voxbar.app/desktop_platform')
            .invokeMethod<bool>('showNotification', {
              'title': title,
              'body': body,
            });
      } else if (Platform.isLinux) {
        // Without notify-send (libnotify) this throws, and is skipped.
        final icon = p.join(
          p.dirname(Platform.resolvedExecutable),
          'data',
          'com.voxbar.voxbar.png',
        );
        await Process.run('notify-send', [
          '--app-name=VoxBar',
          if (File(icon).existsSync()) '--icon=$icon',
          title,
          body,
        ]).timeout(const Duration(seconds: 5));
      } else if (Platform.isMacOS) {
        // VoxBar's own notification; Script Editor's when it may not post.
        var shown = false;
        try {
          shown =
              await const MethodChannel('com.voxbar.app/desktop_platform')
                  .invokeMethod<bool>('showNotification', {
                    'title': title,
                    'body': body,
                  }) ==
              true;
        } catch (_) {}
        if (shown) return;
        String esc(String s) => s
            .replaceAll('\\', '\\\\')
            .replaceAll('"', '\\"')
            .replaceAll('\r', ' ')
            .replaceAll('\n', ' ');
        await Process.run('osascript', [
          '-e',
          'display notification "${esc(body)}" with title "${esc(title)}"',
        ]).timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      // Notifications are best effort.
    }
  }

  /// Checks that [destination] is set up: the folder can be written, the
  /// Telegram bot answers, the URLs are valid. Returns what was found.
  Future<String> testDestination({
    required Destination destination,
    required WorkspaceSettings settings,
  }) async {
    switch (destination.kind) {
      case DestinationKind.folder:
      case DestinationKind.obsidian:
        final path = destination.endpointOrPath.trim();
        if (path.isEmpty) throw ArgumentError('Choose a folder first.');
        await Directory(path).create(recursive: true);
        return 'Folder is ready.';
      case DestinationKind.desktop:
        await sendDesktopNotification('VoxBar', 'Notifications work.');
        return 'Sent a test notification.';
      case DestinationKind.telegram:
        final bot = await probeTelegramBot(
          botToken: destination.apiToken,
          settings: settings,
        );
        return 'Connected to $bot.';
      case DestinationKind.notion:
        if (destination.apiToken.trim().isEmpty ||
            destination.databaseOrParentId.trim().isEmpty) {
          throw ArgumentError('Notion needs a token and a parent page id.');
        }
        return 'Notion is set up.';
      case DestinationKind.slack:
      case DestinationKind.teams:
      case DestinationKind.webhook:
        _validateHttpUrl(destination.endpointOrPath, destination.kind.label);
        return 'Webhook URL looks right.';
    }
  }

  Future<ConnectorPublishResult> _publishToObsidian({
    required Destination connector,
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
    required List<ContactRecord> contacts,
  }) async {
    final vaultRoot = connector.endpointOrPath.trim();
    if (vaultRoot.isEmpty) {
      throw ArgumentError('Obsidian vault folder path is required.');
    }
    final subfolder = connector.channelOrFolder.trim().isEmpty
        ? 'VoxBar Meetings'
        : connector.channelOrFolder.trim();
    final canonicalVault = p.canonicalize(vaultRoot);
    final canonicalTarget = p.canonicalize(p.join(canonicalVault, subfolder));
    if (canonicalTarget != canonicalVault &&
        !p.isWithin(canonicalVault, canonicalTarget)) {
      throw ArgumentError(
        'Obsidian subfolder escapes vault root: "$subfolder".',
      );
    }
    final targetDir = Directory(canonicalTarget);
    await targetDir.create(recursive: true);

    final datePrefix = session.createdAt.toIso8601String().split('T').first;
    final slug = _safeSlug(session.title);
    final shortId = session.id.length > 8
        ? session.id.substring(0, 8)
        : session.id;
    final fileName = '${datePrefix}_${slug.isEmpty ? shortId : slug}.md';
    final outFile = File(p.join(targetDir.path, fileName));

    final matchedSpeakers = turns.map((t) => t.speakerName.trim()).toSet();
    final wikiContacts = <String>{
      for (final c in contacts)
        if (matchedSpeakers.any(c.matchesSpeaker)) '[[${c.name}]]',
    };

    final safeTemplateTag = session.templateId
        .replaceAll(RegExp(r'[^\w-]+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    final md = StringBuffer()
      ..writeln('---')
      ..writeln('title: "${_escapeYamlDoubleQuoted(session.title)}"')
      ..writeln('voxbar_session_id: ${session.id}')
      ..writeln('date: ${session.createdAt.toIso8601String()}')
      ..writeln('source: ${session.audioMode.name}')
      ..writeln(
        'tags: [voxbar, meeting${safeTemplateTag.isEmpty ? '' : ', $safeTemplateTag'}]',
      )
      ..writeln('---')
      ..writeln()
      ..writeln('# ${session.title}')
      ..writeln();

    if (wikiContacts.isNotEmpty) {
      md.writeln('**Participants:** ${wikiContacts.join(', ')}');
      md.writeln();
    }

    if (session.summary != null) {
      md
        ..writeln('## Summary')
        ..writeln(session.summary!.toMarkdown(level: 3))
        ..writeln();
    }

    if (actionItems.isNotEmpty) {
      md.writeln('## Action Items');
      for (final item in actionItems) {
        final box = item.isDone ? 'x' : ' ';
        final owner = item.owner.isEmpty ? '' : ' — [[${item.owner}]]';
        md.writeln('- [$box] ${item.title}$owner');
      }
      md.writeln();
    }

    if (session.liveNotes.trim().isNotEmpty) {
      md
        ..writeln('## Notes')
        ..writeln(session.liveNotes.trim())
        ..writeln();
    }

    if (turns.isNotEmpty) {
      md.writeln('## Transcript');
      for (final t in turns) {
        md.writeln('- **${t.speakerName}** (`${t.timestampLabel}`): ${t.text}');
      }
    }

    final tmpFile = File(
      '${outFile.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    await tmpFile.writeAsString(md.toString(), flush: true);
    await tmpFile.rename(outFile.path);
    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: connector.kind,
      success: true,
      destinationRef: outFile.path,
      message: 'Exported Markdown note to Obsidian vault: ${outFile.path}',
    );
  }

  Future<ConnectorPublishResult> _publishToNotion({
    required Destination connector,
    required String endpoint,
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
  }) async {
    final parentId = connector.databaseOrParentId.trim();
    if (parentId.isEmpty) {
      throw ArgumentError('Notion target database_id or page_id is required.');
    }

    final children = <Map<String, dynamic>>[
      if (session.summary != null) ...[
        _notionHeading('Summary'),
        _notionParagraph(session.summary!.overview),
        for (final kp in session.summary!.takeaways) _notionBullet(kp),
      ],
      if (actionItems.isNotEmpty) ...[
        _notionHeading('Action Items'),
        for (final item in actionItems)
          {
            'object': 'block',
            'type': 'to_do',
            'to_do': {
              'rich_text': [
                {
                  'type': 'text',
                  'text': {
                    'content': item.owner.isEmpty
                        ? item.title
                        : '${item.title} (${item.owner})',
                  },
                },
              ],
              'checked': item.isDone,
            },
          },
      ],
      if (turns.isNotEmpty) ...[
        _notionHeading('Transcript Highlights'),
        for (final t in turns.take(25))
          _notionParagraph('[${t.timestampLabel}] ${t.speakerName}: ${t.text}'),
      ],
    ];

    // Notion API enforces a hard maximum of 100 children blocks per create request.
    final boundedChildren = children.length > 100
        ? children.sublist(0, 100)
        : children;

    final usePageParent =
        connector.channelOrFolder.trim().toLowerCase() == 'page';
    final payload = {
      'parent': usePageParent
          ? {'page_id': parentId}
          : {'database_id': parentId},
      'properties': {
        usePageParent ? 'title' : 'Name': {
          'title': [
            {
              'text': {
                'content': session.title.length > 1900
                    ? session.title.substring(0, 1900)
                    : session.title,
              },
            },
          ],
        },
      },
      'children': boundedChildren,
    };

    final resp = await _http
        .post(
          _validateHttpUrl(endpoint, 'Notion'),
          headers: {
            'Authorization': 'Bearer ${connector.apiToken}',
            'Notion-Version': '2022-06-28',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(payload),
        )
        .timeout(_httpTimeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Notion API export failed (${resp.statusCode}): ${resp.body}',
      );
    }

    String pageRef = endpoint;
    try {
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      pageRef = (decoded['url'] ?? decoded['id'] ?? endpoint).toString();
    } catch (_) {}

    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: connector.kind,
      success: true,
      destinationRef: pageRef,
      message: 'Created Notion page: $pageRef',
    );
  }

  Future<ConnectorPublishResult> _publishToSlack({
    required Destination connector,
    required String endpoint,
    required SessionRecord session,
    required List<ActionItem> actionItems,
  }) async {
    final overview = session.summary?.overview ?? 'Meeting recorded in VoxBar.';
    final tasksText = actionItems.isEmpty
        ? '_No open action items._'
        : actionItems
              .take(8)
              .map(
                (a) =>
                    '• ${a.isDone ? '✅' : '⬜'} *${a.title}*${a.owner.isEmpty ? '' : ' (${a.owner})'}',
              )
              .join('\n');

    // Slack Block Kit header plain_text is strictly capped at 150 characters.
    final slackHeader = session.title.length > 148
        ? '${session.title.substring(0, 145)}...'
        : session.title;
    final slackOverview = overview.length > 2900
        ? '${overview.substring(0, 2897)}...'
        : overview;
    final payload = {
      'text': 'VoxBar Summary: $slackHeader',
      'blocks': [
        {
          'type': 'header',
          'text': {'type': 'plain_text', 'text': slackHeader},
        },
        {
          'type': 'section',
          'text': {'type': 'mrkdwn', 'text': slackOverview},
        },
        {
          'type': 'section',
          'text': {'type': 'mrkdwn', 'text': '*Action Items*\n$tasksText'},
        },
      ],
    };

    final resp = await _http
        .post(
          _validateHttpUrl(endpoint, 'Slack'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(_httpTimeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Slack webhook failed (${resp.statusCode}): ${resp.body}',
      );
    }
    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: connector.kind,
      success: true,
      destinationRef: endpoint,
      message: 'Posted meeting summary to Slack.',
    );
  }

  Future<ConnectorPublishResult> _publishToTeams({
    required Destination connector,
    required String endpoint,
    required SessionRecord session,
    required List<ActionItem> actionItems,
  }) async {
    final overview = session.summary?.overview ?? 'Meeting recorded in VoxBar.';
    final payload = {
      '@type': 'MessageCard',
      '@context': 'https://schema.org/extensions',
      'summary': 'VoxBar Summary: ${session.title}',
      'themeColor': '2563EB',
      'title': session.title,
      'sections': [
        {
          'activityTitle': 'VoxBar Meeting Intelligence',
          'text': overview,
          'facts': [
            for (final a in actionItems.take(8))
              {'name': a.owner.isEmpty ? 'Task' : a.owner, 'value': a.title},
          ],
        },
      ],
    };

    final resp = await _http
        .post(
          _validateHttpUrl(endpoint, 'Microsoft Teams'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(_httpTimeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Microsoft Teams webhook failed (${resp.statusCode}): ${resp.body}',
      );
    }
    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: connector.kind,
      success: true,
      destinationRef: endpoint,
      message: 'Posted meeting summary to Microsoft Teams.',
    );
  }

  Future<ConnectorPublishResult> _publishToCustomWebhook({
    required Destination connector,
    required String endpoint,
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
  }) async {
    final payload = {
      'event': 'voxbar.session.exported',
      'session': {
        'id': session.id,
        'title': session.title,
        'startedAt': session.createdAt.toIso8601String(),
        'source': session.audioMode.name,
        'summary': session.summary?.toJson(),
      },
      'actionItems': actionItems.map((a) => a.toMap()).toList(),
      'transcriptTurns': turns.length,
    };
    final resp = await _http
        .post(
          _validateHttpUrl(endpoint, 'Custom Webhook'),
          headers: {
            'Content-Type': 'application/json',
            if (connector.apiToken.isNotEmpty)
              'Authorization': 'Bearer ${connector.apiToken}',
          },
          body: jsonEncode(payload),
        )
        .timeout(_httpTimeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Custom webhook failed (${resp.statusCode}): ${resp.body}',
      );
    }
    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: connector.kind,
      success: true,
      destinationRef: endpoint,
      message: 'Delivered JSON payload to custom webhook.',
    );
  }

  Map<String, dynamic> _notionHeading(String text) => {
    'object': 'block',
    'type': 'heading_2',
    'heading_2': {
      'rich_text': [
        {
          'type': 'text',
          'text': {'content': text},
        },
      ],
    },
  };

  Map<String, dynamic> _notionParagraph(String text) => {
    'object': 'block',
    'type': 'paragraph',
    'paragraph': {
      'rich_text': [
        {
          'type': 'text',
          'text': {
            'content': text.length > 1900 ? text.substring(0, 1900) : text,
          },
        },
      ],
    },
  };

  Map<String, dynamic> _notionBullet(String text) => {
    'object': 'block',
    'type': 'bulleted_list_item',
    'bulleted_list_item': {
      'rich_text': [
        {
          'type': 'text',
          'text': {'content': text},
        },
      ],
    },
  };

  // ---- Telegram Bot Connector (TalkBar telegram_probe / detect_chats / send) ----

  Future<ConnectorPublishResult> _publishToTelegram({
    required Destination connector,
    required String endpoint,
    required SessionRecord session,
    required List<ActionItem> actionItems,
  }) async {
    final token = connector.apiToken.trim();
    final chatId = connector.channelOrFolder.trim();
    if (token.isEmpty || chatId.isEmpty) {
      throw StateError(
        'Telegram connector requires Bot Token (apiToken) and Chat ID (channelOrFolder).',
      );
    }
    final buf = StringBuffer()
      ..writeln('*${_escapeTelegramMarkdown(session.title)}*')
      ..writeln();
    if (session.summary != null &&
        session.summary!.overview.trim().isNotEmpty) {
      buf.writeln(_escapeTelegramMarkdown(session.summary!.overview.trim()));
      if (session.summary!.takeaways.isNotEmpty) {
        buf.writeln();
        for (final t in session.summary!.takeaways.take(8)) {
          buf.writeln('• ${_escapeTelegramMarkdown(t)}');
        }
      }
    } else {
      buf.writeln('No summary generated yet.');
    }
    if (actionItems.isNotEmpty) {
      buf.writeln();
      buf.writeln('*Action Items*');
      for (final a in actionItems.take(12)) {
        final owner = a.owner.trim().isEmpty
            ? ''
            : ' (${_escapeTelegramMarkdown(a.owner)})';
        buf.writeln(
          '${a.isDone ? '✅' : '⬜'} ${_escapeTelegramMarkdown(a.title)}$owner',
        );
      }
    }
    var text = buf.toString();
    if (text.length > 3900) {
      text = '${text.substring(0, 3900)}\n...';
    }
    final uri = _validateHttpUrl(
      endpoint.isEmpty
          ? 'https://api.telegram.org/bot$token/sendMessage'
          : endpoint,
      'Telegram',
    );
    final resp = await _http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'chat_id': chatId,
            'text': text,
            'parse_mode': 'Markdown',
            'disable_web_page_preview': true,
          }),
        )
        .timeout(_httpTimeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Telegram sendMessage failed (${resp.statusCode}): ${resp.body}',
      );
    }
    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: DestinationKind.telegram,
      success: true,
      destinationRef: 'telegram:$chatId',
      message: 'Sent summary to Telegram chat $chatId.',
    );
  }

  /// Verifies a Telegram Bot token via `getMe` (respects Private AI Mode).
  Future<String> probeTelegramBot({
    required String botToken,
    required WorkspaceSettings settings,
    String? baseUrlOverride,
  }) async {
    final token = botToken.trim();
    if (token.isEmpty) {
      throw StateError('Telegram Bot Token is empty.');
    }
    final endpoint =
        '${baseUrlOverride ?? 'https://api.telegram.org'}/bot$token/getMe';
    if (settings.privateAiMode && !_isLoopback(endpoint)) {
      throw PrivateAiBlockedException('Telegram Bot Probe');
    }
    final resp = await _http
        .get(_validateHttpUrl(endpoint, 'Telegram'))
        .timeout(_httpTimeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Telegram getMe failed (${resp.statusCode}): ${resp.body}',
      );
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final result = decoded['result'] as Map<String, dynamic>? ?? const {};
    final username = (result['username'] as String?) ?? 'bot';
    final firstName = (result['first_name'] as String?) ?? username;
    return '@$username ($firstName)';
  }

  /// Discovers recent chat IDs that messaged the bot via `getUpdates`.
  Future<List<TelegramChatCandidate>> detectTelegramChats({
    required String botToken,
    required WorkspaceSettings settings,
    String? baseUrlOverride,
  }) async {
    final token = botToken.trim();
    if (token.isEmpty) {
      return const [];
    }
    final endpoint =
        '${baseUrlOverride ?? 'https://api.telegram.org'}/bot$token/getUpdates';
    if (settings.privateAiMode && !_isLoopback(endpoint)) {
      throw PrivateAiBlockedException('Telegram Chat Detection');
    }
    final resp = await _http
        .get(_validateHttpUrl(endpoint, 'Telegram'))
        .timeout(_httpTimeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError(
        'Telegram getUpdates failed (${resp.statusCode}): ${resp.body}',
      );
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final updates = decoded['result'] as List? ?? const [];
    final seen = <String, TelegramChatCandidate>{};
    for (final raw in updates) {
      if (raw is! Map) continue;
      final msg =
          raw['message'] ?? raw['channel_post'] ?? raw['edited_message'];
      if (msg is! Map) continue;
      final chat = msg['chat'];
      if (chat is! Map) continue;
      final id = chat['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final title =
          (chat['title'] as String?) ??
          [
            chat['first_name'],
            chat['last_name'],
          ].whereType<String>().join(' ').trim();
      seen[id] = TelegramChatCandidate(
        chatId: id,
        title: title.isEmpty ? 'Chat $id' : title,
        chatType: (chat['type'] as String?) ?? 'private',
        username: (chat['username'] as String?) ?? '',
      );
    }
    return seen.values.toList();
  }
}

/// Local detector for installed desktop AI tools (TalkBar `detect_installed_ai_tools`).
/// 100% local filesystem/PATH inspection — zero network calls.
class InstalledAiToolsDetector {
  static List<InstalledAiTool> detect({
    String? homeOverride,
    Map<String, String>? envOverride,
  }) {
    final env = envOverride ?? Platform.environment;
    final home = homeOverride ?? env['HOME'] ?? env['USERPROFILE'] ?? '';
    final appData = env['APPDATA'] ?? p.join(home, 'AppData', 'Roaming');
    final localAppData =
        env['LOCALAPPDATA'] ?? p.join(home, 'AppData', 'Local');

    bool existsAny(List<String> paths) {
      for (final candidate in paths) {
        if (candidate.isEmpty) continue;
        if (File(candidate).existsSync() || Directory(candidate).existsSync()) {
          return true;
        }
      }
      return false;
    }

    String firstExisting(List<String> paths) {
      for (final candidate in paths) {
        if (candidate.isEmpty) continue;
        if (File(candidate).existsSync() || Directory(candidate).existsSync()) {
          return candidate;
        }
      }
      return '';
    }

    final specs =
        <
          ({
            String id,
            String name,
            String category,
            bool supportsMcp,
            String mcpConfig,
            List<String> paths,
          })
        >[
          (
            id: 'claude_desktop',
            name: 'Claude Desktop',
            category: 'AI Assistant',
            supportsMcp: true,
            mcpConfig: Platform.isWindows
                ? p.join(appData, 'Claude', 'claude_desktop_config.json')
                : Platform.isMacOS
                ? p.join(
                    home,
                    'Library',
                    'Application Support',
                    'Claude',
                    'claude_desktop_config.json',
                  )
                : p.join(
                    home,
                    '.config',
                    'Claude',
                    'claude_desktop_config.json',
                  ),
            paths: [
              '/Applications/Claude.app',
              p.join(appData, 'Claude'),
              p.join(home, '.config', 'Claude'),
              p.join(home, 'Library', 'Application Support', 'Claude'),
            ],
          ),
          (
            id: 'cursor',
            name: 'Cursor IDE',
            category: 'AI Code Editor',
            supportsMcp: true,
            mcpConfig: p.join(home, '.cursor', 'mcp.json'),
            paths: [
              '/Applications/Cursor.app',
              p.join(home, '.cursor'),
              p.join(appData, 'Cursor'),
              p.join(localAppData, 'Programs', 'cursor'),
            ],
          ),
          (
            id: 'vscode',
            name: 'Visual Studio Code',
            category: 'Code Editor',
            supportsMcp: true,
            mcpConfig: p.join(home, '.vscode', 'mcp.json'),
            paths: [
              '/Applications/Visual Studio Code.app',
              '/usr/bin/code',
              p.join(home, '.vscode'),
              p.join(appData, 'Code'),
              p.join(localAppData, 'Programs', 'Microsoft VS Code'),
            ],
          ),
          (
            id: 'windsurf',
            name: 'Windsurf',
            category: 'AI Code Editor',
            supportsMcp: true,
            mcpConfig: p.join(home, '.codeium', 'windsurf', 'mcp_config.json'),
            paths: [
              '/Applications/Windsurf.app',
              p.join(home, '.codeium', 'windsurf'),
              p.join(appData, 'Windsurf'),
            ],
          ),
          (
            id: 'obsidian',
            name: 'Obsidian',
            category: 'Knowledge Vault',
            supportsMcp: false,
            mcpConfig: '',
            paths: [
              '/Applications/Obsidian.app',
              p.join(home, '.config', 'obsidian'),
              p.join(appData, 'obsidian'),
              p.join(localAppData, 'Obsidian'),
            ],
          ),
          (
            id: 'chatgpt',
            name: 'ChatGPT Desktop',
            category: 'AI Assistant',
            supportsMcp: false,
            mcpConfig: '',
            paths: [
              '/Applications/ChatGPT.app',
              p.join(localAppData, 'Packages'),
            ],
          ),
        ];

    return specs.map((spec) {
      final found = firstExisting(spec.paths);
      final installed = found.isNotEmpty || existsAny([spec.mcpConfig]);
      return InstalledAiTool(
        id: spec.id,
        name: spec.name,
        category: spec.category,
        installed: installed,
        detectedPath: found,
        mcpConfigPath: spec.mcpConfig,
        supportsMcp: spec.supportsMcp,
      );
    }).toList();
  }

  /// Generates a ready-to-paste MCP server configuration JSON pointing to
  /// VoxBar's local MCP endpoint (`http://127.0.0.1:<port>/mcp`).
  static String buildMcpConfigSnippet({int port = 37419, String? bearerToken}) {
    final config = {
      'mcpServers': {
        'voxbar': {
          'url': 'http://127.0.0.1:$port/mcp',
          if (bearerToken != null && bearerToken.isNotEmpty)
            'headers': {'Authorization': 'Bearer $bearerToken'},
        },
      },
    };
    return const JsonEncoder.withIndent('  ').convert(config);
  }
}
