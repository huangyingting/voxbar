import 'dart:io';

import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/services/speaker_pipeline.dart' show sileroVadModelId;

/// Where the native tests (test/native) find the speech libraries and
/// models, and whether they may skip.
///
/// - Libraries: `VOXBAR_NATIVE_LIB_DIR`, else `build/native` (what
///   `scripts/build_native_runtimes.sh` produces).
/// - Models: `VOXBAR_MODELS_DIR`, else the Linux app's own models folder
///   (`~/.local/share/voxbar/models`), in the app's layout: a one-file model
///   as its file, a multi-file model as a folder named after its id.
///   `scripts/fetch_test_models.sh DIR` installs the ones the tests use.
/// - `VOXBAR_REQUIRE_NATIVE=1` (CI): nothing skips, so a missing library or
///   model fails the run instead of passing silently.
class NativeEnv {
  NativeEnv._();

  static Map<String, String> get _env => Platform.environment;

  static String get libDir {
    final dir = _env['VOXBAR_NATIVE_LIB_DIR']?.trim() ?? '';
    return dir.isNotEmpty
        ? dir
        : '${Directory.current.path}${Platform.pathSeparator}build'
              '${Platform.pathSeparator}native';
  }

  static String get modelsDir {
    final dir = _env['VOXBAR_MODELS_DIR']?.trim() ?? '';
    if (dir.isNotEmpty) return dir;
    final home = _env['HOME'] ?? _env['USERPROFILE'] ?? '';
    return '$home/.local/share/voxbar/models';
  }

  static bool get required => _env['VOXBAR_REQUIRE_NATIVE'] == '1';

  /// `voxbar_sherpa` → `libvoxbar_sherpa.so` / `voxbar_sherpa.dll` / …
  static String libName(String base) => Platform.isWindows
      ? '$base.dll'
      : Platform.isMacOS
      ? 'lib$base.dylib'
      : 'lib$base.so';

  static String lib(String base) => '$libDir/${libName(base)}';

  static bool hasLib(String base) => File(lib(base)).existsSync();

  /// Where catalog model [id] is installed (it may not be).
  static String modelPath(String id) {
    final spec = AppCatalogs.modelById(id);
    if (spec == null) throw ArgumentError('no catalog model $id');
    return spec.isMultiFile
        ? '$modelsDir/${spec.id}'
        : '$modelsDir/${spec.fileName}';
  }

  /// Catalog model [id] if installed. Silero VAD also ships with the app.
  static String? model(String id) {
    final path = modelPath(id);
    if (FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
      return path;
    }
    if (id == sileroVadModelId &&
        File('assets/models/silero_vad.onnx').existsSync()) {
      return 'assets/models/silero_vad.onnx';
    }
    return null;
  }

  /// What is missing of [libs] (e.g. `voxbar_sherpa`) and [models]
  /// (catalog ids); empty when everything is there.
  static List<String> missing({
    List<String> libs = const [],
    List<String> models = const [],
  }) => [
    for (final l in libs)
      if (!hasLib(l)) '${libName(l)} in $libDir',
    for (final m in models)
      if (model(m) == null) '$m in $modelsDir',
  ];

  /// The reason to skip when [libs] or [models] are missing; null when they
  /// are all there, or when they are [required] (the tests then run, and
  /// fail on what is missing).
  static String? skipUnless({
    List<String> libs = const [],
    List<String> models = const [],
  }) {
    final gone = missing(libs: libs, models: models);
    if (gone.isEmpty || required) return null;
    return 'missing ${gone.join(', ')}';
  }
}
