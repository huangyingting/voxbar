import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/domain_models.dart';

class NativePlatformCapabilities {
  const NativePlatformCapabilities({
    required this.platform,
    required this.supportsSystemTray,
    required this.supportsGlobalHotkeys,
    required this.supportsSystemLoopback,
    required this.supportsBackgroundService,
    required this.supportsBiometrics,
    required this.supportsAutoStart,
    required this.supportsSendInputPaste,
    required this.supportsReplayKitInbox,
    this.supportsNativeFilePicker = true,
    this.supportsNativeShare = true,
    this.supportsSecureKeystore = false,
    this.supportsQuickLaunchTrigger = false,
    required this.summary,
  });

  final String platform;
  final bool supportsSystemTray;
  final bool supportsGlobalHotkeys;
  final bool supportsSystemLoopback;
  final bool supportsBackgroundService;
  final bool supportsBiometrics;
  final bool supportsAutoStart;
  final bool supportsSendInputPaste;
  final bool supportsReplayKitInbox;
  final bool supportsNativeFilePicker;
  final bool supportsNativeShare;
  final bool supportsSecureKeystore;
  final bool supportsQuickLaunchTrigger;
  final String summary;
}

class BiometricAuthResult {
  const BiometricAuthResult({
    required this.authenticated,
    required this.available,
    required this.method,
    required this.message,
  });

  final bool authenticated;
  final bool available;
  final String method;
  final String message;
}

class SharedInboxImportItem {
  const SharedInboxImportItem({
    required this.filePath,
    required this.fileName,
    required this.sizeBytes,
    required this.kind,
    required this.modifiedAt,
  });

  final String filePath;
  final String fileName;
  final int sizeBytes;
  final String kind; // 'audio' | 'document'
  final DateTime modifiedAt;
}

/// Unified MethodChannel + EventChannel bridge for OS-native capabilities:
/// - Windows (`desktop_platform_bridge.cpp`): System Tray (`Shell_NotifyIconW`),
///   Global Hotkeys (`RegisterHotKey`), Autostart Registry, `SetThreadExecutionState`
///   keep-awake, `SendInput` dictation paste, Windows Hello / credential prompt
/// - Android (`VoxBarRecordingService.kt`, `MainActivity.kt`): Foreground Service
///   (`microphone|mediaProjection`), Android 10+ `AudioPlaybackCapture`, BiometricPrompt
/// - iOS (`VoxBarReplayKitBridge.swift`, `AppDelegate.swift`): Background audio session,
///   ReplayKit App Group audio inbox + Share Extension file importer, Face ID / Touch ID
/// - macOS (`DesktopBridge.swift`, `AudioCapture.swift`): menu-bar item,
///   Carbon global hotkeys, SMAppService launch at login, IOPMAssertion
///   keep-awake, NSOpenPanel, ScreenCaptureKit system audio, Touch ID
/// - Linux (`desktop_bridge.cc`): AppIndicator tray icon, X11 global
///   hotkeys, `.desktop` XDG autostart, graceful degradation
class NativePlatformBridge {
  static const MethodChannel _desktopChannel = MethodChannel(
    'com.voxbar.app/desktop_platform',
  );
  static const EventChannel _hotkeyEventChannel = EventChannel(
    'com.voxbar.app/hotkeys',
  );
  static const MethodChannel _securityChannel = MethodChannel(
    'com.voxbar.app/security',
  );
  static const MethodChannel _backgroundChannel = MethodChannel(
    'com.voxbar.app/background_capture',
  );

  final StreamController<String> _hotkeyActionController =
      StreamController<String>.broadcast();
  final StreamController<String> _trayActionController =
      StreamController<String>.broadcast();

  StreamSubscription<dynamic>? _hotkeySub;
  final List<HotkeyRegistrationStatus> _registeredHotkeys = [];

  Stream<String> get hotkeyActions => _hotkeyActionController.stream;
  Stream<String> get trayActions => _trayActionController.stream;
  List<HotkeyRegistrationStatus> get registeredHotkeys =>
      List.unmodifiable(_registeredHotkeys);

