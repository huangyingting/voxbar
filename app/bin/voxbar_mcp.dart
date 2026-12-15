import 'dart:convert';
import 'dart:io';

import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/services/mcp_server_service.dart';

/// Standalone stdio JSON-RPC 2.0 MCP server CLI: the same tools as the app's
/// local MCP server, for MCP clients that start a command.
///
/// Usage:
///   dart run bin/voxbar_mcp.dart --db /path/to/voxbar.db
Future<void> main(List<String> args) async {
  String? dbPath;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--db' && i + 1 < args.length) {
      dbPath = args[i + 1];
      i++;
    } else if (args[i] == '--help' || args[i] == '-h') {
      stderr.writeln('VoxBar MCP stdio server');
      stderr.writeln('Usage: dart run bin/voxbar_mcp.dart [--db <path>]');
      exit(0);
    }
  }

  final db = await LocalDatabase.open(customPath: dbPath, seedIfEmpty: false);
  final engine = VoxBarMcpEngine(db);

  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) continue;
      final resp = await engine.handleJsonRpc(decoded);
      if (resp != null) {
        stdout.writeln(jsonEncode(resp));
      }
    } catch (e) {
      stdout.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': null,
          'error': {'code': -32700, 'message': 'Parse error: $e'},
        }),
      );
    }
  }

  await db.close();
}
