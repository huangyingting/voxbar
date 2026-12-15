import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/l10n/ui_text.dart';

/// Every English text passed to tx()/txf() has a Chinese version, so a
/// Chinese user never meets a stray English message.
void main() {
  test('every tx() text has a Chinese translation', () {
    final literal = RegExp(
      r'''\btxf?\(\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")''',
    );
    String unescape(String s) =>
        s.replaceAll(r"\'", "'").replaceAll(r'\"', '"');
    // Names that read the same in Chinese.
    const same = {
      'AI',
      'URL',
      'HTML (.html)',
      'JSON (.json)',
      'Markdown (.md)',
      'WebVTT (.vtt)',
    };
    final missing = <String>{};
    UiText.isChinese = true;
    addTearDown(() => UiText.isChinese = false);
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File ||
          !file.path.endsWith('.dart') ||
          file.path.endsWith('ui_text.dart')) {
        continue;
      }
      for (final m in literal.allMatches(file.readAsStringSync())) {
        final key = unescape(m.group(1) ?? m.group(2)!);
        // Interpolated text can't be looked up.
        if (key.contains(r'$') || same.contains(key)) continue;
        if (tx(key) == key) missing.add('${file.path}: $key');
      }
    }
    expect(missing, isEmpty, reason: missing.join('\n'));
  });
}