  NativePlatformCapabilities getCapabilities() {
    if (Platform.isWindows) {
      return const NativePlatformCapabilities(
        platform: 'Windows',
        supportsSystemTray: true,
        supportsGlobalHotkeys: true,
        supportsSystemLoopback: true,
        supportsBackgroundService: true,
        supportsBiometrics: true,
        supportsAutoStart: true,
        supportsSendInputPaste: true,
        supportsReplayKitInbox: false,
        supportsNativeFilePicker: true,
        supportsNativeShare: true,
        supportsSecureKeystore: true,
        supportsQuickLaunchTrigger: true,
        summary: 'Windows native bridge: WASAPI dual-channel loopback, Win32 System Tray, RegisterHotKey global shortcuts, SendInput dictation paste, Win32 File Picker, DPAPI keystore, and Registry autostart.',
      );
    }
    if (Platform.isMacOS) {
      return const NativePlatformCapabilities(
        platform: 'macOS',
        supportsSystemTray: true,
        supportsGlobalHotkeys: true,
        supportsSystemLoopback: true,
        supportsBackgroundService: true,
        supportsBiometrics: true,
        supportsAutoStart: true,
        supportsSendInputPaste: false,
        supportsReplayKitInbox: false,
        supportsNativeFilePicker: true,
        supportsNativeShare: true,
        supportsSecureKeystore: true,
        supportsQuickLaunchTrigger: true,
        summary: 'macOS native bridge: AVAudioEngine microphone + ScreenCaptureKit system audio, menu-bar item, Carbon global hotkeys, SMAppService launch at login, NSOpenPanel, share menu, 0600 user keystore, and Touch ID.',
      );
    }
    if (Platform.isAndroid) {
      return const NativePlatformCapabilities(
        platform: 'Android',
        supportsSystemTray: false,
        supportsGlobalHotkeys: false,
        supportsSystemLoopback: true,
        supportsBackgroundService: true,
        supportsBiometrics: true,
        supportsAutoStart: false,
        supportsSendInputPaste: false,
        supportsReplayKitInbox: false,
        supportsNativeFilePicker: true,
        supportsNativeShare: true,
        supportsSecureKeystore: true,
        supportsQuickLaunchTrigger: true,
        summary: 'Android native bridge: Foreground Recording Service, Android 10+ MediaProjection AudioPlaybackCapture, Quick Settings Tile, Share Target, SAF File Picker, Android KeyStore, and BiometricPrompt.',
      );
    }
    if (Platform.isIOS) {
      return const NativePlatformCapabilities(
        platform: 'iOS',
        supportsSystemTray: false,
        supportsGlobalHotkeys: false,
        supportsSystemLoopback: true,
        supportsBackgroundService: true,
        supportsBiometrics: true,
        supportsAutoStart: false,
        supportsSendInputPaste: false,
        supportsReplayKitInbox: true,
        supportsNativeFilePicker: true,
        supportsNativeShare: true,
        supportsSecureKeystore: true,
        supportsQuickLaunchTrigger: true,
        summary: 'iOS native bridge: AVAudioSession background + Bluetooth HFP, ReplayKit App Group Broadcast Handler, Share Extension, Action Button AppIntents, Document Picker, Share Sheet, Keychain, and Face ID / Touch ID.',
      );
    }
    return const NativePlatformCapabilities(
      platform: 'Linux',
      supportsSystemTray: true,
      supportsGlobalHotkeys: true,
      supportsSystemLoopback: true,
      supportsBackgroundService: true,
      supportsBiometrics: false,
      supportsAutoStart: true,
      supportsSendInputPaste: false,
      supportsReplayKitInbox: false,
      supportsNativeFilePicker: true,
      supportsNativeShare: true,
      supportsSecureKeystore: true,
      supportsQuickLaunchTrigger: false,
      summary: 'Linux desktop runtime: AppIndicator tray icon, X11 global hotkeys, XDG autostart .desktop writer, zenity/kdialog file picker, 0600 user keystore, and xdg-open share helper.',
    );
  }

  bool _disposed = false;
  bool _attachingEventListeners = false;

