import 'package:material_ui/material_ui.dart';

import '../../theme/voxbar_theme.dart';

/// Renders the Markdown subset AI answers use — headings, bullet and
/// numbered lists, **bold**, *italic*, `inline code`, fenced code blocks and
/// > quotes — as styled, selectable text instead of raw `**` markers.
class VbMarkdownText extends StatelessWidget {
  const VbMarkdownText(
    this.data, {
    super.key,
    this.fontSize = 14,
    this.color,
    this.selectable = true,
  });

  final String data;
  final double fontSize;
  final Color? color;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final base = TextStyle(
      fontSize: fontSize,
      height: 1.55,
      color: color ?? c.ink,
    );
    final blocks = <Widget>[];
    final lines = data.replaceAll('\r\n', '\n').split('\n');
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('```')) {
        final code = <String>[];
        i++;
        while (i < lines.length && !lines[i].trimLeft().startsWith('```')) {
          code.add(lines[i]);
          i++;
        }
        i++; // closing fence
        blocks.add(
          Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.elevated,
              borderRadius: BorderRadius.circular(VbRadius.sm),
              border: Border.all(color: c.border),
            ),
            child: Text(
              code.join('\n'),
              style: VoxbarTypography.mono(
                fontSize: fontSize - 1.5,
                fontWeight: FontWeight.w400,
                color: c.ink,
              ),
            ),
          ),
        );
        continue;
      }
      if (trimmed.isEmpty) {
        blocks.add(SizedBox(height: fontSize * 0.5));
        i++;
        continue;
      }
      final heading = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(trimmed);
      if (heading != null) {
        final level = heading.group(1)!.length;
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Text.rich(
              TextSpan(
                children: _inline(heading.group(2)!, base, c),
                style: base.copyWith(
                  fontSize:
                      fontSize +
                      (level <= 1
                          ? 4
                          : level == 2
                          ? 2
                          : 1),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        );
        i++;
        continue;
      }
      final bullet = RegExp(r'^[-*•]\s+(.*)$').firstMatch(trimmed);
      final numbered = RegExp(r'^(\d+)[.)]\s+(.*)$').firstMatch(trimmed);
      if (bullet != null || numbered != null) {
        final indent = (line.length - trimmed.length) ~/ 2;
        final marker = bullet != null ? '•' : '${numbered!.group(1)}.';
        final text = bullet != null ? bullet.group(1)! : numbered!.group(2)!;
        blocks.add(
          Padding(
            padding: EdgeInsets.only(
              left: 4.0 + indent * 16,
              top: 1,
              bottom: 1,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: bullet != null ? 14 : 22,
                  child: Text(
                    marker,
                    style: base.copyWith(
                      color: c.olive,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Expanded(
                  child: Text.rich(TextSpan(children: _inline(text, base, c))),
                ),
              ],
            ),
          ),
        );
        i++;
        continue;
      }
      if (trimmed.startsWith('>')) {
        blocks.add(
          Container(
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: c.oliveBorder, width: 3)),
            ),
            child: Text.rich(
              TextSpan(
                children: _inline(trimmed.substring(1).trimLeft(), base, c),
                style: base.copyWith(color: c.inkSecondary),
              ),
            ),
          ),
        );
        i++;
        continue;
      }
      blocks.add(Text.rich(TextSpan(children: _inline(line, base, c))));
      i++;
    }
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: blocks,
    );
    return selectable ? SelectionArea(child: body) : body;
  }

  static final RegExp _token = RegExp(
    r'(\*\*[^*]+\*\*|__[^_]+__|`[^`]+`|\*[^*\s][^*]*\*|_[^_\s][^_]*_)',
  );

  List<InlineSpan> _inline(String text, TextStyle base, VoxbarColors c) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _token.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start), style: base));
      }
      final t = m.group(0)!;
      if (t.startsWith('**') || t.startsWith('__')) {
        spans.add(
          TextSpan(
            text: t.substring(2, t.length - 2),
            style: base.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else if (t.startsWith('`')) {
        spans.add(
          TextSpan(
            text: t.substring(1, t.length - 1),
            style: VoxbarTypography.mono(
              fontSize: base.fontSize! - 1,
              fontWeight: FontWeight.w500,
              color: c.ink,
            ).copyWith(backgroundColor: c.elevated),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: t.substring(1, t.length - 1),
            style: base.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      }
      last = m.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: base));
    }
    return spans;
  }
}
