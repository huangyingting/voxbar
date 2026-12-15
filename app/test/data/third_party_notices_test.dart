import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/third_party_notices.dart';

/// Everything VoxBar ships or downloads has its license with it: every
/// speech model in the catalog, every bundled native library, and the
/// repository's THIRD_PARTY_NOTICES.md says the same.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every catalog model has a notice', () {
    final missing = [
      for (final m in AppCatalogs.localModels)
        if (ThirdPartyNotices.forModel(m.id) == null) m.id,
    ];
    expect(missing, isEmpty, reason: 'add them to third_party_notices.dart');
  });

  test('every model downloads from VoxBar\'s mirror at a pinned commit', () {
    final pinned = RegExp(
      r'^https://huggingface\.co/huangyingting/voxbar-models/resolve/[0-9a-f]{40}/',
    );
    final elsewhere = [
      for (final m in AppCatalogs.localModels) ...[
        if (!pinned.hasMatch(m.downloadUrl)) m.downloadUrl,
        for (final f in m.files)
          if (!pinned.hasMatch(f.downloadUrl)) f.downloadUrl,
      ],
    ];
    expect(elsewhere, isEmpty);
  });

  test('every notice names a catalog model that exists', () {
    final ids = {for (final m in AppCatalogs.localModels) m.id};
    final stale = [
      for (final n in ThirdPartyNotices.all)
        for (final id in n.modelIds)
          if (!ids.contains(id)) '${n.name}: $id',
    ];
    expect(stale, isEmpty);
  });

  test('every native library the builds bundle has a notice', () {
    final names = {for (final n in ThirdPartyNotices.all) n.name};
    expect(
      names,
      containsAll([
        'sherpa-onnx',
        'ONNX Runtime',
        'CrispASR',
        'ggml',
        'SpeexDSP',
      ]),
    );
  });

  test('license texts are bundled assets', () {
    // Trimmed lines: Windows checkouts end lines with \r\n.
    final assets = {
      for (final l in File('pubspec.yaml').readAsLinesSync()) l.trim(),
    };
    for (final n in ThirdPartyNotices.all) {
      final file = File(n.licenseAsset);
      expect(file.existsSync(), isTrue, reason: n.licenseAsset);
      expect(
        file.readAsStringSync().trim(),
        isNotEmpty,
        reason: n.licenseAsset,
      );
      final dir = n.licenseAsset.substring(
        0,
        n.licenseAsset.lastIndexOf('/') + 1,
      );
      expect(
        assets.contains('- ${n.licenseAsset}') || assets.contains('- $dir'),
        isTrue,
        reason: '${n.licenseAsset} is not listed under assets in pubspec.yaml',
      );
    }
  });

  test('THIRD_PARTY_NOTICES.md lists every notice', () {
    final doc = File('../THIRD_PARTY_NOTICES.md').readAsStringSync();
    final missing = [
      for (final n in ThirdPartyNotices.all)
        if (!doc.contains('| ${n.name} | ${n.license} |')) n.name,
    ];
    expect(missing, isEmpty, reason: 'add a "| name | license |" row');
  });

  test('the license page gets every notice with its text', () async {
    final bundle = _FileBundle();
    ThirdPartyNotices.register(bundle);
    final entries = await LicenseRegistry.licenses.toList();
    final packages = {for (final e in entries) ...e.packages};
    for (final n in ThirdPartyNotices.all) {
      expect(packages, contains(n.name));
    }
    final sortformer = entries.firstWhere(
      (e) => e.packages.contains('Streaming Sortformer 4-speaker v2.1'),
    );
    final text = sortformer.paragraphs.map((p) => p.text).join('\n');
    expect(
      text,
      contains(
        'Licensed by NVIDIA Corporation under the NVIDIA Open Model License',
      ),
    );
  });
}

class _FileBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(await File(key).readAsBytes());
}