  /// Starts listening for native global hotkey and tray events.
  void attachEventListeners() {
    if (_disposed || _hotkeySub != null || _attachingEventListeners) return;
    if (!Platform.isWindows && !Platform.isMacOS && !Platform.isLinux) return;
    _attachingEventListeners = true;
    unawaited(_attachEventListenersAsync());
  }

  Future<void> _attachEventListenersAsync() async {
    try {
      // Probe the native desktop runner before subscribing to the EventChannel.
      // Flutter's EventChannel reports MissingPluginException via
      // FlutterError.reportError rather than onError, which fails headless
      // Windows widget tests where no C++ runner is attached.
      await _desktopChannel.invokeMethod<dynamic>('ping');
    } on PlatformException {
      // The handler exists but rejected the probe: still subscribe.
    } catch (_) {
      // MissingPluginException (no C++ runner) or no Flutter binding at all
      // (plain unit tests that start AppState): nothing to listen to.
      _attachingEventListeners = false;
      return;
    }
    if (_disposed || _hotkeySub != null) {
      _attachingEventListeners = false;
      return;
    }
    try {
      _hotkeySub = _hotkeyEventChannel.receiveBroadcastStream().listen((
        dynamic event,
      ) {
        if (_disposed) return;
        if (event is Map) {
          final kind = event['kind']?.toString() ?? 'hotkey';
          final action = event['action']?.toString().trim() ?? '';
          if (action.isEmpty) return;
          if (kind == 'tray') {
            if (!_trayActionController.isClosed) {
              _trayActionController.add(action);
            }
          } else {
            if (!_hotkeyActionController.isClosed) {
              _hotkeyActionController.add(action);
            }
          }
        } else if (event is String && event.trim().isNotEmpty) {
          if (!_hotkeyActionController.isClosed) {
            _hotkeyActionController.add(event.trim());
          }
        }
      }, onError: (_) {});
    } catch (_) {
      // Best effort.
    } finally {
      _attachingEventListeners = false;
    }
  }

  /// Triggers an in-app or simulated hotkey action (also used by keyboard
  /// shortcuts widget and automated tests).
  void dispatchHotkeyAction(String actionId) {
    final clean = actionId.trim();
    if (_disposed || clean.isEmpty) return;
    if (!_hotkeyActionController.isClosed) {
      _hotkeyActionController.add(clean);
    }
  }

