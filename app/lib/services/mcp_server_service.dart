import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uuid/uuid.dart';

import '../data/local_database.dart';
import '../models/domain_models.dart';

/// Shared JSON-RPC 2.0 MCP tool engine exposing the exact 4 TalkBar 0.3.7
/// `talkbar-cli.exe` MCP operations under both VoxBar and TalkBar aliases:
///   - `voxbar_find` / `talkbar_find`
///   - `voxbar_read` / `talkbar_read`
///   - `voxbar_change` / `talkbar_change`
///   - `voxbar_delete` / `talkbar_delete`
///
/// Used both by the embedded loopback HTTP server (`McpServerService`) and
/// the standalone stdio CLI (`bin/voxbar_mcp.dart`).
class VoxBarMcpEngine {
  VoxBarMcpEngine(this._db);

  final LocalDatabase _db;
  static const _uuid = Uuid();

  static List<McpToolDescriptor> get toolDescriptors => const [
    McpToolDescriptor(
      name: 'voxbar_find',
      talkbarAlias: 'talkbar_find',
      description: 'Search sessions, notes, tasks, memories, projects, topics, or calendar events in the local VoxBar SQLite database.',
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {
            'type': 'string',
            'description':
                'Full-text or substring query (empty lists latest items).',
          },
          'kind': {
            'type': 'string',
            'enum': [
              'all',
              'sessions',
              'notes',
              'tasks',
              'memories',
              'projects',
              'topics',
              'calendar',
            ],
            'default': 'all',
          },
          'limit': {'type': 'integer', 'default': 15},
        },
      },
    ),
    McpToolDescriptor(
      name: 'voxbar_read',
      talkbarAlias: 'talkbar_read',
      description: 'Read the full details of a session (including transcript turns & summary), note, task, memory card, or folder by ID.',
      inputSchema: {
        'type': 'object',
        'required': ['kind', 'id'],
        'properties': {
          'kind': {
            'type': 'string',
            'enum': ['session', 'note', 'task', 'memory', 'project'],
          },
          'id': {'type': 'string'},
        },
      },
    ),
    McpToolDescriptor(
      name: 'voxbar_change',
      talkbarAlias: 'talkbar_change',
      description: 'Create or update a local note, task, memory card, or topic in VoxBar.',
      inputSchema: {
        'type': 'object',
        'required': ['kind'],
        'properties': {
          'kind': {
            'type': 'string',
            'enum': ['note', 'task', 'memory', 'topic'],
          },
          'id': {'type': 'string'},
          'title': {'type': 'string'},
          'content': {'type': 'string'},
          'status': {'type': 'string'},
          'owner': {'type': 'string'},
          'priority': {'type': 'string'},
          'category': {'type': 'string'},
        },
      },
    ),
    McpToolDescriptor(
      name: 'voxbar_delete',
      talkbarAlias: 'talkbar_delete',
      description: 'Soft-delete or remove a local note, task, memory card, session, or topic by ID.',
      inputSchema: {
        'type': 'object',
        'required': ['kind', 'id'],
        'properties': {
          'kind': {
            'type': 'string',
            'enum': ['note', 'task', 'memory', 'session', 'topic'],
          },
          'id': {'type': 'string'},
        },
      },
    ),
  ];

  Future<Map<String, dynamic>?> handleJsonRpc(
    Map<String, dynamic> request,
  ) async {
    final id = request['id'];
    final method = request['method'] as String?;
    final params =
        (request['params'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};

    if (method == null) {
      return _error(id, -32600, 'Invalid Request: missing method');
    }

    // Notifications without ID return null (no response frame in JSON-RPC 2.0)
    if (method == 'notifications/initialized' || method == 'initialized') {
      return id == null ? null : _ok(id, {});
    }

    switch (method) {
      case 'initialize':
        return _ok(id, {
          'protocolVersion': '2024-11-05',
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': 'voxbar-mcp', 'version': '6.0.0'},
        });
      case 'ping':
        return _ok(id, {});
      case 'tools/list':
        final tools = <Map<String, dynamic>>[];
        for (final t in toolDescriptors) {
          tools.add({
            'name': t.name,
            'description': t.description,
            'inputSchema': t.inputSchema,
          });
          tools.add({
            'name': t.talkbarAlias,
            'description': '${t.description} (TalkBar 0.3.7 alias)',
            'inputSchema': t.inputSchema,
          });
        }
        return _ok(id, {'tools': tools});
      case 'tools/call':
        final toolName = (params['name'] as String?) ?? '';
        final args =
            (params['arguments'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{};
        try {
          final payload = await _callTool(toolName, args);
          return _ok(id, {
            'content': [
              {
                'type': 'text',
                'text': const JsonEncoder.withIndent('  ').convert(payload),
              },
            ],
            'isError': false,
          });
        } catch (e) {
          return _ok(id, {
            'content': [
              {'type': 'text', 'text': 'Error: $e'},
            ],
            'isError': true,
          });
        }
      default:
        return _error(id, -32601, 'Method not found: $method');
    }
  }

  Future<Map<String, dynamic>> _callTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    switch (name) {
      case 'voxbar_find':
      case 'talkbar_find':
        return _toolFind(args);
      case 'voxbar_read':
      case 'talkbar_read':
        return _toolRead(args);
      case 'voxbar_change':
      case 'talkbar_change':
        return _toolChange(args);
      case 'voxbar_delete':
      case 'talkbar_delete':
        return _toolDelete(args);
      default:
        throw ArgumentError('Unknown MCP tool: $name');
    }
  }

  Future<Map<String, dynamic>> _toolFind(Map<String, dynamic> args) async {
    final query = ((args['query'] as String?) ?? '').trim().toLowerCase();
    final kind = ((args['kind'] as String?) ?? 'all').toLowerCase();
    final limit = ((args['limit'] as num?)?.toInt() ?? 15).clamp(1, 100);
    final results = <Map<String, dynamic>>[];

    if (kind == 'all' && query.isNotEmpty) {
      final hits = await _db.searchWorkspace(query, limit: limit);
      for (final h in hits.take(limit)) {
        results.add({
          'kind': h.entityType,
          'id': h.entityId,
          'title': h.title,
          'snippet': h.snippet,
        });
      }
      return {
        'query': query,
        'kind': kind,
        'count': results.length,
        'items': results,
      };
    }

    if (kind == 'all' || kind == 'sessions') {
      final sessions = await _db.listSessions();
      for (final s in sessions.where((s) => !s.isTrashed)) {
        if (query.isEmpty ||
            s.title.toLowerCase().contains(query) ||
            s.liveNotes.toLowerCase().contains(query)) {
          results.add({
            'kind': 'session',
            'id': s.id,
            'title': s.title,
            'status': s.status.name,
            'createdAt': s.createdAt.toIso8601String(),
          });
        }
      }
    }
    if (kind == 'all' || kind == 'notes') {
      final notes = await _db.listNotes();
      for (final n in notes.where((n) => !n.isDeleted)) {
        if (query.isEmpty ||
            n.title.toLowerCase().contains(query) ||
            n.content.toLowerCase().contains(query)) {
          results.add({
            'kind': 'note',
            'id': n.id,
            'title': n.title,
            'snippet': n.content.length > 160
                ? '${n.content.substring(0, 160)}…'
                : n.content,
          });
        }
      }
    }
    if (kind == 'all' || kind == 'tasks') {
      final tasks = await _db.listActionItems();
      for (final t in tasks) {
        if (query.isEmpty ||
            t.title.toLowerCase().contains(query) ||
            t.owner.toLowerCase().contains(query)) {
          results.add({
            'kind': 'task',
            'id': t.id,
            'title': t.title,
            'status': t.status.name,
            'priority': t.priority.name,
            'owner': t.owner,
          });
        }
      }
    }
    if (kind == 'all' || kind == 'memories') {
      final cards = await _db.listKnowledgeCards();
      for (final c in cards) {
        if (query.isEmpty ||
            c.title.toLowerCase().contains(query) ||
            c.body.toLowerCase().contains(query)) {
          results.add({
            'kind': 'memory',
            'id': c.id,
            'title': c.title,
            'category': c.category.name,
            'lifecycle': c.lifecycleStatus.name,
            'body': c.body,
          });
        }
      }
    }
    if (kind == 'all' || kind == 'projects') {
      final projects = await _db.listProjects();
      for (final pr in projects.where((p) => !p.isTrashed)) {
        if (query.isEmpty || pr.name.toLowerCase().contains(query)) {
          results.add({
            'kind': 'project',
            'id': pr.id,
            'name': pr.name,
            'description': pr.description,
          });
        }
      }
    }
    if (kind == 'all' || kind == 'topics') {
      final topics = await _db.listTopics();
      for (final tp in topics) {
        if (query.isEmpty || tp.name.toLowerCase().contains(query)) {
          results.add({
            'kind': 'topic',
            'id': tp.id,
            'name': tp.name,
            'description': tp.description,
          });
        }
      }
    }
    if (kind == 'all' || kind == 'calendar') {
      final events = await _db.listCalendarEvents();
      for (final ev in events) {
        if (query.isEmpty || ev.title.toLowerCase().contains(query)) {
          results.add({
            'kind': 'calendar',
            'id': ev.id,
            'title': ev.title,
            'startsAt': ev.startsAt.toIso8601String(),
            'status': ev.occurrenceStatus,
          });
        }
      }
    }

    final limited = results.take(limit).toList();
    return {
      'query': query,
      'kind': kind,
      'count': limited.length,
      'items': limited,
    };
  }

  Future<Map<String, dynamic>> _toolRead(Map<String, dynamic> args) async {
    final kind = (args['kind'] as String?) ?? '';
    final id = (args['id'] as String?) ?? '';
    if (id.isEmpty) throw ArgumentError('Missing id');

    switch (kind) {
      case 'session':
        final sessions = await _db.listSessions();
        final s = sessions.where((e) => e.id == id).firstOrNull;
        if (s == null) throw StateError('Session not found: $id');
        final turns = await _db.listTurns(id);
        return {
          'kind': 'session',
          'id': s.id,
          'title': s.title,
          'status': s.status.name,
          'createdAt': s.createdAt.toIso8601String(),
          'liveNotes': s.liveNotes,
          'summary': s.summary?.toJson(),
          'turns': turns
              .map(
                (t) => {
                  'id': t.id,
                  'speaker': t.speakerName,
                  'startSeconds': t.startSeconds,
                  'text': t.text,
                },
              )
              .toList(),
        };
      case 'note':
        final notes = await _db.listNotes();
        final n = notes.where((e) => e.id == id).firstOrNull;
        if (n == null) throw StateError('Note not found: $id');
        return {
          'kind': 'note',
          'id': n.id,
          'title': n.title,
          'content': n.content,
          'tags': n.tags,
          'attachments': n.attachments.map((a) => a.toJson()).toList(),
          'isDeleted': n.isDeleted,
        };
      case 'task':
        final tasks = await _db.listActionItems();
        final t = tasks.where((e) => e.id == id).firstOrNull;
        if (t == null) throw StateError('Task not found: $id');
        return {
          'kind': 'task',
          'id': t.id,
          'title': t.title,
          'detail': t.detail,
          'owner': t.owner,
          'status': t.status.name,
          'priority': t.priority.name,
          'boardColumn': t.boardColumn.name,
        };
      case 'memory':
        final cards = await _db.listKnowledgeCards();
        final c = cards.where((e) => e.id == id).firstOrNull;
        if (c == null) throw StateError('Memory not found: $id');
        return {
          'kind': 'memory',
          'id': c.id,
          'title': c.title,
          'body': c.body,
          'category': c.category.name,
          'lifecycle': c.lifecycleStatus.name,
          'confidence': c.confidence,
          'scope': c.scope.name,
        };
      case 'project':
        final projects = await _db.listProjects();
        final pr = projects.where((e) => e.id == id).firstOrNull;
        if (pr == null) throw StateError('Project not found: $id');
        return {
          'kind': 'project',
          'id': pr.id,
          'name': pr.name,
          'description': pr.description,
        };
      default:
        throw ArgumentError('Unsupported read kind: $kind');
    }
  }

  Future<Map<String, dynamic>> _toolChange(Map<String, dynamic> args) async {
    final kind = (args['kind'] as String?) ?? '';
    final now = DateTime.now();
    switch (kind) {
      case 'note':
        final id =
            (args['id'] as String?) ?? 'note_mcp_${_uuid.v4().substring(0, 8)}';
        final existing = (await _db.listNotes())
            .where((n) => n.id == id)
            .firstOrNull;
        final note = existing != null
            ? existing.copyWith(
                title: (args['title'] as String?) ?? existing.title,
                content: (args['content'] as String?) ?? existing.content,
                updatedAt: now,
              )
            : NoteRecord(
                id: id,
                title: (args['title'] as String?) ?? 'Untitled MCP Note',
                content: (args['content'] as String?) ?? '',
                createdAt: now,
                updatedAt: now,
              );
        await _db.upsertNote(note);
        return {'status': 'saved', 'kind': 'note', 'id': note.id};
      case 'task':
        final id =
            (args['id'] as String?) ?? 'task_mcp_${_uuid.v4().substring(0, 8)}';
        final existing = (await _db.listActionItems())
            .where((t) => t.id == id)
            .firstOrNull;
        final statusName = args['status'] as String?;
        final prioName = args['priority'] as String?;
        final task = existing != null
            ? existing.copyWith(
                title: (args['title'] as String?) ?? existing.title,
                detail: (args['content'] as String?) ?? existing.detail,
                owner: (args['owner'] as String?) ?? existing.owner,
                status: statusName == null
                    ? existing.status
                    : ActionItemStatus.values.firstWhere(
                        (s) => s.name == statusName,
                        orElse: () => existing.status,
                      ),
                priority: prioName == null
                    ? existing.priority
                    : ActionItemPriority.values.firstWhere(
                        (p) => p.name == prioName,
                        orElse: () => existing.priority,
                      ),
              )
            : ActionItem(
                id: id,
                kind: ActionItemKind.task,
                title: (args['title'] as String?) ?? 'New MCP Task',
                detail: (args['content'] as String?) ?? '',
                owner: (args['owner'] as String?) ?? '',
                status: statusName == null
                    ? ActionItemStatus.open
                    : ActionItemStatus.values.firstWhere(
                        (s) => s.name == statusName,
                        orElse: () => ActionItemStatus.open,
                      ),
                priority: prioName == null
                    ? ActionItemPriority.medium
                    : ActionItemPriority.values.firstWhere(
                        (p) => p.name == prioName,
                        orElse: () => ActionItemPriority.medium,
                      ),
                createdAt: now,
              );
        await _db.upsertActionItem(task);
        return {'status': 'saved', 'kind': 'task', 'id': task.id};
      case 'memory':
        final id =
            (args['id'] as String?) ?? 'card_mcp_${_uuid.v4().substring(0, 8)}';
        final catName = args['category'] as String?;
        final card = KnowledgeCard(
          id: id,
          title: (args['title'] as String?) ?? 'MCP Memory',
          body: (args['content'] as String?) ?? '',
          category: KnowledgeCategory.values.firstWhere(
            (c) => c.name == catName,
            orElse: () => KnowledgeCategory.fact,
          ),
          lifecycleStatus: MemoryLifecycleStatus.active,
          createdAt: now,
        );
        await _db.upsertKnowledgeCard(card);
        return {'status': 'saved', 'kind': 'memory', 'id': card.id};
      case 'topic':
        final id =
            (args['id'] as String?) ??
            'topic_mcp_${_uuid.v4().substring(0, 8)}';
        final topic = TopicRecord(
          id: id,
          name: (args['title'] as String?) ?? 'New Topic',
          description: (args['content'] as String?) ?? '',
          createdAt: now,
        );
        await _db.upsertTopic(topic);
        return {'status': 'saved', 'kind': 'topic', 'id': topic.id};
      default:
        throw ArgumentError('Unsupported change kind: $kind');
    }
  }

  Future<Map<String, dynamic>> _toolDelete(Map<String, dynamic> args) async {
    final kind = (args['kind'] as String?) ?? '';
    final id = (args['id'] as String?) ?? '';
    if (id.isEmpty) throw ArgumentError('Missing id');

    switch (kind) {
      case 'note':
        await _db.deleteNote(id);
        return {'status': 'deleted', 'kind': 'note', 'id': id};
      case 'task':
        await _db.deleteActionItem(id);
        return {'status': 'deleted', 'kind': 'task', 'id': id};
      case 'memory':
        await _db.deleteKnowledgeCard(id);
        return {'status': 'deleted', 'kind': 'memory', 'id': id};
      case 'session':
        final sessions = await _db.listSessions();
        final s = sessions.where((e) => e.id == id).firstOrNull;
        if (s != null) {
          await _db.upsertSession(s.copyWith(isTrashed: true));
        }
        return {'status': 'trashed', 'kind': 'session', 'id': id};
      case 'topic':
        await _db.deleteTopic(id);
        return {'status': 'deleted', 'kind': 'topic', 'id': id};
      default:
        throw ArgumentError('Unsupported delete kind: $kind');
    }
  }

  Map<String, dynamic> _ok(Object? id, Map<String, dynamic> result) => {
    'jsonrpc': '2.0',
    'id': id,
    'result': result,
  };

  Map<String, dynamic> _error(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };
}

/// Embedded loopback HTTP JSON-RPC 2.0 MCP server (`127.0.0.1:<port>/mcp`)
/// + Claude Desktop / Cursor JSON config snippet generator.
class McpServerService {
  McpServerService(this._db, {this.onMutated, this.authToken});

  static const int maxRequestBodyBytes = 4 * 1024 * 1024; // 4 MiB

  final LocalDatabase _db;
  final Future<void> Function()? onMutated;
  final String? authToken;
  HttpServer? _server;
  int _port = 41892;
  int _handledRequests = 0;

  bool get isRunning => _server != null;
  int get port => _server?.port ?? _port;
  int get handledRequests => _handledRequests;
  String get endpointUrl => 'http://127.0.0.1:$port/mcp';

  static bool _isLoopbackHost(String? host) =>
      host == '127.0.0.1' || host == 'localhost' || host == '::1';

  /// The status to refuse a request with, or null to serve it: the Host must
  /// be this machine, an Origin (sent by browsers) must be local too, and a
  /// POST must be JSON (which a web page can't send without asking first).
  @visibleForTesting
  static int? requestRefusal({
    required String? host,
    required String? origin,
    required String method,
    required String? contentType,
  }) {
    if (!_isLoopbackHost(host)) return HttpStatus.forbidden;
    if (origin != null && !_isLoopbackHost(Uri.tryParse(origin)?.host)) {
      return HttpStatus.forbidden;
    }
    if (method == 'POST' && contentType != 'application/json') {
      return HttpStatus.unsupportedMediaType;
    }
    return null;
  }

  static bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) return false;
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }

  Future<int> start({int port = 41892}) async {
    if (_server != null) return _server!.port;
    _port = port;
    final engine = VoxBarMcpEngine(_db);
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server!.listen((HttpRequest req) async {
      try {
        req.response.headers
          ..contentType = ContentType.json
          ..set('Access-Control-Allow-Origin', 'http://127.0.0.1')
          ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
          ..set('Access-Control-Allow-Headers', 'Content-Type, Authorization');

        // Only local MCP clients: a web page the user has open can send
        // requests to 127.0.0.1 too (with its Origin, or through DNS
        // rebinding with its own Host), and must not reach the notes.
        final refusal = requestRefusal(
          host: req.headers.host,
          origin: req.headers.value('origin'),
          method: req.method,
          contentType: req.headers.contentType?.mimeType,
        );
        if (refusal != null) {
          req.response.statusCode = refusal;
          req.response.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': null,
              'error': {'code': -32003, 'message': 'Forbidden'},
            }),
          );
          await req.response.close();
          return;
        }

        if (req.method == 'OPTIONS') {
          req.response.statusCode = HttpStatus.noContent;
          await req.response.close();
          return;
        }

        if (req.method == 'GET' && req.uri.path == '/health') {
          req.response.write(
            jsonEncode({
              'status': 'ok',
              'server': 'voxbar-mcp',
              'version': '6.0.0',
              'authRequired': authToken != null && authToken!.isNotEmpty,
              'tools': VoxBarMcpEngine.toolDescriptors
                  .map((t) => t.name)
                  .toList(),
            }),
          );
          await req.response.close();
          return;
        }

        if (authToken != null && authToken!.isNotEmpty) {
          final authHeader =
              req.headers.value(HttpHeaders.authorizationHeader) ?? '';
          final expected = 'Bearer ${authToken!}';
          if (!_constantTimeEquals(authHeader, expected)) {
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.write(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': null,
                'error': {'code': -32001, 'message': 'Unauthorized'},
              }),
            );
            await req.response.close();
            return;
          }
        }

        if (req.method != 'POST' ||
            (req.uri.path != '/mcp' && req.uri.path != '/')) {
          req.response.statusCode = HttpStatus.notFound;
          req.response.write(jsonEncode({'error': 'Use POST /mcp'}));
          await req.response.close();
          return;
        }

        final builder = BytesBuilder(copy: false);
        var tooLarge = false;
        await for (final chunk in req) {
          if (builder.length + chunk.length > maxRequestBodyBytes) {
            tooLarge = true;
            break;
          }
          builder.add(chunk);
        }
        if (tooLarge) {
          req.response.statusCode = HttpStatus.requestEntityTooLarge;
          req.response.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': null,
              'error': {
                'code': -32600,
                'message': 'Request body exceeds 4 MiB limit',
              },
            }),
          );
          await req.response.close();
          return;
        }

        final Object? decoded;
        try {
          decoded = jsonDecode(utf8.decode(builder.takeBytes()));
        } on FormatException catch (e) {
          req.response.statusCode = HttpStatus.badRequest;
          req.response.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': null,
              'error': {'code': -32700, 'message': 'Parse error: ${e.message}'},
            }),
          );
          await req.response.close();
          return;
        }

        if (decoded is List) {
          if (decoded.isEmpty) {
            req.response.statusCode = HttpStatus.badRequest;
            req.response.write(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': null,
                'error': {'code': -32600, 'message': 'Empty batch request'},
              }),
            );
            await req.response.close();
            return;
          }
          final responses = <Map<String, dynamic>>[];
          var mutated = false;
          for (final item in decoded) {
            if (item is! Map<String, dynamic>) {
              responses.add({
                'jsonrpc': '2.0',
                'id': null,
                'error': {'code': -32600, 'message': 'Invalid Request'},
              });
              continue;
            }
            _handledRequests++;
            final resp = await engine.handleJsonRpc(item);
            if (_isMutatingCall(item)) mutated = true;
            if (resp != null) responses.add(resp);
          }
          if (mutated) await onMutated?.call();
          if (responses.isEmpty) {
            req.response.statusCode = HttpStatus.accepted;
          } else {
            req.response.write(jsonEncode(responses));
          }
          await req.response.close();
          return;
        }

        if (decoded is! Map<String, dynamic>) {
          req.response.statusCode = HttpStatus.badRequest;
          req.response.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': null,
              'error': {'code': -32600, 'message': 'Expected JSON object'},
            }),
          );
          await req.response.close();
          return;
        }

        _handledRequests++;
        final resp = await engine.handleJsonRpc(decoded);
        if (_isMutatingCall(decoded)) {
          await onMutated?.call();
        }

        if (resp == null) {
          req.response.statusCode = HttpStatus.accepted;
        } else {
          req.response.write(jsonEncode(resp));
        }
        await req.response.close();
      } catch (e) {
        req.response.statusCode = HttpStatus.internalServerError;
        req.response.write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': null,
            'error': {'code': -32603, 'message': '$e'},
          }),
        );
        await req.response.close();
      }
    });
    return _server!.port;
  }

  bool _isMutatingCall(Map<String, dynamic> decoded) {
    final method = decoded['method'] as String?;
    if (method != 'tools/call') return false;
    final toolName = ((decoded['params'] as Map?)?['name'] as String?) ?? '';
    return toolName.contains('change') || toolName.contains('delete');
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  /// Generates Claude Desktop (`claude_desktop_config.json`) snippet for both
  /// stdio CLI (`dart run bin/voxbar_mcp.dart`) and loopback HTTP endpoint.
  String buildClaudeDesktopSnippet({required String dbPath}) {
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'voxbar': {
          'command': 'dart',
          'args': ['run', 'bin/voxbar_mcp.dart', '--db', dbPath],
        },
      },
    });
  }

  /// Generates Cursor (`.cursor/mcp.json`) snippet pointing at the loopback
  /// HTTP JSON-RPC endpoint.
  String buildCursorSnippet() {
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'voxbar-http': {'url': endpointUrl},
      },
    });
  }
}
