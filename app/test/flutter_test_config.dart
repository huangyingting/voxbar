import 'dart:async';

import 'support/app_folders.dart';

/// Every test runs with the app's folders in a temporary directory.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await useTemporaryAppFolders();
  await testMain();
}
