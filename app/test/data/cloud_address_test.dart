import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';

import '../support/temp_dir.dart';

/// VoxBar Cloud runs at voxbar.genisisiq.com. Saved settings that point at
/// the address it never answered at move there; a self-hosted address the
/// user entered stays.
void main() {
  late Directory dir;
  late LocalDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_cloud_url_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'db.db'),
      seedIfEmpty: false,
    );
  });

  tearDown(() async {
    await db.close();
    await deleteTempDir(dir);
  });

  AiProviderProfile cloud(List<AiProviderProfile> providers) =>
      providers.firstWhere((p) => p.type == AiProviderType.voxbarCloud);

  test('a new install uses the current address', () async {
    expect(
      cloud(await db.loadProviders()).baseUrl,
      'https://voxbar.genisisiq.com',
    );
  });

  test('the retired address moves to the current one', () async {
    await db.saveProviders([
      AppCatalogs.voxbarCloudProvider.copyWith(
        baseUrl: 'https://api.voxbar.app/',
      ),
    ]);
    expect(cloud(await db.loadProviders()).baseUrl, AppCatalogs.voxbarCloudUrl);
  });

  test('a self-hosted address stays', () async {
    await db.saveProviders([
      AppCatalogs.voxbarCloudProvider.copyWith(
        baseUrl: 'http://192.168.1.20:8080',
      ),
    ]);
    expect(cloud(await db.loadProviders()).baseUrl, 'http://192.168.1.20:8080');
  });
}
