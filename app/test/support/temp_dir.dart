import 'dart:io';

/// Deletes a test's temporary folder. Windows keeps a file open a moment
/// after the code that wrote it is done (a recording being closed), and
/// deleting then fails: it is tried again for up to 2 s.
Future<void> deleteTempDir(Directory dir) async {
  for (var attempt = 1; await dir.exists(); attempt++) {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      if (attempt == 10) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}
