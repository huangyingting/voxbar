import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Writes Markdown (the notes, formal minutes, any document) as a Word
/// document: headings, bullet and numbered lists, tables, quotes, and bold,
/// italic and code text. Enough OOXML for Word, Pages, LibreOffice and
/// Google Docs to open it as a real document, not a text dump.
class DocxWriter {
  const DocxWriter._();

  static Uint8List fromMarkdown(String title, String markdown) {
    final body = _Body();
    if (title.trim().isNotEmpty) body.paragraph(title.trim(), style: 'Title');
    final lines = const LineSplitter().convert(markdown);
    var i = 0;
    // A heading equal to the title would repeat it.
    while (i < lines.length && lines[i].trim().isEmpty) {
      i++;
    }
    if (i < lines.length &&
        RegExp(r'^#\s+').hasMatch(lines[i]) &&
        lines[i].replaceFirst(RegExp(r'^#\s+'), '').trim() == title.trim()) {
      i++;
    }
    int? numbered;
    for (; i < lines.length; i++) {
      final line = lines[i].trimRight();
      final t = line.trim();
      if (!RegExp(r'^\d+[.)]\s+').hasMatch(t)) numbered = null;
      if (t.isEmpty || RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(t)) continue;
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(t);
      if (heading != null) {
        final level = heading.group(1)!.length.clamp(1, 3);
        body.paragraph(heading.group(2)!, style: 'Heading$level');
        continue;
      }
      if (t.startsWith('|')) {
        final rows = <List<String>>[];
        while (i < lines.length && lines[i].trim().startsWith('|')) {
          final cells = lines[i].trim().replaceAll(RegExp(r'^\||\|$'), '');
          final row = [for (final c in cells.split('|')) c.trim()];
          if (!row.every((c) => RegExp(r'^:?-{2,}:?$').hasMatch(c))) {
            rows.add(row);
          }
          i++;
        }
        i--;
        body.table(rows);
        continue;
      }
      final indent = (line.length - line.trimLeft().length) ~/ 2;
      final bullet = RegExp(r'^[-*+]\s+(\[[ xX]\]\s+)?(.*)$').firstMatch(t);
      if (bullet != null) {
        final box = bullet.group(1);
        final text = box == null
            ? bullet.group(2)!
            : '${box.contains(RegExp('[xX]')) ? '☑' : '☐'} ${bullet.group(2)}';
        body.listItem(text, numId: 1, level: indent.clamp(0, 2));
        continue;
      }
      final number = RegExp(r'^\d+[.)]\s+(.*)$').firstMatch(t);
      if (number != null) {
        numbered ??= body.newNumbering();
        body.listItem(number.group(1)!, numId: numbered, level: 0);
        continue;
      }
      if (t.startsWith('>')) {
        body.paragraph(t.replaceFirst(RegExp(r'^>\s?'), ''), style: 'Quote');
        continue;
      }
      body.paragraph(t);
    }
    return body.zip();
  }
}

class _Body {
  final StringBuffer _xml = StringBuffer();
  final List<int> _restarts = [];

  void paragraph(String text, {String? style}) {
    _xml.write('<w:p>');
    if (style != null) _xml.write('<w:pPr><w:pStyle w:val="$style"/></w:pPr>');
    _runs(text);
    _xml.write('</w:p>');
  }

  void listItem(String text, {required int numId, required int level}) {
    _xml.write(
      '<w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr>'
      '<w:ilvl w:val="$level"/><w:numId w:val="$numId"/></w:numPr></w:pPr>',
    );
    _runs(text);
    _xml.write('</w:p>');
  }

  /// A numbered list that starts again at 1.
  int newNumbering() {
    _restarts.add(_restarts.length + 2);
    return _restarts.last;
  }

  void table(List<List<String>> rows) {
    if (rows.isEmpty) return;
    final columns = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    _xml.write(
      '<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/>'
      '<w:tblW w:w="5000" w:type="pct"/></w:tblPr><w:tblGrid>',
    );
    for (var c = 0; c < columns; c++) {
      _xml.write('<w:gridCol/>');
    }
    _xml.write('</w:tblGrid>');
    for (final (r, row) in rows.indexed) {
      _xml.write('<w:tr>');
      if (r == 0) {
        _xml.write('<w:trPr><w:tblHeader/></w:trPr>');
      }
      for (var c = 0; c < columns; c++) {
        _xml.write('<w:tc><w:p>');
        _runs(c < row.length ? row[c] : '', bold: r == 0 && rows.length > 1);
        _xml.write('</w:p></w:tc>');
      }
      _xml.write('</w:tr>');
    }
    _xml.write('</w:tbl><w:p/>');
  }

  // Underscores inside words (snake_case) are not emphasis.
  static final _inline = RegExp(
    r'\*\*(.+?)\*\*|__(.+?)__|`([^`]+)`|\[([^\]]+)\]\([^)]*\)|\*(\S(?:.*?\S)?)\*|(?<!\w)_(\S(?:.*?\S)?)_(?!\w)',
  );

  void _runs(String text, {bool bold = false}) {
    var at = 0;
    for (final m in _inline.allMatches(text)) {
      _run(text.substring(at, m.start), bold: bold);
      if (m.group(1) != null || m.group(2) != null) {
        _run(m.group(1) ?? m.group(2)!, bold: true);
      } else if (m.group(3) != null) {
        _run(m.group(3)!, bold: bold, code: true);
      } else if (m.group(4) != null) {
        _run(m.group(4)!, bold: bold);
      } else {
        _run(m.group(5) ?? m.group(6)!, bold: bold, italic: true);
      }
      at = m.end;
    }
    _run(text.substring(at), bold: bold);
  }

