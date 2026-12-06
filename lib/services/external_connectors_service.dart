import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../models/domain_models.dart';
import 'ai_router_service.dart';

class ConnectorPublishResult {
  const ConnectorPublishResult({
    required this.connectorId,
    required this.kind,
    required this.success,
    required this.destinationRef,
    required this.message,
  });

  final String connectorId;
  final ExternalConnectorKind kind;
  final bool success;
  final String destinationRef;
  final String message;
}

/// Real external export connectors for VoxBar:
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

  void dispose() {
    _http.close();
  }

  static bool _isLoopback(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final h = uri.host.toLowerCase();
    return h == 'localhost' || h == '127.0.0.1' || h == '::1';
  }

  Future<ConnectorPublishResult> publishSession({
    required ExternalConnectorRecord connector,
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
    required List<ContactRecord> contacts,
    required WorkspaceSettings settings,
  }) async {
    if (connector.kind == ExternalConnectorKind.obsidian) {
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
      case ExternalConnectorKind.notion:
        return _publishToNotion(
          connector: connector,
          endpoint: endpoint,
          session: session,
          turns: turns,
          actionItems: actionItems,
        );
      case ExternalConnectorKind.slack:
        return _publishToSlack(
          connector: connector,
          endpoint: endpoint,
          session: session,
          actionItems: actionItems,
        );
      case ExternalConnectorKind.teams:
        return _publishToTeams(
          connector: connector,
          endpoint: endpoint,
          session: session,
          actionItems: actionItems,
        );
      case ExternalConnectorKind.webhook:
        return _publishToCustomWebhook(
          connector: connector,
          endpoint: endpoint,
          session: session,
          turns: turns,
          actionItems: actionItems,
        );
      case ExternalConnectorKind.obsidian:
        throw StateError('Handled above');
    }
  }

  String _resolveEndpoint(ExternalConnectorRecord connector) {
    if (connector.endpointOrPath.trim().isNotEmpty) {
      return connector.endpointOrPath.trim();
    }
    if (connector.kind == ExternalConnectorKind.notion) {
      return 'https://api.notion.com/v1/pages';
    }
    return connector.endpointOrPath.trim();
  }

  Future<ConnectorPublishResult> _publishToObsidian({
    required ExternalConnectorRecord connector,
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
    final targetDir = Directory(p.join(vaultRoot, subfolder));
    await targetDir.create(recursive: true);

    final datePrefix = session.createdAt.toIso8601String().split('T').first;
    final slug = session.title
        .replaceAll(RegExp(r'[^a-zA-Z0-9 _-]+'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '-');
    final fileName =
        '${datePrefix}_${slug.isEmpty ? session.id.substring(0, 8) : slug}.md';
    final outFile = File(p.join(targetDir.path, fileName));

    final matchedSpeakers = turns.map((t) => t.speakerName.trim()).toSet();
    final wikiContacts = <String>{
      for (final c in contacts)
        if (matchedSpeakers.any(c.matchesSpeaker)) '[[${c.name}]]',
    };

    final md = StringBuffer()
      ..writeln('---')
      ..writeln('title: "${session.title.replaceAll('"', r'\"')}"')
      ..writeln('voxbar_session_id: ${session.id}')
      ..writeln('date: ${session.createdAt.toIso8601String()}')
      ..writeln('source: ${session.audioMode.name}')
      ..writeln('tags: [voxbar, meeting, ${session.templateId}]')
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
        ..writeln(session.summary!.overview)
        ..writeln();
      if (session.summary!.takeaways.isNotEmpty) {
        md.writeln('## Key Takeaways');
        for (final kp in session.summary!.takeaways) {
          md.writeln('- $kp');
        }
        md.writeln();
      }
      if (session.summary!.decisions.isNotEmpty) {
        md.writeln('## Decisions');
        for (final d in session.summary!.decisions) {
          md.writeln('- $d');
        }
        md.writeln();
      }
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

    await outFile.writeAsString(md.toString(), flush: true);
    return ConnectorPublishResult(
      connectorId: connector.id,
      kind: connector.kind,
      success: true,
      destinationRef: outFile.path,
      message: 'Exported Markdown note to Obsidian vault: ${outFile.path}',
    );
  }

  Future<ConnectorPublishResult> _publishToNotion({
    required ExternalConnectorRecord connector,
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

    final payload = {
      'parent': {'database_id': parentId},
      'properties': {
        'Name': {
          'title': [
            {
              'text': {'content': session.title},
            },
          ],
        },
      },
      'children': children,
    };

    final resp = await _http.post(
      Uri.parse(endpoint),
      headers: {
        'Authorization': 'Bearer ${connector.apiToken}',
        'Notion-Version': '2022-06-28',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );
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
    required ExternalConnectorRecord connector,
    required String endpoint,
    required SessionRecord session,
    required List<ActionItem> actionItems,
  }) async {
    final overview =
        session.summary?.overview ?? 'Meeting recorded in VoxBar.';
    final tasksText = actionItems.isEmpty
        ? '_No open action items._'
        : actionItems
            .take(8)
            .map((a) => '• ${a.isDone ? '✅' : '⬜'} *${a.title}*${a.owner.isEmpty ? '' : ' (${a.owner})'}')
            .join('\n');

    final payload = {
      'text': 'VoxBar Summary: ${session.title}',
      'blocks': [
        {
          'type': 'header',
          'text': {'type': 'plain_text', 'text': session.title},
        },
        {
          'type': 'section',
          'text': {'type': 'mrkdwn', 'text': overview},
        },
        {
          'type': 'section',
          'text': {'type': 'mrkdwn', 'text': '*Action Items*\n$tasksText'},
        },
      ],
    };

    final resp = await _http.post(
      Uri.parse(endpoint),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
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
    required ExternalConnectorRecord connector,
    required String endpoint,
    required SessionRecord session,
    required List<ActionItem> actionItems,
  }) async {
    final overview =
        session.summary?.overview ?? 'Meeting recorded in VoxBar.';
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
              {
                'name': a.owner.isEmpty ? 'Task' : a.owner,
                'value': a.title,
              },
          ],
        },
      ],
    };

    final resp = await _http.post(
      Uri.parse(endpoint),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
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
    required ExternalConnectorRecord connector,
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
    final resp = await _http.post(
      Uri.parse(endpoint),
      headers: {
        'Content-Type': 'application/json',
        if (connector.apiToken.isNotEmpty)
          'Authorization': 'Bearer ${connector.apiToken}',
      },
      body: jsonEncode(payload),
    );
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
              'text': {'content': text.length > 1900 ? text.substring(0, 1900) : text},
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
}
