import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/domain_models.dart';
import 'background_compute.dart';
import 'native_platform_bridge.dart';

class EncryptedBackupSummary {
  const EncryptedBackupSummary({
    required this.vaultPath,
    required this.plaintextBytes,
    required this.ciphertextBytes,
    required this.kdfIterations,
    required this.hmacSha256,
    required this.createdAt,
  });

  final String vaultPath;
  final int plaintextBytes;
  final int ciphertextBytes;
  final int kdfIterations;
  final String hmacSha256;
  final DateTime createdAt;
}

class VaultDecryptionException implements Exception {
  const VaultDecryptionException(this.message);
  final String message;

  @override
  String toString() => 'VaultDecryptionException: $message';
}

/// Local encryption & App Lock security service using pure-Dart cryptographic
/// primitives (`package:crypto` PBKDF2-HMAC-SHA256 + Encrypt-then-MAC SHA-256
/// CTR keystream):
/// - PIN hashing & verification (salted PBKDF2-HMAC-SHA256, constant-time compare)
/// - Encrypted `.voxvault` workspace/ZIP backup & authenticated restore
/// - SQLCipher PRAGMA key derivation for encrypted local vault mode
/// - App Lock inactivity timer & unlock state evaluation
class VaultSecurityService {
  const VaultSecurityService();

  static const int _vaultMagicVersion = 1;
  static const int defaultIterations = 60000;
  static const List<int> _magicBytes = [0x56, 0x58, 0x56, 0x31]; // "VXV1"

  /// Generates cryptographically secure random bytes.
  Uint8List randomBytes(int length) {
    final rng = Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }

