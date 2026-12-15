import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

/// A call in progress: a meeting app (or a browser) is using the
/// microphone, or playing the call's audio while you only listen.
class DetectedMeetingApp {
  const DetectedMeetingApp({
    required this.appId,
    required this.nameEn,
    required this.nameZh,
    required this.matchedProcess,
    required this.detectedAt,
    this.usingMic = true,
  });

  final String appId;
  final String nameEn;
  final String nameZh;

  /// What the OS reported as using the microphone or playing audio.
  final String matchedProcess;
  final DateTime detectedAt;

  /// Whether the app has the microphone; otherwise it is only playing
  /// audio (you are muted, or listening in).
  final bool usingMic;

  /// Whether this is a web call in a browser rather than a meeting app.
  bool get isBrowser => appId == 'browser';
}

class MeetingAppSignature {
  const MeetingAppSignature({
    required this.appId,
    required this.nameEn,
    required this.nameZh,
    required this.patterns,
    this.meetingUrlHosts = const [],
    this.playsOtherMedia = false,
  });

  final String appId;
  final String nameEn;
  final String nameZh;

  /// Lower-case fragments of the app's executable, package or stream name.
  final List<String> patterns;

  /// Hosts of the app's join links, to match a calendar event.
  final List<String> meetingUrlHosts;

  /// The app also plays voice messages, videos or music, so its sound alone
  /// is not a call.
  final bool playsOtherMedia;
}

/// Detects a meeting that is actually happening, not one that could. You
/// are in a call when a meeting app
/// - has the microphone (Teams, Zoom and the rest open it only for a call,
///   and keep it open while you are muted), or
/// - is playing audio: you are muted or only listening, and others talk.
///
/// The OS sources:
/// - Windows: the privacy consent store behind the microphone indicator
///   (`CapabilityAccessManager\ConsentStore\microphone`, per app: when it
///   started and stopped using the microphone), and the active playback
///   sessions of the audio mixer (WASAPI `IAudioSessionManager2`).
/// - Linux: the recording and playback streams on PulseAudio / PipeWire.
///
/// [micUsersLister] and [playbackAppsLister] replace the OS in tests.
class MeetingDetectorService {
  MeetingDetectorService({this.micUsersLister, this.playbackAppsLister});

  final Future<List<String>> Function()? micUsersLister;
  final Future<List<String>> Function()? playbackAppsLister;

  static const List<MeetingAppSignature> signatures = [
    MeetingAppSignature(
      appId: 'teams',
      nameEn: 'Microsoft Teams',
      nameZh: 'Microsoft Teams',
      patterns: [
        'msteams',
        'ms-teams',
        'teams.exe',
        'microsoft teams',
        'com.microsoft.teams',
      ],
      meetingUrlHosts: ['teams.microsoft.com', 'teams.live.com'],
    ),
    MeetingAppSignature(
      appId: 'zoom',
      nameEn: 'Zoom',
      nameZh: 'Zoom',
      patterns: ['zoom'],
      meetingUrlHosts: ['zoom.us', 'zoom.com', 'zoomgov.com'],
    ),
    MeetingAppSignature(
      appId: 'wemeet',
      nameEn: 'Tencent Meeting',
      nameZh: '腾讯会议',
      patterns: ['wemeet', 'tencentmeeting', 'com.tencent.meeting'],
      meetingUrlHosts: ['meeting.tencent.com', 'voovmeeting.com'],
    ),
    MeetingAppSignature(
      appId: 'feishu',
      nameEn: 'Feishu / Lark',
      nameZh: '飞书',
      patterns: ['feishu', 'lark'],
      meetingUrlHosts: ['vc.feishu.cn', 'larksuite.com'],
    ),
    MeetingAppSignature(
      appId: 'dingtalk',
      nameEn: 'DingTalk',
      nameZh: '钉钉',
      patterns: ['dingtalk'],
      meetingUrlHosts: ['dingtalk.com'],
    ),
    MeetingAppSignature(
      appId: 'webex',
      nameEn: 'Webex',
      nameZh: 'Webex',
      patterns: ['webex', 'ciscocollabhost', 'atmgr.exe'],
      meetingUrlHosts: ['webex.com'],
    ),
    MeetingAppSignature(
      appId: 'slack',
      nameEn: 'Slack',
      nameZh: 'Slack',
      patterns: ['slack'],
      playsOtherMedia: true,
    ),
    MeetingAppSignature(
      appId: 'skype',
      nameEn: 'Skype',
      nameZh: 'Skype',
      patterns: ['skype'],
      meetingUrlHosts: ['join.skype.com'],
      playsOtherMedia: true,
    ),
    MeetingAppSignature(
      appId: 'discord',
      nameEn: 'Discord',
      nameZh: 'Discord',
      patterns: ['discord'],
      playsOtherMedia: true,
    ),
    MeetingAppSignature(
      appId: 'whatsapp',
      nameEn: 'WhatsApp',
      nameZh: 'WhatsApp',
      patterns: ['whatsapp'],
      playsOtherMedia: true,
    ),
    MeetingAppSignature(
      appId: 'wechat',
      nameEn: 'WeChat',
      nameZh: '微信',
      patterns: ['wechat', 'weixin'],
      playsOtherMedia: true,
    ),
    MeetingAppSignature(
      appId: 'gotomeeting',
      nameEn: 'GoTo Meeting',
      nameZh: 'GoTo Meeting',
      patterns: ['gotomeeting', 'g2mcomm', 'goto.exe'],
      meetingUrlHosts: ['gotomeeting.com', 'goto.com'],
    ),
    // Google Meet, Teams or Zoom on the web: the browser holds the mic.
    MeetingAppSignature(
      appId: 'browser',
      nameEn: 'Browser (web meeting)',
      nameZh: '浏览器网页会议',
      patterns: [
        'chrome',
        'chromium',
        'msedge',
        'firefox',
        'brave',
        'opera',
        'vivaldi',
        'arc.exe',
        // macOS: Safari, Edge and Arc by bundle id.
        'safari',
        'edgemac',
        'thebrowser',
      ],
      meetingUrlHosts: ['meet.google.com', 'whereby.com'],
      playsOtherMedia: true,
    ),
  ];

