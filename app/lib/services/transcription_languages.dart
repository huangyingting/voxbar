/// The languages meetings are transcribed in.
///
/// The setting holds ISO 639-1 codes separated by commas (`zh,en`), or
/// `auto`. By default it is the system's language plus English, since most
/// meetings outside English-speaking countries mix the two. One language is
/// passed to the speech engine as is; with several, the engine detects the
/// language and a result in another language (short segments get misheard
/// as, say, Japanese) is transcribed again in the first one.
class TranscriptionLanguages {
  const TranscriptionLanguages._();

  /// Languages the on-device models understand, with their own names.
  static const Map<String, String> names = {
    'en': 'English',
    'zh': '中文',
    'yue': '粵語',
    'ja': '日本語',
    'ko': '한국어',
    'de': 'Deutsch',
    'fr': 'Français',
    'es': 'Español',
    'it': 'Italiano',
    'pt': 'Português',
    'nl': 'Nederlands',
    'pl': 'Polski',
    'el': 'Ελληνικά',
    'ar': 'العربية',
    'vi': 'Tiếng Việt',
    'ru': 'Русский',
  };

  /// The default for a system locale (`zh-CN`, `de_DE`): its language and
  /// English, or English alone.
  static String defaultFor(String? systemLocale) {
    final lang = _code(systemLocale ?? '');
    if (lang.isEmpty || lang == 'en' || !names.containsKey(lang)) return 'en';
    return '$lang,en';
  }

  /// The codes in [setting], first one first; empty for `auto`.
  static List<String> parse(String setting) {
    final out = <String>[];
    for (final part in setting.split(',')) {
      final code = _code(part);
      if (code.isNotEmpty && code != 'auto' && !out.contains(code)) {
        out.add(code);
      }
    }
    return out;
  }

  /// The setting for [codes] (`auto` when none).
  static String format(List<String> codes) =>
      codes.isEmpty ? 'auto' : codes.join(',');

  /// The on-device speech model for meetings mostly in Chinese.
  static const String chineseModelId = 'sensevoice-small-int8';

  /// Whether meetings are mostly in Chinese (Mandarin or Cantonese): the
  /// first transcription language, or for `auto` the [locale] (the system's
  /// or the app's language). They are transcribed with [chineseModelId]: on
  /// real far-field meetings it made about a sixth fewer errors than either
  /// Cohere Transcribe model (app/README, "Accuracy in meetings"), at about
  /// an eighth of Nano's CPU.
  static bool chineseMeetings(String setting, {String locale = ''}) {
    final codes = parse(setting);
    final first = codes.isEmpty ? _code(locale) : codes.first;
    return first == 'zh' || first == 'yue';
  }

  /// What the speech engine is told: the one language, or `auto`.
  static String engineLanguage(String setting) {
    final codes = parse(setting);
    return codes.length == 1 ? codes.first : 'auto';
  }

  /// The language to transcribe again in when a detected result is in none
  /// of the chosen languages; null when the engine's choice stands.
  static String? retryLanguage(String setting, String text) {
    final codes = parse(setting);
    if (codes.length < 2 || text.trim().isEmpty) return null;
    final script = _scriptOf(text);
    if (script == null) return null;
    return codes.any((c) => _scripts(c).contains(script)) ? null : codes.first;
  }

  static String _code(String raw) {
    final s = raw.trim().toLowerCase().replaceAll('_', '-');
    if (s.isEmpty) return '';
    // Cantonese locales (zh-HK) are still Chinese text.
    return s.split('-').first;
  }

  static Set<_Script> _scripts(String code) => switch (code) {
    'zh' || 'yue' => {_Script.han},
    'ja' => {_Script.kana, _Script.han},
    'ko' => {_Script.hangul},
    'ru' => {_Script.cyrillic},
    'el' => {_Script.greek},
    'ar' => {_Script.arabic},
    _ => {_Script.latin},
  };

  /// The script most of the letters in [text] are in.
  static _Script? _scriptOf(String text) {
    final counts = <_Script, int>{};
    for (final r in text.runes) {
      final s = _runeScript(r);
      if (s != null) counts[s] = (counts[s] ?? 0) + 1;
    }
    if (counts.isEmpty) return null;
    // Any kana makes it Japanese, even with mostly kanji.
    if ((counts[_Script.kana] ?? 0) > 0) return _Script.kana;
    return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  static _Script? _runeScript(int r) {
    if ((r >= 0x41 && r <= 0x5A) ||
        (r >= 0x61 && r <= 0x7A) ||
        (r >= 0xC0 && r <= 0x24F) ||
        (r >= 0x1E00 && r <= 0x1EFF)) {
      return _Script.latin;
    }
    if (r >= 0x3040 && r <= 0x30FF) return _Script.kana;
    if ((r >= 0x4E00 && r <= 0x9FFF) || (r >= 0x3400 && r <= 0x4DBF)) {
      return _Script.han;
    }
    if ((r >= 0xAC00 && r <= 0xD7AF) || (r >= 0x1100 && r <= 0x11FF)) {
      return _Script.hangul;
    }
    if (r >= 0x0400 && r <= 0x04FF) return _Script.cyrillic;
    if (r >= 0x0370 && r <= 0x03FF) return _Script.greek;
    if (r >= 0x0600 && r <= 0x06FF) return _Script.arabic;
    return null;
  }
}

enum _Script { latin, han, kana, hangul, cyrillic, greek, arabic }
