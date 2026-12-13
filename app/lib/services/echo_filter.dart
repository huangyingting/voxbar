import 'dart:math' as math;

import '../models/domain_models.dart';

/// Recognizes the microphone's copy of the other side of a call.
///
/// On a call through speakers (no headphones) the microphone hears what the
/// system audio already carries, so the same words come out twice: once from
/// the system channel as "Others" and once, a little later or earlier, from
/// the mic as "You". The system copy is the clean one; the mic copy is the
/// echo.
class EchoFilter {
  const EchoFilter._();

  /// Whether [mic] repeats [system]: they overlap in time and the mic's
  /// words are (nearly) all in the system turn.
  static bool isEcho(TranscriptTurn mic, TranscriptTurn system) {
    if (mic.channel != 'mic' || system.channel != 'system') return false;
    if (mic.startSeconds > system.endSeconds + 2 ||
        system.startSeconds > mic.endSeconds + 2) {
      return false;
    }
    final a = _bigrams(mic.text);
    final b = _bigrams(system.text);
    // "Okay", "thank you": both sides say these, and a short reply of the
    // user's must not be lost.
    if (a.length < 10 || b.isEmpty) return false;
    final shared = a.where(b.contains).length;
    // The mic may hear only part of a sentence, but a mic turn much longer
    // than the system's holds the user's own words too: keep it.
    if (a.length > b.length * 1.3) return false;
    return shared / math.min(a.length, b.length) >= 0.7;
  }

  /// Character pairs of the text without case, spaces or punctuation, which
  /// works for both spaced and unspaced (CJK) languages.
  static Set<String> _bigrams(String text) {
    final s = text.toLowerCase().replaceAll(
      RegExp(r'[\s\p{P}\p{S}]', unicode: true),
      '',
    );
    if (s.length < 2) return s.isEmpty ? const {} : {s};
    final runes = s.runes.toList();
    return {
      for (var i = 0; i + 1 < runes.length; i++)
        String.fromCharCodes([runes[i], runes[i + 1]]),
    };
  }
}
