import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart' show calloc;

/// Status of an individual file inside a multi-file batch transcription queue.
enum BatchImportStatus { queued, processing, completed, failed, cancelled }

class BatchImportItem {
  const BatchImportItem({
    required this.id,
    required this.filePath,
    required this.fileName,
    this.status = BatchImportStatus.queued,
    this.sessionId,
    this.turnCount = 0,
    this.error,
  });

  final String id;
  final String filePath;
  final String fileName;
  final BatchImportStatus status;
  final String? sessionId;
  final int turnCount;
  final String? error;

  BatchImportItem copyWith({
    BatchImportStatus? status,
    String? sessionId,
    int? turnCount,
    String? error,
  }) =>
      BatchImportItem(
        id: id,
        filePath: filePath,
        fileName: fileName,
        status: status ?? this.status,
        sessionId: sessionId ?? this.sessionId,
        turnCount: turnCount ?? this.turnCount,
        error: error ?? this.error,
      );
}

/// Detected active desktop conferencing application.
class DetectedMeetingApp {
  const DetectedMeetingApp({
    required this.appId,
    required this.nameEn,
    required this.nameZh,
    required this.matchedProcess,
    required this.detectedAt,
  });

  final String appId;
  final String nameEn;
  final String nameZh;
  final String matchedProcess;
  final DateTime detectedAt;
}

class MeetingAppSignature {
  const MeetingAppSignature({
    required this.appId,
    required this.nameEn,
    required this.nameZh,
    required this.patterns,
  });

  final String appId;
  final String nameEn;
  final String nameZh;
  final List<String> patterns;
}

/// Pure-Dart desktop meeting process detector (Windows / macOS / Linux).
///
/// Inspects running process names via OS commands without requiring native
/// hooks or accessibility permissions. Accepts an injectable [processLister]
/// for deterministic unit testing.
class MeetingDetectorService {
  MeetingDetectorService({
    this.processLister,
  });

  final Future<List<String>> Function()? processLister;

  static const List<MeetingAppSignature> signatures = [
    MeetingAppSignature(
      appId: 'wemeet',
      nameEn: 'Tencent Meeting',
      nameZh: '腾讯会议',
      patterns: ['wemeet', 'tencentmeeting', 'wemeetapp'],
    ),
    MeetingAppSignature(
      appId: 'zoom',
      nameEn: 'Zoom',
      nameZh: 'Zoom 会议',
      patterns: ['zoom.us', 'zoom.exe', 'cpthost', 'zoomworkspace'],
    ),
    MeetingAppSignature(
      appId: 'teams',
      nameEn: 'Microsoft Teams',
      nameZh: 'Microsoft Teams',
      patterns: ['ms-teams', 'teams.exe', 'microsoft teams'],
    ),
    MeetingAppSignature(
      appId: 'feishu',
      nameEn: 'Feishu / Lark',
      nameZh: '飞书会议',
      patterns: ['feishu', 'lark'],
    ),
    MeetingAppSignature(
      appId: 'dingtalk',
      nameEn: 'DingTalk',
      nameZh: '钉钉会议',
      patterns: ['dingtalk'],
    ),
    MeetingAppSignature(
      appId: 'webex',
      nameEn: 'Cisco Webex',
      nameZh: 'Webex 会议',
      patterns: ['ciscocollabhost', 'webexmta', 'webex.exe'],
    ),
  ];

  bool get isSupportedPlatform =>
      processLister != null ||
      Platform.isLinux ||
      Platform.isMacOS ||
      Platform.isWindows;

  /// Scans currently running processes and returns detected meeting apps.
  Future<List<DetectedMeetingApp>> detectActiveMeetings({
    DateTime? now,
  }) async {
    if (!isSupportedPlatform) return const [];
    final lines = await (processLister?.call() ?? _listOsProcesses());
    return matchProcessLines(lines, now: now);
  }

  /// Pure matching helper so detection rules can be tested deterministically.
  static List<DetectedMeetingApp> matchProcessLines(
    List<String> processLines, {
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final found = <String, DetectedMeetingApp>{};
    for (final raw in processLines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final lower = line.toLowerCase();
      // Ignore our own VoxBar process or grep/ps helpers.
      if (lower.contains('voxbar') || lower.startsWith('ps ')) continue;
      for (final sig in signatures) {
        if (found.containsKey(sig.appId)) continue;
        for (final pat in sig.patterns) {
          if (lower.contains(pat)) {
            found[sig.appId] = DetectedMeetingApp(
              appId: sig.appId,
              nameEn: sig.nameEn,
              nameZh: sig.nameZh,
              matchedProcess: line.length > 64 ? line.substring(0, 64) : line,
              detectedAt: ts,
            );
            break;
          }
        }
      }
    }
    return found.values.toList();
  }

  Future<List<String>> _listOsProcesses() async {
    try {
      if (Platform.isWindows) {
        // Enumerate processes directly via Win32 Toolhelp32 API inside a
        // background isolate — zero subprocess spawning, zero console flash,
        // and immune to WMI/tasklist stalls.
        final winProcs = await Isolate.run(_listWindowsProcessesNative);
        if (winProcs.isNotEmpty) return winProcs;
        return const [];
      }
      if (Platform.isLinux || Platform.isMacOS) {
        final res = await Process.run(
          'ps',
          const ['-eo', 'comm'],
          runInShell: false,
        ).timeout(const Duration(seconds: 3));
        if (res.exitCode != 0) return const [];
        return res.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();
      }
    } catch (_) {
      // Non-fatal: process listing may be sandboxed.
    }
    return const [];
  }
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

List<String> _listWindowsProcessesNative() {
  if (!Platform.isWindows) return const [];
  try {
    final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
    final createSnapshot = kernel32.lookupFunction<
        _CreateToolhelp32SnapshotNative,
        _CreateToolhelp32SnapshotDart>('CreateToolhelp32Snapshot');
    final firstW = kernel32.lookupFunction<_Process32FirstWNative,
        _Process32FirstWDart>('Process32FirstW');
    final nextW = kernel32.lookupFunction<_Process32NextWNative,
        _Process32NextWDart>('Process32NextW');
    final closeHandle = kernel32
        .lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');

    final snapshot = createSnapshot(_th32csSnapProcess, 0);
    if (snapshot == 0 || snapshot == _invalidHandleValue) return const [];

    final entry = calloc<_ProcessEntry32W>();
    final names = <String>[];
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
            names.add(String.fromCharCodes(units));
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
    return const [];
  }
}