  /// Derives a key using standard PBKDF2-HMAC-SHA256 (RFC 2898).
  Uint8List pbkdf2HmacSha256({
    required List<int> passwordBytes,
    required List<int> salt,
    required int iterations,
    required int keyLength,
  }) {
    final hmac = Hmac(sha256, passwordBytes);
    final hashLen = 32;
    final blocks = (keyLength + hashLen - 1) ~/ hashLen;
    final out = Uint8List(blocks * hashLen);

    for (var blockIndex = 1; blockIndex <= blocks; blockIndex++) {
      final blockBytes = Uint8List(salt.length + 4)
        ..setRange(0, salt.length, salt);
      final bd = ByteData.sublistView(blockBytes);
      bd.setUint32(salt.length, blockIndex, Endian.big);

      var u = Uint8List.fromList(hmac.convert(blockBytes).bytes);
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < hashLen; j++) {
          t[j] ^= u[j];
        }
      }
      out.setRange((blockIndex - 1) * hashLen, blockIndex * hashLen, t);
    }

    return Uint8List.sublistView(out, 0, keyLength);
  }

  /// Creates a new [VaultSecurityConfig] with a freshly salted PBKDF2 hash
  /// for the supplied [pinOrPassphrase].
  VaultSecurityConfig configurePasscode({
    required VaultSecurityConfig current,
    required String pinOrPassphrase,
    bool enableLock = true,
    int iterations = defaultIterations,
  }) {
    if (pinOrPassphrase.trim().length < 4) {
      throw ArgumentError('Passcode must be at least 4 characters long.');
    }
    final salt = randomBytes(16);
    final derived = pbkdf2HmacSha256(
      passwordBytes: utf8.encode(pinOrPassphrase),
      salt: salt,
      iterations: iterations,
      keyLength: 32,
    );
    final saltHex = salt.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final hashHex = derived
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return current.copyWith(
      appLockEnabled: enableLock,
      pinSaltHex: saltHex,
      pinHashHex: '$iterations:$hashHex',
      lastUnlockedAt: DateTime.now(),
    );
  }

  /// Constant-time verification of a PIN or passphrase against [config].
  bool verifyPasscode({
    required VaultSecurityConfig config,
    required String candidate,
  }) {
    if (!config.hasPin) return false;
    try {
      final salt = _hexToBytes(config.pinSaltHex);
      final parts = config.pinHashHex.split(':');
      final iterations = parts.length == 2
          ? (int.tryParse(parts[0]) ?? defaultIterations)
          : defaultIterations;
      if (iterations < 1000 || iterations > 500000) return false;
      final expectedHex = parts.length == 2 ? parts[1] : config.pinHashHex;
      final expected = _hexToBytes(expectedHex);
      final actual = pbkdf2HmacSha256(
        passwordBytes: utf8.encode(candidate),
        salt: salt,
        iterations: iterations,
        keyLength: expected.length,
      );
      try {
        return _constantTimeEquals(actual, expected);
      } finally {
        _zeroFill(actual);
      }
    } catch (_) {
      return false;
    }
  }

  Uint8List _hexToBytes(String hex) {
    final cleaned = hex.trim();
    if (cleaned.isEmpty || cleaned.length.isOdd) {
      throw const FormatException('Invalid hex string length.');
    }
    final out = Uint8List(cleaned.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  void _zeroFill(Uint8List buffer) {
    buffer.fillRange(0, buffer.length, 0);
  }

  /// Derives a 256-bit hex key suitable for SQLCipher `PRAGMA key = "x'...'";`.
  String deriveSqlCipherKeyHex({
    required String passphrase,
    required String saltHex,
    int iterations = defaultIterations,
  }) {
    if (iterations < 1000 || iterations > 500000) {
      throw RangeError.range(iterations, 1000, 500000, 'iterations');
    }
    final salt = _hexToBytes(saltHex);
    final key = pbkdf2HmacSha256(
      passwordBytes: utf8.encode(passphrase),
      salt: salt,
      iterations: iterations,
      keyLength: 32,
    );
    try {
      return key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    } finally {
      _zeroFill(key);
    }
  }

  /// Encrypts arbitrary bytes using PBKDF2-HMAC-SHA256 + SHA-256-CTR stream
  /// cipher + Encrypt-then-MAC HMAC-SHA256 authentication tag.
  ///
  /// Wire format:
  /// `[4B magic "VXV1"][1B version][4B iterations BE][16B salt][16B nonce][ciphertext...][32B HMAC-SHA256]`
  Uint8List encryptBytes({
    required List<int> plaintext,
    required String passphrase,
    int iterations = defaultIterations,
  }) {
    if (passphrase.isEmpty) {
      throw ArgumentError('Passphrase cannot be empty.');
    }
    if (iterations < 1000 || iterations > 500000) {
      throw RangeError.range(iterations, 1000, 500000, 'iterations');
    }
    final salt = randomBytes(16);
    final nonce = randomBytes(16);
    final keyMaterial = pbkdf2HmacSha256(
      passwordBytes: utf8.encode(passphrase),
      salt: salt,
      iterations: iterations,
      keyLength: 64,
    );
    try {
      final encKey = Uint8List.sublistView(keyMaterial, 0, 32);
      final macKey = Uint8List.sublistView(keyMaterial, 32, 64);

      final ciphertext = _xorKeystream(
        input: Uint8List.fromList(plaintext),
        encKey: encKey,
        nonce: nonce,
      );

      final headerLen = 4 + 1 + 4 + 16 + 16;
      final body = Uint8List(headerLen + ciphertext.length);
      body.setRange(0, 4, _magicBytes);
      body[4] = _vaultMagicVersion;
      ByteData.sublistView(body).setUint32(5, iterations, Endian.big);
      body.setRange(9, 25, salt);
      body.setRange(25, 41, nonce);
      body.setRange(41, body.length, ciphertext);

      final mac = Hmac(sha256, macKey).convert(body).bytes;
      final out = Uint8List(body.length + 32);
      out.setRange(0, body.length, body);
      out.setRange(body.length, out.length, mac);
      return out;
    } finally {
      _zeroFill(keyMaterial);
    }
  }

  /// Verifies the HMAC-SHA256 tag and decrypts a `.voxvault` payload.
  /// Throws [VaultDecryptionException] if tampered or passphrase is wrong.
  Uint8List decryptBytes({
    required List<int> encrypted,
    required String passphrase,
  }) {
    const minLen = 4 + 1 + 4 + 16 + 16 + 32;
    if (encrypted.length < minLen) {
      throw const VaultDecryptionException(
        'Encrypted vault is truncated or malformed.',
      );
    }
    for (var i = 0; i < 4; i++) {
      if (encrypted[i] != _magicBytes[i]) {
        throw const VaultDecryptionException(
          'Not a valid VoxBar .voxvault container.',
        );
      }
    }
    final version = encrypted[4];
    if (version != _vaultMagicVersion) {
      throw VaultDecryptionException('Unsupported .voxvault version: $version');
    }

    final bytes = Uint8List.fromList(encrypted);
    final iterations = ByteData.sublistView(bytes).getUint32(5, Endian.big);
    if (iterations < 1000 || iterations > 500000) {
      throw VaultDecryptionException(
        'Invalid or unsupported KDF iteration count: $iterations',
      );
    }
    final salt = Uint8List.sublistView(bytes, 9, 25);
    final nonce = Uint8List.sublistView(bytes, 25, 41);
    final body = Uint8List.sublistView(bytes, 0, bytes.length - 32);
    final providedMac = Uint8List.sublistView(bytes, bytes.length - 32);
    final ciphertext = Uint8List.sublistView(bytes, 41, bytes.length - 32);

    final keyMaterial = pbkdf2HmacSha256(
      passwordBytes: utf8.encode(passphrase),
      salt: salt,
      iterations: iterations,
      keyLength: 64,
    );
    try {
      final encKey = Uint8List.sublistView(keyMaterial, 0, 32);
      final macKey = Uint8List.sublistView(keyMaterial, 32, 64);

      final expectedMac = Uint8List.fromList(
        Hmac(sha256, macKey).convert(body).bytes,
      );
      if (!_constantTimeEquals(providedMac, expectedMac)) {
        throw const VaultDecryptionException(
          'Incorrect passphrase or corrupted/tampered .voxvault archive.',
        );
      }

      return _xorKeystream(input: ciphertext, encKey: encKey, nonce: nonce);
    } finally {
      _zeroFill(keyMaterial);
    }
  }

  /// Atomically writes [bytes] to [destinationPath] using a sibling temporary
  /// file and rename, optionally restricting POSIX permissions to 0600.
  Future<File> _writeFileAtomically(
    String destinationPath,
    List<int> bytes, {
    bool ownerOnlyPermissions = false,
  }) async {
    final outFile = File(destinationPath);
    await outFile.parent.create(recursive: true);
    final tmpFile = File(
      '$destinationPath.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await tmpFile.writeAsBytes(bytes, flush: true);
      if (ownerOnlyPermissions && (Platform.isLinux || Platform.isMacOS)) {
        try {
          await Process.run('chmod', ['600', tmpFile.path]);
        } catch (_) {}
      }
      if (await outFile.exists()) {
        await outFile.delete();
      }
      return await tmpFile.rename(outFile.path);
    } catch (_) {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Non-blocking Isolate-backed [configurePasscode] so 60k-iteration PBKDF2
  /// never stalls the Flutter UI isolate.
  Future<VaultSecurityConfig> configurePasscodeAsync({
    required VaultSecurityConfig current,
    required String pinOrPassphrase,
    bool enableLock = true,
    int iterations = defaultIterations,
  }) {
    final currentJson = current.toJson();
    return BackgroundCompute.run<VaultSecurityConfig>(
      () => const VaultSecurityService().configurePasscode(
        current: VaultSecurityConfig.fromJson(currentJson),
        pinOrPassphrase: pinOrPassphrase,
        enableLock: enableLock,
        iterations: iterations,
      ),
      debugLabel: 'vault_configure_passcode',
    );
  }

  /// Non-blocking Isolate-backed [verifyPasscode].
  Future<bool> verifyPasscodeAsync({
    required VaultSecurityConfig config,
    required String candidate,
  }) {
    final configJson = config.toJson();
    return BackgroundCompute.run<bool>(
      () => const VaultSecurityService().verifyPasscode(
        config: VaultSecurityConfig.fromJson(configJson),
        candidate: candidate,
      ),
      debugLabel: 'vault_verify_passcode',
    );
  }

  /// Non-blocking Isolate-backed [encryptBytes].
  Future<Uint8List> encryptBytesAsync({
    required List<int> plaintext,
    required String passphrase,
    int iterations = defaultIterations,
  }) {
    final copy = Uint8List.fromList(plaintext);
    return BackgroundCompute.run<Uint8List>(
      () => const VaultSecurityService().encryptBytes(
        plaintext: copy,
        passphrase: passphrase,
        iterations: iterations,
      ),
      debugLabel: 'vault_encrypt_bytes',
    );
  }

  /// Non-blocking Isolate-backed [decryptBytes].
  Future<Uint8List> decryptBytesAsync({
    required List<int> encrypted,
    required String passphrase,
  }) {
    final copy = Uint8List.fromList(encrypted);
    return BackgroundCompute.run<Uint8List>(
      () => const VaultSecurityService().decryptBytes(
        encrypted: copy,
        passphrase: passphrase,
      ),
      debugLabel: 'vault_decrypt_bytes',
    );
  }

  /// Encrypts an existing ZIP backup file to a `.voxvault` file using a
  /// background worker isolate for PBKDF2 + stream encryption.
  Future<EncryptedBackupSummary> encryptFileToVault({
    required String sourcePath,
    required String destinationVaultPath,
    required String passphrase,
    int iterations = defaultIterations,
    bool ownerOnlyPermissions = false,
  }) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw StateError('Source file not found: $sourcePath');
    }
    final plain = await sourceFile.readAsBytes();
    final encrypted = await encryptBytesAsync(
      plaintext: plain,
      passphrase: passphrase,
      iterations: iterations,
    );
    final outFile = await _writeFileAtomically(
      destinationVaultPath,
      encrypted,
      ownerOnlyPermissions: ownerOnlyPermissions,
    );

    final macHex = encrypted
        .sublist(encrypted.length - 32)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return EncryptedBackupSummary(
      vaultPath: outFile.path,
      plaintextBytes: plain.length,
      ciphertextBytes: encrypted.length,
      kdfIterations: iterations,
      hmacSha256: macHex,
      createdAt: DateTime.now(),
    );
  }

  /// Decrypts a `.voxvault` file to [destinationPath] using a background
  /// worker isolate for PBKDF2 + HMAC verification + decryption.
  Future<File> decryptVaultToFile({
    required String vaultPath,
    required String destinationPath,
    required String passphrase,
    bool ownerOnlyPermissions = false,
  }) async {
    final vaultFile = File(vaultPath);
    if (!await vaultFile.exists()) {
      throw StateError('Encrypted vault not found: $vaultPath');
    }
    final encrypted = await vaultFile.readAsBytes();
    final plain = await decryptBytesAsync(
      encrypted: encrypted,
      passphrase: passphrase,
    );
    return _writeFileAtomically(
      destinationPath,
      plain,
      ownerOnlyPermissions: ownerOnlyPermissions,
    );
  }

  /// Returns whether the app should lock based on inactivity timeout.
  bool shouldAutoLock({
    required VaultSecurityConfig config,
    required DateTime lastActiveAt,
    DateTime? now,
  }) {
    if (!config.appLockEnabled || !config.hasPin) return false;
    if (config.autoLockMinutes <= 0) return false;
    final elapsed = (now ?? DateTime.now()).difference(lastActiveAt);
    return elapsed.inMinutes >= config.autoLockMinutes;
  }

  Uint8List _xorKeystream({
    required Uint8List input,
    required Uint8List encKey,
    required Uint8List nonce,
  }) {
    final out = Uint8List(input.length);
    final blockInput = Uint8List(16 + 4)..setRange(0, 16, nonce);
    final bd = ByteData.sublistView(blockInput);
    final hmac = Hmac(sha256, encKey);

    var offset = 0;
    var counter = 0;
    while (offset < input.length) {
      bd.setUint32(16, counter++, Endian.big);
      final keystreamBlock = hmac.convert(blockInput).bytes;
      final chunkLen = min(32, input.length - offset);
      for (var i = 0; i < chunkLen; i++) {
        out[offset + i] = input[offset + i] ^ keystreamBlock[i];
      }
      offset += chunkLen;
    }
    return out;
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  // =========================================================================
  // OS Keystore Master Key & Database At-Rest Sealing (.voxdb.enc)
  // =========================================================================

  static const String keystoreMasterKeyName = 'voxbar_vault_master_key';

  /// Retrieves an existing 256-bit master key from the OS keystore (Android
  /// KeyStore, iOS Keychain, Windows DPAPI, or Linux user-only keystore) or
  /// generates and persists a new random 256-bit key if none exists yet.
  Future<String> ensureKeystoreMasterKey(NativePlatformBridge bridge) async {
    final existing = await bridge.readSecureSecret(keystoreMasterKeyName);
    if (existing != null && existing.trim().length >= 32) {
      return existing.trim();
    }
    final raw = randomBytes(32);
    final hex = raw.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final saved = await bridge.saveSecureSecret(keystoreMasterKeyName, hex);
    if (!saved) {
      throw StateError('Failed to store VoxBar master key in OS keystore.');
    }
    return hex;
  }

  Future<String?> readKeystoreMasterKey(NativePlatformBridge bridge) async {
    final existing = await bridge.readSecureSecret(keystoreMasterKeyName);
    if (existing == null || existing.trim().isEmpty) return null;
    return existing.trim();
  }

  Future<bool> clearKeystoreMasterKey(NativePlatformBridge bridge) {
    return bridge.deleteSecureSecret(keystoreMasterKeyName);
  }

  /// Seals the local SQLite database file at rest into a `.voxdb.enc`
  /// authenticated encrypted container using the OS keystore master key (plus
  /// optional user passphrase layered via HMAC).
  Future<EncryptedBackupSummary> sealDatabaseFile({
    required String databasePath,
    required NativePlatformBridge bridge,
    String? extraPassphrase,
    int iterations = 12000,
  }) async {
    final masterKey = await ensureKeystoreMasterKey(bridge);
    final secret = (extraPassphrase != null && extraPassphrase.isNotEmpty)
        ? '$masterKey:${extraPassphrase.trim()}'
        : masterKey;
    final sealedPath = '$databasePath.voxdb.enc';
    return encryptFileToVault(
      sourcePath: databasePath,
      destinationVaultPath: sealedPath,
      passphrase: secret,
      iterations: iterations,
      ownerOnlyPermissions: true,
    );
  }

  /// Unseals a `.voxdb.enc` database file back into [destinationDatabasePath]
  /// using the OS keystore master key.
  Future<File> unsealDatabaseFile({
    required String sealedPath,
    required String destinationDatabasePath,
    required NativePlatformBridge bridge,
    String? extraPassphrase,
  }) async {
    final masterKey = await readKeystoreMasterKey(bridge);
    if (masterKey == null) {
      throw const VaultDecryptionException(
        'OS keystore master key is missing; cannot unseal database.',
      );
    }
    final secret = (extraPassphrase != null && extraPassphrase.isNotEmpty)
        ? '$masterKey:${extraPassphrase.trim()}'
        : masterKey;
    return decryptVaultToFile(
      vaultPath: sealedPath,
      destinationPath: destinationDatabasePath,
      passphrase: secret,
      ownerOnlyPermissions: true,
    );
  }
}
