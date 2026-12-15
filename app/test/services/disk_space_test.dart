import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/disk_space.dart';
import 'package:voxbar/services/model_download_service.dart';

void main() {
  test('reads the available space from df', () {
    const out =
        'Filesystem     1024-blocks      Used Available Capacity Mounted on\n'
        '/dev/root        129886128 101234560  28635184      78% /\n';
    expect(DiskSpace.parseDfAvailableKb(out), 28635184 * 1024);
    // A long device name wraps onto its own line.
    const wrapped =
        'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
        '/dev/mapper/very-long-volume-name\n'
        '      1000   400   600  40% /data\n';
    expect(DiskSpace.parseDfAvailableKb(wrapped), 600 * 1024);
    expect(DiskSpace.parseDfAvailableKb('garbage'), isNull);
  });

  test('knows the free space here', () async {
    final free = await DiskSpace.freeBytes(Directory.systemTemp.path);
    expect(free, isNotNull);
    expect(free, greaterThan(0));
  });

  test('a model that does not fit is refused before downloading', () async {
    final dir = await Directory.systemTemp.createTemp('voxbar_space_');
    addTearDown(() => dir.delete(recursive: true));
    final downloader = ModelDownloadService(
      customModelsDir: p.join(dir.path, 'models'),
      useBackgroundIsolate: false,
      freeBytes: (_) async => 300 * 1024 * 1024,
    );
    const spec = LocalModelSpec(
      id: 'big-model',
      name: 'Big model',
      family: 'Test',
      kind: LocalModelKind.asr,
      sizeLabel: '1 GB',
      sizeBytes: 1024 * 1024 * 1024,
      ramRequirementGb: 1,
      downloadUrl: 'http://127.0.0.1:9/big.bin',
      fileName: 'big.bin',
      sha256: '',
      runtimeEngine: 'crispasr',
      description: 'test',
    );
    await expectLater(
      downloader.downloadModel(spec: spec, onProgress: (_) {}),
      throwsA(
        isA<InsufficientDiskSpaceException>().having(
          (e) => e.toString(),
          'message',
          contains('1.0 GB'),
        ),
      ),
    );
  });
}
