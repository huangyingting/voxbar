import 'dart:io';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Points the app's folders (support, documents, cache, temporary) at a
/// fresh temporary directory for a whole test run. Without it, a test that
/// doesn't pass its own folder writes into the developer's real app data
/// (on Linux, ~/.local/share/com.voxbar.voxbar): its database, recordings,
/// logs, and models, which one test cleaned up as "superseded".
Future<void> useTemporaryAppFolders() async {
  final root = await Directory.systemTemp.createTemp('voxbar_test_app_');
  PathProviderPlatform.instance = _TemporaryAppFolders(root.path);
}

class _TemporaryAppFolders extends PathProviderPlatform {
  _TemporaryAppFolders(this.root);

  final String root;

  String _folder(String name) {
    final dir = Directory('$root${Platform.pathSeparator}$name')
      ..createSync(recursive: true);
    return dir.path;
  }

  @override
  Future<String?> getTemporaryPath() async => _folder('tmp');

  @override
  Future<String?> getApplicationSupportPath() async => _folder('support');

  @override
  Future<String?> getLibraryPath() async => _folder('library');

  @override
  Future<String?> getApplicationDocumentsPath() async => _folder('documents');

  @override
  Future<String?> getApplicationCachePath() async => _folder('cache');

  @override
  Future<String?> getDownloadsPath() async => _folder('downloads');
}
