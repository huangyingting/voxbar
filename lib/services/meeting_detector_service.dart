import 'dart:io';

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
        final res = await Process.run(
          'tasklist',
          const ['/FO', 'CSV', '/NH'],
          runInShell: false,
        ).timeout(const Duration(seconds: 3));
        if (res.exitCode != 0) return const [];
        return res.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((l) => l.split(',').first.replaceAll('"', '').trim())
            .where((l) => l.isNotEmpty)
            .toList();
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
