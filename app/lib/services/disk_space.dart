import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Free disk space, so a model download or a recording can say up front
/// that it won't fit instead of failing half way.
class DiskSpace {
  const DiskSpace._();

  /// Bytes free for this user on the disk holding [path] (or its nearest
  /// existing parent); null when unknown.
  static Future<int?> freeBytes(String path) async {
    try {
      var dir = Directory(path);
      while (!await dir.exists()) {
        final parent = dir.parent;
        if (parent.path == dir.path) return null;
        dir = parent;
      }
      if (Platform.isWindows) return _windows(dir.path);
      if (Platform.isIOS) return null;
      final r = await Process.run('df', [
        '-Pk',
        dir.path,
      ]).timeout(const Duration(seconds: 5));
      if (r.exitCode != 0) return null;
      return parseDfAvailableKb('${r.stdout}');
    } catch (_) {
      return null;
    }
  }

  /// The "available" column of `df -Pk` output, in bytes.
  static int? parseDfAvailableKb(String output) {
    final lines = output.trim().split('\n');
    if (lines.length < 2) return null;
    // A long device name can wrap onto its own line: take the last line.
    final cols = lines.last.trim().split(RegExp(r'\s+'));
    if (cols.length < 4) return null;
    // ... used, available, capacity, mount point.
    final avail = int.tryParse(cols[cols.length - 3]);
    return avail == null ? null : avail * 1024;
  }

  static int? _windows(String path) {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final getFree = kernel32
        .lookupFunction<
          Int32 Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          ),
          int Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          )
        >('GetDiskFreeSpaceExW');
    final dir = path.toNativeUtf16();
    final free = calloc<Uint64>();
    try {
      if (getFree(dir, free, nullptr, nullptr) == 0) return null;
      return free.value;
    } finally {
      calloc.free(dir);
      calloc.free(free);
    }
  }

  /// "1.2 GB", "350 MB".
  static String format(int bytes) {
    const mb = 1024 * 1024;
    if (bytes >= 1024 * mb) {
      return '${(bytes / (1024 * mb)).toStringAsFixed(1)} GB';
    }
    return '${(bytes / mb).round()} MB';
  }
}
