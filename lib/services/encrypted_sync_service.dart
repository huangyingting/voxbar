import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/domain_models.dart';
import 'ai_router_service.dart';
import 'vault_security_service.dart';

/// End-to-end encrypted Phone <-> PC synchronization service.
///
/// Supports two zero-knowledge channels:
/// 1. **WebDAV Sync** (Nextcloud, OwnCloud, Nutstore/坚果云, Synology NAS, etc.):
///    pushes and pulls an authenticated `.voxvault` workspace archive encrypted
///    client-side with [VaultSecurityService] before any bytes leave the device.
/// 2. **LAN Wi-Fi Peer Sync** (direct local network transfer, works completely
///    offline even when Private AI Mode is enabled):
///    starts a lightweight `HttpServer` on the local Wi-Fi interface protected
///    by a 6-digit pairing code (`X-VoxBar-Auth: sha256(code)`).
class EncryptedSyncService {
  EncryptedSyncService({
    http.Client? httpClient,
    VaultSecurityService? vaultSecurity,
  }) : _http = httpClient ?? http.Client(),
       _vault = vaultSecurity ?? const VaultSecurityService();

  final http.Client _http;
  final VaultSecurityService _vault;

  static const int maxLanPayloadBytes = 64 * 1024 * 1024; // 64 MiB
  static const int _maxFailedAuthAttempts = 5;
  static const Duration _authLockoutDuration = Duration(seconds: 60);

  HttpServer? _lanServer;
  String? _activePairingCode;
  int _activePort = 0;
  final Map<String, ({int failures, DateTime? lockedUntil})> _authAttempts = {};

  bool get isLanServerRunning => _lanServer != null;
  String? get activePairingCode => _activePairingCode;
  int get activeLanPort => _activePort;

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

  /// Generates a 6-digit numeric pairing code for LAN Wi-Fi sync.
  static String generatePairingCode() {
    final rng = Random.secure();
    return List.generate(6, (_) => rng.nextInt(10).toString()).join();
  }

  static String hashPairingCode(String code) {
    return sha256
        .convert(utf8.encode('voxbar-lan-v1:${code.trim()}'))
        .toString();
  }

