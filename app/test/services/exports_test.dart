import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/services/docx_writer.dart';
import 'package:voxbar/services/flashcards.dart';

void main() {
  group('DocxWriter', () {
    String part(List<int> bytes, String name) {
      final archive = ZipDecoder().decodeBytes(bytes);
      final file = archive.findFile(name)!;
      return utf8.decode(file.content as List<int>);
    }

    test('writes a Word package from Markdown', () {
      final bytes = DocxWriter.fromMarkdown('Board meeting', '''
# Board meeting

## Agenda
1. Budget
2. Hiring

## Resolutions
- **Approved** the Q3 budget of \$120k
- [x] Minutes signed
- Ship `v2` <today> & tell R&D

| Item | Owner | Due |
| --- | --- | --- |
| Hire PM | Ana | Jun 3 |

> Next meeting in July.

第二季度预算已通过。
''');
      final archive = ZipDecoder().decodeBytes(bytes);
      expect(
        [for (final f in archive.files) f.name],
        containsAll([
          '[Content_Types].xml',
          '_rels/.rels',
          'word/document.xml',
          'word/styles.xml',
          'word/numbering.xml',
          'word/_rels/document.xml.rels',
        ]),
      );
      final doc = part(bytes, 'word/document.xml');
      // The title once, not again as the first heading.
      expect('Board meeting'.allMatches(doc).length, 1);
      expect(doc, contains('<w:pStyle w:val="Title"/>'));
      expect(doc, contains('<w:pStyle w:val="Heading2"/>'));
      expect(doc, contains('<w:b/></w:rPr><w:t xml:space="preserve">Approved'));
      expect(doc, contains('☑ Minutes signed'));
      expect(doc, contains('&lt;today&gt; &amp; tell R&amp;D'));
      expect(doc, contains('Consolas'));
      expect(doc, contains('<w:tbl>'));
      expect(doc, isNot(contains('---')));
      expect(doc, contains('<w:pStyle w:val="Quote"/>'));
      expect(doc, contains('第二季度预算已通过。'));
      // The numbered list restarts at 1 with its own numbering.
      expect(doc, contains('<w:numId w:val="2"/>'));
      expect(part(bytes, 'word/numbering.xml'), contains('w:numId="2"'));
    });

    test('keeps underscores inside words', () {
      final doc = part(
        DocxWriter.fromMarkdown('', 'Rename user_id to _account_ now'),
        'word/document.xml',
      );
      expect(doc, contains('user_id'));
      expect(doc, contains('<w:i/>'));
    });
  });

  group('Flashcards', () {
    test('reads Q:/A: cards in English and Chinese', () {
      final cards = Flashcards.parse('''
Q: What is a derivative?
A: The rate of change of a function.

**Q:** Who proved it?
**A:** Newton and Leibniz,
independently.

1. 问：什么是积分？
答：求面积的运算。

Q: A question without an answer
''');
      expect(cards, [
        ('What is a derivative?', 'The rate of change of a function.'),
        ('Who proved it?', 'Newton and Leibniz,\nindependently.'),
        ('什么是积分？', '求面积的运算。'),
      ]);
    });

    test('writes CSV that Anki imports', () {
      final csv = Flashcards.toAnkiCsv(
        [('Say "hi"', 'a < b\nnext line')],
        tags: ['VoxBar', 'Calculus 101'],
      );
      final lines = const LineSplitter().convert(csv);
      expect(lines.first, '#separator:Comma');
      expect(lines, contains('#tags column:3'));
      expect(
        lines.last,
        '"Say ""hi""","a &lt; b<br>next line","VoxBar Calculus_101"',
      );
    });
  });
}
