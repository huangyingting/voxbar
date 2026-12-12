import 'dart:convert';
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

class ExportDispatchResult {
  const ExportDispatchResult({
    required this.status, // succeeded | failed | blocked
    required this.outputLocation,
    required this.detail,
  });

  final String status;
  final String outputLocation;
  final String detail;
}

/// Renders branded share previews & local revocable HTML/Markdown bundles,
/// and dispatches session exports to configured [ExportDestination]s
/// (localFolder, obsidianVault, webhook, notionWebhook) while strictly
/// enforcing TalkBar's Private AI Mode firewall.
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

  Future<ExportDispatchResult> dispatchExport({
    required ExportDestination destination,
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required List<ActionItem> actionItems,
    required String format,
    required bool anonymize,
    required bool privateAiMode,
    required ShareBranding branding,
    List<String> extraPeopleNames = const [],
    List<String> extraOrgNames = const [],
  }) async {
    final isRemote =
        destination.kind == ExportDestinationKind.webhook ||
        destination.kind == ExportDestinationKind.notionWebhook;
    if (isRemote) {
      final parsed = Uri.tryParse(destination.targetPathOrUrl.trim());
      if (parsed == null ||
          (parsed.scheme != 'http' && parsed.scheme != 'https') ||
          parsed.host.isEmpty) {
        return ExportDispatchResult(
          status: 'failed',
          outputLocation: destination.targetPathOrUrl,
          detail: 'Invalid webhook URL (must be http:// or https://).',
        );
      }
      if (privateAiMode && !_isLoopbackHost(parsed.host)) {
        return ExportDispatchResult(
          status: 'blocked',
          outputLocation: destination.targetPathOrUrl,
          detail: 'Blocked by Private AI Mode firewall: remote export destinations are disabled while Private AI Mode is active.',
        );
      }
    }

    final exportFormat = ExportFormat.values.firstWhere(
      (f) => f.name == format || ExportService.extensionFor(f) == format,
      orElse: () => ExportFormat.markdown,
    );

    final String content;
    if (format == 'html') {
      content = renderSessionShare(
        session: session,
        turns: turns,
        actionItems: actionItems,
        branding: branding,
        format: 'html',
        anonymizeOverride: anonymize,
        extraPeopleNames: extraPeopleNames,
        extraOrgNames: extraOrgNames,
      ).content;
    } else {
      content = ExportService.exportSession(
        session: session,
        turns: turns,
        actionItems: actionItems,
        format: exportFormat,
        anonymize: anonymize,
        extraPeopleNames: extraPeopleNames,
        extraOrgNames: extraOrgNames,
      );
    }

    if (destination.kind == ExportDestinationKind.localFolder ||
        destination.kind == ExportDestinationKind.obsidianVault) {
      try {
        final targetDir = Directory(destination.targetPathOrUrl);
        await targetDir.create(recursive: true);
        final ext = destination.kind == ExportDestinationKind.obsidianVault
            ? 'md'
            : ExportService.extensionFor(exportFormat);
        final slug = _safeSlug(session.title);
        final ts = DateFormat('yyyyMMdd-HHmmss').format(DateTime.now());
        final outFile = File(
          p.join(
            targetDir.path,
            '${slug.isEmpty ? session.id : slug}_$ts.$ext',
          ),
        );
        final payload = destination.kind == ExportDestinationKind.obsidianVault
            ? _wrapObsidianFrontmatter(session, content)
            : content;
        await outFile.writeAsString(payload, flush: true);
        return ExportDispatchResult(
          status: 'succeeded',
          outputLocation: outFile.path,
          detail: 'Saved ${payload.length} bytes to ${outFile.path}',
        );
      } catch (e) {
        return ExportDispatchResult(
          status: 'failed',
          outputLocation: destination.targetPathOrUrl,
          detail: 'Local write failed: $e',
        );
      }
    }

    // Remote webhook or Notion webhook
    try {
      final uri = Uri.parse(destination.targetPathOrUrl);
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (destination.authHeader.trim().isNotEmpty)
          'Authorization': destination.authHeader.trim(),
      };
      final body = jsonEncode({
        'source': 'voxbar',
        'destinationKind': destination.kind.name,
        'sessionId': session.id,
        'title': session.title,
        'format': format,
        'anonymized': anonymize,
        'createdAt': session.createdAt.toIso8601String(),
        'content': content,
      });
      final resp = await _client
          .post(uri, headers: headers, body: body)
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return ExportDispatchResult(
          status: 'succeeded',
          outputLocation: destination.targetPathOrUrl,
          detail: 'HTTP ${resp.statusCode} delivered (${body.length} bytes)',
        );
      }
      return ExportDispatchResult(
        status: 'failed',
        outputLocation: destination.targetPathOrUrl,
        detail: 'HTTP ${resp.statusCode}: ${resp.body}',
      );
    } catch (e) {
      return ExportDispatchResult(
        status: 'failed',
        outputLocation: destination.targetPathOrUrl,
        detail: 'Webhook request failed: $e',
      );
    }
  }

  String _wrapObsidianFrontmatter(SessionRecord session, String markdown) {
    final tags = session.topics
        .map((t) => _safeSlug(t))
        .where((t) => t.isNotEmpty)
        .toList();
    return '''---
voxbar_id: "${_escapeYaml(session.id)}"
title: "${_escapeYaml(session.title)}"
date: "${session.createdAt.toIso8601String()}"
tags: [${tags.map((t) => '"${_escapeYaml(t)}"').join(', ')}]
---

$markdown
''';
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

  bool _isLoopbackHost(String host) {
    final h = host.toLowerCase();
    return h == '127.0.0.1' || h == 'localhost' || h == '::1';
  }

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
