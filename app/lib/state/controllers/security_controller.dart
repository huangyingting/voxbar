import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../models/domain_models.dart';
import '../../services/zip_backup_service.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';
import '../../services/op_trace.dart';

class SecurityController extends WorkspaceDomain {
  SecurityController(super.app);

  @override
  Future<void> load() async {
    vaultConfig = await db.loadVaultSecurity();
    final loadedSync = await db.loadSyncPeerConfig();
    final savedWebDavPass =
        await nativePlatform.readSecureSecret('voxbar_webdav_password') ?? '';
    syncPeerConfig = loadedSync.copyWith(webdavPassword: savedWebDavPass);
    if (vaultConfig.appLockEnabled && !app.isInitialized) {
      isVaultLocked = true;
    }
  }

  /// Locks the workspace after the configured idle time.
  @override
  void start() {
    _autoLockTimer?.cancel();
    _autoLockTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => checkAutoLock(),
    );
  }

  /// Locks when the app lock is on and nothing happened for its auto-lock
  /// time (checked every minute).
  void checkAutoLock({DateTime? now}) {
    if (!vaultConfig.appLockEnabled ||
        isVaultLocked ||
        vaultConfig.autoLockMinutes <= 0) {
      return;
    }
    final idle = (now ?? DateTime.now()).difference(_lastUserActivity);
    if (idle.inMinutes >= vaultConfig.autoLockMinutes) {
      isVaultLocked = true;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _autoLockTimer?.cancel();
    super.dispose();
  }

  VaultSecurityConfig vaultConfig = const VaultSecurityConfig();

  bool isVaultLocked = false;

  DateTime _lastUserActivity = DateTime.now();

  Timer? _autoLockTimer;

  SyncPeerConfig syncPeerConfig = const SyncPeerConfig();

  SyncTransferResult? lastSyncResult;

  bool lanSyncServerRunning = false;

  String? lanSyncPairingCode;

  List<String> lanSyncAddresses = [];

  int lanSyncPort = 43120;

  Future<String> exportWorkspaceBackupJson() async {
    final map = await db.exportWorkspaceJson();
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  Future<void> importWorkspaceBackupJson(String rawJson) async {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        message(tx('Invalid workspace backup JSON: expected a root object.'));
        return;
      }
      await db.importWorkspaceJson(decoded);
      await app.reloadWorkspaceFromDb();
      message(tx('Workspace backup restored successfully.'));
    } catch (e) {
      message(txf('Workspace backup restore failed: {0}', [e]));
    }
  }

  void recordUserActivity() {
    _lastUserActivity = DateTime.now();
  }

  Future<void> enableVaultPassphrase({
    required String passphrase,
    bool biometricEnabled = false,
    int autoLockMinutes = 15,
  }) async {
    if (passphrase.trim().isEmpty) {
      message(tx('Vault passphrase cannot be empty.'));
      return;
    }
    final safeMinutes = autoLockMinutes < 0 ? 0 : autoLockMinutes;
    final config = await vaultSecurity.configurePasscodeAsync(
      current: vaultConfig.copyWith(
        biometricEnabled: biometricEnabled,
        autoLockMinutes: safeMinutes,
      ),
      pinOrPassphrase: passphrase,
      enableLock: true,
    );
    await db.saveVaultSecurity(config);
    vaultConfig = config;
    isVaultLocked = false;
    _lastUserActivity = DateTime.now();
    message(txf('Vault passphrase enabled (auto-lock: {0}m).', [safeMinutes]));
  }

  Future<void> disableVaultPassphrase() async {
    const disabled = VaultSecurityConfig(appLockEnabled: false);
    await db.saveVaultSecurity(disabled);
    vaultConfig = disabled;
    isVaultLocked = false;
    message(tx('Vault app lock disabled.'));
  }

  void lockVaultNow() {
    if (!vaultConfig.appLockEnabled) {
      message(tx('Set a vault passphrase in Settings before locking.'));
      return;
    }
    isVaultLocked = true;
    notifyListeners();
  }

  bool unlockVaultWithPassphrase(String passphrase) {
    final ok = vaultSecurity.verifyPasscode(
      config: vaultConfig,
      candidate: passphrase,
    );
    if (ok) {
      isVaultLocked = false;
      _lastUserActivity = DateTime.now();
      notifyListeners();
    }
    return ok;
  }

  Future<bool> unlockVaultWithBiometric() async {
    final res = await nativePlatform.authenticateWithBiometrics(
      reason: 'Unlock your local VoxBar meeting vault',
    );
    if (res.authenticated) {
      isVaultLocked = false;
      _lastUserActivity = DateTime.now();
      notifyListeners();
    } else {
      message(res.message);
    }
    return res.authenticated;
  }

  Future<ZipBackupSummary> exportEncryptedVaultBackupFile({
    required String destinationVaultPath,
    required String passphrase,
  }) async {
    if (passphrase.trim().isEmpty) {
      message(tx('Enter a non-empty passphrase to encrypt the vault backup.'));
      throw ArgumentError('Vault passphrase cannot be empty.');
    }
    isBusy = true;
    notifyListeners();
    try {
      final summary = await zipBackup.exportEncryptedVaultBackup(
        db: db,
        destinationVaultPath: destinationVaultPath,
        passphrase: passphrase,
        vault: vaultSecurity,
      );
      message(txf('Exported encrypted vault: {0}', [summary.archivePath]));
      return summary;
    } catch (e) {
      message(txf('Encrypted vault export failed: {0}', [e]));
      rethrow;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<ZipRestoreSummary> importEncryptedVaultBackupFile({
    required String vaultPath,
    required String passphrase,
  }) async {
    if (passphrase.trim().isEmpty) {
      message(tx('Enter a passphrase to decrypt the vault backup.'));
      throw ArgumentError('Vault passphrase cannot be empty.');
    }
    isBusy = true;
    notifyListeners();
    try {
      final mediaDir = await app.defaultSubdir('restored_media');
      final res = await zipBackup.importEncryptedVaultBackup(
        db: db,
        vaultPath: vaultPath,
        passphrase: passphrase,
        mediaRestoreDirPath: mediaDir,
        vault: vaultSecurity,
      );
      await app.reloadWorkspaceFromDb();
      message(
        txf('Decrypted & restored .voxvault (schema v{0}).', [
          res.schemaVersion,
        ]),
      );
      return res;
    } catch (e) {
      message(txf('Encrypted vault restore failed: {0}', [e]));
      rethrow;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<bool> enableKeystoreVaultSealing() async {
    try {
      final masterKey = await vaultSecurity.ensureKeystoreMasterKey(
        nativePlatform,
      );
      if (masterKey.isEmpty) {
        message(
          tx(
            'OS Keystore is unavailable on this device. Use passphrase lock instead.',
          ),
        );
        return false;
      }
      final sealed = await sealDatabaseNow();
      vaultConfig = vaultConfig.copyWith(
        keystoreSealed: true,
        lastSealedAt: sealed != null
            ? DateTime.now()
            : vaultConfig.lastSealedAt,
      );
      await db.saveVaultSecurity(vaultConfig);
      message(
        sealed != null
            ? tx('OS Keystore Vault Sealing enabled & database sealed.')
            : tx('OS Keystore master key created.'),
      );
      return true;
    } catch (e) {
      message(txf('Failed to enable OS Keystore Vault Sealing: {0}', [e]));
      return false;
    }
  }

  Future<File?> sealDatabaseNow() async {
    final dbFile = db.dbPath;
    if (dbFile.isEmpty ||
        dbFile == ':memory:' ||
        !await File(dbFile).exists()) {
      return null;
    }
    try {
      final summary = await vaultSecurity.sealDatabaseFile(
        databasePath: dbFile,
        bridge: nativePlatform,
        iterations: 60000,
      );
      vaultConfig = vaultConfig.copyWith(
        keystoreSealed: true,
        lastSealedAt: DateTime.now(),
      );
      await db.saveVaultSecurity(vaultConfig);
      message(
        txf('Sealed SQLite vault snapshot to {0}.', [
          p.basename(summary.vaultPath),
        ]),
      );
      return File(summary.vaultPath);
    } catch (e) {
      message(txf('Database vault sealing failed: {0}', [e]));
      return null;
    }
  }

  Future<void> saveSyncPeerConfig(SyncPeerConfig config) async {
    syncPeerConfig = config;
    await db.saveSyncPeerConfig(config);
    if (config.webdavPassword.isNotEmpty) {
      await nativePlatform.saveSecureSecret(
        'voxbar_webdav_password',
        config.webdavPassword,
      );
    } else {
      await nativePlatform.deleteSecureSecret('voxbar_webdav_password');
    }
    notifyListeners();
  }

  Future<SyncTransferResult> pushEncryptedSyncToWebDav({
    required String passphrase,
  }) => _tracedSync(
    'webdav push',
    () => _pushEncryptedSyncToWebDav(passphrase: passphrase),
  );

  Future<SyncTransferResult> _pushEncryptedSyncToWebDav({
    required String passphrase,
  }) async {
    if (passphrase.trim().isEmpty) {
      final res = const SyncTransferResult(
        transport: 'webdav',
        direction: 'push',
        success: false,
        bytesTransferred: 0,
        message: 'Sync passphrase cannot be empty.',
      );
      lastSyncResult = res;
      message(res.message);
      return res;
    }
    isBusy = true;
    notifyListeners();
    try {
      final payload = await db.exportWorkspaceJson();
      final result = await encryptedSync.pushToWebDav(
        config: syncPeerConfig,
        workspacePayload: payload,
        passphrase: passphrase,
        settings: settings,
      );
      lastSyncResult = result;
      if (result.success) {
        await saveSyncPeerConfig(
          syncPeerConfig.copyWith(
            lastSyncedAt: DateTime.now(),
            lastSyncStatus: result.message,
          ),
        );
      }
      message(result.message);
      return result;
    } catch (e) {
      final res = SyncTransferResult(
        transport: 'webdav',
        direction: 'push',
        success: false,
        bytesTransferred: 0,
        message: 'WebDAV push failed: $e',
      );
      lastSyncResult = res;
      message(res.message);
      return res;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<SyncTransferResult> pullEncryptedSyncFromWebDav({
    required String passphrase,
  }) => _tracedSync(
    'webdav pull',
    () => _pullEncryptedSyncFromWebDav(passphrase: passphrase),
  );

  Future<SyncTransferResult> _pullEncryptedSyncFromWebDav({
    required String passphrase,
  }) async {
    if (passphrase.trim().isEmpty) {
      final res = const SyncTransferResult(
        transport: 'webdav',
        direction: 'pull',
        success: false,
        bytesTransferred: 0,
        message: 'Sync passphrase cannot be empty.',
      );
      lastSyncResult = res;
      message(res.message);
      return res;
    }
    isBusy = true;
    notifyListeners();
    try {
      final (result, payload) = await encryptedSync.pullFromWebDav(
        config: syncPeerConfig,
        passphrase: passphrase,
        settings: settings,
      );
      lastSyncResult = result;
      if (result.success && payload != null) {
        await db.importWorkspaceJson(payload);
        await app.reloadWorkspaceFromDb();
        await saveSyncPeerConfig(
          syncPeerConfig.copyWith(
            lastSyncedAt: DateTime.now(),
            lastSyncStatus: result.message,
          ),
        );
      }
      message(result.message);
      return result;
    } catch (e) {
      final res = SyncTransferResult(
        transport: 'webdav',
        direction: 'pull',
        success: false,
        bytesTransferred: 0,
        message: 'WebDAV pull failed: $e',
      );
      lastSyncResult = res;
      message(res.message);
      return res;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<String> startLanSyncServer({
    required String passphrase,
    int? port,
  }) async {
    if (passphrase.trim().isEmpty) {
      message(tx('Enter a non-empty passphrase before starting LAN Sync.'));
      throw ArgumentError('LAN sync passphrase cannot be empty.');
    }
    final targetPort = port ?? syncPeerConfig.lanServerPort;
    final info = await encryptedSync.startLanServer(
      port: targetPort,
      exportEncryptedVault: () async {
        final payload = await db.exportWorkspaceJson();
        final plainBytes = utf8.encode(jsonEncode(payload));
        return vaultSecurity.encryptBytesAsync(
          plaintext: Uint8List.fromList(plainBytes),
          passphrase: passphrase,
          iterations: 60000,
        );
      },
      importEncryptedVault: (encryptedBytes) async {
        final plain = await vaultSecurity.decryptBytesAsync(
          encrypted: encryptedBytes,
          passphrase: passphrase,
        );
        final decoded = jsonDecode(utf8.decode(plain));
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException(
            'Decrypted sync payload is not an object.',
          );
        }
        await db.importWorkspaceJson(decoded);
        await app.reloadWorkspaceFromDb();
        notifyListeners();
      },
    );
    lanSyncServerRunning = encryptedSync.isLanServerRunning;
    lanSyncPairingCode = info.pairingCode;
    lanSyncPort = info.port;
    lanSyncAddresses = info.addresses;
    await saveSyncPeerConfig(
      syncPeerConfig.copyWith(
        lanServerPort: lanSyncPort,
        lanPairingCode: info.pairingCode,
      ),
    );
    message(
      txf('LAN Sync Server active on port {0} (code: {1}).', [
        lanSyncPort,
        info.pairingCode,
      ]),
    );
    return info.pairingCode;
  }

  Future<void> stopLanSyncServer() async {
    await encryptedSync.stopLanServer();
    lanSyncServerRunning = false;
    lanSyncPairingCode = null;
    message(tx('LAN Sync Server stopped.'));
  }

  Future<SyncTransferResult> pushEncryptedSyncToLanPeer({
    required String peerHost,
    required int peerPort,
    required String pairingCode,
    required String passphrase,
  }) => _tracedSync(
    'lan push',
    () => _pushEncryptedSyncToLanPeer(
      peerHost: peerHost,
      peerPort: peerPort,
      pairingCode: pairingCode,
      passphrase: passphrase,
    ),
  );

  Future<SyncTransferResult> _pushEncryptedSyncToLanPeer({
    required String peerHost,
    required int peerPort,
    required String pairingCode,
    required String passphrase,
  }) async {
    if (peerHost.trim().isEmpty || passphrase.trim().isEmpty) {
      final res = const SyncTransferResult(
        transport: 'lan',
        direction: 'push',
        success: false,
        bytesTransferred: 0,
        message: 'Peer host and passphrase are required for LAN sync.',
      );
      lastSyncResult = res;
      message(res.message);
      return res;
    }
    isBusy = true;
    notifyListeners();
    try {
      final payload = await db.exportWorkspaceJson();
      final result = await encryptedSync.pushToLanPeer(
        peerHost: peerHost.trim(),
        peerPort: peerPort,
        pairingCode: pairingCode.trim(),
        workspacePayload: payload,
        passphrase: passphrase,
      );
      lastSyncResult = result;
      if (result.success) {
        await saveSyncPeerConfig(
          syncPeerConfig.copyWith(
            lanPeerUrl: 'http://${peerHost.trim()}:$peerPort',
            lanServerPort: peerPort,
            lastSyncedAt: DateTime.now(),
            lastSyncStatus: result.message,
          ),
        );
      }
      message(result.message);
      return result;
    } catch (e) {
      final res = SyncTransferResult(
        transport: 'lan',
        direction: 'push',
        success: false,
        bytesTransferred: 0,
        message: 'LAN sync push failed: $e',
      );
      lastSyncResult = res;
      message(res.message);
      return res;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<SyncTransferResult> pullEncryptedSyncFromLanPeer({
    required String peerHost,
    required int peerPort,
    required String pairingCode,
    required String passphrase,
  }) => _tracedSync(
    'lan pull',
    () => _pullEncryptedSyncFromLanPeer(
      peerHost: peerHost,
      peerPort: peerPort,
      pairingCode: pairingCode,
      passphrase: passphrase,
    ),
  );

  Future<SyncTransferResult> _pullEncryptedSyncFromLanPeer({
    required String peerHost,
    required int peerPort,
    required String pairingCode,
    required String passphrase,
  }) async {
    if (peerHost.trim().isEmpty || passphrase.trim().isEmpty) {
      final res = const SyncTransferResult(
        transport: 'lan',
        direction: 'pull',
        success: false,
        bytesTransferred: 0,
        message: 'Peer host and passphrase are required for LAN sync.',
      );
      lastSyncResult = res;
      message(res.message);
      return res;
    }
    isBusy = true;
    notifyListeners();
    try {
      final (result, payload) = await encryptedSync.pullFromLanPeer(
        peerHost: peerHost.trim(),
        peerPort: peerPort,
        pairingCode: pairingCode.trim(),
        passphrase: passphrase,
      );
      lastSyncResult = result;
      if (result.success && payload != null) {
        await db.importWorkspaceJson(payload);
        await app.reloadWorkspaceFromDb();
        await saveSyncPeerConfig(
          syncPeerConfig.copyWith(
            lanPeerUrl: 'http://${peerHost.trim()}:$peerPort',
            lanServerPort: peerPort,
            lastSyncedAt: DateTime.now(),
            lastSyncStatus: result.message,
          ),
        );
      }
      message(result.message);
      return result;
    } catch (e) {
      final res = SyncTransferResult(
        transport: 'lan',
        direction: 'pull',
        success: false,
        bytesTransferred: 0,
        message: 'LAN sync pull failed: $e',
      );
      lastSyncResult = res;
      message(res.message);
      return res;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<ZipBackupSummary> exportFullZipBackup({
    String? destinationPath,
  }) async {
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final outPath =
        destinationPath ??
        p.join(await app.defaultSubdir('backups'), 'voxbar_backup_$stamp.zip');
    final summary = await zipBackup.exportZipBackup(
      db: db,
      destinationZipPath: outPath,
    );
    message(
      txf('Exported ZIP backup ({0} KB, {1} media) → {2}', [
        (summary.totalBytes / 1024).toStringAsFixed(1),
        summary.mediaFilesCount,
        summary.archivePath,
      ]),
    );
    return summary;
  }

  Future<ZipRestoreSummary> importFullZipBackup(
    String archivePath, {
    String? mediaRestoreDir,
  }) async {
    final restoreDir =
        mediaRestoreDir ?? await app.defaultSubdir('restored_media');
    final summary = await zipBackup.importZipBackup(
      db: db,
      archivePath: archivePath,
      mediaRestoreDirPath: restoreDir,
    );
    await app.reloadWorkspaceFromDb();
    message(
      txf(
        'Restored ZIP backup (schema v{0}, {1} media files, checksum verified).',
        [summary.schemaVersion, summary.restoredMediaCount],
      ),
    );
    return summary;
  }

  /// Backs everything up to one file in the backups folder: a ZIP, or an
  /// encrypted `.voxvault` when [password] is set.
  Future<ZipBackupSummary> backUp({String password = ''}) =>
      OpTrace.run('backup', 'back up', (_) async {
        if (password.trim().isEmpty) return exportFullZipBackup();
        final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
        return exportEncryptedVaultBackupFile(
          destinationVaultPath: p.join(
            await app.defaultSubdir('backups'),
            'voxbar_backup_$stamp.voxvault',
          ),
          passphrase: password,
        );
      }, attrs: {'encrypted': password.trim().isNotEmpty});

  /// Restores a backup made by [backUp] (either kind).
  Future<void> restoreBackup(String path, {String password = ''}) =>
      OpTrace.run('backup', 'restore', (_) async {
        if (path.toLowerCase().endsWith('.voxvault')) {
          await importEncryptedVaultBackupFile(
            vaultPath: path,
            passphrase: password,
          );
        } else {
          await importFullZipBackup(path);
        }
      }, attrs: {'encrypted': path.toLowerCase().endsWith('.voxvault')});

  /// Runs a sync transfer as a traced operation.
  Future<SyncTransferResult> _tracedSync(
    String name,
    Future<SyncTransferResult> Function() transfer,
  ) => OpTrace.run('sync', name, (span) async {
    final result = await transfer();
    span.attrs['bytes'] = result.bytesTransferred;
    if (!result.success) span.fail('not_synced');
    return result;
  });
}
