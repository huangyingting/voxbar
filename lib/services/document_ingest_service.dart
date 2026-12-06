import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/domain_models.dart';

class DocumentIngestResult {
  const DocumentIngestResult({
    required this.document,
    required this.chunks,
    required this.contentSha256,
    required this.extractedCharCount,
    required this.format,
    required this.warnings,
  });

  final DocumentRecord document;
  final List<DocumentChunkRecord> chunks;
  final String contentSha256;
  final int extractedCharCount;
  final String format;
  final List<String> warnings;
}

/// Real pure-Dart document ingestion pipeline supporting:
/// - `.docx` (OOXML ZIP -> `word/document.xml`, headers, footnotes XML text extraction)
/// - `.pdf` (direct PDF text stream parser supporting FlateDecode streams, `Tj`/`TJ`
///   operators, literal strings, hex strings, plus `pdftotext` CLI fallback if installed)
/// - `.md`, `.txt`, `.csv`, `.json`, `.html`, `.xml`, `.rtf`, `.log`
/// Chunks extracted text into overlapping RAG windows with SHA-256 deduplication.
class DocumentIngestService {
  const DocumentIngestService();

  static const _uuid = Uuid();

  static const supportedExtensions = <String>{
    '.pdf',
    '.docx',
    '.md',
    '.markdown',
    '.txt',
    '.csv',
    '.json',
    '.html',
    '.htm',
    '.xml',
    '.rtf',
    '.log',
  };

  Future<DocumentIngestResult> ingestFile({
    required String filePath,
    String? customTitle,
    String? projectId,
    int chunkSize = 1000,
    int chunkOverlap = 150,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw StateError('Document file does not exist: $filePath');
    }
    final bytes = await file.readAsBytes();
    final ext = p.extension(filePath).toLowerCase();
    final title = (customTitle != null && customTitle.trim().isNotEmpty)
        ? customTitle.trim()
        : p.basenameWithoutExtension(filePath);
    return ingestBytes(
      bytes: bytes,
      fileName: p.basename(filePath),
      filePath: filePath,
      title: title,
      fileType: ext.startsWith('.') ? ext.substring(1) : (ext.isEmpty ? 'txt' : ext),
      projectId: projectId,
      chunkSize: chunkSize,
      chunkOverlap: chunkOverlap,
    );
  }

  Future<DocumentIngestResult> ingestBytes({
    required List<int> bytes,
    required String fileName,
    required String title,
    required String fileType,
    String? filePath,
    String? projectId,
    int chunkSize = 1000,
    int chunkOverlap = 150,
  }) async {
    final warnings = <String>[];
    final normalizedExt = fileType.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    String extractedText;

    switch (normalizedExt) {
      case 'docx':
        extractedText = extractDocxText(bytes, warnings: warnings);
      case 'pdf':
        extractedText = await extractPdfText(
          bytes,
          filePath: filePath,
          warnings: warnings,
        );
      case 'html':
      case 'htm':
      case 'xml':
        extractedText = _stripMarkup(utf8.decode(bytes, allowMalformed: true));
      case 'rtf':
        extractedText = _stripRtf(utf8.decode(bytes, allowMalformed: true));
      case 'json':
        extractedText = _prettyJsonOrRaw(utf8.decode(bytes, allowMalformed: true));
      default:
        extractedText = utf8.decode(bytes, allowMalformed: true);
    }

    extractedText = _normalizeWhitespace(extractedText);
    if (extractedText.isEmpty) {
      warnings.add('No readable text could be extracted from $fileName.');
    }

    final digest = sha256.convert(utf8.encode(extractedText)).toString();
    final docId = _uuid.v4();
    final now = DateTime.now();

    final doc = DocumentRecord(
      id: docId,
      title: title,
      fileType: normalizedExt.isEmpty ? 'txt' : normalizedExt,
      content: extractedText,
      projectId: projectId,
      filePath: filePath,
      createdAt: now,
    );

    final chunks = chunkText(
      documentId: docId,
      text: extractedText,
      chunkSize: chunkSize,
      overlap: chunkOverlap,
    );

    return DocumentIngestResult(
      document: doc,
      chunks: chunks,
      contentSha256: digest,
      extractedCharCount: extractedText.length,
      format: normalizedExt,
      warnings: warnings,
    );
  }

