/// Flashcards written as "Q: …" / "A: …" lines (or 问：/答：), and their
/// export for Anki and other spaced-repetition apps.
class Flashcards {
  const Flashcards._();

  static final _q = RegExp(
    r'^(?:[-*]\s+|\d+[.)]\s+)?(?:\*\*)?(?:Q|Question|问|问题)\s*\d*\s*[:：](?:\*\*)?\s*(.*)$',
    caseSensitive: false,
  );
  static final _a = RegExp(
    r'^(?:[-*]\s+)?(?:\*\*)?(?:A|Answer|答|答案)\s*[:：](?:\*\*)?\s*(.*)$',
    caseSensitive: false,
  );

  /// The cards in [text], in order. A line after an answer that starts
  /// neither a question nor an answer continues the answer.
  static List<(String, String)> parse(String text) {
    final cards = <(String, String)>[];
    String? question;
    StringBuffer? answer;
    for (final raw in [...text.split('\n'), 'Q: ']) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final q = _q.firstMatch(line);
      if (q != null) {
        final a = answer?.toString().trim() ?? '';
        if (question != null && question.isNotEmpty && a.isNotEmpty) {
          cards.add((question, a));
        }
        question = q.group(1)!.trim();
        answer = null;
        continue;
      }
      final a = _a.firstMatch(line);
      if (a != null && question != null) {
        answer = StringBuffer(a.group(1)!.trim());
      } else if (answer != null) {
        answer.write('\n$line');
      } else if (question != null) {
        question = '$question $line';
      }
    }
    return cards;
  }

  /// Cards as CSV Anki imports directly (File › Import): front, back, and
  /// [tags] on each note. Line breaks inside a card become <br>.
  static String toAnkiCsv(
    List<(String, String)> cards, {
    List<String> tags = const [],
  }) {
    String field(String s) {
      final v = s
          .replaceAll('&', '&amp;')
          .replaceAll('<', '&lt;')
          .replaceAll('>', '&gt;')
          .replaceAll('\r', '')
          .replaceAll('\n', '<br>');
      return '"${v.replaceAll('"', '""')}"';
    }

    final tagText = [
      for (final t in tags) t.trim().replaceAll(RegExp(r'\s+'), '_'),
    ].where((t) => t.isNotEmpty).join(' ');
    final out = StringBuffer()
      ..writeln('#separator:Comma')
      ..writeln('#html:true')
      ..writeln('#columns:Front,Back,Tags')
      ..writeln('#tags column:3');
    for (final (q, a) in cards) {
      out.writeln('${field(q)},${field(a)},${field(tagText)}');
    }
    return out.toString();
  }
}