  /// Initializes or updates the desktop System Tray icon and tooltip.
  Future<bool> configureSystemTray({
    required bool enabled,
    String tooltip = 'VoxBar — Private Meeting Intelligence',
    bool isRecording = false,
  }) async {
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      try {
        final ok = await _desktopChannel.invokeMethod<bool>('configureTray', {
          'enabled': enabled,
          'tooltip': tooltip,
          'isRecording': isRecording,
        });
        return ok ?? false;
      } on MissingPluginException {
        return false;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  /// Registers desktop global hotkeys (e.g. `toggle_recording`, `toggle_dictation`,
  /// `show_window`, `command_palette`).
  Future<List<HotkeyRegistrationStatus>> registerGlobalHotkeys(
    Map<String, String> shortcutsByAction,
  ) async {
    _registeredHotkeys.clear();
    for (final entry in shortcutsByAction.entries) {
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        try {
          final res = await _desktopChannel.invokeMapMethod<String, dynamic>(
            'registerHotkey',
            {'actionId': entry.key, 'shortcut': entry.value},
          );
          _registeredHotkeys.add(
            HotkeyRegistrationStatus(
              actionId: entry.key,
              shortcut: entry.value,
              registered: res?['registered'] == true,
              errorMessage: res?['registered'] == true
                  ? ''
                  : (res?['message']?.toString() ?? 'OS registration failed.'),
            ),
          );
          continue;
        } on MissingPluginException {
          // Fall through to in-app shortcut status.
        } catch (e) {
          _registeredHotkeys.add(
            HotkeyRegistrationStatus(
              actionId: entry.key,
              shortcut: entry.value,
              registered: false,
              errorMessage: 'OS registration failed: $e',
            ),
          );
          continue;
        }
      }
      _registeredHotkeys.add(
        HotkeyRegistrationStatus(
          actionId: entry.key,
          shortcut: entry.value,
          registered: true,
        ),
      );
    }
    return registeredHotkeys;
  }

  /// Sets OS launch-at-login autostart (Windows Registry Run key, macOS
  /// login item, or Linux XDG `.desktop`).
  Future<bool> setAutoStartEnabled(
    bool enabled, {
    String? linuxAutostartDirOverride,
  }) async {
    if (Platform.isWindows || Platform.isMacOS) {
      try {
        final ok = await _desktopChannel.invokeMethod<bool>('setAutoStart', {
          'enabled': enabled,
        });
        return ok ?? false;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isLinux) {
      try {
        final home = Platform.environment['HOME'];
        final dirPath =
            linuxAutostartDirOverride ??
            (home != null ? p.join(home, '.config', 'autostart') : null);
        if (dirPath == null) return false;
        final desktopFile = File(p.join(dirPath, 'voxbar.desktop'));
        if (!enabled) {
          if (await desktopFile.exists()) {
            await desktopFile.delete();
          }
          return true;
        }
        await Directory(dirPath).create(recursive: true);
        final execPath = Platform.resolvedExecutable;
        final escapedExec = execPath
            .replaceAll(r'\', r'\\')
            .replaceAll('"', r'\"')
            .replaceAll(r'$', r'\$')
            .replaceAll('`', r'\`');
        await desktopFile.writeAsString(
          '[Desktop Entry]\n'
          'Type=Application\n'
          'Name=VoxBar\n'
          'Comment=Private Local Meeting Intelligence\n'
          'Exec="$escapedExec"\n'
          'Terminal=false\n'
          'X-GNOME-Autostart-enabled=true\n',
        );
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  /// Prevents system sleep during active recording (`SetThreadExecutionState` on Windows).
  Future<bool> setKeepAwake(bool enabled) async {
    if (Platform.isWindows ||
        Platform.isMacOS ||
        Platform.isAndroid ||
        Platform.isIOS) {
      try {
        final ok = await _desktopChannel.invokeMethod<bool>('setKeepAwake', {
          'enabled': enabled,
        });
        return ok ?? true;
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  /// Starts OS background recording service (Android Foreground Service /
  /// iOS AVAudioSession background mode / Windows keep-awake).
  Future<bool> startBackgroundRecordingService({
    required String sessionTitle,
    bool includeSystemAudio = false,
    bool chinese = false,
  }) async {
    await setKeepAwake(true);
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final ok = await _backgroundChannel.invokeMethod<bool>(
          'startBackgroundRecording',
          {
            'title': sessionTitle,
            'includeSystemAudio': includeSystemAudio,
            // The recording notification's text and buttons.
            'body': chinese ? '正在录音并实时转写' : 'Recording and transcribing',
            'pauseLabel': chinese ? '暂停' : 'Pause',
            'stopLabel': chinese ? '停止' : 'Stop',
          },
        );
        return ok ?? true;
      } catch (_) {
        return true;
      }
    }
    return true;
  }

  Future<void> stopBackgroundRecordingService() async {
    await setKeepAwake(false);
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        await _backgroundChannel.invokeMethod<void>('stopBackgroundRecording');
      } catch (_) {}
    }
  }

  /// Prompts native biometric authentication (Android BiometricPrompt / iOS
  /// Face ID & Touch ID / Windows Hello) with graceful fallback when absent.
  Future<BiometricAuthResult> authenticateWithBiometrics({
    String reason = 'Unlock VoxBar Encrypted Vault',
  }) async {
    if (Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isWindows ||
        Platform.isMacOS) {
      try {
        final res = await _securityChannel.invokeMapMethod<String, dynamic>(
          'authenticateBiometric',
          {'reason': reason},
        );
        if (res != null) {
          return BiometricAuthResult(
            authenticated: res['authenticated'] == true,
            available: res['available'] == true,
            method: res['method']?.toString() ?? 'os-biometric',
            message: res['message']?.toString() ?? '',
          );
        }
      } on MissingPluginException {
        // Fall through.
      } catch (e) {
        return BiometricAuthResult(
          authenticated: false,
          available: false,
          method: 'error',
          message: 'Biometric authentication failed: $e',
        );
      }
    }
    return const BiometricAuthResult(
      authenticated: false,
      available: false,
      method: 'pin-only',
      message: 'OS biometric prompt unavailable on this platform — use your PIN/passphrase.',
    );
  }

  static List<String> sanitizeExtensions(List<String> extensions) {
    final cleaned = <String>[];
    for (final raw in extensions) {
      final trimmed = raw
          .trim()
          .replaceFirst(RegExp(r'^\.+'), '')
          .toLowerCase();
      if (trimmed.isNotEmpty && RegExp(r'^[a-z0-9]{1,16}$').hasMatch(trimmed)) {
        if (!cleaned.contains(trimmed)) cleaned.add(trimmed);
      }
    }
    return cleaned;
  }

  /// Opens an OS-native file picker (`ACTION_OPEN_DOCUMENT` on Android,
  /// `UIDocumentPickerViewController` on iOS, `GetOpenFileNameW` on Windows,
  /// `zenity`/`kdialog` on Linux). Returns the selected absolute file path or null.
  Future<String?> pickLocalFile({
    String title = 'Select file',
    List<String> allowedExtensions = const [],
  }) async {
    final safeExts = sanitizeExtensions(allowedExtensions);
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final path = await _backgroundChannel.invokeMethod<String>(
          'pickLocalFile',
          {'title': title, 'extensions': safeExts},
        );
        if (path != null && path.trim().isNotEmpty) return path.trim();
      } catch (_) {}
      return null;
    }
    if (Platform.isWindows || Platform.isMacOS) {
      try {
        final path = await _desktopChannel.invokeMethod<String>(
          'pickLocalFile',
          {'title': title, 'extensions': safeExts},
        );
        if (path != null && path.trim().isNotEmpty) return path.trim();
      } catch (_) {}
      return null;
    }
    if (Platform.isLinux) {
      try {
        final args = <String>['--file-selection', '--title=$title'];
        if (safeExts.isNotEmpty) {
          final filter = safeExts.map((e) => '*.$e').join(' ');
          args.add('--file-filter=$filter');
        }
        final res = await Process.run('zenity', args);
        if (res.exitCode == 0) {
          final out = res.stdout.toString().trim();
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
      try {
        final kArgs = <String>[
          '--getopenfilename',
          Platform.environment['HOME'] ?? '.',
        ];
        if (safeExts.isNotEmpty) {
          kArgs.add(safeExts.map((e) => '*.$e').join(' '));
        }
        kArgs.addAll(['--title', title]);
        final res = await Process.run('kdialog', kArgs);
        if (res.exitCode == 0) {
          final out = res.stdout.toString().trim();
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Asks for what system-audio capture needs: Android's screen-capture
  /// consent (AudioPlaybackCapture, every recording), or macOS's Screen &
  /// System Audio Recording permission (asked once; it applies after
  /// VoxBar is reopened).
  Future<bool> requestSystemAudioPermission() async {
    try {
      if (Platform.isAndroid) {
        final ok = await _backgroundChannel.invokeMethod<bool>(
          'requestMediaProjection',
        );
        return ok ?? false;
      }
      if (Platform.isMacOS) {
        final ok = await const MethodChannel('com.voxbar.app/audio_capture')
            .invokeMethod<bool>('requestSystemAudioPermission');
        return ok ?? false;
      }
    } on MissingPluginException {
      // No native side (tests): capture says if it isn't allowed.
      return !Platform.isAndroid;
    } catch (_) {
      return false;
    }
    return true;
  }

  /// Opens the system's privacy settings for the microphone or (macOS)
  /// system-audio recording.
  Future<bool> openPrivacySettings(String pane) async {
    if (!Platform.isMacOS) return false;
    try {
      final ok = await _desktopChannel.invokeMethod<bool>(
        'openPrivacySettings',
        {'pane': pane},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Reads & clears any pending quick-launch action triggered by Android Quick
  /// Settings Tile, Android Share Intent, or iOS Action Button / AppIntents.
  Future<Map<String, dynamic>?> consumePendingQuickAction() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    try {
      final res = await _backgroundChannel.invokeMapMethod<String, dynamic>(
        'consumePendingQuickAction',
      );
      return res;
    } catch (_) {
      return null;
    }
  }

  File? _localKeystoreFile(String key, {String? baseDirOverride}) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return null;
    final safeKey = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    if (safeKey.isEmpty ||
        safeKey == '.' ||
        safeKey == '..' ||
        safeKey.startsWith('..')) {
      return null;
    }
    String? baseDir = baseDirOverride;
    if (baseDir == null || baseDir.isEmpty) {
      if (Platform.isWindows) {
        final localAppData = Platform.environment['LOCALAPPDATA'];
        final appData = Platform.environment['APPDATA'];
        final userProfile = Platform.environment['USERPROFILE'];
        if (localAppData != null && localAppData.isNotEmpty) {
          baseDir = p.join(localAppData, 'VoxBar', '.keystore');
        } else if (appData != null && appData.isNotEmpty) {
          baseDir = p.join(appData, 'VoxBar', '.keystore');
        } else if (userProfile != null && userProfile.isNotEmpty) {
          baseDir = p.join(userProfile, '.config', 'voxbar', '.keystore');
        }
      } else if (Platform.isMacOS) {
        // An unsigned app's Keychain items ask for the login password
        // again after each update: a file only this user can read.
        final home = Platform.environment['HOME'];
        if (home != null && home.isNotEmpty) {
          baseDir = p.join(
            home,
            'Library',
            'Application Support',
            'com.voxbar.app',
            '.keystore',
          );
        }
      } else {
        final xdg = Platform.environment['XDG_CONFIG_HOME'];
        final home = Platform.environment['HOME'];
        if (xdg != null && xdg.isNotEmpty) {
          baseDir = p.join(xdg, 'voxbar', '.keystore');
        } else if (home != null && home.isNotEmpty) {
          baseDir = p.join(home, '.config', 'voxbar', '.keystore');
        }
      }
    }
    if (baseDir == null || baseDir.isEmpty) return null;
    return File(p.join(baseDir, '$safeKey.key'));
  }

  Future<bool> _saveLocalKeystoreSecret(
    String key,
    String value, {
    String? baseDirOverride,
  }) async {
    try {
      final file = _localKeystoreFile(key, baseDirOverride: baseDirOverride);
      if (file == null) return false;
      await file.parent.create(recursive: true);
      if (!Platform.isWindows) {
        await Process.run('chmod', ['700', file.parent.path]);
      }
      final tmp = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      // Private before the secret is written, not after.
      await tmp.create();
      if (!Platform.isWindows) {
        await Process.run('chmod', ['600', tmp.path]);
      }
      await tmp.writeAsString(value, flush: true);
      if (Platform.isWindows && await file.exists()) {
        await file.delete();
      }
      await tmp.rename(file.path);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _readLocalKeystoreSecret(
    String key, {
    String? baseDirOverride,
  }) async {
    try {
      final file = _localKeystoreFile(key, baseDirOverride: baseDirOverride);
      if (file == null || !await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<bool> _deleteLocalKeystoreSecret(
    String key, {
    String? baseDirOverride,
  }) async {
    try {
      final file = _localKeystoreFile(key, baseDirOverride: baseDirOverride);
      if (file == null) return false;
      if (await file.exists()) {
        await file.delete();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Stores a secret string in the OS hardware-backed keystore
  /// (Android KeyStore AES-GCM, iOS Keychain, Windows DPAPI, or user-only
  /// 0600 keystore file on Linux).
  Future<bool> saveSecureSecret(
    String key,
    String value, {
    String? linuxKeystoreDirOverride,
  }) async {
    if (key.trim().isEmpty) return false;
    if (Platform.isLinux || Platform.isMacOS) {
      return _saveLocalKeystoreSecret(
        key,
        value,
        baseDirOverride: linuxKeystoreDirOverride,
      );
    }
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isWindows) {
      return false;
    }
    try {
      final ok = await _securityChannel.invokeMethod<bool>('saveSecureSecret', {
        'key': key,
        'value': value,
      });
      return ok ?? false;
    } on MissingPluginException {
      if (Platform.isWindows) {
        return _saveLocalKeystoreSecret(
          key,
          value,
          baseDirOverride: linuxKeystoreDirOverride,
        );
      }
      return false;
    } on FlutterError {
      // Pure Dart `flutter test` runs without WidgetsFlutterBinding initialized.
      if (Platform.isWindows) {
        return _saveLocalKeystoreSecret(
          key,
          value,
          baseDirOverride: linuxKeystoreDirOverride,
        );
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Reads a secret string from the OS hardware-backed keystore.
  Future<String?> readSecureSecret(
    String key, {
    String? linuxKeystoreDirOverride,
  }) async {
    if (key.trim().isEmpty) return null;
    if (Platform.isLinux || Platform.isMacOS) {
      return _readLocalKeystoreSecret(
        key,
        baseDirOverride: linuxKeystoreDirOverride,
      );
    }
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isWindows) {
      return null;
    }
    try {
      final value = await _securityChannel.invokeMethod<String>(
        'readSecureSecret',
        {'key': key},
      );
      return value;
    } on MissingPluginException {
      if (Platform.isWindows) {
        return _readLocalKeystoreSecret(
          key,
          baseDirOverride: linuxKeystoreDirOverride,
        );
      }
      return null;
    } on FlutterError {
      if (Platform.isWindows) {
        return _readLocalKeystoreSecret(
          key,
          baseDirOverride: linuxKeystoreDirOverride,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Deletes a secret string from the OS hardware-backed keystore.
  Future<bool> deleteSecureSecret(
    String key, {
    String? linuxKeystoreDirOverride,
  }) async {
    if (key.trim().isEmpty) return false;
    if (Platform.isLinux || Platform.isMacOS) {
      return _deleteLocalKeystoreSecret(
        key,
        baseDirOverride: linuxKeystoreDirOverride,
      );
    }
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isWindows) {
      return false;
    }
    try {
      final ok = await _securityChannel.invokeMethod<bool>(
        'deleteSecureSecret',
        {'key': key},
      );
      return ok ?? false;
    } on MissingPluginException {
      if (Platform.isWindows) {
        return _deleteLocalKeystoreSecret(
          key,
          baseDirOverride: linuxKeystoreDirOverride,
        );
      }
      return false;
    } on FlutterError {
      if (Platform.isWindows) {
        return _deleteLocalKeystoreSecret(
          key,
          baseDirOverride: linuxKeystoreDirOverride,
        );
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Scans an iOS ReplayKit / Share Extension App Group inbox directory (or a
  /// Android shared_inbox / caller-provided directory for testing) for newly
  /// shared recordings/docs.
  Future<List<SharedInboxImportItem>> scanSharedInbox({
    String? inboxDirectoryOverride,
  }) async {
    String? inboxPath = inboxDirectoryOverride;
    if (inboxPath == null && (Platform.isIOS || Platform.isAndroid)) {
      try {
        inboxPath = await _backgroundChannel.invokeMethod<String>(
          'getSharedInboxPath',
        );
      } catch (_) {}
    }
    if (inboxPath == null || inboxPath.isEmpty) return const [];
    final dir = Directory(inboxPath);
    if (!await dir.exists()) return const [];

    final items = <SharedInboxImportItem>[];
    const audioExts = {
      '.wav',
      '.m4a',
      '.mp3',
      '.aac',
      '.ogg',
      '.flac',
      '.mp4',
      '.caf',
    };
    const ignoredExts = {'.tmp', '.part', '.crdownload'};
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        final ext = p.extension(name).toLowerCase();
        if (ignoredExts.contains(ext)) continue;
        try {
          final stat = await entity.stat();
          items.add(
            SharedInboxImportItem(
              filePath: entity.path,
              fileName: name,
              sizeBytes: stat.size,
              kind: audioExts.contains(ext) ? 'audio' : 'document',
              modifiedAt: stat.modified,
            ),
          );
        } catch (_) {
          // Skip files that disappeared or became unreadable mid-scan.
        }
      }
    } catch (_) {}
    items.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return items;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _hotkeySub?.cancel();
    } catch (_) {}
    _hotkeySub = null;
    if (!_hotkeyActionController.isClosed) {
      await _hotkeyActionController.close();
    }
    if (!_trayActionController.isClosed) {
      await _trayActionController.close();
    }
  }
}
