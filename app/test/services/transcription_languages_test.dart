import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/services/transcription_languages.dart';

void main() {
  test('the system language and English by default', () {
    expect(TranscriptionLanguages.defaultFor('zh-Hans-CN'), 'zh,en');
    expect(TranscriptionLanguages.defaultFor('de_DE'), 'de,en');
    expect(TranscriptionLanguages.defaultFor('en-US'), 'en');
    // A language the models don't know: English.
    expect(TranscriptionLanguages.defaultFor('sw-KE'), 'en');
    expect(TranscriptionLanguages.defaultFor(null), 'en');
  });

  test('one language goes to the engine, several are detected', () {
    expect(TranscriptionLanguages.engineLanguage('ja'), 'ja');
    expect(TranscriptionLanguages.engineLanguage('zh,en'), 'auto');
    expect(TranscriptionLanguages.engineLanguage('auto'), 'auto');
    expect(TranscriptionLanguages.parse('zh-CN, en ,zh'), ['zh', 'en']);
    expect(TranscriptionLanguages.format(const []), 'auto');
  });

  test('a result in a language not spoken is redone in the first', () {
    // Misheard as Japanese.
    expect(TranscriptionLanguages.retryLanguage('zh,en', 'それでは始めます'), 'zh');
    expect(TranscriptionLanguages.retryLanguage('zh,en', '그럼 시작합시다'), 'zh');
    // Chinese, English, and Chinese with English words all stand.
    expect(TranscriptionLanguages.retryLanguage('zh,en', '我们周五发布'), isNull);
    expect(
      TranscriptionLanguages.retryLanguage('zh,en', 'Ship it Friday'),
      isNull,
    );
    expect(
      TranscriptionLanguages.retryLanguage('zh,en', '我们用 Python 发布测试版'),
      isNull,
    );
    expect(TranscriptionLanguages.retryLanguage('ja,en', '今日は会議です'), isNull);
    // One language is never redone.
    expect(TranscriptionLanguages.retryLanguage('en', 'それでは'), isNull);
  });
}