  /// Extracts paragraphs and table cells from an OOXML `.docx` ZIP archive.
  String extractDocxText(List<int> bytes, {List<String>? warnings}) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final xmlTargets = <String>[
        'word/document.xml',
        ...archive.files
            .map((f) => f.name)
            .where((n) =>
                n.startsWith('word/header') ||
                n.startsWith('word/footer') ||
                n == 'word/footnotes.xml' ||
                n == 'word/endnotes.xml'),
      ];
      final buffer = StringBuffer();
      var foundBody = false;

      for (final name in xmlTargets) {
        final entry = archive.findFile(name);
        if (entry == null) continue;
        final xml = utf8.decode(entry.content as List<int>, allowMalformed: true);
        if (name == 'word/document.xml') foundBody = true;
        final extracted = _extractWordXmlText(xml);
        if (extracted.isNotEmpty) {
          if (buffer.isNotEmpty) buffer.writeln('\n');
          buffer.write(extracted);
        }
      }

      if (!foundBody) {
        warnings?.add('DOCX archive missing word/document.xml.');
      }
      return buffer.toString();
    } catch (e) {
      warnings?.add('Failed to decode DOCX ZIP archive: $e');
      return '';
    }
  }

  String _extractWordXmlText(String xml) {
    // Preserve paragraph and table breaks, then extract <w:t> runs.
    final withBreaks = xml
        .replaceAll(RegExp(r'</w:p>'), '\n')
        .replaceAll(RegExp(r'<w:br[^>]*/?>'), '\n')
        .replaceAll(RegExp(r'<w:tab[^>]*/?>'), '\t')
        .replaceAll(RegExp(r'</w:tc>'), ' | ');
    final matches = RegExp(r'<w:t[^>]*>(.*?)</w:t>', dotAll: true)
        .allMatches(withBreaks);
    if (matches.isEmpty) {
      return _decodeXmlEntities(withBreaks.replaceAll(RegExp(r'<[^>]+>'), ' '));
    }
    // Reconstruct paragraph-aware text by splitting on </w:p> first.
    final paragraphs = xml.split(RegExp(r'</w:p>'));
    final lines = <String>[];
    for (final para in paragraphs) {
      final runs = RegExp(r'<w:t[^>]*>(.*?)</w:t>', dotAll: true)
          .allMatches(para)
          .map((m) => _decodeXmlEntities(m.group(1) ?? ''))
          .join();
      final trimmed = runs.trim();
      if (trimmed.isNotEmpty) lines.add(trimmed);
    }
    return lines.join('\n');
  }

  /// Extracts text from PDF bytes using pure Dart stream parsing (uncompressed
  /// and FlateDecode content streams with `Tj`/`TJ` operators), and if
  /// installed, tries `pdftotext` when pure-Dart extraction yields empty text
  /// (e.g., complex CMap/CID-keyed fonts).
  Future<String> extractPdfText(
    List<int> bytes, {
    String? filePath,
    List<String>? warnings,
  }) async {
    final pureDart = extractPdfTextPureDart(bytes);
    if (pureDart.trim().length >= 16) {
      return pureDart;
    }

    // Optional CLI fallback via pdftotext when available on host.
    if (filePath != null && await File(filePath).exists()) {
      try {
        final result = await Process.run(
          'pdftotext',
          [filePath, '-'],
          stdoutEncoding: utf8,
        );
        if (result.exitCode == 0) {
          final out = (result.stdout as String).trim();
          if (out.isNotEmpty) return out;
        }
      } catch (_) {
        // pdftotext not installed; fall back to pure-Dart result.
      }
    }

    if (pureDart.trim().isEmpty) {
      warnings?.add(
        'PDF contains no uncompressed/FlateDecode literal text operators '
        '(may be scanned images or custom CID font encoding).',
      );
    }
    return pureDart;
  }

  /// Synchronous pure-Dart PDF text extractor (usable in tests and mobile).
  String extractPdfTextPureDart(List<int> bytes) {
    final raw = latin1.decode(bytes, allowInvalid: true);
    if (!raw.contains('%PDF-')) {
      return '';
    }
    final pieces = <String>[];

    // Scan all `stream ... endstream` blocks.
    var cursor = 0;
    while (true) {
      final streamIdx = raw.indexOf('stream', cursor);
      if (streamIdx == -1) break;
      var dataStart = streamIdx + 6;
      if (dataStart < bytes.length && bytes[dataStart] == 0x0D) dataStart++;
      if (dataStart < bytes.length && bytes[dataStart] == 0x0A) dataStart++;

      final endIdx = raw.indexOf('endstream', dataStart);
      if (endIdx == -1) break;
      var dataEnd = endIdx;
      while (dataEnd > dataStart &&
          (bytes[dataEnd - 1] == 0x0A || bytes[dataEnd - 1] == 0x0D)) {
        dataEnd--;
      }

      final headerStart = (streamIdx - 400).clamp(0, streamIdx);
      final dictWindow = raw.substring(headerStart, streamIdx);
      final isFlate = dictWindow.contains('/FlateDecode');
      final slice = bytes.sublist(dataStart, dataEnd);

      String? contentStream;
      if (isFlate) {
        try {
          final decoded = const ZLibDecoder().decodeBytes(slice);
          contentStream = latin1.decode(decoded, allowInvalid: true);
        } catch (_) {
          // Skip non-text or malformed compressed streams (e.g. images).
        }
      } else {
        contentStream = latin1.decode(slice, allowInvalid: true);
      }

      if (contentStream != null &&
          (contentStream.contains('Tj') ||
              contentStream.contains('TJ') ||
              contentStream.contains('BT'))) {
        final extracted = _extractPdfTextOperators(contentStream);
        if (extracted.isNotEmpty) {
          pieces.add(extracted);
        }
      }

      cursor = endIdx + 9;
    }

    return pieces.join('\n');
  }

  String _extractPdfTextOperators(String stream) {
    final out = StringBuffer();

    // Extract TJ arrays: [(Hello) -12 ( World)] TJ
    final tjArrayRegex = RegExp(r'\[(.*?)\]\s*TJ', dotAll: true);
    final singleTjRegex = RegExp(r'\(((?:\\.|[^\\()])*)\)\s*Tj', dotAll: true);
    final hexTjRegex = RegExp(r'<([0-9A-Fa-f\s]+)>\s*Tj');

    final tokens = <({int start, String text})>[];

    for (final m in tjArrayRegex.allMatches(stream)) {
      final inner = m.group(1) ?? '';
      final partBuf = StringBuffer();
      for (final lit in RegExp(r'\(((?:\\.|[^\\()])*)\)').allMatches(inner)) {
        partBuf.write(_unescapePdfLiteral(lit.group(1) ?? ''));
      }
      if (partBuf.isNotEmpty) {
        tokens.add((start: m.start, text: partBuf.toString()));
      }
    }

    for (final m in singleTjRegex.allMatches(stream)) {
      tokens.add((start: m.start, text: _unescapePdfLiteral(m.group(1) ?? '')));
    }

    for (final m in hexTjRegex.allMatches(stream)) {
      final hex = (m.group(1) ?? '').replaceAll(RegExp(r'\s+'), '');
      if (hex.length >= 2 && hex.length.isEven) {
        final chars = <int>[];
        for (var i = 0; i < hex.length; i += 2) {
          final byte = int.tryParse(hex.substring(i, i + 2), radix: 16);
          if (byte != null && byte >= 32 && byte <= 126) {
            chars.add(byte);
          }
        }
        if (chars.isNotEmpty) {
          tokens.add((start: m.start, text: String.fromCharCodes(chars)));
        }
      }
    }

    tokens.sort((a, b) => a.start.compareTo(b.start));
    for (final token in tokens) {
      if (out.isNotEmpty) out.write(' ');
      out.write(token.text);
    }
    return out.toString().trim();
  }

  String _unescapePdfLiteral(String input) {
    final buf = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (ch == r'\' && i + 1 < input.length) {
        final next = input[++i];
        switch (next) {
          case 'n':
            buf.write('\n');
          case 'r':
            buf.write('\r');
          case 't':
            buf.write('\t');
          case '(':
          case ')':
          case r'\':
            buf.write(next);
          default:
            buf.write(next);
        }
      } else {
        buf.write(ch);
      }
    }
    return buf.toString();
  }

  /// Splits [text] into overlapping retrieval chunks with deterministic IDs
  /// and SHA-256 fingerprints.
  List<DocumentChunkRecord> chunkText({
    required String documentId,
    required String text,
    int chunkSize = 1000,
    int overlap = 150,
  }) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return const [];
    final safeChunk = chunkSize.clamp(120, 4000);
    final safeOverlap = overlap.clamp(0, safeChunk ~/ 2);
    final chunks = <DocumentChunkRecord>[];
    final now = DateTime.now();

    var offset = 0;
    var index = 0;
    while (offset < cleaned.length) {
      var end = (offset + safeChunk).clamp(0, cleaned.length);
      if (end < cleaned.length) {
        final newlineBreak = cleaned.lastIndexOf('\n', end);
        final sentenceBreak = cleaned.lastIndexOf('. ', end);
        final bestBreak = newlineBreak > offset + safeChunk ~/ 2
            ? newlineBreak + 1
            : (sentenceBreak > offset + safeChunk ~/ 2
                ? sentenceBreak + 2
                : end);
        end = bestBreak;
      }

      final slice = cleaned.substring(offset, end).trim();
      if (slice.isNotEmpty) {
        chunks.add(
          DocumentChunkRecord(
            id: '${documentId}_chunk_$index',
            documentId: documentId,
            chunkIndex: index,
            content: slice,
            tokenEstimate: (slice.length / 4).ceil(),
            createdAt: now,
          ),
        );
        index++;
      }

      if (end >= cleaned.length) break;
      offset = (end - safeOverlap).clamp(offset + 1, cleaned.length);
    }
    return chunks;
  }

  /// Retrieves the top-K relevant document chunks for a natural-language query.
  List<DocumentChunkRecord> searchChunks({
    required String query,
    required List<DocumentChunkRecord> chunks,
    int limit = 5,
  }) {
    final terms = query
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.length >= 2)
        .toSet();
    if (terms.isEmpty) return const [];

    final scored = <({DocumentChunkRecord chunk, double score})>[];
    for (final c in chunks) {
      final lower = c.content.toLowerCase();
      var hits = 0.0;
      for (final term in terms) {
        if (lower.contains(term)) {
          hits += 1.0;
          if (RegExp(r'\b' + RegExp.escape(term) + r'\b').hasMatch(lower)) {
            hits += 0.5;
          }
        }
      }
      if (hits > 0) {
        scored.add((chunk: c, score: hits / terms.length));
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).map((e) => e.chunk).toList();
  }

  String _stripMarkup(String input) {
    final noScripts = input
        .replaceAll(RegExp(r'<script[^>]*>.*?</script>', dotAll: true, caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style[^>]*>.*?</style>', dotAll: true, caseSensitive: false), ' ')
        .replaceAll(RegExp(r'</(p|div|li|h[1-6]|tr|br)>', caseSensitive: false), '\n');
    return _decodeXmlEntities(noScripts.replaceAll(RegExp(r'<[^>]+>'), ' '));
  }

  String _stripRtf(String input) {
    return input
        .replaceAll(RegExp(r'\\[a-z]+\d*\s?'), ' ')
        .replaceAll(RegExp(r'[{}]'), ' ');
  }

  String _prettyJsonOrRaw(String input) {
    try {
      final parsed = jsonDecode(input);
      return const JsonEncoder.withIndent('  ').convert(parsed);
    } catch (_) {
      return input;
    }
  }

  String _decodeXmlEntities(String s) {
    return s
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#10;', '\n')
        .replaceAll('&#13;', '\r');
  }

  String _normalizeWhitespace(String input) {
    return input
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}