  /// Discovers non-loopback IPv4 addresses on this device so the companion
  /// phone or PC can connect directly over local Wi-Fi.
  Future<List<String>> discoverLocalLanAddresses() async {
    final ips = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
            ips.add(addr.address);
          }
        }
      }
    } catch (_) {}
    if (ips.isEmpty) ips.add('127.0.0.1');
    return ips;
  }

  // =========================================================================
  // 1. WebDAV Encrypted Sync (.voxvault)
  // =========================================================================

  static bool isLocalNetworkAddress(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    final host = (uri?.host ?? '').toLowerCase();
    if (host.isEmpty) return false;
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host.endsWith('.local') ||
        host.startsWith('192.168.') ||
        host.startsWith('10.') ||
        host.startsWith('fe80:') ||
        host.startsWith('fc') ||
        host.startsWith('fd')) {
      return true;
    }
    // RFC-1918 172.16.0.0/12 (172.16.x.x .. 172.31.x.x)
    if (host.startsWith('172.')) {
      final parts = host.split('.');
      if (parts.length == 4) {
        final second = int.tryParse(parts[1]);
        if (second != null && second >= 16 && second <= 31) return true;
      }
    }
    return false;
  }

  Uri? _resolveWebDavTargetUri(SyncPeerConfig config) {
    final base = config.webdavUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final rel = config.webdavRemotePath.trim().replaceAll(RegExp(r'^/+'), '');
    final target = rel.isEmpty ? '$base/voxbar-sync.voxvault' : '$base/$rel';
    final uri = Uri.tryParse(target);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    return uri;
  }

  Map<String, String> _webDavHeaders(SyncPeerConfig config) {
    final headers = <String, String>{
      'Content-Type': 'application/octet-stream',
      'User-Agent': 'VoxBar-EncryptedSync/6.0',
    };
    if (config.webdavUsername.trim().isNotEmpty ||
        config.webdavPassword.isNotEmpty) {
      final token = base64Encode(
        utf8.encode('${config.webdavUsername}:${config.webdavPassword}'),
      );
      headers['Authorization'] = 'Basic $token';
    }
    return headers;
  }

  /// Encrypts [workspacePayload] with [passphrase] and PUTs the `.voxvault`
  /// ciphertext to the configured WebDAV endpoint.
  Future<SyncTransferResult> pushToWebDav({
    required SyncPeerConfig config,
    required Map<String, dynamic> workspacePayload,
    required String passphrase,
    required WorkspaceSettings settings,
    int kdfIterations = VaultSecurityService.defaultIterations,
  }) async {
    if (config.webdavUrl.trim().isEmpty) {
      return const SyncTransferResult(
        success: false,
        transport: 'webdav',
        direction: 'push',
        bytesTransferred: 0,
        message: 'WebDAV URL is empty.',
      );
    }
    if (settings.privateAiMode && !isLocalNetworkAddress(config.webdavUrl)) {
      throw const PrivateAiBlockedException(
        'Private AI Mode blocks remote WebDAV sync. Use a LAN/NAS URL or disable Private AI Mode.',
      );
    }
    final uri = _resolveWebDavTargetUri(config);
    if (uri == null) {
      return const SyncTransferResult(
        success: false,
        transport: 'webdav',
        direction: 'push',
        bytesTransferred: 0,
        message: 'Invalid WebDAV URL format.',
      );
    }
    final plainBytes = utf8.encode(jsonEncode(workspacePayload));
    final encrypted = await _vault.encryptBytesAsync(
      plaintext: Uint8List.fromList(plainBytes),
      passphrase: passphrase,
      iterations: kdfIterations,
    );

    try {
      final resp = await _http
          .put(uri, headers: _webDavHeaders(config), body: encrypted)
          .timeout(const Duration(seconds: 30));
      final ok = resp.statusCode >= 200 && resp.statusCode < 300;
      return SyncTransferResult(
        success: ok,
        transport: 'webdav',
        direction: 'push',
        bytesTransferred: encrypted.length,
        message: ok
            ? 'Encrypted sync pushed to WebDAV (${encrypted.length} bytes).'
            : 'WebDAV PUT returned HTTP ${resp.statusCode}.',
      );
    } on TimeoutException {
      return const SyncTransferResult(
        success: false,
        transport: 'webdav',
        direction: 'push',
        bytesTransferred: 0,
        message: 'WebDAV push timed out after 30s.',
      );
    } catch (e) {
      return SyncTransferResult(
        success: false,
        transport: 'webdav',
        direction: 'push',
        bytesTransferred: 0,
        message: 'WebDAV push failed: $e',
      );
    }
  }

  /// GETs the encrypted `.voxvault` payload from WebDAV, verifies its HMAC,
  /// and returns the decrypted workspace JSON map.
  Future<(SyncTransferResult, Map<String, dynamic>?)> pullFromWebDav({
    required SyncPeerConfig config,
    required String passphrase,
    required WorkspaceSettings settings,
  }) async {
    if (config.webdavUrl.trim().isEmpty) {
      return (
        const SyncTransferResult(
          success: false,
          transport: 'webdav',
          direction: 'pull',
          bytesTransferred: 0,
          message: 'WebDAV URL is empty.',
        ),
        null,
      );
    }
    if (settings.privateAiMode && !isLocalNetworkAddress(config.webdavUrl)) {
      throw const PrivateAiBlockedException(
        'Private AI Mode blocks remote WebDAV sync. Use a LAN/NAS URL or disable Private AI Mode.',
      );
    }
    final uri = _resolveWebDavTargetUri(config);
    if (uri == null) {
      return (
        const SyncTransferResult(
          success: false,
          transport: 'webdav',
          direction: 'pull',
          bytesTransferred: 0,
          message: 'Invalid WebDAV URL format.',
        ),
        null,
      );
    }
    try {
      final resp = await _http
          .get(uri, headers: _webDavHeaders(config))
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return (
          SyncTransferResult(
            success: false,
            transport: 'webdav',
            direction: 'pull',
            bytesTransferred: resp.bodyBytes.length,
            message: 'WebDAV GET returned HTTP ${resp.statusCode}.',
          ),
          null,
        );
      }
      final plain = await _vault.decryptBytesAsync(
        encrypted: resp.bodyBytes,
        passphrase: passphrase,
      );
      final decoded = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      return (
        SyncTransferResult(
          success: true,
          transport: 'webdav',
          direction: 'pull',
          bytesTransferred: resp.bodyBytes.length,
          message:
              'Decrypted & pulled workspace from WebDAV (${resp.bodyBytes.length} bytes).',
        ),
        decoded,
      );
    } on VaultDecryptionException catch (e) {
      return (
        SyncTransferResult(
          success: false,
          transport: 'webdav',
          direction: 'pull',
          bytesTransferred: 0,
          message: e.message,
        ),
        null,
      );
    } on TimeoutException {
      return (
        const SyncTransferResult(
          success: false,
          transport: 'webdav',
          direction: 'pull',
          bytesTransferred: 0,
          message: 'WebDAV pull timed out after 30s.',
        ),
        null,
      );
    } catch (e) {
      return (
        SyncTransferResult(
          success: false,
          transport: 'webdav',
          direction: 'pull',
          bytesTransferred: 0,
          message: 'WebDAV pull failed: $e',
        ),
        null,
      );
    }
  }

  /// Pings a LAN peer running [startLanServer] and returns its metadata map,
  /// or `null` if unreachable.
  Future<Map<String, dynamic>?> pingLanPeer({
    required String peerHost,
    required int peerPort,
  }) async {
    try {
      final uri = Uri.parse(
        'http://${peerHost.trim()}:$peerPort/voxbar/sync/ping',
      );
      final resp = await _http.get(uri).timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  // =========================================================================
  // 2. LAN Wi-Fi Peer Sync Server & Client
  // =========================================================================

  /// Starts a LAN Wi-Fi peer sync HTTP server on [port] (or ephemeral port 0).
  /// - `GET /voxbar/sync/ping` — returns device info without auth
  /// - `GET /voxbar/sync/vault` — returns encrypted `.voxvault` snapshot (requires `X-VoxBar-Auth`)
  /// - `POST /voxbar/sync/vault` — accepts encrypted `.voxvault` snapshot (requires `X-VoxBar-Auth`)
  Future<({int port, String pairingCode, List<String> addresses})>
  startLanServer({
    int port = 43120,
    String? pairingCode,
    required Future<Uint8List> Function() exportEncryptedVault,
    required Future<void> Function(Uint8List encryptedVault)
    importEncryptedVault,
    InternetAddress? bindAddress,
  }) async {
    await stopLanServer();
    final code = (pairingCode != null && pairingCode.trim().length == 6)
        ? pairingCode.trim()
        : generatePairingCode();
    final expectedHash = hashPairingCode(code);

    final server = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      port,
      shared: true,
    );
    _lanServer = server;
    _activePairingCode = code;
    _activePort = server.port;
    _authAttempts.clear();

    unawaited(
      _serveLoop(
        server: server,
        expectedHash: expectedHash,
        exportEncryptedVault: exportEncryptedVault,
        importEncryptedVault: importEncryptedVault,
      ),
    );

    final addrs = await discoverLocalLanAddresses();
    return (port: server.port, pairingCode: code, addresses: addrs);
  }

  Future<void> _serveLoop({
    required HttpServer server,
    required String expectedHash,
    required Future<Uint8List> Function() exportEncryptedVault,
    required Future<void> Function(Uint8List encryptedVault)
    importEncryptedVault,
  }) async {
    await for (final req in server) {
      try {
        final path = req.uri.path;
        if (req.method == 'GET' && path == '/voxbar/sync/ping') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'app': 'VoxBar',
                'protocol': 'voxbar-lan-sync-v1',
                'platform': Platform.operatingSystem,
                'port': server.port,
              }),
            );
          await req.response.close();
          continue;
        }

        final clientIp = req.connectionInfo?.remoteAddress.address ?? 'unknown';
        final now = DateTime.now();
        final state = _authAttempts[clientIp];
        if (state?.lockedUntil != null && now.isBefore(state!.lockedUntil!)) {
          req.response
            ..statusCode = HttpStatus.tooManyRequests
            ..write('Too many failed pairing attempts. Try again later.');
          await req.response.close();
          continue;
        }

        final provided = req.headers.value('x-voxbar-auth') ?? '';
        if (!_constantTimeEquals(provided, expectedHash)) {
          final nextFailures = (state?.failures ?? 0) + 1;
          _authAttempts[clientIp] = (
            failures: nextFailures,
            lockedUntil: nextFailures >= _maxFailedAuthAttempts
                ? now.add(_authLockoutDuration)
                : null,
          );
          req.response
            ..statusCode = nextFailures >= _maxFailedAuthAttempts
                ? HttpStatus.tooManyRequests
                : HttpStatus.unauthorized
            ..write('Invalid pairing code.');
          await req.response.close();
          continue;
        }
        _authAttempts.remove(clientIp);

        if (req.method == 'GET' && path == '/voxbar/sync/vault') {
          final bytes = await exportEncryptedVault();
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.binary
            ..add(bytes);
          await req.response.close();
        } else if (req.method == 'POST' && path == '/voxbar/sync/vault') {
          final builder = BytesBuilder(copy: false);
          var tooLarge = false;
          await for (final chunk in req) {
            if (builder.length + chunk.length > maxLanPayloadBytes) {
              tooLarge = true;
              break;
            }
            builder.add(chunk);
          }
          if (tooLarge) {
            req.response
              ..statusCode = HttpStatus.requestEntityTooLarge
              ..write('Payload exceeds maximum sync limit (64 MiB).');
            await req.response.close();
            continue;
          }
          final payloadBytes = builder.takeBytes();
          await importEncryptedVault(payloadBytes);
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'ok': true, 'bytes': payloadBytes.length}));
          await req.response.close();
        } else {
          req.response
            ..statusCode = HttpStatus.notFound
            ..write('Not found');
          await req.response.close();
        }
      } catch (e) {
        try {
          req.response
            ..statusCode = HttpStatus.internalServerError
            ..write('Sync error: $e');
          await req.response.close();
        } catch (_) {}
      }
    }
  }

  Future<void> stopLanServer() async {
    final s = _lanServer;
    _lanServer = null;
    _activePairingCode = null;
    _activePort = 0;
    _authAttempts.clear();
    if (s != null) {
      await s.close(force: true);
    }
  }

  /// Pushes an encrypted `.voxvault` snapshot directly to a LAN peer running
  /// [startLanServer].
  Future<SyncTransferResult> pushToLanPeer({
    required String peerHost,
    required int peerPort,
    required String pairingCode,
    required Map<String, dynamic> workspacePayload,
    required String passphrase,
    int kdfIterations = VaultSecurityService.defaultIterations,
  }) async {
    if (peerHost.trim().isEmpty || peerPort <= 0 || peerPort > 65535) {
      return const SyncTransferResult(
        success: false,
        transport: 'lan',
        direction: 'push',
        bytesTransferred: 0,
        message: 'Invalid LAN peer host or port.',
      );
    }
    final plainBytes = utf8.encode(jsonEncode(workspacePayload));
    final encrypted = await _vault.encryptBytesAsync(
      plaintext: Uint8List.fromList(plainBytes),
      passphrase: passphrase,
      iterations: kdfIterations,
    );
    final uri = Uri.parse(
      'http://${peerHost.trim()}:$peerPort/voxbar/sync/vault',
    );
    try {
      final resp = await _http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/octet-stream',
              'X-VoxBar-Auth': hashPairingCode(pairingCode),
            },
            body: encrypted,
          )
          .timeout(const Duration(seconds: 20));
      final ok = resp.statusCode == 200;
      return SyncTransferResult(
        success: ok,
        transport: 'lan',
        direction: 'push',
        bytesTransferred: encrypted.length,
        message: ok
            ? 'Pushed encrypted vault to LAN peer $peerHost:$peerPort (${encrypted.length} bytes).'
            : 'LAN peer rejected push (HTTP ${resp.statusCode}: ${resp.body}).',
      );
    } on TimeoutException {
      return const SyncTransferResult(
        success: false,
        transport: 'lan',
        direction: 'push',
        bytesTransferred: 0,
        message: 'LAN peer push timed out after 20s.',
      );
    } catch (e) {
      return SyncTransferResult(
        success: false,
        transport: 'lan',
        direction: 'push',
        bytesTransferred: 0,
        message: 'LAN peer push failed: $e',
      );
    }
  }

  /// Pulls an encrypted `.voxvault` snapshot from a LAN peer and decrypts it.
  Future<(SyncTransferResult, Map<String, dynamic>?)> pullFromLanPeer({
    required String peerHost,
    required int peerPort,
    required String pairingCode,
    required String passphrase,
  }) async {
    if (peerHost.trim().isEmpty || peerPort <= 0 || peerPort > 65535) {
      return (
        const SyncTransferResult(
          success: false,
          transport: 'lan',
          direction: 'pull',
          bytesTransferred: 0,
          message: 'Invalid LAN peer host or port.',
        ),
        null,
      );
    }
    final uri = Uri.parse(
      'http://${peerHost.trim()}:$peerPort/voxbar/sync/vault',
    );
    try {
      final resp = await _http
          .get(uri, headers: {'X-VoxBar-Auth': hashPairingCode(pairingCode)})
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        return (
          SyncTransferResult(
            success: false,
            transport: 'lan',
            direction: 'pull',
            bytesTransferred: resp.bodyBytes.length,
            message: 'LAN peer rejected pull (HTTP ${resp.statusCode}).',
          ),
          null,
        );
      }
      final plain = await _vault.decryptBytesAsync(
        encrypted: resp.bodyBytes,
        passphrase: passphrase,
      );
      final decoded = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      return (
        SyncTransferResult(
          success: true,
          transport: 'lan',
          direction: 'pull',
          bytesTransferred: resp.bodyBytes.length,
          message:
              'Pulled & decrypted workspace from LAN peer $peerHost:$peerPort (${resp.bodyBytes.length} bytes).',
        ),
        decoded,
      );
    } on VaultDecryptionException catch (e) {
      return (
        SyncTransferResult(
          success: false,
          transport: 'lan',
          direction: 'pull',
          bytesTransferred: 0,
          message: e.message,
        ),
        null,
      );
    } on TimeoutException {
      return (
        const SyncTransferResult(
          success: false,
          transport: 'lan',
          direction: 'pull',
          bytesTransferred: 0,
          message: 'LAN peer pull timed out after 20s.',
        ),
        null,
      );
    } catch (e) {
      return (
        SyncTransferResult(
          success: false,
          transport: 'lan',
          direction: 'pull',
          bytesTransferred: 0,
          message: 'LAN peer pull failed: $e',
        ),
        null,
      );
    }
  }

  Future<void> dispose() async {
    await stopLanServer();
    _http.close();
  }
}
