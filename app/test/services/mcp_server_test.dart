import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/services/mcp_server_service.dart';

import '../support/temp_dir.dart';

/// The local MCP server serves local MCP clients only. A web page the user
/// has open can reach 127.0.0.1 too: with its own Origin, through DNS
/// rebinding (its own Host name), or with a "simple" text/plain POST that
/// skips the browser's preflight. None of them may read or change notes.
void main() {
  group('requestRefusal', () {
    int? refusal({
      String? host = '127.0.0.1',
      String? origin,
      String method = 'POST',
      String? type = 'application/json',
    }) => McpServerService.requestRefusal(
      host: host,
      origin: origin,
      method: method,
      contentType: type,
    );

    test('local clients are served', () {
      expect(refusal(), isNull);
      expect(refusal(host: 'localhost'), isNull);
      expect(refusal(origin: 'http://127.0.0.1:5173'), isNull);
      expect(refusal(origin: 'http://localhost'), isNull);
      expect(refusal(method: 'GET', type: null), isNull);
    });

    test('web pages are refused', () {
      expect(refusal(origin: 'https://evil.example'), HttpStatus.forbidden);
      expect(refusal(origin: 'null'), HttpStatus.forbidden);
      expect(refusal(host: 'evil.example'), HttpStatus.forbidden);
      expect(refusal(host: null), HttpStatus.forbidden);
      expect(refusal(type: 'text/plain'), HttpStatus.unsupportedMediaType);
      expect(refusal(type: null), HttpStatus.unsupportedMediaType);
    });
  });

  group('the running server', () {
    late Directory dir;
    late LocalDatabase db;
    late McpServerService server;
    late Uri endpoint;
    final call = jsonEncode({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/list',
      'params': {},
    });

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('voxbar_mcp_');
      db = await LocalDatabase.open(
        customPath: p.join(dir.path, 'mcp.db'),
        seedIfEmpty: false,
      );
      server = McpServerService(db);
      endpoint = Uri.parse(
        'http://127.0.0.1:${await server.start(port: 0)}/mcp',
      );
    });

    tearDown(() async {
      await server.stop();
      await db.close();
      await deleteTempDir(dir);
    });

    Future<int> post({
      Map<String, String> headers = const {},
      String type = 'application/json',
      String? body,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.postUrl(endpoint);
        req.headers.set(HttpHeaders.contentTypeHeader, type);
        headers.forEach(req.headers.set);
        req.write(body ?? call);
        final res = await req.close();
        await res.drain<void>();
        return res.statusCode;
      } finally {
        client.close(force: true);
      }
    }

    test('an MCP client is answered', () async {
      expect(await post(), HttpStatus.ok);
    });

    test('a page on another origin is refused', () async {
      expect(
        await post(headers: {'Origin': 'https://evil.example'}),
        HttpStatus.forbidden,
      );
    });

    test('a rebound host name is refused', () async {
      expect(
        await post(headers: {'Host': 'evil.example:41892'}),
        HttpStatus.forbidden,
      );
    });

    test('a text/plain POST (no preflight) is refused', () async {
      expect(await post(type: 'text/plain'), HttpStatus.unsupportedMediaType);
    });

    test('a body over the limit is refused', () async {
      final big = 'x' * (McpServerService.maxRequestBodyBytes + 1);
      // The server answers 413 and closes while the client may still be
      // sending: either way the request is refused, never read in full.
      try {
        expect(await post(body: big), HttpStatus.requestEntityTooLarge);
      } on HttpException catch (e) {
        expect(e.message, contains('Connection closed'));
      } on SocketException {
        // Reset by the server mid-upload: refused too.
      }
    });
  });
}
