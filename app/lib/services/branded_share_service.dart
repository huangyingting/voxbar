import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../models/domain_models.dart';
import 'export_service.dart';

class BrandedSharePreview {
  const BrandedSharePreview({
    required this.title,
    required this.format,
    required this.content,
    required this.anonymized,
    required this.redactionCount,
  });

  final String title;
  final String format;
  final String content;
  final bool anonymized;
  final int redactionCount;
}

class BrandedShareService {
  BrandedShareService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  BrandedSharePreview renderSessionShare({
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
    required ShareBranding branding,
    required String format, // html | markdown
    bool? anonymizeOverride,
    List<String> extraPeopleNames = const [],
    List<String> extraOrgNames = const [],
  }) {
    final anonymize = anonymizeOverride ?? branding.hideParticipantNames;
    final speakerNames = session.speakers.map((s) => s.name).toList();
    final activeTurns = turns.where((t) => !t.isExcluded).toList();
    final fmtDate = DateFormat.yMMMd().add_jm().format(session.createdAt);

    String raw;
    if (format == 'markdown') {
      final md = ExportService.exportSession(
        session: session,
        turns: activeTurns,
        actionItems: actionItems,
        format: ExportFormat.markdown,
      );
      final handleLine = branding.handle.trim().isNotEmpty
          ? ' · ${branding.handle.trim()}'
          : '';
      raw =
          '''---
brand: "${_escapeYaml(branding.brandName)}"
date: "${_escapeYaml(fmtDate)}"
anonymized: $anonymize
---

> **${branding.brandName}**$handleLine

$md
---
_${branding.footerNote}_
''';
    } else {
      final accent = _sanitizeHex(branding.accentHex);
      final summary = session.summary;
      final summaryHtml = summary == null
          ? '<p class="muted">No AI summary generated yet.</p>'
          : '''
<section class="card">
  <h2>Executive Overview</h2>
  <p>${_esc(summary.overview)}</p>
  ${summary.takeaways.isEmpty ? '' : '<h3>Key Takeaways</h3><ul>${summary.takeaways.map((e) => '<li>${_esc(e)}</li>').join()}</ul>'}
  ${summary.decisions.isEmpty ? '' : '<h3>Decisions</h3><ul>${summary.decisions.map((e) => '<li>${_esc(e)}</li>').join()}</ul>'}
</section>
''';
      final actionHtml = actionItems.isEmpty
          ? ''
          : '''
<section class="card">
  <h2>Action Items</h2>
  <ul>${actionItems.map((a) => '<li><strong>[${_esc(a.status.name)}]</strong> ${_esc(a.title)}${a.owner.isEmpty ? '' : ' — <em>${_esc(a.owner)}</em>'}</li>').join()}</ul>
</section>
''';
      final transcriptHtml = activeTurns
          .map(
            (t) =>
                '<div class="turn"><span class="ts">${_fmtOffset(t.startSeconds)}</span> '
                '<strong class="spk">${_esc(t.speakerName)}</strong>: '
                '${_esc(t.text)}</div>',
          )
          .join('\n');

      raw =
          '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>${_esc(session.title)} — ${_esc(branding.brandName)}</title>
<style>
  :root { --accent: $accent; }
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; max-width: 820px; margin: 0 auto; padding: 32px 20px; color: #1b1b1d; background: #faf9f6; line-height: 1.55; }
  header { border-left: 4px solid var(--accent); padding-left: 16px; margin-bottom: 24px; }
  .brand { font-size: 12px; letter-spacing: .08em; text-transform: uppercase; color: var(--accent); font-weight: 700; }
  .meta { color: #666; font-size: 13px; }
  .card { background: #fff; border: 1px solid #e7e5e0; border-radius: 12px; padding: 20px; margin-bottom: 18px; }
  .turn { padding: 6px 0; border-bottom: 1px solid #f1efe9; }
  .ts { font-family: monospace; font-size: 12px; color: #777; margin-right: 6px; }
  .spk { color: var(--accent); }
  footer { margin-top: 28px; font-size: 12px; color: #777; text-align: center; }
</style>
</head>
<body>
  <header>
    <div class="brand">${_esc(branding.brandName)}${branding.handle.isEmpty ? '' : ' · ${_esc(branding.handle)}'}</div>
    <h1>${_esc(session.title)}</h1>
    <div class="meta">$fmtDate · ${activeTurns.length} transcript turns${anonymize ? ' · Privacy-Anonymized' : ''}</div>
  </header>
  $summaryHtml
  $actionHtml
  <section class="card">
    <h2>Transcript</h2>
    $transcriptHtml
  </section>
  <footer>${_esc(branding.footerNote)}</footer>
</body>
</html>
''';
    }

    if (!anonymize) {
      return BrandedSharePreview(
        title: session.title,
        format: format,
        content: raw,
        anonymized: false,
        redactionCount: 0,
      );
    }

    final anonymized = ExportService.anonymizeText(
      raw,
      speakerNames: speakerNames,
      contactNames: extraPeopleNames,
      orgNames: extraOrgNames,
    );
    final redactions = RegExp(
      r'\[redacted-email\]|\[redacted-phone\]|Speaker \d+|Person \d+|Org \d+',
    ).allMatches(anonymized).length;

    return BrandedSharePreview(
      title: session.title,
      format: format,
      content: anonymized,
      anonymized: true,
      redactionCount: redactions,
    );
  }

  Future<ShareLinkRecord> publishShareBundle({
    required String shareDirPath,
    required String id,
    required String entityType,
    required String entityId,
    required BrandedSharePreview preview,
  }) async {
    final dir = Directory(shareDirPath);
    await dir.create(recursive: true);
    final ext = preview.format == 'markdown' ? 'md' : 'html';
    final safeSlug = _safeSlug(preview.title);
    final fileName =
        '${safeSlug.isEmpty ? entityId : safeSlug}_${id.substring(0, id.length > 8 ? 8 : id.length)}.$ext';
    final file = File(p.join(dir.path, fileName));
    await file.writeAsString(preview.content, flush: true);

    return ShareLinkRecord(
      id: id,
      entityType: entityType,
      entityId: entityId,
      title: preview.title,
      format: preview.format,
      anonymized: preview.anonymized,
      filePath: file.path,
      revoked: false,
      createdAt: DateTime.now(),
    );
  }

  Future<void> revokeShareFile(ShareLinkRecord record) async {
    if (record.filePath.isEmpty) return;
    final f = File(record.filePath);
    if (await f.exists()) {
      await f.delete();
    }
  }

  String _safeSlug(String input) {
    final cleaned = input
        .trim()
        .replaceAll(RegExp(r'[^\w\u4E00-\u9FFF\u3400-\u4DBF-]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  String _escapeYaml(String s) => s
      .replaceAll('\\', '\\\\')
      .replaceAll('"', '\\"')
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ');

  String _sanitizeHex(String hex) =>
      RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(hex.trim())
      ? hex.trim()
      : '#D97706';

  String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  String _fmtOffset(int sec) {
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void dispose() => _client.close();
}
