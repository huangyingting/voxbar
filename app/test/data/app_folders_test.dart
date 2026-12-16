import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:voxbar/services/model_download_service.dart';

/// Tests never touch the developer's real app data (flutter_test_config).
void main() {
  test('the app folders of a test run are temporary', () async {
    final temp = Directory.systemTemp.path;
    expect((await getApplicationSupportDirectory()).path, startsWith(temp));
    expect((await getApplicationDocumentsDirectory()).path, startsWith(temp));
    expect(
      (await ModelDownloadService().modelsDirectory()).path,
      startsWith(temp),
    );
  });
}
