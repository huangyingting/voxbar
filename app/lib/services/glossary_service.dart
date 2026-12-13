/// Deterministic post-ASR mistake -> canonical replacement service.
///
/// Designed for both Chinese homophone fixes (e.g. `非书 -> 飞书`) and
/// English/technical product names (e.g. `k8s -> Kubernetes`, `gRPC`).
class GlossaryService {
  /// Applies [replacements] to [text] in a single longest-match-first pass
  /// so replacement outputs are never re-substituted in cascading loops.
  static String applyReplacements(
    String text,
    Map<String, String> replacements,
  ) {
    if (text.isEmpty || replacements.isEmpty) return text;

    final cleaned = <String, String>{};
    for (final entry in replacements.entries) {
      final wrong = entry.key.trim();
      final canonical = entry.value.trim();
      if (wrong.isEmpty || canonical.isEmpty || wrong == canonical) continue;
      cleaned[wrong] = canonical;
    }
    if (cleaned.isEmpty) return text;

    final sortedKeys = cleaned.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));

    final lookupLower = <String, String>{
      for (final k in sortedKeys) k.toLowerCase(): cleaned[k]!,
    };

    final asciiWordPattern = RegExp(r'^[A-Za-z0-9_.\-]+$');
    final parts = <String>[];
    for (final key in sortedKeys) {
      final escaped = RegExp.escape(key);
      if (asciiWordPattern.hasMatch(key)) {
        parts.add('(?<![A-Za-z0-9_])$escaped(?![A-Za-z0-9_])');
      } else {
        parts.add(escaped);
      }
    }

    final combined = RegExp(parts.join('|'), caseSensitive: false);
    return text.replaceAllMapped(combined, (m) {
      final matched = m.group(0)!;
      return lookupLower[matched.toLowerCase()] ?? matched;
    });
  }

  /// Parses bulk glossary text lines into a `wrong -> canonical` map.
  ///
  /// Accepted separators per line: `=>`, `->`, `→`, `=`, `,`, `，`, `\t`.
  /// Empty lines and `#` / `//` comment lines are skipped.
  static Map<String, String> parseBulkText(String raw) {
    final result = <String, String>{};
    final sepPattern = RegExp(r'\s*(?:=>|->|→|=|\t|,|，)\s*');
    for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }
      final match = sepPattern.firstMatch(line);
      if (match == null) continue;
      final wrong = line.substring(0, match.start).trim();
      final canonical = line.substring(match.end).trim();
      if (wrong.isEmpty || canonical.isEmpty || wrong == canonical) continue;
      result[wrong] = canonical;
    }
    return result;
  }

  /// Serializes glossary replacement pairs into human-readable lines.
  static String formatBulkText(Map<String, String> replacements) {
    final entries = replacements.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => '${e.key} -> ${e.value}').join('\n');
  }
}