  static MeetingAppSignature? signatureFor(String appId) =>
      signatures.where((s) => s.appId == appId).firstOrNull;

  bool get isSupportedPlatform =>
      micUsersLister != null ||
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux;

  /// The meeting apps using the microphone or playing audio right now.
  /// An app that also plays other media ([MeetingAppSignature.playsOtherMedia],
  /// e.g. a browser) is listed for its sound too, with [usingMic] false:
  /// the caller decides whether that is a call.
  Future<List<DetectedMeetingApp>> detectActiveMeetings({DateTime? now}) async {
    if (!isSupportedPlatform) return const [];
    final (mic, playback) = await (
      micUsersLister?.call() ?? _listMicUsers(),
      playbackAppsLister?.call() ?? _listPlaybackApps(),
    ).wait;
    return matchMicUsers(mic, playing: playback, now: now);
  }

  /// Which of [micUsers] (what the OS reports as using the microphone) and
  /// [playing] (what plays audio) are meeting apps; VoxBar itself and other
  /// apps are ignored.
  static List<DetectedMeetingApp> matchMicUsers(
    List<String> micUsers, {
    List<String> playing = const [],
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final found = <String, DetectedMeetingApp>{};
    void match(String raw, {required bool mic}) {
      final line = raw.trim();
      // Windows lists other apps by path (`C:#Users#…#Zoom.exe`): match
      // the executable, not folder or user names.
      final lower = line.split(RegExp(r'[#\\/]')).last.toLowerCase();
      if (lower.isEmpty || lower.contains('voxbar')) return;
      for (final sig in signatures) {
        if (!sig.patterns.any(lower.contains)) continue;
        if (found[sig.appId]?.usingMic ?? false) return;
        if (found.containsKey(sig.appId) && !mic) return;
        found[sig.appId] = DetectedMeetingApp(
          appId: sig.appId,
          nameEn: sig.nameEn,
          nameZh: sig.nameZh,
          matchedProcess: line.length > 96
              ? line.substring(line.length - 96)
              : line,
          detectedAt: ts,
          usingMic: mic,
        );
        return;
      }
    }

    for (final raw in micUsers) {
      match(raw, mic: true);
    }
    for (final raw in playing) {
      match(raw, mic: false);
    }
    // Most certain first: the microphone, then a meeting app over a
    // browser.
    int rank(DetectedMeetingApp a) =>
        (a.usingMic ? 0 : 2) + (a.isBrowser ? 1 : 0);
    return found.values.toList()..sort((a, b) => rank(a) - rank(b));
  }

  /// Reads the streams in `pactl list source-outputs` (recording) or
  /// `pactl list sink-inputs` (playback) output: one `binary|name` line per
  /// stream that is not paused (corked).
  static List<String> parsePactlStreams(String output) {
    final users = <String>[];
    for (final block in output.split(
      RegExp(r'^(Source Output|Sink Input) #', multiLine: true),
    )) {
      if (block.trim().isEmpty) continue;
      if (RegExp(r'^\s*Corked:\s*yes', multiLine: true).hasMatch(block)) {
        continue;
      }
      String prop(String key) =>
          RegExp(
            '^\\s*${RegExp.escape(key)} = "([^"]*)"',
            multiLine: true,
          ).firstMatch(block)?.group(1) ??
          '';
      final id = [
        prop('application.process.binary'),
        prop('application.name'),
        prop('application.id'),
      ].where((p) => p.isNotEmpty).join('|');
      if (id.isNotEmpty) users.add(id);
    }
    return users;
  }

  Future<List<String>> _listMicUsers() => _query(
    windows: _windowsMicUsers,
    pactlList: 'source-outputs',
    macMethod: 'listMicUsers',
  );

  Future<List<String>> _listPlaybackApps() => _query(
    windows: _windowsPlaybackApps,
    pactlList: 'sink-inputs',
    macMethod: 'listPlaybackApps',
  );

  Future<List<String>> _query({
    required List<String> Function() windows,
    required String pactlList,
    required String macMethod,
  }) async {
    try {
      if (Platform.isWindows) return await Isolate.run(windows);
      if (Platform.isMacOS) {
        // Core Audio's processes ("bundle id|name").
        final list = await const MethodChannel(
          'com.voxbar.app/desktop_platform',
        ).invokeListMethod<String>(macMethod);
        return list ?? const [];
      }
      if (Platform.isLinux) {
        final res = await Process.run('pactl', [
          'list',
          pactlList,
        ]).timeout(const Duration(seconds: 3));
        if (res.exitCode != 0) return const [];
        return parsePactlStreams(res.stdout.toString());
      }
    } catch (_) {
      // No audio server, or the query is sandboxed: nothing detected.
    }
    return const [];
  }
}

// ===========================================================================
// Windows: the microphone consent store (advapi32 registry API)
// ===========================================================================

const int _hkeyCurrentUser = 0x80000001 - 0x100000000; // sign-extended HKEY
const int _keyRead = 0x20019;
const String _consentStore =
    r'Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager'
    r'\ConsentStore\microphone';

typedef _RegOpenKeyExWNative = ffi.Int32 Function(
  ffi.IntPtr hKey,
  ffi.Pointer<Utf16> subKey,
  ffi.Uint32 options,
  ffi.Uint32 sam,
  ffi.Pointer<ffi.IntPtr> result,
);
typedef _RegOpenKeyExWDart = int Function(
  int hKey,
  ffi.Pointer<Utf16> subKey,
  int options,
  int sam,
  ffi.Pointer<ffi.IntPtr> result,
);
typedef _RegEnumKeyExWNative = ffi.Int32 Function(
  ffi.IntPtr hKey,
  ffi.Uint32 index,
  ffi.Pointer<Utf16> name,
  ffi.Pointer<ffi.Uint32> nameLength,
  ffi.Pointer<ffi.Uint32> reserved,
  ffi.Pointer<Utf16> className,
  ffi.Pointer<ffi.Uint32> classLength,
  ffi.Pointer<ffi.Uint64> lastWriteTime,
);
typedef _RegEnumKeyExWDart = int Function(
  int hKey,
  int index,
  ffi.Pointer<Utf16> name,
  ffi.Pointer<ffi.Uint32> nameLength,
  ffi.Pointer<ffi.Uint32> reserved,
  ffi.Pointer<Utf16> className,
  ffi.Pointer<ffi.Uint32> classLength,
  ffi.Pointer<ffi.Uint64> lastWriteTime,
);
typedef _RegQueryValueExWNative = ffi.Int32 Function(
  ffi.IntPtr hKey,
  ffi.Pointer<Utf16> valueName,
  ffi.Pointer<ffi.Uint32> reserved,
  ffi.Pointer<ffi.Uint32> type,
  ffi.Pointer<ffi.Uint8> data,
  ffi.Pointer<ffi.Uint32> dataLength,
);
typedef _RegQueryValueExWDart = int Function(
  int hKey,
  ffi.Pointer<Utf16> valueName,
  ffi.Pointer<ffi.Uint32> reserved,
  ffi.Pointer<ffi.Uint32> type,
  ffi.Pointer<ffi.Uint8> data,
  ffi.Pointer<ffi.Uint32> dataLength,
);
typedef _RegCloseKeyNative = ffi.Int32 Function(ffi.IntPtr hKey);
typedef _RegCloseKeyDart = int Function(int hKey);

/// The apps Windows lists as using the microphone right now: packaged app
/// names (`MSTeams_8wekyb3d8bbwe`) and executable paths of other apps
/// (`C:#Users#…#Zoom#bin#Zoom.exe`). An app is using it while its
/// `LastUsedTimeStop` is 0.
List<String> _windowsMicUsers() {
  if (!Platform.isWindows) return const [];
  final advapi = ffi.DynamicLibrary.open('advapi32.dll');
  final open = advapi.lookupFunction<_RegOpenKeyExWNative, _RegOpenKeyExWDart>(
    'RegOpenKeyExW',
  );
  final enumKey = advapi
      .lookupFunction<_RegEnumKeyExWNative, _RegEnumKeyExWDart>(
        'RegEnumKeyExW',
      );
  final query = advapi
      .lookupFunction<_RegQueryValueExWNative, _RegQueryValueExWDart>(
        'RegQueryValueExW',
      );
  final close = advapi.lookupFunction<_RegCloseKeyNative, _RegCloseKeyDart>(
    'RegCloseKey',
  );

  return using((arena) {
    int? openKey(int parent, String path) {
      final out = arena<ffi.IntPtr>();
      final rc = open(
        parent,
        path.toNativeUtf16(allocator: arena),
        0,
        _keyRead,
        out,
      );
      return rc == 0 ? out.value : null;
    }

    List<String> subkeys(int key) {
      final names = <String>[];
      final name = arena<ffi.Uint16>(512).cast<Utf16>();
      final length = arena<ffi.Uint32>();
      for (var i = 0; i < 2048; i++) {
        length.value = 512;
        final rc = enumKey(
          key,
          i,
          name,
          length,
          ffi.nullptr,
          ffi.nullptr,
          ffi.nullptr,
          ffi.nullptr,
        );
        if (rc != 0) break; // ERROR_NO_MORE_ITEMS
        names.add(name.toDartString(length: length.value));
      }
      return names;
    }

    int? qword(int key, String value) {
      final data = arena<ffi.Uint64>();
      final size = arena<ffi.Uint32>()..value = 8;
      final rc = query(
        key,
        value.toNativeUtf16(allocator: arena),
        ffi.nullptr,
        ffi.nullptr,
        data.cast(),
        size,
      );
      return rc == 0 ? data.value : null;
    }

    bool inUse(int parent, String name) {
      final key = openKey(parent, name);
      if (key == null) return false;
      try {
        final start = qword(key, 'LastUsedTimeStart') ?? 0;
        final stop = qword(key, 'LastUsedTimeStop');
        return start > 0 && stop == 0;
      } finally {
        close(key);
      }
    }

    final users = <String>[];
    final root = openKey(_hkeyCurrentUser, _consentStore);
    if (root == null) return users;
    try {
      for (final name in subkeys(root)) {
        if (name == 'NonPackaged') {
          final nonPackaged = openKey(root, name);
          if (nonPackaged == null) continue;
          try {
            // An app that crashed mid-call can stay marked as in use:
            // count it only while it is running.
            Set<String>? running;
            for (final app in subkeys(nonPackaged)) {
              if (!inUse(nonPackaged, app)) continue;
              running ??= {
                for (final p in _listWindowsProcessesNative()) p.toLowerCase(),
              };
              final exe = app.split('#').last.toLowerCase();
              if (running.isEmpty || running.contains(exe)) users.add(app);
            }
          } finally {
            close(nonPackaged);
          }
        } else if (inUse(root, name)) {
          users.add(name);
        }
      }
    } finally {
      close(root);
    }
    return users;
  });
}

// ===========================================================================
// Windows: playback sessions of the audio mixer (WASAPI, via COM vtables)
// ===========================================================================

const int _clsctxAll = 0x17;
const int _eRender = 0;
const int _deviceStateActive = 0x1;
const int _audioSessionStateActive = 1;

/// A GUID in memory from its `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx` form.
ffi.Pointer<ffi.Uint8> _guid(Arena arena, String text) {
  final hex = text.replaceAll('-', '');
  final bytes = arena<ffi.Uint8>(16);
  int part(int from, int to) => int.parse(hex.substring(from, to), radix: 16);
  final d1 = part(0, 8), d2 = part(8, 12), d3 = part(12, 16);
  for (var i = 0; i < 4; i++) {
    bytes[i] = (d1 >> (8 * i)) & 0xff; // little-endian Data1
  }
  bytes[4] = d2 & 0xff;
  bytes[5] = d2 >> 8;
  bytes[6] = d3 & 0xff;
  bytes[7] = d3 >> 8;
  for (var i = 0; i < 8; i++) {
    bytes[8 + i] = part(16 + 2 * i, 18 + 2 * i);
  }
  return bytes;
}

/// Slot [index] of the vtable of COM object [obj].
ffi.Pointer<ffi.NativeFunction<T>> _vtable<T extends Function>(
  ffi.Pointer<ffi.IntPtr> obj,
  int index,
) => ffi.Pointer<ffi.NativeFunction<T>>.fromAddress(
  ffi.Pointer<ffi.IntPtr>.fromAddress(obj.value)[index],
);

typedef _ComReleaseNative = ffi.Uint32 Function(ffi.Pointer<ffi.IntPtr>);
typedef _ComReleaseDart = int Function(ffi.Pointer<ffi.IntPtr>);
typedef _ComOutNative = ffi.Int32 Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _ComOutDart = int Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _ComU32OutNative = ffi.Int32 Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Pointer<ffi.Uint32>,
);
typedef _ComU32OutDart = int Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Pointer<ffi.Uint32>,
);
typedef _ComIndexOutNative = ffi.Int32 Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Uint32,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _ComIndexOutDart = int Function(
  ffi.Pointer<ffi.IntPtr>,
  int,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _ComQueryNative = ffi.Int32 Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Pointer<ffi.Uint8>,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _ComQueryDart = int Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Pointer<ffi.Uint8>,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _EnumEndpointsNative = ffi.Int32 Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Int32,
  ffi.Uint32,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _EnumEndpointsDart = int Function(
  ffi.Pointer<ffi.IntPtr>,
  int,
  int,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _ActivateNative = ffi.Int32 Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Pointer<ffi.Uint8>,
  ffi.Uint32,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _ActivateDart = int Function(
  ffi.Pointer<ffi.IntPtr>,
  ffi.Pointer<ffi.Uint8>,
  int,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _CoInitializeExNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Uint32,
);
typedef _CoInitializeExDart = int Function(ffi.Pointer<ffi.Void>, int);
typedef _CoUninitializeNative = ffi.Void Function();
typedef _CoUninitializeDart = void Function();
typedef _CoCreateInstanceNative = ffi.Int32 Function(
  ffi.Pointer<ffi.Uint8>,
  ffi.Pointer<ffi.Void>,
  ffi.Uint32,
  ffi.Pointer<ffi.Uint8>,
  ffi.Pointer<ffi.IntPtr>,
);
typedef _CoCreateInstanceDart = int Function(
  ffi.Pointer<ffi.Uint8>,
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Uint8>,
  ffi.Pointer<ffi.IntPtr>,
);

/// The executables with an active playback session on any output device:
/// what is making sound right now (or holding a stream open to).
List<String> _windowsPlaybackApps() {
  if (!Platform.isWindows) return const [];
  final ole32 = ffi.DynamicLibrary.open('ole32.dll');
  final coInit = ole32
      .lookupFunction<_CoInitializeExNative, _CoInitializeExDart>(
        'CoInitializeEx',
      );
  final coUninit = ole32
      .lookupFunction<_CoUninitializeNative, _CoUninitializeDart>(
        'CoUninitialize',
      );
  final coCreate = ole32
      .lookupFunction<_CoCreateInstanceNative, _CoCreateInstanceDart>(
        'CoCreateInstance',
      );

  // S_OK or S_FALSE: initialized here, so uninitialize at the end.
  final hr = coInit(ffi.nullptr, 0 /* COINIT_MULTITHREADED */);
  final pids = <int>{};
  try {
    using((arena) {
      ffi.Pointer<ffi.IntPtr>? out(int hr, ffi.Pointer<ffi.IntPtr> slot) =>
          hr == 0 && slot.value != 0
          ? ffi.Pointer<ffi.IntPtr>.fromAddress(slot.value)
          : null;
      void release(ffi.Pointer<ffi.IntPtr>? obj) {
        if (obj == null) return;
        _vtable<_ComReleaseNative>(obj, 2).asFunction<_ComReleaseDart>()(obj);
      }

      final slot = arena<ffi.IntPtr>();
      final enumerator = out(
        coCreate(
          _guid(arena, 'BCDE0395-E52F-467C-8E3D-C4579291692E'),
          ffi.nullptr,
          _clsctxAll,
          _guid(arena, 'A95664D2-9614-4F35-A746-DE8DB63617E6'),
          slot,
        ),
        slot,
      );
      if (enumerator == null) return;
      final iidManager2 = _guid(arena, '77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F');
      final iidControl2 = _guid(arena, 'BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D');
      final count = arena<ffi.Uint32>();
      try {
        // IMMDeviceEnumerator::EnumAudioEndpoints(eRender, ACTIVE)
        final devices = out(
          _vtable<_EnumEndpointsNative>(
            enumerator,
            3,
          ).asFunction<_EnumEndpointsDart>()(
            enumerator,
            _eRender,
            _deviceStateActive,
            slot,
          ),
          slot,
        );
        if (devices == null) return;
        try {
          // IMMDeviceCollection::GetCount / Item
          if (_vtable<_ComU32OutNative>(
                devices,
                3,
              ).asFunction<_ComU32OutDart>()(devices, count) !=
              0) {
            return;
          }
          for (var d = 0; d < count.value && d < 32; d++) {
            final device = out(
              _vtable<_ComIndexOutNative>(
                devices,
                4,
              ).asFunction<_ComIndexOutDart>()(devices, d, slot),
              slot,
            );
            if (device == null) continue;
            try {
              // IMMDevice::Activate(IAudioSessionManager2)
              final manager = out(
                _vtable<_ActivateNative>(device, 3).asFunction<_ActivateDart>()(
                  device,
                  iidManager2,
                  _clsctxAll,
                  ffi.nullptr,
                  slot,
                ),
                slot,
              );
              if (manager == null) continue;
              try {
                // IAudioSessionManager2::GetSessionEnumerator
                final sessions = out(
                  _vtable<_ComOutNative>(manager, 5).asFunction<_ComOutDart>()(
                    manager,
                    slot,
                  ),
                  slot,
                );
                if (sessions == null) continue;
                try {
                  final n = arena<ffi.Uint32>();
                  // IAudioSessionEnumerator::GetCount / GetSession
                  if (_vtable<_ComU32OutNative>(
                        sessions,
                        3,
                      ).asFunction<_ComU32OutDart>()(sessions, n) !=
                      0) {
                    continue;
                  }
                  for (var i = 0; i < n.value && i < 256; i++) {
                    final control = out(
                      _vtable<_ComIndexOutNative>(
                        sessions,
                        4,
                      ).asFunction<_ComIndexOutDart>()(sessions, i, slot),
                      slot,
                    );
                    if (control == null) continue;
                    try {
                      // IAudioSessionControl::GetState
                      final state = arena<ffi.Uint32>();
                      if (_vtable<_ComU32OutNative>(
                                control,
                                3,
                              ).asFunction<_ComU32OutDart>()(control, state) !=
                              0 ||
                          state.value != _audioSessionStateActive) {
                        continue;
                      }
                      // QueryInterface(IAudioSessionControl2)::GetProcessId
                      final control2 = out(
                        _vtable<_ComQueryNative>(
                          control,
                          0,
                        ).asFunction<_ComQueryDart>()(
                          control,
                          iidControl2,
                          slot,
                        ),
                        slot,
                      );
                      if (control2 == null) continue;
                      try {
                        final pid = arena<ffi.Uint32>();
                        if (_vtable<_ComU32OutNative>(
                                  control2,
                                  14,
                                ).asFunction<_ComU32OutDart>()(control2, pid) ==
                                0 &&
                            pid.value != 0) {
                          pids.add(pid.value);
                        }
                      } finally {
                        release(control2);
                      }
                    } finally {
                      release(control);
                    }
                  }
                } finally {
                  release(sessions);
                }
              } finally {
                release(manager);
              }
            } finally {
              release(device);
            }
          }
        } finally {
          release(devices);
        }
      } finally {
        release(enumerator);
      }
    });
  } finally {
    if (hr == 0 || hr == 1) coUninit();
  }
  if (pids.isEmpty) return const [];
  final processes = _windowsProcesses();
  return [
    for (final pid in pids)
      if (processes[pid] != null) processes[pid]!,
  ];
}

// ===========================================================================
// Native Win32 process enumeration (kernel32.dll Toolhelp32)
// ===========================================================================

const int _th32csSnapProcess = 0x00000002;
const int _invalidHandleValue = -1;

final class _ProcessEntry32W extends ffi.Struct {
  @ffi.Uint32()
  external int dwSize;

  @ffi.Uint32()
  external int cntUsage;

  @ffi.Uint32()
  external int th32ProcessID;

  @ffi.IntPtr()
  external int th32DefaultHeapID;

  @ffi.Uint32()
  external int th32ModuleID;

  @ffi.Uint32()
  external int cntThreads;

  @ffi.Uint32()
  external int th32ParentProcessID;

  @ffi.Int32()
  external int pcPriClassBase;

  @ffi.Uint32()
  external int dwFlags;

  @ffi.Array(260)
  external ffi.Array<ffi.Uint16> szExeFile;
}

typedef _CreateToolhelp32SnapshotNative = ffi.IntPtr Function(
  ffi.Uint32 dwFlags,
  ffi.Uint32 th32ProcessID,
);
typedef _CreateToolhelp32SnapshotDart = int Function(
  int dwFlags,
  int th32ProcessID,
);

typedef _Process32FirstWNative = ffi.Int32 Function(
  ffi.IntPtr hSnapshot,
  ffi.Pointer<_ProcessEntry32W> lppe,
);
typedef _Process32FirstWDart = int Function(
  int hSnapshot,
  ffi.Pointer<_ProcessEntry32W> lppe,
);

typedef _Process32NextWNative = ffi.Int32 Function(
  ffi.IntPtr hSnapshot,
  ffi.Pointer<_ProcessEntry32W> lppe,
);
typedef _Process32NextWDart = int Function(
  int hSnapshot,
  ffi.Pointer<_ProcessEntry32W> lppe,
);

typedef _CloseHandleNative = ffi.Int32 Function(ffi.IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

/// The executable names of the running processes.
List<String> _listWindowsProcessesNative() =>
    _windowsProcesses().values.toList();

/// The running processes: executable name by process id.
Map<int, String> _windowsProcesses() {
  if (!Platform.isWindows) return const {};
  try {
    final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
    final createSnapshot = kernel32
        .lookupFunction<
          _CreateToolhelp32SnapshotNative,
          _CreateToolhelp32SnapshotDart
        >('CreateToolhelp32Snapshot');
    final firstW = kernel32
        .lookupFunction<_Process32FirstWNative, _Process32FirstWDart>(
          'Process32FirstW',
        );
    final nextW = kernel32
        .lookupFunction<_Process32NextWNative, _Process32NextWDart>(
          'Process32NextW',
        );
    final closeHandle = kernel32
        .lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');

    final snapshot = createSnapshot(_th32csSnapProcess, 0);
    if (snapshot == 0 || snapshot == _invalidHandleValue) return const {};

    final entry = calloc<_ProcessEntry32W>();
    final names = <int, String>{};
    try {
      entry.ref.dwSize = ffi.sizeOf<_ProcessEntry32W>();
      if (firstW(snapshot, entry) != 0) {
        var safety = 0;
        do {
          final units = <int>[];
          for (var i = 0; i < 260; i++) {
            final cu = entry.ref.szExeFile[i];
            if (cu == 0) break;
            units.add(cu);
          }
          if (units.isNotEmpty) {
            names[entry.ref.th32ProcessID] = String.fromCharCodes(units);
          }
          safety++;
        } while (safety < 4096 && nextW(snapshot, entry) != 0);
      }
    } finally {
      calloc.free(entry);
      closeHandle(snapshot);
    }
    return names;
  } catch (_) {
    return const {};
  }
}