  void _run(
    String text, {
    bool bold = false,
    bool italic = false,
    bool code = false,
  }) {
    if (text.isEmpty) return;
    _xml.write('<w:r>');
    if (bold || italic || code) {
      _xml.write('<w:rPr>');
      if (code) {
        _xml.write(
          '<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas" w:cs="Consolas"/>',
        );
      }
      if (bold) _xml.write('<w:b/>');
      if (italic) _xml.write('<w:i/>');
      _xml.write('</w:rPr>');
    }
    _xml.write('<w:t xml:space="preserve">${_escape(text)}</w:t></w:r>');
  }

  static String _escape(String s) => s
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  Uint8List zip() {
    final archive = Archive();
    void add(String name, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('[Content_Types].xml', _contentTypes);
    add('_rels/.rels', _rootRels);
    add('word/_rels/document.xml.rels', _documentRels);
    add('word/styles.xml', _styles);
    add('word/numbering.xml', _numbering());
    add(
      'word/document.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document xmlns:w="$_w"><w:body>$_xml'
          '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
          '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" '
          'w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>'
          '</w:body></w:document>',
    );
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  String _numbering() {
    String level(int l, String format, String text) =>
        '<w:lvl w:ilvl="$l"><w:start w:val="1"/><w:numFmt w:val="$format"/>'
        '<w:lvlText w:val="$text"/><w:lvlJc w:val="left"/><w:pPr>'
        '<w:ind w:left="${720 + 360 * l}" w:hanging="360"/></w:pPr></w:lvl>';
    final out = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:numbering xmlns:w="$_w">'
      '<w:abstractNum w:abstractNumId="0">'
      '${level(0, 'bullet', '•')}${level(1, 'bullet', '◦')}'
      '${level(2, 'bullet', '▪')}</w:abstractNum>'
      '<w:abstractNum w:abstractNumId="1">'
      '${level(0, 'decimal', '%1.')}${level(1, 'lowerLetter', '%2.')}'
      '${level(2, 'lowerRoman', '%3.')}</w:abstractNum>'
      '<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>',
    );
    for (final id in _restarts) {
      out.write(
        '<w:num w:numId="$id"><w:abstractNumId w:val="1"/>'
        '<w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/>'
        '</w:lvlOverride></w:num>',
      );
    }
    out.write('</w:numbering>');
    return out.toString();
  }

  static const _w =
      'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

  static const _contentTypes =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
      '</Types>';

  static const _rootRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';

  static const _documentRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>'
      '</Relationships>';

  static String _style(
    String id,
    String name, {
    String type = 'paragraph',
    String pPr = '',
    String rPr = '',
  }) =>
      '<w:style w:type="$type" w:styleId="$id"><w:name w:val="$name"/>'
      '<w:basedOn w:val="Normal"/><w:qFormat/>'
      '${pPr.isEmpty ? '' : '<w:pPr>$pPr</w:pPr>'}'
      '${rPr.isEmpty ? '' : '<w:rPr>$rPr</w:rPr>'}</w:style>';

  static final _styles =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="$_w"><w:docDefaults><w:rPrDefault><w:rPr>'
      '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="Microsoft YaHei" w:cs="Calibri"/>'
      '<w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-US" w:eastAsia="zh-CN"/>'
      '</w:rPr></w:rPrDefault><w:pPrDefault><w:pPr>'
      '<w:spacing w:after="120" w:line="276" w:lineRule="auto"/>'
      '</w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal">'
      '<w:name w:val="Normal"/><w:qFormat/></w:style>'
      '${_style('Title', 'Title', pPr: '<w:spacing w:after="240"/>', rPr: '<w:b/><w:sz w:val="40"/><w:szCs w:val="40"/>')}'
      '${_style('Heading1', 'heading 1', pPr: '<w:keepNext/><w:spacing w:before="320" w:after="120"/><w:outlineLvl w:val="0"/>', rPr: '<w:b/><w:color w:val="1F3864"/><w:sz w:val="32"/><w:szCs w:val="32"/>')}'
      '${_style('Heading2', 'heading 2', pPr: '<w:keepNext/><w:spacing w:before="240" w:after="80"/><w:outlineLvl w:val="1"/>', rPr: '<w:b/><w:color w:val="2F5496"/><w:sz w:val="26"/><w:szCs w:val="26"/>')}'
      '${_style('Heading3', 'heading 3', pPr: '<w:keepNext/><w:spacing w:before="200" w:after="60"/><w:outlineLvl w:val="2"/>', rPr: '<w:b/><w:sz w:val="23"/><w:szCs w:val="23"/>')}'
      '${_style('ListParagraph', 'List Paragraph', pPr: '<w:spacing w:after="60"/><w:ind w:left="720"/>')}'
      '${_style('Quote', 'Quote', pPr: '<w:ind w:left="567"/>', rPr: '<w:i/><w:color w:val="595959"/>')}'
      '<w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/>'
      '<w:tblPr><w:tblBorders>'
      '<w:top w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
      '<w:left w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
      '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
      '<w:right w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
      '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
      '<w:insideV w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>'
      '</w:tblBorders><w:tblCellMar><w:left w:w="100" w:type="dxa"/>'
      '<w:right w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>'
      '</w:styles>';
}
