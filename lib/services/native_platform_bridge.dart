import 'dart:async';
import 'dart:io';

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
/// - Linux: `.desktop` XDG autostart, clipboard/xdotool fallback, graceful degradation
class NativePlatformBridge {
  static const MethodChannel _desktopChannel =
      MethodChannel('com.voxbar.app/desktop_platform');
  static const EventChannel _hotkeyEventChannel =
      EventChannel('com.voxbar.app/hotkeys');
  static const MethodChannel _securityChannel =
      MethodChannel('com.voxbar.app/security');
  static const MethodChannel _backgroundChannel =
      MethodChannel('com.voxbar.app/background_capture');

  final StreamController<String> _hotkeyActionController =
      StreamController<String>.broadcast();
  final StreamController<String> _trayActionController =
      StreamController<String>.broadcast();

  StreamSubscription<dynamic>? _hotkeySub;
  final List<HotkeyRegistrationStatus> _registeredHotkeys = [];
  bool _trayEnabled = false;
  bool _keepAwakeEnabled = false;
  bool _backgroundServiceRunning = false;

  Stream<String> get hotkeyActions => _hotkeyActionController.stream;
  Stream<String> get trayActions => _trayActionController.stream;
  List<HotkeyRegistrationStatus> get registeredHotkeys =>
      List.unmodifiable(_registeredHotkeys);
  bool get isTrayEnabled => _trayEnabled;
  bool get isKeepAwakeEnabled => _keepAwakeEnabled;
  bool get isBackgroundServiceRunning => _backgroundServiceRunning;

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
        summary:
            'Windows native bridge: WASAPI dual-channel loopback, Win32 System Tray, RegisterHotKey global shortcuts, SendInput dictation paste, Win32 File Picker, DPAPI keystore, and Registry autostart.',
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
        summary:
            'Android native bridge: Foreground Recording Service, Android 10+ MediaProjection AudioPlaybackCapture, Quick Settings Tile, Share Target, SAF File Picker, Android KeyStore, and BiometricPrompt.',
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
        summary:
            'iOS native bridge: AVAudioSession background + Bluetooth HFP, ReplayKit App Group Broadcast Handler, Share Extension, Action Button AppIntents, Document Picker, Share Sheet, Keychain, and Face ID / Touch ID.',
      );
    }
    return const NativePlatformCapabilities(
      platform: 'Linux',
      supportsSystemTray: false,
      supportsGlobalHotkeys: false,
      supportsSystemLoopback: true,
      supportsBackgroundService: true,
      supportsBiometrics: false,
      supportsAutoStart: true,
      supportsSendInputPaste: false,
      supportsReplayKitInbox: false,
      supportsNativeFilePicker: true,
      supportsNativeShare: true,
      supportsSecureKeystore: false,
      supportsQuickLaunchTrigger: false,
      summary:
          'Linux desktop runtime: XDG autostart .desktop writer, zenity/kdialog file picker, xdg-open share helper, and in-app hotkey/tray support.',
    );
  }

  /// Starts listening for native global hotkey and tray events.
  void attachEventListeners() {
    if (_hotkeySub != null) return;
    if (!Platform.isWindows && !Platform.isMacOS) return;
    try {
      _hotkeySub = _hotkeyEventChannel.receiveBroadcastStream().listen(
        (dynamic event) {
          if (event is Map) {
            final kind = event['kind']?.toString() ?? 'hotkey';
            final action = event['action']?.toString() ?? '';
            if (action.isEmpty) return;
            if (kind == 'tray') {
              _trayActionController.add(action);
            } else {
              _hotkeyActionController.add(action);
            }
          } else if (event is String && event.isNotEmpty) {
            _hotkeyActionController.add(event);
          }
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  /// Triggers an in-app or simulated hotkey action (also used by keyboard
  /// shortcuts widget and automated tests).
  void dispatchHotkeyAction(String actionId) {
    if (!_hotkeyActionController.isClosed) {
      _hotkeyActionController.add(actionId);
    }
  }

  /// Initializes or updates the desktop System Tray icon and tooltip.
  Future<bool> configureSystemTray({
    required bool enabled,
    String tooltip = 'VoxBar — Private Meeting Intelligence',
    bool isRecording = false,
  }) async {
    _trayEnabled = enabled;
    if (Platform.isWindows) {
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
      if (Platform.isWindows) {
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

  /// Sets OS launch-at-login autostart (Windows Registry Run key or Linux XDG `.desktop`).
  Future<bool> setAutoStartEnabled(
    bool enabled, {
    String? linuxAutostartDirOverride,
  }) async {
    if (Platform.isWindows) {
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
        final dirPath = linuxAutostartDirOverride ??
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
        await desktopFile.writeAsString(
          '[Desktop Entry]\n'
          'Type=Application\n'
          'Name=VoxBar\n'
          'Comment=Private Local Meeting Intelligence\n'
          'Exec=$execPath\n'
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
    _keepAwakeEnabled = enabled;
    if (Platform.isWindows || Platform.isAndroid || Platform.isIOS) {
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

  /// Copies [text] to the clipboard and, on Windows when [autoPaste] is true,
  /// invokes native `SendInput` Ctrl+V to paste directly into the active app.
  Future<String> commitDictationText({
    required String text,
    bool autoPaste = false,
  }) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {}

    if (autoPaste && Platform.isWindows) {
      try {
        final pasted = await _desktopChannel.invokeMethod<bool>(
          'pasteIntoActiveWindow',
          {'text': text},
        );
        if (pasted == true) {
          return 'Inserted directly into active window via Win32 SendInput.';
        }
      } catch (_) {}
    }
    return 'Copied to clipboard — ready to paste anywhere.';
  }

  /// Starts OS background recording service (Android Foreground Service /
  /// iOS AVAudioSession background mode / Windows keep-awake).
  Future<bool> startBackgroundRecordingService({
    required String sessionTitle,
    bool includeSystemAudio = false,
  }) async {
    _backgroundServiceRunning = true;
    await setKeepAwake(true);
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final ok = await _backgroundChannel.invokeMethod<bool>(
          'startBackgroundRecording',
          {
            'title': sessionTitle,
            'includeSystemAudio': includeSystemAudio,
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
    _backgroundServiceRunning = false;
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
    if (Platform.isAndroid || Platform.isIOS || Platform.isWindows) {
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

  /// Opens an OS-native file picker (`ACTION_OPEN_DOCUMENT` on Android,
  /// `UIDocumentPickerViewController` on iOS, `GetOpenFileNameW` on Windows,
  /// `zenity`/`kdialog` on Linux). Returns the selected absolute file path or null.
  Future<String?> pickLocalFile({
    String title = 'Select file',
    List<String> allowedExtensions = const [],
  }) async {
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final path = await _backgroundChannel.invokeMethod<String>(
          'pickLocalFile',
          {
            'title': title,
            'extensions': allowedExtensions,
          },
        );
        if (path != null && path.trim().isNotEmpty) return path.trim();
      } catch (_) {}
      return null;
    }
    if (Platform.isWindows) {
      try {
        final path = await _desktopChannel.invokeMethod<String>(
          'pickLocalFile',
          {
            'title': title,
            'extensions': allowedExtensions,
          },
        );
        if (path != null && path.trim().isNotEmpty) return path.trim();
      } catch (_) {}
      return null;
    }
    if (Platform.isLinux) {
      try {
        final args = <String>['--file-selection', '--title=$title'];
        if (allowedExtensions.isNotEmpty) {
          final filter = allowedExtensions.map((e) => '*.$e').join(' ');
          args.add('--file-filter=$filter');
        }
        final res = await Process.run('zenity', args);
        if (res.exitCode == 0) {
          final out = res.stdout.toString().trim();
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Opens the native OS Share Sheet (WeChat/DingTalk/Mail/AirDrop/Files) for a
  /// file or text snippet, falling back to clipboard + file reveal on desktop.
  Future<bool> shareFileOrText({
    String? filePath,
    String? text,
    String subject = 'VoxBar Export',
  }) async {
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final ok = await _backgroundChannel.invokeMethod<bool>(
          'shareFileOrText',
          {
            'filePath': filePath ?? '',
            'text': text ?? '',
            'subject': subject,
          },
        );
        if (ok == true) return true;
      } catch (_) {}
    }
    if (Platform.isWindows) {
      try {
        final ok = await _desktopChannel.invokeMethod<bool>(
          'shareFileOrText',
          {
            'filePath': filePath ?? '',
            'text': text ?? '',
            'subject': subject,
          },
        );
        if (ok == true) return true;
      } catch (_) {}
    }
    if (text != null && text.isNotEmpty) {
      try {
        await Clipboard.setData(ClipboardData(text: text));
      } catch (_) {}
    }
    if (Platform.isLinux && filePath != null && filePath.isNotEmpty) {
      try {
        await Process.start('xdg-open', [p.dirname(filePath)]);
        return true;
      } catch (_) {}
    }
    return (text != null && text.isNotEmpty) ||
        (filePath != null && filePath.isNotEmpty);
  }

  /// Requests Android 10+ MediaProjection permission so `AudioPlaybackCapture`
  /// can capture Zoom/Teams/WeChat/Google Meet system audio alongside mic.
  Future<bool> requestAndroidSystemAudioPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _backgroundChannel
          .invokeMethod<bool>('requestMediaProjection');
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
      final res = await _backgroundChannel
          .invokeMapMethod<String, dynamic>('consumePendingQuickAction');
      return res;
    } catch (_) {
      return null;
    }
  }

  File? _linuxKeystoreFile(String key) {
    final safeKey = key.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    if (safeKey.isEmpty) return null;
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    final home = Platform.environment['HOME'];
    final baseDir = (xdg != null && xdg.isNotEmpty)
        ? p.join(xdg, 'voxbar', '.keystore')
        : (home != null && home.isNotEmpty)
            ? p.join(home, '.config', 'voxbar', '.keystore')
            : null;
    if (baseDir == null) return null;
    return File(p.join(baseDir, '$safeKey.key'));
  }

  /// Stores a secret string in the OS hardware-backed keystore
  /// (Android KeyStore AES-GCM, iOS Keychain, Windows DPAPI, or user-only
  /// 0600 keystore file on Linux).
  Future<bool> saveSecureSecret(String key, String value) async {
    if (Platform.isLinux) {
      try {
        final file = _linuxKeystoreFile(key);
        if (file == null) return false;
        await file.parent.create(recursive: true);
        await file.writeAsString(value, flush: true);
        await Process.run('chmod', ['700', file.parent.path]);
        await Process.run('chmod', ['600', file.path]);
        return true;
      } catch (_) {
        return false;
      }
    }
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isWindows) {
      return false;
    }
    try {
      final ok = await _securityChannel.invokeMethod<bool>(
        'saveSecureSecret',
        {'key': key, 'value': value},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Reads a secret string from the OS hardware-backed keystore.
  Future<String?> readSecureSecret(String key) async {
    if (Platform.isLinux) {
      try {
        final file = _linuxKeystoreFile(key);
        if (file == null || !await file.exists()) return null;
        return await file.readAsString();
      } catch (_) {
        return null;
      }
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
    } catch (_) {
      return null;
    }
  }

  /// Deletes a secret string from the OS hardware-backed keystore.
  Future<bool> deleteSecureSecret(String key) async {
    if (Platform.isLinux) {
      try {
        final file = _linuxKeystoreFile(key);
        if (file == null) return false;
        if (await file.exists()) {
          await file.delete();
        }
        return true;
      } catch (_) {
        return false;
      }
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
    const audioExts = {'.wav', '.m4a', '.mp3', '.aac', '.ogg', '.flac', '.mp4', '.caf'};
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final stat = await entity.stat();
      final ext = p.extension(entity.path).toLowerCase();
      items.add(
        SharedInboxImportItem(
          filePath: entity.path,
          fileName: p.basename(entity.path),
          sizeBytes: stat.size,
          kind: audioExts.contains(ext) ? 'audio' : 'document',
          modifiedAt: stat.modified,
        ),
      );
    }
    items.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return items;
  }

  Future<void> dispose() async {
    await _hotkeySub?.cancel();
    await _hotkeyActionController.close();
    await _trayActionController.close();
  }
}
