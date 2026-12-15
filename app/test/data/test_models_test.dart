import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/models/domain_models.dart';

/// scripts/fetch_test_models.sh installs the native tests' models exactly as
/// the app does: the same files (same hashes, same mirror path) in the same
/// layout, so the tests exercise what users download.
void main() {
  final script = File('scripts/fetch_test_models.sh').readAsStringSync();
  final gets = [
    for (final m in RegExp(
      r'^get (\S+) (\S+) \\\s*\n\s*([0-9a-f]{64})',
      multiLine: true,
    ).allMatches(script))
      (mirror: m[1]!, dest: m[2]!, sha: m[3]!),
  ];
  final base = RegExp(r'^HF=(\S+)$', multiLine: true).firstMatch(script)![1]!;

  test('the script downloads something', () {
    expect(gets.length, greaterThanOrEqualTo(10));
  });

  test('each file is a catalog file, installed where the app puts it', () {
    for (final g in gets) {
      final hits = [
        for (final spec in AppCatalogs.localModels)
          for (final f
              in spec.files.isEmpty
                  ? [
                      ModelFileArtifact(
                        fileName: spec.fileName,
                        downloadUrl: spec.downloadUrl,
                        sizeBytes: spec.sizeBytes,
                        sha256: spec.sha256,
                      ),
                    ]
                  : spec.files)
            if (f.sha256 == g.sha)
              (
                url: f.downloadUrl,
                dest: spec.isMultiFile
                    ? '${spec.id}/${f.fileName}'
                    : spec.fileName,
              ),
      ];
      expect(hits, isNotEmpty, reason: '${g.dest}: not in the catalog');
      expect(hits.first.dest, g.dest, reason: 'layout of ${g.mirror}');
      expect(hits.first.url, '$base/${g.mirror}', reason: g.dest);
    }
  });
}
