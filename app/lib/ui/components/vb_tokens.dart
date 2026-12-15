import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';
import '../../l10n/ui_text.dart';

/// Named semantic color token for topics, folders, speakers, and memory badges.
class VbColorToken {
  const VbColorToken({
    required this.id,
    required this.label,
    required this.hex,
    required this.color,
  });

  final String id;
  final String label;
  final String hex;
  final Color color;

  static const List<VbColorToken> palette = [
    VbColorToken(
      id: 'slate',
      label: 'Slate',
      hex: '#64748B',
      color: Color(0xFF64748B),
    ),
    VbColorToken(
      id: 'sky',
      label: 'Sky',
      hex: '#0EA5E9',
      color: Color(0xFF0EA5E9),
    ),
    VbColorToken(
      id: 'stone',
      label: 'Stone',
      hex: '#78716C',
      color: Color(0xFF78716C),
    ),
    VbColorToken(
      id: 'teal',
      label: 'Teal',
      hex: '#14B8A6',
      color: Color(0xFF14B8A6),
    ),
    VbColorToken(
      id: 'indigo',
      label: 'Indigo',
      hex: '#6366F1',
      color: Color(0xFF6366F1),
    ),
    VbColorToken(
      id: 'green',
      label: 'Green',
      hex: '#22C55E',
      color: Color(0xFF22C55E),
    ),
    VbColorToken(
      id: 'yellow',
      label: 'Yellow',
      hex: '#EAB308',
      color: Color(0xFFEAB308),
    ),
    VbColorToken(
      id: 'blue',
      label: 'Blue',
      hex: '#3B82F6',
      color: Color(0xFF3B82F6),
    ),
    VbColorToken(
      id: 'purple',
      label: 'Purple',
      hex: '#A855F7',
      color: Color(0xFFA855F7),
    ),
    VbColorToken(
      id: 'rose',
      label: 'Rose',
      hex: '#F43F5E',
      color: Color(0xFFF43F5E),
    ),
    VbColorToken(
      id: 'lime',
      label: 'Lime',
      hex: '#84CC16',
      color: Color(0xFF84CC16),
    ),
    VbColorToken(
      id: 'emerald',
      label: 'Emerald',
      hex: '#10B981',
      color: Color(0xFF10B981),
    ),
    VbColorToken(
      id: 'amber',
      label: 'Amber',
      hex: '#F59E0B',
      color: Color(0xFFF59E0B),
    ),
    VbColorToken(
      id: 'cyan',
      label: 'Cyan',
      hex: '#06B6D4',
      color: Color(0xFF06B6D4),
    ),
    VbColorToken(
      id: 'fuchsia',
      label: 'Fuchsia',
      hex: '#D946EF',
      color: Color(0xFFD946EF),
    ),
    VbColorToken(
      id: 'pink',
      label: 'Pink',
      hex: '#EC4899',
      color: Color(0xFFEC4899),
    ),
  ];

  /// Resolves a hex string (e.g. `#0EA5E9`) or token id (e.g. `sky`) into a
  /// Flutter [Color], falling back to slate when invalid.
  static Color resolveColor(String? raw, {Color? fallback}) {
    if (raw == null || raw.trim().isEmpty) {
      return fallback ?? palette.first.color;
    }
    final normalized = raw.trim().toLowerCase();
    for (final token in palette) {
      if (token.id == normalized || token.hex.toLowerCase() == normalized) {
        return token.color;
      }
    }
    final cleaned = normalized.replaceFirst('#', '');
    if (cleaned.length == 6 || cleaned.length == 8) {
      final parsed = int.tryParse(
        cleaned.length == 6 ? 'ff$cleaned' : cleaned,
        radix: 16,
      );
      if (parsed != null) return Color(parsed);
    }
    return fallback ?? palette.first.color;
  }
}

/// Compact circular color swatch dot.
class VbColorDot extends StatelessWidget {
  const VbColorDot({super.key, required this.color, this.size = 9});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// Pure presentational 16-color token swatch picker for topics, projects, and
/// speaker labels.
class VbColorSwatchPicker extends StatelessWidget {
  const VbColorSwatchPicker({
    super.key,
    required this.selectedHex,
    required this.onSelected,
    this.tokens = VbColorToken.palette,
  });

  final String selectedHex;
  final ValueChanged<VbColorToken> onSelected;
  final List<VbColorToken> tokens;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final current = selectedHex.trim().toLowerCase();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final token in tokens)
          Tooltip(
            message: tx(token.label),
            child: InkWell(
              onTap: () => onSelected(token),
              borderRadius: BorderRadius.circular(VbRadius.pill),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: token.color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color:
                        (current == token.hex.toLowerCase() ||
                            current == token.id)
                        ? c.ink
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child:
                    (current == token.hex.toLowerCase() || current == token.id)
                    ? const Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: Colors.white,
                      )
                    : null,
              ),
            ),
          ),
      ],
    );
  }
}
