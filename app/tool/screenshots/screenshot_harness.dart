// Renders VoxBar screens to PNG through the Flutter test engine so UI changes
// can be reviewed without a desktop session.
//
//   flutter test tool/screenshots/capture_test.dart
//
// Images are written to build/screenshots/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> loadAppFonts() async {
  final flutterRoot =
      Platform.environment['FLUTTER_ROOT'] ??
      '${Platform.environment['HOME']}/flutter';
  final families = <String, List<String>>{
    'Inter': [
      'assets/fonts/Inter-Regular.ttf',
      'assets/fonts/Inter-Medium.ttf',
      'assets/fonts/Inter-SemiBold.ttf',
      'assets/fonts/Inter-Bold.ttf',
    ],
    'NotoSansSC': [
      'assets/fonts/NotoSansSC-Regular.otf',
      'assets/fonts/NotoSansSC-Medium.otf',
      'assets/fonts/NotoSansSC-Bold.otf',
    ],
    // iOS system fonts (SF, PingFang) for Cupertino widgets.
    for (final family in const [
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
    ])
      family: [
        'assets/fonts/NotoSansSC-Regular.otf',
        'assets/fonts/NotoSansSC-Medium.otf',
        'assets/fonts/NotoSansSC-Bold.otf',
      ],
    'JetBrainsMono': [
      'assets/fonts/JetBrainsMono-Regular.ttf',
      'assets/fonts/JetBrainsMono-Medium.ttf',
    ],
    'MaterialIcons': [
      '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ],
    'Roboto': [
      '$flutterRoot/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
    ],
  };
  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      final file = File(path);
      if (!file.existsSync()) continue;
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

/// Captures the whole test view (including dialogs/overlays) to [name].png.
Future<void> captureScreen(WidgetTester tester, String name) async {
  final element = tester.binding.rootElement!;
  RenderObject? render = element.renderObject;
  while (render != null && render is! RenderView) {
    render = render.parent;
  }
  final view = tester.binding.renderViews.first;
  // ignore: invalid_use_of_protected_member
  final layer = view.debugLayer! as OffsetLayer;
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  await tester.runAsync(() async {
    final image = await layer.toImage(
      Offset.zero & size,
      pixelRatio: tester.view.devicePixelRatio,
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final out = File('build/screenshots/$name.png');
    await out.parent.create(recursive: true);
    await out.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> setWindow(WidgetTester tester, double width, double height) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, height);
}
