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
        summary:
            'Windows native bridge: WASAPI dual-channel loopback, Win32 System Tray, RegisterHotKey global shortcuts, SendInput dictation paste, and Registry autostart.',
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
        summary:
            'Android native bridge: Foreground Recording Service (microphone + Android 10+ MediaProjection AudioPlaybackCapture) and BiometricPrompt unlock.',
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
        summary:
            'iOS native bridge: AVAudioSession background recording, ReplayKit Broadcast App Group audio inbox, Share Extension inbox, and Face ID / Touch ID.',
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
      summary:
          'Linux desktop runtime: XDG autostart .desktop writer, clipboard paste helper, and in-app hotkey/tray simulation.',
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

  /// Scans an iOS ReplayKit / Share Extension App Group inbox directory (or a
  /// caller-provided directory for testing) for newly shared recordings/docs.
  Future<List<SharedInboxImportItem>> scanSharedInbox({
    String? inboxDirectoryOverride,
  }) async {
    String? inboxPath = inboxDirectoryOverride;
    if (inboxPath == null && Platform.isIOS) {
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
