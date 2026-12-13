import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:voxbar/data/local_database.dart';

void main() {
  test('an older workspace is copied before it is migrated', () async {
    final dir = await Directory.systemTemp.createTemp('voxbar_backup_');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'voxbar_workspace.db');
    var db = await LocalDatabase.open(customPath: path, seedIfEmpty: false);
    await db.close();
    // Pretend it was written by an older version.
    final raw = await databaseFactoryFfi.openDatabase(path);
    await raw.setVersion(LocalDatabase.schemaVersion - 1);
    await raw.close();

    db = await LocalDatabase.open(customPath: path, seedIfEmpty: false);
    await db.close();

    final backup = File(
      p.join(
        dir.path,
        'voxbar_workspace.v${LocalDatabase.schemaVersion - 1}.bak',
      ),
    );
    expect(backup.existsSync(), isTrue);
    // The copy opens as the old version.
    final copy = await databaseFactoryFfi.openDatabase(
      backup.path,
      options: OpenDatabaseOptions(readOnly: true),
    );
    expect(await copy.getVersion(), LocalDatabase.schemaVersion - 1);
    await copy.close();

    // An up-to-date workspace is not copied again.
    backup.deleteSync();
    db = await LocalDatabase.open(customPath: path, seedIfEmpty: false);
    await db.close();
    expect(backup.existsSync(), isFalse);
  });
}
