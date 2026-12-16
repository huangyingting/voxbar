import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:http/http.dart' as http;

import 'package:intl/intl.dart';

import '../data/app_catalogs.dart';
import '../l10n/ui_text.dart';
import '../models/domain_models.dart';
import 'ai_capabilities.dart';
import 'local_insights.dart';
import 'op_trace.dart';

/// Cooperative cancellation token for streaming AI generations.
class AiStreamCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() {
    _cancelled = true;
  }
}

/// "Catch me up": what was said in the last few minutes of a recording.
class LiveCatchUpResult {
  const LiveCatchUpResult({
    required this.summary,
    required this.bullets,
    required this.forYou,
    required this.minutes,
    required this.providerName,
    required this.generatedAt,
  });

  final String summary;
  final List<String> bullets;

  /// A question or request that waits on the user, or empty.
  final String forYou;

  /// How many minutes of conversation the recap covers.
  final int minutes;
  final String providerName;
  final DateTime generatedAt;
}

/// A Cloud AI request the cloud model did not answer.
class CloudAiException implements Exception {
  const CloudAiException(this.providerName, {this.code = '', this.ref});

  final String providerName;

  /// VoxBar Cloud's reason (`upgrade_required`, `quota_exceeded`, …), or
  /// empty.
  final String code;

  /// The failed request's ID, which VoxBar Cloud's log has too.
  final String? ref;

  /// What to tell the user; a failure on VoxBar Cloud's side quotes the
  /// request, for support.
  String get userMessage {
    final text = _reason;
    final r = ref;
    final ours = !const {
      'quota_exceeded',
      'upgrade_required',
      'app_update_required',
      'signed_out',
      'unauthorized',
      'network',
      'rate_limited',
      '',
    }.contains(code);
    return ours && r != null && r.isNotEmpty
        ? '$text ${txf('(ref {0})', [r.substring(0, min(8, r.length))])}'
        : text;
  }

  String get _reason => switch (code) {
    'quota_exceeded' => tx(
      "You've used this month's AI allowance. Upgrade to Pro for more.",
    ),
    'upgrade_required' => tx('This feature is part of VoxBar Pro.'),
    'app_update_required' => tx('Update VoxBar to keep using VoxBar Cloud.'),
    'signed_out' || 'unauthorized' => tx('Sign in to VoxBar Cloud again.'),
    'network' => tx('VoxBar Cloud is not reachable. Check your connection.'),
    'rate_limited' => tx('Too many requests. Try again in a minute.'),
    '' => txf("{0} didn't answer. Check its API key and model in Settings.", [
      providerName,
    ]),
    _ => tx('The AI service is not responding. Try again.'),
  };

  @override
  String toString() => '$providerName did not answer';
}

/// Whether [text] is mostly Chinese: more Chinese characters than English
/// words (Japanese, with its kana, isn't); [uiChinese] decides when there
/// is no text, or as much of each.
bool mostlyChinese(String text, {required bool uiChinese}) {
  final han = RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF]').allMatches(text).length;
  final kana = RegExp(r'[\u3040-\u30FF]').allMatches(text).length;
  final words = RegExp(r'[A-Za-z]{2,}').allMatches(text).length;
  if (han == 0 && words == 0) return uiChinese;
  if (kana * 5 > han) return false;
  if (han == words) return uiChinese;
  return han > words;
}

/// The signed-in VoxBar Cloud account the router calls with.
abstract interface class CloudSession {
  /// A valid access token, or `null` when signed out or offline.
  Future<String?> accessToken();

  /// VoxBar Cloud refused a request ([code] as in the API's errors).
  void onCloudError(int status, String code);
}

class PrivateAiBlockedException implements Exception {
  const PrivateAiBlockedException(this.providerName);

  final String providerName;

  @override
  String toString() =>
      'Private AI Mode blocked "$providerName". Turn Private AI Mode off in Settings to use AI.';
}

class GroundedAnswer {
  const GroundedAnswer({
    required this.content,
    required this.citations,
    required this.modelLabel,
    required this.usedRemoteEndpoint,
    this.actionProposals = const [],
    this.aiError,
  });

  final String content;
  final List<Citation> citations;
  final String modelLabel;
  final bool usedRemoteEndpoint;
  final List<ChatActionProposal> actionProposals;

  /// Why no model answered when one was asked (the passages were listed
  /// instead).
  final CloudAiException? aiError;
}

class ProviderProbeResult {
  const ProviderProbeResult({
    required this.reachable,
    required this.message,
    this.latencyMs,
  });

  final bool reachable;
  final String message;
  final int? latencyMs;
}

class AiSummaryResult {
  const AiSummaryResult({
    required this.summary,
    required this.extractedItems,
    required this.usedRemoteEndpoint,
    this.aiError,
  });

  final SessionSummary summary;
  final List<ActionItem> extractedItems;
  final bool usedRemoteEndpoint;

  /// Why the AI model did not write these notes (the on-device engine did),
  /// when it was asked: a [CloudAiException].
  final CloudAiException? aiError;
}

class KnowledgeScanCandidate {
  const KnowledgeScanCandidate({
    required this.entityType,
    required this.category,
    required this.title,
    required this.detail,
    required this.rationale,
    required this.sourceTitle,
    required this.sourceSessionId,
    required this.sourceQuote,
    required this.dedupeKey,
  });

  final SuggestionEntityType entityType;
  final KnowledgeCategory category;
  final String title;
  final String detail;
  final String rationale;
  final String sourceTitle;
  final String? sourceSessionId;
  final String sourceQuote;
  final String dedupeKey;
}

/// Central AI router: sends AI work to VoxBar Cloud or the user's own
/// provider (bring your own key), enforces Private AI Mode, and falls back
/// to the on-device extractive engine when no model answers.
class AiRouterService {
  AiRouterService({
    http.Client? httpClient,
    this.streamIdleTimeout = const Duration(seconds: 120),
  }) : _http = httpClient ?? http.Client();

  final http.Client _http;

  /// A streamed answer with no data for this long ends.
  final Duration streamIdleTimeout;

  /// The VoxBar Cloud account, once signed in.
  CloudSession? cloud;

  static const int _maxPromptChars = 24000;

  static String _truncatePromptContext(
    String text, {
    int maxChars = _maxPromptChars,
  }) {
    if (text.length <= maxChars) return text;
    final headLen = (maxChars * 0.7).floor();
    final tailLen = maxChars - headLen - 48;
    return '${text.substring(0, headLen)}\n\n[... truncated ${text.length - maxChars} chars ...]\n\n${text.substring(text.length - tailLen)}';
  }

  void dispose() {
    _http.close();
  }

  Future<ProviderProbeResult> probeProvider(AiProviderProfile provider) async {
    final sw = Stopwatch()..start();
    final ok = await probeEndpoint(provider);
    sw.stop();
    if (ok) {
      return ProviderProbeResult(
        reachable: true,
        latencyMs: sw.elapsedMilliseconds,
        message:
            'Reachable (${sw.elapsedMilliseconds} ms) at ${provider.baseUrl}',
      );
    }
    return ProviderProbeResult(
      reachable: false,
      latencyMs: sw.elapsedMilliseconds,
      message: 'Unreachable at ${provider.baseUrl} — check server or API key',
    );
  }

  /// The provider routed for [operation]: VoxBar Cloud unless the user
  /// chose their own. Under Private AI Mode the request is not sent (the
  /// on-device engine answers instead).
  AiProviderProfile resolveProvider({
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    AiOperation operation = AiOperation.summary,
    String? overrideProviderId,
    bool sessionPrivateOnly = false,
  }) {
    final targetId =
        overrideProviderId ??
        settings.operationProviderMap[operation.name] ??
        AppCatalogs.voxbarCloudProviderId;
    return providers.where((p) => p.id == targetId).firstOrNull ??
        providers
            .where((p) => p.type == AiProviderType.voxbarCloud)
            .firstOrNull ??
        AppCatalogs.voxbarCloudProvider;
  }

  /// Resolves an Azure OpenAI chat completions URI from a resource base URL
  /// (`https://<resource>.openai.azure.com`) and deployment name ([modelId]),
  /// or returns the base URL unchanged if the caller already pasted a full
  /// `/chat/completions` URL.
  static Uri resolveAzureOpenAiChatUri(
    String baseUrl,
    String deploymentName, {
    String apiVersion = '2024-10-21',
  }) {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.contains('/chat/completions')) {
      return Uri.parse(trimmed);
    }
    final deployment = Uri.encodeComponent(deploymentName.trim());
    return Uri.parse(
      '$trimmed/openai/deployments/$deployment/chat/completions?api-version=$apiVersion',
    );
  }

  /// Checks whether [provider]'s server answers.
  Future<bool> probeEndpoint(AiProviderProfile provider) async {
    try {
      final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = switch (provider.type) {
        AiProviderType.voxbarCloud => Uri.parse('$base/healthz'),
        AiProviderType.openAiCompatible => Uri.parse('$base/models'),
        AiProviderType.anthropic => Uri.parse('$base/v1/models'),
        AiProviderType.azureOpenAi => Uri.parse(
          '$base/openai/models?api-version=2024-10-21',
        ),
      };
      final headers = <String, String>{};
      if (provider.apiKey.isNotEmpty) {
        if (provider.type == AiProviderType.anthropic) {
          headers['x-api-key'] = provider.apiKey;
          headers['anthropic-version'] = '2023-06-01';
        } else if (provider.type == AiProviderType.azureOpenAi) {
          headers['api-key'] = provider.apiKey;
        } else {
          headers['Authorization'] = 'Bearer ${provider.apiKey}';
        }
      }
      final resp = await _http
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 2));
      return resp.statusCode >= 200 && resp.statusCode < 500;
    } catch (_) {
      return false;
    }
  }

  Future<http.Response?> _postWithRetry(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
    int maxAttempts = 2,
  }) async {
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final resp = await _http
            .post(uri, headers: headers, body: body)
            .timeout(timeout);
        if (resp.statusCode == 429 ||
            (resp.statusCode >= 500 && resp.statusCode < 600)) {
          if (attempt < maxAttempts) {
            await Future<void>.delayed(Duration(milliseconds: 350 * attempt));
            continue;
          }
        }
        return resp;
      } catch (_) {
        if (attempt >= maxAttempts) return null;
        await Future<void>.delayed(Duration(milliseconds: 350 * attempt));
      }
    }
    return null;
  }

  Future<String?> _tryChatCompletion({
    required AiProviderProfile provider,
    required String systemPrompt,
    required String userPrompt,
    required bool privateMode,
    List<String> trustedLocalHosts = const [],
    String feature = 'summary',
    int maxTokens = 1024,
    int maxUserChars = _maxPromptChars,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final isTrusted = provider.isTrustedWithHosts(trustedLocalHosts);
    // Private AI Mode: nothing leaves the device; callers fall back to the
    // on-device engine.
    if (privateMode && !isTrusted) return null;

    final safeSystem = _truncatePromptContext(systemPrompt, maxChars: 6000);
    final safeUser = _truncatePromptContext(userPrompt, maxChars: maxUserChars);
    if (provider.type == AiProviderType.voxbarCloud) {
      return _voxbarCloudChat(
        provider,
        feature: feature,
        system: safeSystem,
        user: safeUser,
        maxTokens: maxTokens,
        timeout: timeout,
      );
    }

    final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
    try {
      if (provider.type == AiProviderType.anthropic) {
        if (provider.apiKey.isEmpty) return null;
        final resp = await _postWithRetry(
          Uri.parse('$base/v1/messages'),
          headers: {
            'Content-Type': 'application/json',
            'x-api-key': provider.apiKey,
            'anthropic-version': '2023-06-01',
          },
          body: jsonEncode({
            'model': provider.modelId,
            // Current Claude models think first, and thinking counts
            // against max_tokens: leave room for the answer.
            'max_tokens': max(maxTokens, 16000),
            'system': safeSystem,
            'messages': [
              {'role': 'user', 'content': safeUser},
            ],
          }),
          timeout: timeout,
        );
        if (resp != null && resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final blocks = (data['content'] as List?) ?? const [];
          final text = blocks
              .whereType<Map<String, dynamic>>()
              .where((b) => b['type'] == 'text')
              .map((b) => b['text'] as String? ?? '')
              .join('\n')
              .trim();
          if (text.isNotEmpty) return text;
        }
        return null;
      }

      if (provider.type == AiProviderType.azureOpenAi) {
        if (!isTrusted && provider.apiKey.isEmpty) return null;
        final uri = resolveAzureOpenAiChatUri(base, provider.modelId);
        final headers = <String, String>{'Content-Type': 'application/json'};
        if (provider.apiKey.isNotEmpty) {
          headers['api-key'] = provider.apiKey;
        }
        final resp = await _postWithRetry(
          uri,
          headers: headers,
          body: jsonEncode({
            // No temperature: current models (GPT-5 and later, reasoning
            // models) only take their default.
            'messages': [
              {'role': 'system', 'content': safeSystem},
              {'role': 'user', 'content': safeUser},
            ],
          }),
          timeout: timeout,
        );
        if (resp != null && resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final choices = (data['choices'] as List?) ?? const [];
          if (choices.isNotEmpty) {
            final first = choices.first as Map<String, dynamic>;
            final msg = first['message'] as Map<String, dynamic>?;
            final text = msg?['content'] as String?;
            if (text != null && text.trim().isNotEmpty) return text.trim();
          }
        }
        return null;
      }

      // OpenAI-compatible (cloud BYOK or a trusted on-prem server).
      if (!isTrusted && provider.apiKey.isEmpty) return null;
      final endpoint = base.endsWith('/v1')
          ? '$base/chat/completions'
          : '$base/v1/chat/completions';
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (provider.apiKey.isNotEmpty) {
        headers['Authorization'] = 'Bearer ${provider.apiKey}';
      }
      final resp = await _postWithRetry(
        Uri.parse(endpoint),
        headers: headers,
        body: jsonEncode({
          'model': provider.modelId,
          'messages': [
            {'role': 'system', 'content': safeSystem},
            {'role': 'user', 'content': safeUser},
          ],
        }),
        timeout: timeout,
      );
      if (resp != null && resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final choices = (data['choices'] as List?) ?? const [];
        if (choices.isNotEmpty) {
          final msg =
              (choices.first as Map<String, dynamic>)['message']
                  as Map<String, dynamic>?;
          final text = msg?['content'] as String?;
          if (text != null && text.trim().isNotEmpty) return text.trim();
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Writes AI meeting notes: an overview, the template's sections,
  /// decisions, action items and open questions, from the transcript and
  /// the notes the user typed. Falls back to the on-device extractive engine
  /// when no model answers (or under Private AI Mode).
  Future<AiSummaryResult> summarizeSession({
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required SessionTemplate template,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String customPromptGuidance = '',

    /// Outputs the notes may suggest producing next.
    List<OutputRefJson> outputs = const [],

    /// Existing subjects (customers, courses, projects…) the meeting may
    /// belong to.
    List<SubjectRefJson> subjects = const [],
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      sessionPrivateOnly: session.privateAiOnly,
    );

    // Filter out any turns excluded from AI.
    final excludedSpeakerIds = session.speakers
        .where((s) => s.isExcluded)
        .map((s) => s.id)
        .toSet();
    final includedTurns = turns
        .where(
          (t) => !t.isExcluded && !excludedSpeakerIds.contains(t.speakerId),
        )
        .toList();

    final transcriptText = [
      for (final t in includedTurns) '${t.speakerName}: ${t.text}',
    ].join('\n');

    final uiChinese = settings.uiLocale.toLowerCase().startsWith('zh');
    final contentChinese = mostlyChinese(
      [for (final t in includedTurns) t.text].join('\n'),
      uiChinese: uiChinese,
    );
    final effectiveLang =
        session.summaryLanguage.isNotEmpty && session.summaryLanguage != 'auto'
        ? session.summaryLanguage
        : (contentChinese
              ? (settings.uiLocale == 'zh-TW' ? 'zh-TW' : 'zh-CN')
              : 'auto');
    final useChinese =
        effectiveLang.toLowerCase().startsWith('zh') ||
        effectiveLang.contains('中文');
    final isTraditionalZh =
        effectiveLang == 'zh-TW' || effectiveLang.contains('繁體');

    final now = DateTime.now();
    final hasNotes = session.liveNotes.trim().isNotEmpty;
    final offered = {for (final o in outputs) o.id};
    if (transcriptText.isNotEmpty || hasNotes) {
      final sections = [
        for (final s in template.sections)
          if (!_isBuiltInNotesPart(s)) s,
      ];
      final request = NotesRequest(
        title: session.title,
        date: DateFormat('yyyy-MM-dd').format(session.createdAt),
        language: effectiveLang,
        length:
            session.summaryLength == 'balanced' ||
                session.summaryLength == 'concise' ||
                session.summaryLength == 'detailed'
            ? session.summaryLength
            : 'balanced',
        // A pinned format: the same sections every time; otherwise they
        // follow the topics.
        format: template.sections.isEmpty
            ? null
            : FormatSpec(
                name: template.name,
                sections: sections.isEmpty ? const ['Key points'] : sections,
                guidance: customPromptGuidance,
              ),
        userNotes: session.liveNotes,
        prepNotes: session.prepNotes,
        transcript: [
          for (final t in includedTurns)
            TranscriptLine(
              seconds: t.startSeconds,
              speaker: t.speakerName,
              text: t.text,
            ),
        ],
        outputs: outputs,
        subjects: subjects,
      );
      final notes = await _writeNotes(
        provider: provider,
        settings: settings,
        privateOnly: session.privateAiOnly,
        request: request,
      );
      if (notes != null) {
        return AiSummaryResult(
          summary: SessionSummary(
            overview: notes.overview,
            sections: [
              for (final s in notes.sections)
                SummarySection(title: s.title, bullets: s.bullets),
            ],
            keyFacts: [
              for (final f in notes.keyFacts)
                KeyFact(text: f.text, seconds: f.seconds),
            ],
            decisions: notes.decisions,
            openQuestions: notes.openQuestions,
            topics: notes.topics.isNotEmpty
                ? notes.topics
                : _extractTopicsLocally(session, includedTurns),
            suggestedOutputs: [
              for (final o in notes.suggestedOutputs)
                SuggestedOutput(skillId: o.id, reason: o.reason),
            ],
            subject: notes.subject == null
                ? null
                : SubjectRef(
                    name: notes.subject!.name,
                    kind: notes.subject!.kind,
                  ),
            templateName: template.name,
            summaryLength: session.summaryLength,
            summaryLanguage: session.summaryLanguage,
            generatedBy: provider.type == AiProviderType.voxbarCloud
                ? provider.name
                : '${provider.name} · ${provider.modelId}',
            updatedAt: now,
          ),
          extractedItems: _itemsFromNotes(notes, session, now),
          usedRemoteEndpoint: !provider.isTrustedLocal,
        );
      }
    }

    final aiAsked =
        (transcriptText.isNotEmpty || hasNotes) &&
        !((settings.privateAiMode || session.privateAiOnly) &&
            !provider.isTrustedWithHosts(settings.trustedLocalHosts));
    final extractedItems = _extractActionItemsLocally(
      session,
      includedTurns,
      now,
    );
    final topics = _extractTopicsLocally(session, includedTurns);
    final decisions = extractedItems
        .where((e) => e.kind == ActionItemKind.decision)
        .map((e) => e.title)
        .toList();
    final maxBullets = switch (session.summaryLength) {
      'concise' => 3,
      'detailed' => 8,
      _ => 5,
    };

    // Built-in offline extractive fallback (runs 100% locally with zero network).
    final allTakeaways = _extractTakeawaysLocally(session, includedTurns);
    final takeaways = allTakeaways.take(maxBullets).toList();
    // The people heard in the transcript, not everyone ever listed.
    final heard = {
      for (final t in includedTurns) ...[t.speakerId, t.speakerName],
    };
    final activeSpeakers = session.speakers
        .where(
          (s) =>
              !s.isExcluded && (heard.contains(s.id) || heard.contains(s.name)),
        )
        .map((s) => s.name)
        .join(useChinese ? '、' : ', ');
    final langPrefix =
        session.summaryLanguage.isNotEmpty && session.summaryLanguage != 'auto'
        ? '[${session.summaryLanguage}] '
        : '';
    String overview;
    if (useChinese) {
      final speakerLabel = activeSpeakers.isEmpty
          ? (isTraditionalZh ? '與會者' : '与会者')
          : activeSpeakers;
      final topicText = topics.isEmpty
          ? (isTraditionalZh ? '核心議題' : '核心议题')
          : topics.take(4).join('、');
      if (includedTurns.isEmpty) {
        overview = isTraditionalZh
            ? '$langPrefix「${session.title}」已建立紀錄，尚無可供 AI 摘要的轉寫內容。開始錄音或補充筆記後即可產生完整摘要。'
            : '$langPrefix「${session.title}」已创建记录，暂无可供 AI 摘要的转写内容。开始录音或补充笔记后即可生成完整摘要。';
      } else if (session.summaryLength == 'concise') {
        overview =
            '$langPrefix${session.title}：${takeaways.isNotEmpty ? takeaways.first : (isTraditionalZh ? "共擷取 ${includedTurns.length} 段對話，涵蓋 $topicText。" : "共记录 ${includedTurns.length} 段对话，涵盖 $topicText。")}';
      } else if (session.summaryLength == 'detailed') {
        final extra = takeaways.length > 1
            ? (isTraditionalZh ? ' 此外：${takeaways[1]}' : ' 此外：${takeaways[1]}')
            : '';
        overview = isTraditionalZh
            ? '$langPrefix詳細摘要（${template.name}）：共整理來自 $speakerLabel 的 ${includedTurns.length} 段對話，涵蓋 ${topics.take(6).join("、")}。${takeaways.isNotEmpty ? takeaways.first : ""}$extra'
            : '$langPrefix详细摘要（${template.name}）：共整理来自 $speakerLabel 的 ${includedTurns.length} 段对话，涵盖 ${topics.take(6).join("、")}。${takeaways.isNotEmpty ? takeaways.first : ""}$extra';
      } else {
        overview = isTraditionalZh
            ? '$langPrefix共記錄來自 $speakerLabel 的 ${includedTurns.length} 段對話，核心主題包含 $topicText。${takeaways.isNotEmpty ? takeaways.first : ""}'
            : '$langPrefix共记录来自 $speakerLabel 的 ${includedTurns.length} 段对话，核心主题包含 $topicText。${takeaways.isNotEmpty ? takeaways.first : ""}';
      }
    } else {
      if (includedTurns.isEmpty) {
        overview =
            '${langPrefix}Session "${session.title}" recorded notes with no AI-included transcript turns yet. Add notes or capture audio to generate a fuller synthesis.';
      } else if (session.summaryLength == 'concise') {
        overview =
            '$langPrefix${session.title}: ${takeaways.isNotEmpty ? takeaways.first : "Captured ${includedTurns.length} turns covering ${topics.take(3).join(", ")}."}';
      } else if (session.summaryLength == 'detailed') {
        final extra = takeaways.length > 1
            ? ' Additionally: ${takeaways[1]}'
            : '';
        overview =
            '${langPrefix}Detailed synthesis (${template.name}) across ${includedTurns.length} included transcript turns from ${activeSpeakers.isEmpty ? "participants" : activeSpeakers} covering ${topics.take(6).join(", ")}. ${takeaways.isNotEmpty ? takeaways.first : ""}$extra';
      } else {
        overview =
            '${langPrefix}Captured ${includedTurns.length} transcript turns across ${activeSpeakers.isEmpty ? "participants" : activeSpeakers} covering ${topics.take(4).join(", ")}. ${takeaways.isNotEmpty ? takeaways.first : ""}';
      }
    }

    return AiSummaryResult(
      summary: SessionSummary(
        overview: overview.trim(),
        takeaways: takeaways,
        decisions: decisions,
        topics: topics,
        keyFacts: LocalInsights.keyFacts(includedTurns),
        suggestedOutputs: [
          for (final id in LocalInsights.suggestOutputs(
            title: session.title,
            text: '$transcriptText\n${session.liveNotes}',
            durationSeconds: session.durationSeconds,
            offered: offered,
          ))
            SuggestedOutput(skillId: id),
        ],
        subject: switch (LocalInsights.subjectIn(
          title: session.title,
          text: transcriptText,
          subjects: subjects,
        )) {
          final s? => SubjectRef(name: s.name, kind: s.kind),
          null => null,
        },
        templateName: template.name,
        summaryLength: session.summaryLength,
        summaryLanguage: session.summaryLanguage,
        generatedBy: useChinese
            ? '${provider.name} · 本地离线引擎'
            : '${provider.name} · On-Device Engine',
        updatedAt: now,
      ),
      extractedItems: extractedItems,
      usedRemoteEndpoint: false,
      aiError: aiAsked
          ? CloudAiException(
              provider.name,
              code: provider.type == AiProviderType.voxbarCloud
                  ? _lastCloudError
                  : '',
              ref: provider.type == AiProviderType.voxbarCloud
                  ? _lastCloudRef
                  : null,
            )
          : null,
    );
  }

  /// Template sections with a dedicated place in the notes (the overview,
  /// decisions, action items, open questions) rather than a section.
  static bool _isBuiltInNotesPart(String section) {
    final s = section.toLowerCase();
    return s == 'overview' ||
        s == 'summary' ||
        s.contains('decision') ||
        s.contains('action item') ||
        s.contains('next step') ||
        s.contains('follow-up') ||
        s.contains('follow up') ||
        s.contains('open question');
  }

  /// Meeting notes from VoxBar Cloud (the server builds the prompt) or
  /// from the user's own model (the same prompt, built here); null when no
  /// model answered.
  Future<NotesResult?> _writeNotes({
    required AiProviderProfile provider,
    required WorkspaceSettings settings,
    required bool privateOnly,
    required NotesRequest request,
  }) async {
    final offered = {for (final o in request.outputs) o.id};
    if (provider.type == AiProviderType.voxbarCloud) {
      if (privateOnly || settings.privateAiMode) return null;
      final result = await _cloudRun(
        provider,
        AiCapabilities.capNotes,
        request.toJson(),
      );
      return result == null
          ? null
          : NotesResult.read(
              result,
              offered: offered,
              subjects: request.subjects,
            );
    }
    final privateMode = settings.privateAiMode || privateOnly;
    var evidence = AiCapabilities.singlePassEvidence(request);
    if (evidence == null) {
      // A long meeting: condense each part, then write the notes from the
      // condensed parts so nothing in the middle is cut off.
      final parts = AiCapabilities.transcriptParts(request);
      final condensed = <String>[];
      for (var i = 0; i < parts.length; i++) {
        final prompt = AiCapabilities.condensePrompt(
          request.title,
          i + 1,
          parts.length,
          parts[i],
        );
        final reply = await _tryChatCompletion(
          provider: provider,
          privateMode: privateMode,
          trustedLocalHosts: settings.trustedLocalHosts,
          systemPrompt: prompt.system,
          userPrompt: prompt.user,
          maxTokens: 4000,
          maxUserChars: AiCapabilities.notesPartChars + 20000,
          timeout: const Duration(seconds: 180),
        );
        if (reply == null || reply.trim().isEmpty) return null;
        condensed.add(reply);
      }
      evidence = AiCapabilities.condensedEvidence(condensed);
    }
    final prompt = AiCapabilities.notesPrompt(request, evidence);
    String? lastReply;
    final obj = await _askJson(
      provider: provider,
      settings: settings,
      privateMode: privateMode,
      system: prompt.system,
      user: prompt.user,
      maxTokens: 8000,
      onReply: (r) => lastReply = r,
    );
    if (obj != null) {
      return NotesResult.read(
        obj,
        offered: offered,
        subjects: request.subjects,
      );
    }
    // A model that can't do JSON (a small local one): its prose still
    // becomes notes, the paragraphs an overview and the bullets points.
    final reply = lastReply;
    if (reply == null || reply.trim().isEmpty) return null;
    final lines = reply
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final bullet = RegExp(r'^([-•*]|\d+[.)])\s+');
    final points = [
      for (final l in lines)
        if (bullet.hasMatch(l)) l.replaceFirst(bullet, ''),
    ];
    return NotesResult(
      overview: lines
          .where((l) => !bullet.hasMatch(l) && !l.startsWith('#'))
          .join(' '),
      sections: points.isEmpty
          ? const []
          : [SectionJson(title: '', bullets: points)],
      keyFacts: const [],
      decisions: const [],
      actionItems: const [],
      openQuestions: const [],
      topics: const [],
      suggestedOutputs: const [],
    );
  }

  /// Asks the user's own model for one JSON object, once more when the reply
  /// isn't JSON.
  Future<Map<String, dynamic>?> _askJson({
    required AiProviderProfile provider,
    required WorkspaceSettings settings,
    required bool privateMode,
    required String system,
    required String user,
    String feature = 'summary',
    int maxTokens = 4000,
    void Function(String reply)? onReply,
  }) async {
    var prompt = user;
    for (var attempt = 0; attempt < 2; attempt++) {
      final reply = await _tryChatCompletion(
        provider: provider,
        privateMode: privateMode,
        trustedLocalHosts: settings.trustedLocalHosts,
        systemPrompt: system,
        userPrompt: prompt,
        feature: feature,
        maxTokens: maxTokens,
        maxUserChars: 260000,
        timeout: const Duration(seconds: 180),
      );
      if (reply == null) return null;
      onReply?.call(reply);
      final obj = AiCapabilities.extractJson(reply);
      if (obj != null) return obj;
      prompt =
          '$user\n\nYour previous reply was not a valid JSON object. Reply with the JSON object only.';
    }
    return null;
  }

  /// Runs a capability on VoxBar Cloud (`POST /v1/ai/run`); the result, or
  /// null with [_lastCloudError] saying why.
  Future<Map<String, dynamic>?> _cloudRun(
    AiProviderProfile provider,
    String capability,
    Map<String, dynamic> input, {
    Duration timeout = const Duration(seconds: 300),
  }) => OpTrace.run('cloud-ai', 'run $capability', (span) async {
    _lastCloudError = '';
    _lastCloudRef = null;
    final token = await cloud?.accessToken();
    if (token == null) {
      _cloudFailed(span, 'signed_out');
      return null;
    }
    final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final resp = await _postWithRetry(
      Uri.parse('$base/v1/ai/run'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
        ...span.cloudHeaders(),
      },
      body: jsonEncode({'capability': capability, 'input': input}),
      timeout: timeout,
    );
    if (resp == null) {
      _cloudFailed(span, 'network');
      return null;
    }
    span.attrs['status'] = resp.statusCode;
    if (resp.statusCode != 200) {
      _cloudFailed(span, _cloudErrorCode(resp.body));
      cloud?.onCloudError(resp.statusCode, _lastCloudError);
      return null;
    }
    try {
      final data = jsonDecode(utf8.decode(resp.bodyBytes));
      final result = data is Map ? data['result'] : null;
      if (result is! Map<String, dynamic>) _cloudFailed(span, 'bad_reply');
      return result is Map<String, dynamic> ? result : null;
    } catch (_) {
      _cloudFailed(span, 'bad_reply');
      return null;
    }
  });

  /// Records a VoxBar Cloud failure: its code for [CloudAiException], and
  /// the request to quote.
  void _cloudFailed(OpSpan span, String code) {
    _lastCloudError = code;
    _lastCloudRef = span.requestId;
    span.fail(code.isEmpty ? 'error' : code);
  }

  /// The notes' decisions, action items and open questions as the session's
  /// items.
  static List<ActionItem> _itemsFromNotes(
    NotesResult notes,
    SessionRecord session,
    DateTime now,
  ) {
    var n = 0;
    ActionItem item(
      ActionItemKind kind,
      String title, {
      String owner = '',
      DateTime? due,
    }) => ActionItem(
      id: 'ai_${session.id}_${now.millisecondsSinceEpoch}_${n++}',
      sessionId: session.id,
      projectId: session.projectId,
      kind: kind,
      title: title,
      owner: owner,
      dueDate: due,
      status: kind == ActionItemKind.decision
          ? ActionItemStatus.done
          : ActionItemStatus.open,
      fromSummary: true,
      createdAt: now,
    );
    return [
      for (final a in notes.actionItems)
        item(
          ActionItemKind.task,
          a.title,
          owner: a.owner,
          due: a.due.isEmpty ? null : DateTime.tryParse(a.due),
        ),
      for (final d in notes.decisions) item(ActionItemKind.decision, d),
      for (final q in notes.openQuestions) item(ActionItemKind.question, q),
    ];
  }

  /// Deterministically extracts top domain keywords/facets from a session's
  /// title, notes, and included transcript turns.
  List<(String, double)> extractKeywordsLocally(
    SessionRecord session,
    List<TranscriptTurn> turns, {
    int maxKeywords = 8,
  }) {
    const stopwords = <String>{
      'about',
      'after',
      'again',
      'agreed',
      'also',
      'always',
      'because',
      'before',
      'being',
      'between',
      'could',
      'decided',
      'doing',
      'during',
      'every',
      'first',
      'from',
      'going',
      'great',
      'have',
      'here',
      'into',
      'just',
      'like',
      'make',
      'maybe',
      'more',
      'most',
      'need',
      'next',
      'only',
      'other',
      'over',
      'really',
      'right',
      'said',
      'same',
      'should',
      'some',
      'still',
      'such',
      'sure',
      'take',
      'than',
      'that',
      'their',
      'them',
      'then',
      'there',
      'these',
      'they',
      'thing',
      'think',
      'this',
      'those',
      'through',
      'today',
      'very',
      'want',
      'well',
      'were',
      'what',
      'when',
      'where',
      'which',
      'while',
      'will',
      'with',
      'would',
      'your',
      'action',
      'item',
      'question',
      'session',
      'meeting',
      'notes',
      'speaker',
      // Greetings and filler, and dates: never a topic.
      'hello',
      'everyone',
      'everybody',
      'thanks',
      'thank',
      'okay',
      'yeah',
      'good',
      'morning',
      'afternoon',
      'evening',
      'guys',
      'people',
      'please',
      'know',
      'things',
      'actually',
      'basically',
      'kind',
      'look',
      'lets',
      'yesterday',
      'tomorrow',
      'week',
      'monday',
      'tuesday',
      'wednesday',
      'thursday',
      'friday',
      'saturday',
      'sunday',
    };

    final counts = <String, double>{};
    void ingest(String text, double weight) {
      final matches = RegExp(r'[A-Za-z][A-Za-z0-9\-_]{3,}').allMatches(text);
      for (final m in matches) {
        final raw = m.group(0)!;
        final lower = raw.toLowerCase();
        if (stopwords.contains(lower)) continue;
        // Prefer original casing if capitalized/acronym, else title-case.
        final display = raw == raw.toUpperCase() && raw.length <= 8
            ? raw
            : '${lower[0].toUpperCase()}${lower.substring(1)}';
        counts[display] = (counts[display] ?? 0.0) + weight;
      }
      final cjkMatches = RegExp(r'[\u4E00-\u9FFF]{2,6}').allMatches(text);
      for (final m in cjkMatches) {
        final raw = m.group(0)!;
        counts[raw] = (counts[raw] ?? 0.0) + weight;
      }
    }

    ingest(session.title, 2.5);
    ingest(session.prepNotes, 1.2);
    ingest(session.liveNotes, 1.5);
    for (final t in turns) {
      if (!t.isExcluded) ingest(t.text, 1.0);
    }

    final ranked = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (ranked.isEmpty) return const [];
    final maxScore = ranked.first.value;
    return ranked
        .take(maxKeywords)
        .map(
          (e) => (e.key, double.parse((e.value / maxScore).toStringAsFixed(2))),
        )
        .toList();
  }

  /// Creates a rolling live timeline bullet summarizing recent transcript turns.
  TimelineBeat generateTimelineBeat({
    required List<TranscriptTurn> recentTurns,
    required int offsetSeconds,
  }) {
    if (recentTurns.isEmpty) {
      return TimelineBeat(
        id: 'tb_${offsetSeconds}_${Random().nextInt(9999)}',
        offsetSeconds: offsetSeconds,
        text: 'Recording active — listening for key discussion points.',
      );
    }
    final latest = recentTurns.last;
    final clean = latest.text.trim();
    final clipped = clean.length > 120
        ? '${clean.substring(0, 117).trim()}...'
        : clean;
    return TimelineBeat(
      id: 'tb_${offsetSeconds}_${Random().nextInt(9999)}',
      offsetSeconds: offsetSeconds,
      text: '${latest.speakerName}: $clipped',
    );
  }

  /// Scans a session's transcript & notes to propose staged Knowledge Review
  /// suggestions while deduplicating against existing cards and suggestions.
  List<KnowledgeScanCandidate> scanForKnowledge({
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required Set<String> existingDedupeKeys,
  }) {
    final candidates = <KnowledgeScanCandidate>[];
    final seen = Set<String>.from(existingDedupeKeys);

    void addCandidate({
      required SuggestionEntityType entityType,
      required KnowledgeCategory category,
      required String title,
      required String detail,
      required String rationale,
      required String quote,
    }) {
      // Preserve CJK ideographs alongside ASCII alphanumerics so Chinese
      // candidates are never stripped to empty dedupe keys.
      final norm = title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\u4E00-\u9FFF]+'), '-')
          .replaceAll(RegExp(r'^-|-$'), '');
      final hasCjk = RegExp(r'[\u4E00-\u9FFF]').hasMatch(norm);
      final minLen = hasCjk ? 3 : 6;
      final key = '${entityType.name}:$norm';
      if (norm.length < minLen || seen.contains(key)) return;
      seen.add(key);
      candidates.add(
        KnowledgeScanCandidate(
          entityType: entityType,
          category: category,
          title: title,
          detail: detail,
          rationale: rationale,
          sourceTitle: session.title,
          sourceSessionId: session.id,
          sourceQuote: quote,
          dedupeKey: key,
        ),
      );
    }

    for (final turn in turns) {
      final raw = turn.text;
      final lower = raw.toLowerCase();
      // Decisions are tasks (from the summary), not memories.
      if (lower.contains('decided') ||
          lower.contains('agreed') ||
          raw.contains('决定') ||
          raw.contains('达成一致')) {
        continue;
      } else if (lower.contains('prefer') ||
          lower.contains('always') ||
          lower.contains('never') ||
          lower.contains('standard') ||
          raw.contains('偏好') ||
          raw.contains('规范') ||
          raw.contains('始终') ||
          raw.contains('禁止')) {
        addCandidate(
          entityType: SuggestionEntityType.memory,
          category: KnowledgeCategory.preference,
          title: _shortenSentence(turn.text, 74),
          detail: turn.text,
          rationale:
              'Captured recurring preference or policy stated in session.',
          quote: turn.text,
        );
      } else if (lower.contains('risk') ||
          lower.contains('block') ||
          lower.contains('limit') ||
          lower.contains('restrict') ||
          raw.contains('风险') ||
          raw.contains('阻塞') ||
          raw.contains('限制') ||
          raw.contains('瓶颈')) {
        addCandidate(
          entityType: SuggestionEntityType.memory,
          category: KnowledgeCategory.risk,
          title: _shortenSentence(turn.text, 74),
          detail: turn.text,
          rationale:
              'Identified constraint or operational risk for future prep.',
          quote: turn.text,
        );
      }
    }

    // Propose new people if speaker isn't linked to a contact yet.
    for (final sp in session.speakers) {
      if (sp.contactId == null && sp.name.trim().contains(' ')) {
        addCandidate(
          entityType: SuggestionEntityType.person,
          category: KnowledgeCategory.fact,
          title: sp.name,
          detail:
              'Participant in "${session.title}"${sp.role.isNotEmpty ? " (${sp.role})" : ""}.',
          rationale: 'Unlinked speaker appeared in this session.',
          quote: 'Speaker: ${sp.name}',
        );
      }
    }

    return candidates;
  }

  /// [streamGroundedQuestion] without streaming.
  Future<GroundedAnswer> answerGroundedQuestion({
    required String question,
    required List<SessionRecord> sessions,
    required Map<String, List<TranscriptTurn>> turnsBySession,
    required List<DocumentRecord> documents,
    required List<NoteRecord> notes,
    required List<KnowledgeCard> cards,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String? overrideProviderId,
    SkillDefinition? activeSkill,
    String groundingMode = 'workspace', // workspace | sources | assistant
  }) => streamGroundedQuestion(
    question: question,
    sessions: sessions,
    turnsBySession: turnsBySession,
    documents: documents,
    notes: notes,
    cards: cards,
    settings: settings,
    providers: providers,
    overrideProviderId: overrideProviderId,
    activeSkill: activeSkill,
    groundingMode: groundingMode,
  );

  /// Extracts one-click chat action proposals (Create Task / Save Note / Save
  /// Memory) for a grounded chat answer.
  List<ChatActionProposal> proposeChatActions({
    required String question,
    required String answerText,
    List<Citation> citations = const [],
  }) {
    final proposals = <ChatActionProposal>[];
    final lowerQ = question.toLowerCase();
    final lowerA = answerText.toLowerCase();
    final baseId = DateTime.now().microsecondsSinceEpoch.toString();

    if (lowerQ.contains('action') ||
        lowerQ.contains('task') ||
        lowerQ.contains('todo') ||
        lowerQ.contains('follow') ||
        lowerA.contains('benchmark') ||
        lowerA.contains('will ') ||
        question.contains('待办') ||
        question.contains('任务') ||
        question.contains('跟进') ||
        answerText.contains('负责')) {
      final excerpt = citations.isNotEmpty
          ? citations.first.excerpt
          : answerText;
      proposals.add(
        ChatActionProposal(
          id: 'prop_task_$baseId',
          kind: 'create_task',
          title: _shortenSentence(excerpt, 72),
          detail: excerpt,
          owner: citations.isNotEmpty ? citations.first.speaker : '',
        ),
      );
    }

    if (lowerQ.contains('decision') ||
        lowerQ.contains('policy') ||
        lowerQ.contains('remember') ||
        lowerA.contains('decided') ||
        lowerA.contains('agreed') ||
        lowerA.contains('default') ||
        question.contains('决定') ||
        question.contains('记住') ||
        question.contains('规范') ||
        answerText.contains('确定')) {
      final excerpt = citations.isNotEmpty
          ? citations.first.excerpt
          : answerText;
      proposals.add(
        ChatActionProposal(
          id: 'prop_mem_$baseId',
          kind: 'create_memory',
          title: _shortenSentence(excerpt, 68),
          detail: excerpt,
        ),
      );
    }

    if (lowerQ.contains('draft') ||
        lowerQ.contains('email') ||
        lowerQ.contains('note') ||
        lowerQ.contains('brief') ||
        lowerQ.contains('summarize') ||
        question.contains('草稿') ||
        question.contains('邮件') ||
        question.contains('总结') ||
        question.contains('笔记')) {
      proposals.add(
        ChatActionProposal(
          id: 'prop_note_$baseId',
          kind: 'create_note',
          title: 'Chat Synthesis: ${_shortenSentence(question, 48)}',
          detail: answerText,
        ),
      );
    }

    return proposals.take(3).toList();
  }

  /// Runs [skill] on [text] (a document, a dictation, a meeting transcript
  /// or workspace context). [feature] is the VoxBar Cloud feature it counts
  /// against. Without an AI model, built-in text skills fall back to simple
  /// on-device rewrites and other skills to the key lines.
  Future<String> runSkill({
    required SkillDefinition skill,
    required String text,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String title = '',
    String? feature,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    final language = settings.translationLanguage.trim().isEmpty
        ? 'English'
        : settings.translationLanguage.trim();
    final instruction = skill.promptTemplate.replaceAll('{language}', language);
    final textSkill = skill.scope == SkillScope.text;
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: textSkill ? AiOperation.notesAi : AiOperation.skillRun,
    );
    final llm = await _tryChatCompletion(
      feature:
          feature ??
          switch (skill.scope) {
            SkillScope.text => 'notes',
            SkillScope.meeting => 'skill',
            SkillScope.workspace => 'brief',
          },
      provider: provider,
      privateMode: settings.privateAiMode,
      trustedLocalHosts: settings.trustedLocalHosts,
      systemPrompt: textSkill
          ? 'You rewrite text for VoxBar. $instruction Return only the result.'
          : 'You are VoxBar running the skill "${skill.name}". Follow the '
                'instructions using only the provided context.',
      userPrompt: textSkill
          ? (title.isEmpty ? trimmed : 'Title: $title\n\n$trimmed')
          : 'Instructions:\n$instruction\n\nContext:\n$trimmed',
      maxTokens: 2048,
    );
    if (llm != null && llm.trim().isNotEmpty) return llm.trim();
    return _offlineSkill(skill, trimmed, title, language, settings);
  }

  /// Produces an output (a follow-up email, minutes, flashcards…, or the
  /// user's own meeting skill) from one meeting or a subject's meetings: on
  /// VoxBar Cloud the server builds the prompt; with the user's own model the
  /// same prompt is built here. Null text with the reason when no model
  /// answered.
  Future<({String? text, CloudAiException? error})> runOutput({
    required OutputRequest request,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    bool privateOnly = false,
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.skillRun,
      sessionPrivateOnly: privateOnly,
    );
    final builtIn = AiCapabilities.output(request.id) != null;
    String? text;
    if (provider.type == AiProviderType.voxbarCloud) {
      if (!settings.privateAiMode && !privateOnly) {
        final result = await _cloudRun(
          provider,
          AiCapabilities.capOutput,
          request.toJson(),
        );
        text = result?['text'] as String?;
      }
    } else {
      final prompt = AiCapabilities.outputPrompt(request);
      text = await _tryChatCompletion(
        provider: provider,
        privateMode: settings.privateAiMode || privateOnly,
        trustedLocalHosts: settings.trustedLocalHosts,
        systemPrompt: prompt.system,
        userPrompt: prompt.user,
        feature: builtIn ? 'output' : 'skill',
        maxTokens: 6000,
        maxUserChars: 260000,
        timeout: const Duration(seconds: 180),
      );
    }
    if (text != null && text.trim().isNotEmpty) {
      return (text: AiCapabilities.stripFence(text), error: null);
    }
    return (
      text: null,
      error: CloudAiException(
        provider.name,
        code: provider.type == AiProviderType.voxbarCloud
            ? _lastCloudError
            : '',
        ref: provider.type == AiProviderType.voxbarCloud ? _lastCloudRef : null,
      ),
    );
  }

  /// Where a subject (a customer, course, project…) stands, from its
  /// meetings; null when no model answered.
  Future<({String state, List<String> highlights})?> subjectState({
    required SubjectStateRequest request,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.briefGeneration,
    );
    Map<String, dynamic>? obj;
    if (provider.type == AiProviderType.voxbarCloud) {
      if (settings.privateAiMode) return null;
      obj = await _cloudRun(
        provider,
        AiCapabilities.capSubjectState,
        request.toJson(),
      );
    } else {
      final prompt = AiCapabilities.subjectStatePrompt(request);
      obj = await _askJson(
        provider: provider,
        settings: settings,
        privateMode: settings.privateAiMode,
        system: prompt.system,
        user: prompt.user,
        feature: 'subject',
        maxTokens: 2000,
      );
    }
    final state = '${obj?['state'] ?? ''}'.trim();
    if (state.isEmpty) return null;
    final highlights = [
      for (final h in (obj?['highlights'] as List?) ?? const [])
        if ('$h'.trim().isNotEmpty) '$h'.trim(),
    ];
    return (state: state, highlights: highlights.take(5).toList());
  }

  /// A brief for an upcoming meeting from what earlier meetings about the
  /// same subject said; null when no model answered.
  Future<String?> prepBrief({
    required PrepBriefRequest request,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.briefGeneration,
    );
    String? text;
    if (provider.type == AiProviderType.voxbarCloud) {
      if (settings.privateAiMode) return null;
      final result = await _cloudRun(
        provider,
        AiCapabilities.capPrepBrief,
        request.toJson(),
      );
      text = result?['text'] as String?;
    } else {
      final prompt = AiCapabilities.prepBriefPrompt(request);
      text = await _tryChatCompletion(
        provider: provider,
        privateMode: settings.privateAiMode,
        trustedLocalHosts: settings.trustedLocalHosts,
        systemPrompt: prompt.system,
        userPrompt: prompt.user,
        feature: 'brief',
        maxTokens: 3000,
        maxUserChars: 130000,
        timeout: const Duration(seconds: 120),
      );
    }
    return text == null || text.trim().isEmpty
        ? null
        : AiCapabilities.stripFence(text);
  }

  /// The on-device stand-in for [skill] when no AI model answers.
  String offlineSkill(
    SkillDefinition skill,
    String text,
    WorkspaceSettings settings, {
    String title = '',
  }) {
    final language = settings.translationLanguage.trim().isEmpty
        ? 'English'
        : settings.translationLanguage.trim();
    return _offlineSkill(skill, text.trim(), title, language, settings);
  }

  /// Simple on-device stand-ins when no AI model answers.
  String _offlineSkill(
    SkillDefinition skill,
    String text,
    String title,
    String language,
    WorkspaceSettings settings,
  ) {
    final cleaned = _cleanSpokenText(text);
    final lines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final sentences = cleaned
        .split(RegExp(r'(?<=[.!?。！？])\s*'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    String formal(String t) => t
        .replaceAll(RegExp(r"\bcan't\b", caseSensitive: false), 'cannot')
        .replaceAll(RegExp(r"\bwon't\b", caseSensitive: false), 'will not')
        .replaceAll(RegExp(r"\bdon't\b", caseSensitive: false), 'do not')
        .replaceAll(RegExp(r"\blet's\b", caseSensitive: false), 'let us');
    switch (skill.id) {
      case 'rw_clean':
        return lines.length > 1
            ? lines.map(_cleanSpokenText).join('\n\n')
            : cleaned;
      case 'rw_concise':
        if (sentences.length <= 2) return cleaned;
        return '${sentences.first} ${sentences.last}';
      case 'rw_expand':
        final heading = title.isEmpty ? '' : '# $title\n\n';
        return '$heading## Overview\n$text\n\n## Next Steps\n- [ ] Review and confirm open items\n- [ ] Share the summary with the team';
      case 'rw_formal':
        return formal(cleaned);
      case 'rw_casual':
        return cleaned;
      case 'rw_bullets':
        return sentences.map((p) => '- $p').join('\n');
      case 'rw_email':
        final subject = _shortenSentence(
          title.isEmpty ? cleaned : title,
          52,
        ).replaceAll(RegExp(r'[.!?]$'), '');
        return 'Subject: $subject\n\nHi team,\n\n$cleaned\n\nBest regards,\n${settings.userName}';
      case 'rw_tasks':
        final items = lines
            .where((l) => !l.startsWith('#'))
            .take(8)
            .map(
              (l) =>
                  '- [ ] ${l.replaceFirst(RegExp(r'^[-*•]\s*(\[[ xX]\]\s*)?'), '')}',
            )
            .join('\n');
        return items.isEmpty ? '- [ ] Follow up' : items;
      case 'rw_summary':
        final first = lines.isNotEmpty
            ? _shortenSentence(lines.first, 140)
            : title;
        final bullets = lines
            .skip(1)
            .take(3)
            .map((l) => '- ${_shortenSentence(l, 100)}')
            .join('\n');
        return bullets.isEmpty ? first : '$first\n\n$bullets';
      case 'rw_translate':
        return '[$language translation needs AI — sign in to VoxBar Cloud or add your own API key]\n\n$text';
    }
    if (skill.scope == SkillScope.text) return cleaned;
    final bullets = lines
        .take(6)
        .map((l) => '- ${_shortenSentence(l, 120)}')
        .join('\n');
    return '## ${skill.name}\n\n${bullets.isEmpty ? "-" : bullets}';
  }

  /// Runs a workspace [skill] (a brief) over recent meetings, tasks, the
  /// calendar and knowledge.
  Future<String> generateBrief({
    required SkillDefinition skill,
    required List<SessionRecord> sessions,
    required List<ActionItem> actionItems,
    required List<CalendarEventRecord> calendarEvents,
    required List<KnowledgeCard> knowledgeCards,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.briefGeneration,
    );

    final openTasks = actionItems.where((a) => !a.isDone).toList();
    final decisions = actionItems
        .where((a) => a.kind == ActionItemKind.decision)
        .take(5)
        .toList();
    final questions = actionItems
        .where((a) => a.kind == ActionItemKind.question && !a.isDone)
        .take(5)
        .toList();

    final rawContext = StringBuffer()
      ..writeln('Meetings (${sessions.length}):')
      ..writeln(
        sessions
            .take(8)
            .map((s) => '- ${s.title}: ${s.summary?.overview ?? s.liveNotes}')
            .join('\n'),
      )
      ..writeln('\nCalendar (${calendarEvents.length}):')
      ..writeln(
        calendarEvents
            .take(5)
            .map((e) => '- ${e.title} (${e.startsAt.toIso8601String()})')
            .join('\n'),
      )
      ..writeln('\nOpen tasks (${openTasks.length}):')
      ..writeln(
        openTasks
            .take(10)
            .map((t) => '- [${t.priority.label}] ${t.title} (${t.owner})')
            .join('\n'),
      )
      ..writeln('\nDecisions:')
      ..writeln(decisions.map((d) => '- ${d.title}').join('\n'))
      ..writeln('\nKnowledge (${knowledgeCards.length}):')
      ..writeln(
        knowledgeCards.take(5).map((k) => '- ${k.title}: ${k.body}').join('\n'),
      );

    final llm = await _tryChatCompletion(
      feature: 'brief',
      provider: provider,
      privateMode: settings.privateAiMode,
      trustedLocalHosts: settings.trustedLocalHosts,
      systemPrompt:
          'You are VoxBar writing "${skill.name}". ${skill.promptTemplate} '
          'Write structured Markdown and stay strictly grounded in the data.',
      userPrompt: rawContext.toString(),
      maxTokens: 2048,
    );
    if (llm != null && llm.trim().isNotEmpty) return llm.trim();

    final out = StringBuffer()
      ..writeln('# ${skill.name}')
      ..writeln();
    void section(String heading, Iterable<String> items, String empty) {
      out.writeln('## $heading');
      final list = items.toList();
      out.writeln(list.isEmpty ? '- $empty' : list.join('\n'));
      out.writeln();
    }

    section('Meetings', [
      for (final s in sessions.take(4))
        '- **${s.title}**${s.summary == null ? '' : ': ${_shortenSentence(s.summary!.overview, 110)}'}',
      for (final e in calendarEvents.take(3)) '- Upcoming: **${e.title}**',
    ], 'No meetings yet.');
    section('Open tasks', [
      for (final t in openTasks.take(6))
        '- [ ] **[${t.priority.label}]** ${t.title}${t.owner.isNotEmpty ? " (@${t.owner})" : ""}',
    ], 'Nothing open.');
    section('Decisions', [
      for (final d in decisions) '- ${d.title}',
    ], 'No decisions recorded yet.');
    section('Open questions', [
      for (final q in questions) '- ${q.title}',
    ], 'None flagged.');
    return out.toString().trim();
  }

  /// Streams tokens from the resolved provider (VoxBar Cloud or
  /// OpenAI-compatible SSE), chunking single-shot answers (Anthropic).
  /// Returns an empty stream when no provider answers (the caller falls back
  /// to the on-device engine).
  Stream<String> streamChatCompletion({
    required AiProviderProfile provider,
    required bool privateMode,
    required List<String> trustedLocalHosts,
    required String systemPrompt,
    required String userPrompt,
    String feature = 'ask',
    AiStreamCancelToken? cancelToken,
  }) async* {
    if (privateMode && !provider.isTrustedWithHosts(trustedLocalHosts)) {
      return;
    }

    if (provider.type == AiProviderType.anthropic) {
      final full = await _tryChatCompletion(
        provider: provider,
        privateMode: privateMode,
        trustedLocalHosts: trustedLocalHosts,
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        feature: feature,
        maxTokens: 4096,
        maxUserChars: _askWholeMeetingChars + 20000,
        timeout: const Duration(seconds: 120),
      );
      if (full != null && full.isNotEmpty) {
        yield* _chunkTextStream(full, cancelToken: cancelToken);
      }
      return;
    }

    final base = provider.baseUrl.replaceAll(RegExp(r'/$'), '');
    final isCloud = provider.type == AiProviderType.voxbarCloud;
    final isAzure = provider.type == AiProviderType.azureOpenAi;
    final messages = [
      {'role': 'system', 'content': systemPrompt},
      {'role': 'user', 'content': userPrompt},
    ];
    final http.Request req;
    // A cloud stream is traced from request to its last piece.
    final span = isCloud ? OpTrace.begin('cloud-ai', 'stream $feature') : null;
    if (isCloud) {
      _lastCloudError = '';
      _lastCloudRef = null;
      final token = await cloud?.accessToken();
      if (token == null) {
        _cloudFailed(span!, 'signed_out');
        OpTrace.finish(span);
        return;
      }
      req = http.Request('POST', Uri.parse('$base/v1/ai/chat'))
        ..headers['Authorization'] = 'Bearer $token'
        ..headers.addAll(span!.cloudHeaders())
        ..body = jsonEncode({
          'feature': feature,
          'stream': true,
          'messages': messages,
        });
    } else {
      if (!provider.isLocal && provider.apiKey.trim().isEmpty) return;
      final uri = isAzure
          ? resolveAzureOpenAiChatUri(base, provider.modelId)
          : Uri.parse(
              base.endsWith('/v1')
                  ? '$base/chat/completions'
                  : '$base/v1/chat/completions',
            );
      req = http.Request('POST', uri)
        ..body = jsonEncode({
          if (!isAzure) 'model': provider.modelId,
          'stream': true,
          'messages': messages,
        });
      if (isAzure && provider.apiKey.trim().isNotEmpty) {
        req.headers['api-key'] = provider.apiKey.trim();
      } else if (provider.apiKey.trim().isNotEmpty) {
        req.headers['Authorization'] = 'Bearer ${provider.apiKey.trim()}';
      }
    }
    req.headers['Content-Type'] = 'application/json';
    req.headers['Accept'] = 'text/event-stream';

    try {
      final streamed = await _http
          .send(req)
          .timeout(const Duration(seconds: 60));
      span?.attrs['status'] = streamed.statusCode;
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        if (isCloud) {
          final body = await streamed.stream.bytesToString().timeout(
            const Duration(seconds: 20),
          );
          _cloudFailed(span!, _cloudErrorCode(body));
          cloud?.onCloudError(streamed.statusCode, _lastCloudError);
        }
        return;
      }

      // A connection that goes quiet mid-answer ends the answer rather
      // than leave it waiting forever.
      final lineStream = streamed.stream
          .timeout(streamIdleTimeout)
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final rawLine in lineStream) {
        if (cancelToken?.isCancelled ?? false) break;
        final line = rawLine.trim();
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload == '[DONE]') break;
        try {
          final obj = jsonDecode(payload) as Map<String, dynamic>;
          if (isCloud) {
            final delta = obj['delta'] as String?;
            if (delta != null && delta.isNotEmpty) yield delta;
            if (obj['error'] != null) {
              final err = obj['error'];
              _cloudFailed(
                span!,
                err is Map && err['code'] is String
                    ? err['code'] as String
                    : 'unavailable',
              );
              break;
            }
            if (obj['done'] == true) break;
            continue;
          }
          final choices = obj['choices'] as List?;
          if (choices != null && choices.isNotEmpty) {
            final first = choices.first as Map<String, dynamic>;
            final delta = first['delta'] as Map<String, dynamic>?;
            final piece =
                delta?['content'] as String? ??
                (first['message'] as Map<String, dynamic>?)?['content']
                    as String?;
            if (piece != null && piece.isNotEmpty) {
              yield piece;
            }
          }
        } catch (_) {
          // Ignore SSE keepalive/comment frames.
        }
      }
    } catch (_) {
      // Network unreachable -> caller falls back cleanly.
      if (isCloud) _cloudFailed(span!, 'network');
    } finally {
      if (span != null) OpTrace.finish(span);
    }
  }

  /// The `error.code` of a VoxBar Cloud error response, or empty.
  static String _cloudErrorCode(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['error'] is Map) {
        return '${(json['error'] as Map)['code'] ?? ''}';
      }
    } catch (_) {}
    return '';
  }

  /// The last VoxBar Cloud refusal, for [CloudAiException.code].
  String _lastCloudError = '';

  /// The request that failed with it, for [CloudAiException.ref].
  String? _lastCloudRef;

  /// Asks VoxBar Cloud for [feature]; `null` when signed out or refused.
  Future<String?> _voxbarCloudChat(
    AiProviderProfile provider, {
    required String feature,
    required String system,
    required String user,
    required int maxTokens,
    required Duration timeout,
  }) => OpTrace.run('cloud-ai', 'chat $feature', (span) async {
    _lastCloudError = '';
    _lastCloudRef = null;
    final token = await cloud?.accessToken();
    if (token == null) {
      _cloudFailed(span, 'signed_out');
      return null;
    }
    final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final resp = await _postWithRetry(
      Uri.parse('$base/v1/ai/chat'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
        ...span.cloudHeaders(),
      },
      body: jsonEncode({
        'feature': feature,
        'max_tokens': maxTokens,
        'messages': [
          {'role': 'system', 'content': system},
          {'role': 'user', 'content': user},
        ],
      }),
      timeout: timeout,
    );
    if (resp == null) {
      _cloudFailed(span, 'network');
      return null;
    }
    span.attrs['status'] = resp.statusCode;
    if (resp.statusCode != 200) {
      _cloudFailed(span, _cloudErrorCode(resp.body));
      cloud?.onCloudError(resp.statusCode, _lastCloudError);
      return null;
    }
    try {
      final data = jsonDecode(utf8.decode(resp.bodyBytes));
      final text = (data is Map ? data['text'] as String? : null)?.trim();
      if (text == null || text.isEmpty) _cloudFailed(span, 'empty_reply');
      return text == null || text.isEmpty ? null : text;
    } catch (_) {
      _cloudFailed(span, 'bad_reply');
      return null;
    }
  });

  Stream<String> _chunkTextStream(
    String fullText, {
    AiStreamCancelToken? cancelToken,
    int chunkSize = 18,
  }) async* {
    for (var i = 0; i < fullText.length; i += chunkSize) {
      if (cancelToken?.isCancelled ?? false) break;
      final end = min(fullText.length, i + chunkSize);
      yield fullText.substring(i, end);
      await Future<void>.delayed(const Duration(milliseconds: 12));
    }
  }

  /// Up to this much of whole meetings goes with a question about a few
  /// meetings; beyond it, the best-matching passages do.
  static const int _askWholeMeetingChars = 100000;
  static const int _askPassageChars = 30000;

  /// A meeting as context for a question: its AI notes, the user's notes,
  /// its action items and the transcript.
  static String _meetingContext(
    SessionRecord session,
    List<TranscriptTurn> turns,
    List<ActionItem> items,
  ) {
    final buf = StringBuffer(
      'Meeting "${session.title}", '
      '${session.createdAt.toIso8601String().substring(0, 16).replaceFirst('T', ' ')}'
      '${session.durationLabel.isEmpty ? '' : ', ${session.durationLabel}'}\n',
    );
    if (session.summary != null) {
      buf.writeln('AI notes:\n${session.summary!.toMarkdown(level: 3)}');
    }
    if (session.liveNotes.trim().isNotEmpty) {
      buf.writeln("User's notes:\n${session.liveNotes.trim()}");
    }
    final tasks = items.where(
      (a) => a.kind == ActionItemKind.task || a.kind == ActionItemKind.followUp,
    );
    if (tasks.isNotEmpty) {
      buf.writeln('Action items:');
      for (final a in tasks) {
        buf.writeln(
          '- [${a.isDone ? 'x' : ' '}] ${a.title}'
          '${a.owner.isEmpty ? '' : ' (${a.owner})'}'
          '${a.dueDate == null ? '' : ', due ${a.dueDate!.toIso8601String().substring(0, 10)}'}',
        );
      }
    }
    if (turns.isNotEmpty) {
      buf.writeln('Transcript:');
      for (final t in turns) {
        buf.writeln('[${t.timestampLabel}] ${t.speakerName}: ${t.text}');
      }
    }
    return buf.toString().trim();
  }

  /// The numbered sources for [question]: whole meetings when a few are in
  /// scope and fit, else the passages that best match the question (the
  /// most recent meetings' notes when nothing matches).
  ({List<Citation> citations, String context}) _groundQuestion({
    required String question,
    required List<SessionRecord> sessions,
    required Map<String, List<TranscriptTurn>> turnsBySession,
    required Map<String, List<ActionItem>> itemsBySession,
    required List<DocumentRecord> documents,
    required List<NoteRecord> notes,
    required List<KnowledgeCard> cards,
    bool wholeMeetings = true,
  }) {
    List<TranscriptTurn> included(SessionRecord session) {
      final excluded = {
        for (final s in session.speakers)
          if (s.isExcluded) s.id,
      };
      return [
        for (final t in turnsBySession[session.id] ?? const <TranscriptTurn>[])
          if (!t.isExcluded && !excluded.contains(t.speakerId)) t,
      ];
    }

    final sources = <_Passage>[];
    var budget = _askPassageChars;

    // A few meetings in scope: read them whole.
    if (wholeMeetings && sessions.isNotEmpty && sessions.length <= 3) {
      final whole = [
        for (final s in sessions)
          (
            session: s,
            text: _meetingContext(
              s,
              included(s),
              itemsBySession[s.id] ?? const [],
            ),
          ),
      ];
      final size = whole.fold<int>(0, (n, w) => n + w.text.length);
      if (size <= _askWholeMeetingChars) {
        for (final w in whole) {
          final s = w.session;
          sources.add(
            _Passage(
              sourceType: 'session',
              sourceId: s.id,
              sourceTitle: s.title,
              text: w.text,
              excerpt: _shortenSentence(
                s.summary?.overview.isNotEmpty == true
                    ? s.summary!.overview
                    : (s.liveNotes.isNotEmpty
                          ? s.liveNotes
                          : included(s).map((t) => t.text).join(' ')),
                240,
              ),
            ),
          );
        }
        sessions = const [];
      }
    }

    // Otherwise: passages, ranked by the question's (rarer) words.
    final passages = <_Passage>[];
    for (final s in sessions) {
      passages.add(
        _Passage(
          sourceType: 'session',
          sourceId: s.id,
          sourceTitle: s.title,
          text: _meetingContext(s, const [], itemsBySession[s.id] ?? const []),
          excerpt: _shortenSentence(s.summary?.overview ?? s.liveNotes, 240),
          date: s.createdAt,
        ),
      );
      final turns = included(s);
      // Windows of three turns, overlapping by one, keep each match with
      // what was said around it.
      for (var i = 0; i < turns.length; i += 2) {
        final window = turns.sublist(i, min(turns.length, i + 3));
        passages.add(
          _Passage(
            sourceType: 'session',
            sourceId: s.id,
            sourceTitle: s.title,
            text: [
              'From meeting "${s.title}" (${s.createdAt.toIso8601String().substring(0, 10)}):',
              for (final t in window)
                '[${t.timestampLabel}] ${t.speakerName}: ${t.text}',
            ].join('\n'),
            excerpt: _shortenSentence(
              window.map((t) => '${t.speakerName}: ${t.text}').join(' '),
              300,
            ),
          ),
        );
      }
    }
    Iterable<String> chunks(String text) sync* {
      final buf = StringBuffer();
      for (final para in text.split(RegExp(r'\n\s*\n'))) {
        if (buf.length + para.length > 1500 && buf.isNotEmpty) {
          yield buf.toString();
          buf.clear();
        }
        buf.writeln(para);
      }
      if (buf.isNotEmpty) yield buf.toString();
    }

    for (final d in documents) {
      for (final c in chunks(d.content)) {
        passages.add(
          _Passage(
            sourceType: 'document',
            sourceId: d.id,
            sourceTitle: d.title,
            text: 'From document "${d.title}":\n$c',
            excerpt: _shortenSentence(c, 240),
          ),
        );
      }
    }
    for (final n in notes) {
      for (final c in chunks(n.content)) {
        passages.add(
          _Passage(
            sourceType: 'note',
            sourceId: n.id,
            sourceTitle: n.title,
            text: 'From note "${n.title}":\n$c',
            excerpt: _shortenSentence(c, 240),
          ),
        );
      }
    }
    for (final c in cards) {
      passages.add(
        _Passage(
          sourceType: 'knowledge_card',
          sourceId: c.id,
          sourceTitle: c.title,
          text: 'Memory "${c.title}": ${c.body}',
          excerpt: c.body,
        ),
      );
    }

    // Weight each question word by how rare it is across the passages, so
    // "the" or "什么" match nothing on their own.
    final query = _tokenize(question)..removeAll(_askStopwords);
    final tokenSets = [for (final p in passages) _tokenize(p.text)];
    final weight = {
      for (final q in query)
        q: () {
          final df = tokenSets.where((t) => t.contains(q)).length;
          return df == 0 ? 0.0 : log(1 + passages.length / df);
        }(),
    };
    for (var i = 0; i < passages.length; i++) {
      passages[i].score = query
          .where(tokenSets[i].contains)
          .fold(0.0, (sum, q) => sum + weight[q]!);
    }
    var ranked = passages.where((p) => p.score > 0).toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    if (ranked.isEmpty && sources.isEmpty) {
      // Nothing matches ("what did I do this week?"): the latest meetings.
      ranked = passages.where((p) => p.date != null).toList()
        ..sort((a, b) => b.date!.compareTo(a.date!));
    }
    for (final p in ranked) {
      if (sources.length >= 12 || p.text.length > budget) continue;
      sources.add(p);
      budget -= p.text.length;
    }

    return (
      citations: [
        for (var i = 0; i < sources.length; i++)
          Citation(
            index: i + 1,
            sourceType: sources[i].sourceType,
            sourceId: sources[i].sourceId,
            sourceTitle: sources[i].sourceTitle,

            excerpt: sources[i].excerpt,
          ),
      ],
      context: [
        for (var i = 0; i < sources.length; i++)
          '[#${i + 1}] ${sources[i].text}',
      ].join('\n\n'),
    );
  }

  static const Set<String> _askStopwords = {
    'the',
    'and',
    'for',
    'are',
    'was',
    'were',
    'what',
    'who',
    'how',
    'why',
    'when',
    'where',
    'which',
    'did',
    'does',
    'do',
    'is',
    'in',
    'on',
    'of',
    'to',
    'a',
    'an',
    'it',
    'we',
    'i',
    'me',
    'my',
    'our',
    'you',
    'they',
    'that',
    'this',
    'with',
    'about',
    'from',
    'be',
    'can',
    'any',
    'there',
    'have',
    'has',
    'had',
    'tell',
    'say',
    'said',
    'all',
    'at',
    'or',
    'as',
    '什么',
    '怎么',
    '哪些',
    '是否',
    '一下',
    '我们',
    '他们',
    '你们',
    '这个',
    '那个',
    '有没',
    '没有',
    '的是',
    '了吗',
    '是什',
  };

  /// Answers [question] about the given meetings, documents, notes and
  /// memories, citing them as `[#n]`. Streams tokens via [onToken] and the
  /// sources via [onCitationsReady] first; respects [cancelToken]. Without
  /// a model it lists the matching passages.
  Future<GroundedAnswer> streamGroundedQuestion({
    required String question,
    required List<SessionRecord> sessions,
    required Map<String, List<TranscriptTurn>> turnsBySession,
    required List<DocumentRecord> documents,
    required List<NoteRecord> notes,
    required List<KnowledgeCard> cards,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    Map<String, List<ActionItem>> itemsBySession = const {},
    List<ChatMessage> history = const [],
    String? overrideProviderId,
    SkillDefinition? activeSkill,
    String groundingMode = 'workspace',
    AiStreamCancelToken? cancelToken,
    void Function(List<Citation> citations)? onCitationsReady,
    void Function(String delta)? onToken,
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.groundedChat,
      overrideProviderId: overrideProviderId,
    );

    // Meetings kept to this device (Private AI) never go to a cloud model.
    final remote = !provider.isTrustedWithHosts(settings.trustedLocalHosts);
    ({List<Citation> citations, String context}) ground(
      List<SessionRecord> sessions, {
      bool wholeMeetings = true,
    }) => _groundQuestion(
      wholeMeetings: wholeMeetings,
      question: question,
      sessions: sessions,
      turnsBySession: turnsBySession,
      itemsBySession: itemsBySession,
      documents: documents,
      notes: notes,
      cards: cards,
    );
    final shareable = remote
        ? sessions.where((s) => !s.privateAiOnly).toList()
        : sessions;
    final grounding = ground(shareable);
    var citations = grounding.citations;
    onCitationsReady?.call(citations);

    final skill = activeSkill != null
        ? '\n\nApply this skill to your answer: "${activeSkill.name}": '
              '${activeSkill.promptTemplate}'
        : '';
    final role = switch (groundingMode) {
      'assistant' =>
        'You are VoxBar, a helpful assistant. Answer clearly and concisely. '
            'When numbered sources from the user\'s meetings and notes are '
            'given and relevant, use them and cite them like [#1].',
      'sources' =>
        'You are VoxBar and answer only from the numbered sources: the '
            'user\'s meetings, notes and documents. Cite every fact like [#1]. '
            'If the sources do not answer the question, say so.',
      _ =>
        'You are VoxBar and answer questions about the user\'s meetings, '
            'notes and documents from the numbered sources. Cite the sources '
            'you use like [#1]. Never make up what was said: if the sources do '
            'not contain the answer, say so briefly. For drafting or advice, '
            'build on the sources.',
    };
    final systemPrompt =
        '$role Answer in the language of the question. Be concise; use '
        'Markdown lists where they help.$skill';

    final recent = history.length > 6
        ? history.sublist(history.length - 6)
        : history;
    final userPrompt = [
      if (citations.isNotEmpty) 'Sources:\n\n${grounding.context}',
      if (recent.isNotEmpty)
        'Conversation so far:\n${[for (final m in recent) '${m.role == 'user' ? 'User' : 'VoxBar'}: ${_shortenSentence(m.content, 1500)}'].join('\n')}',
      'Question: $question',
    ].join('\n\n');

    final asked =
        (citations.isNotEmpty || groundingMode == 'assistant') &&
        !(settings.privateAiMode &&
            !provider.isTrustedWithHosts(settings.trustedLocalHosts));
    if (asked) {
      final buf = StringBuffer();
      await for (final delta in streamChatCompletion(
        provider: provider,
        privateMode: settings.privateAiMode,
        trustedLocalHosts: settings.trustedLocalHosts,
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        cancelToken: cancelToken,
      )) {
        buf.write(delta);
        onToken?.call(delta);
      }

      if (buf.isNotEmpty) {
        final content = buf.toString().trim();
        return GroundedAnswer(
          content: content,
          citations: citations,
          modelLabel: provider.type == AiProviderType.voxbarCloud
              ? provider.name
              : '${provider.name} · ${provider.modelId}',
          usedRemoteEndpoint: !provider.isTrustedWithHosts(
            settings.trustedLocalHosts,
          ),
          actionProposals: proposeChatActions(
            question: question,
            answerText: content,
            citations: citations,
          ),
        );
      }
    }

    // No model answered: list the passages that match, private ones too.
    citations = ground(sessions, wholeMeetings: false).citations;
    onCitationsReady?.call(citations);
    final fallback = citations.isEmpty
        ? (groundingMode == 'assistant'
              ? 'Assistant Mode needs AI: sign in to VoxBar Cloud or add your own API key in Settings for open-ended answers to "$question", or switch to Workspace/Sources mode for cited answers.'
              : 'I could not find matching evidence in the scoped workspace sources for "$question".')
        : [
            'Here is what your workspace says:',
            '',
            for (final c in citations)
              '• ${c.speaker.isNotEmpty ? '**${c.speaker}**: ' : ''}${c.excerpt} [#${c.index}]',
          ].join('\n');

    final streamedBuf = StringBuffer();
    await for (final piece in _chunkTextStream(
      fallback,
      cancelToken: cancelToken,
      chunkSize: 24,
    )) {
      streamedBuf.write(piece);
      onToken?.call(piece);
    }
    final finalContent = streamedBuf.isEmpty
        ? fallback
        : streamedBuf.toString().trim();
    return GroundedAnswer(
      content: finalContent,
      citations: citations,
      modelLabel: 'On-device',
      usedRemoteEndpoint: false,
      aiError: asked && !(cancelToken?.isCancelled ?? false)
          ? CloudAiException(
              provider.name,
              code: provider.type == AiProviderType.voxbarCloud
                  ? _lastCloudError
                  : '',
              ref: provider.type == AiProviderType.voxbarCloud
                  ? _lastCloudRef
                  : null,
            )
          : null,
      actionProposals: citations.isEmpty
          ? const []
          : proposeChatActions(
              question: question,
              answerText: finalContent,
              citations: citations,
            ),
    );
  }

  // ---- Cloud AI: advanced features that need a cloud model ----

  /// Asks the cloud [provider]; throws [CloudAiException] without an answer.
  Future<String> _askCloud(
    AiProviderProfile provider, {
    required String feature,
    required String system,
    required String user,
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final text = await _tryChatCompletion(
      provider: provider,
      privateMode: false,
      systemPrompt: system,
      userPrompt: user,
      feature: feature,
      maxTokens: 4096,
      timeout: timeout,
    );
    if (text == null || text.trim().isEmpty) {
      throw CloudAiException(
        provider.name,
        code: provider.type == AiProviderType.voxbarCloud
            ? _lastCloudError
            : '',
        ref: provider.type == AiProviderType.voxbarCloud ? _lastCloudRef : null,
      );
    }
    return text;
  }

  /// Whether the cloud [provider] answers with its key and model.
  Future<bool> checkCloud(AiProviderProfile provider) async {
    try {
      await _askCloud(
        provider,
        feature: 'summary',
        system: 'Reply with OK.',
        user: 'ping',
        timeout: const Duration(seconds: 20),
      );
      return true;
    } on CloudAiException {
      return false;
    }
  }

  /// "Catch me up": a recap of the last [minutes] of [turns].
  Future<LiveCatchUpResult> catchUp({
    required AiProviderProfile provider,
    required List<TranscriptTurn> turns,
    required String userName,
    required bool chinese,
    int minutes = 5,
  }) async {
    final end = turns.isEmpty ? 0 : turns.last.endSeconds;
    final recent = turns
        .where((t) => t.endSeconds >= end - minutes * 60)
        .toList();
    final reply = await _askCloud(
      provider,
      feature: 'catch_up',
      system:
          'You help someone who lost focus during a live conversation catch '
          'up. The transcript lines are "[mm:ss] Speaker: text"; the speaker '
          '"You" is $userName. Reply with only JSON: {"summary": "one '
          'sentence", "bullets": ["at most 4 short points"], "for_you": "a '
          'question or request still waiting on $userName, or empty"}. '
          '${chinese ? 'Write in Simplified Chinese.' : 'Write in the language of the conversation.'}',
      user: [
        for (final t in recent)
          '[${t.timestampLabel}] ${t.speakerName}: ${t.text}',
      ].join('\n'),
    );
    final json = _extractJsonMap(reply);
    final bullets = [
      for (final b in (json?['bullets'] as List?) ?? const [])
        if (b.toString().trim().isNotEmpty) b.toString().trim(),
    ].take(4).toList();
    final summary = (json?['summary'] as String?)?.trim() ?? reply.trim();
    return LiveCatchUpResult(
      summary: summary,
      bullets: bullets,
      forYou: (json?['for_you'] as String?)?.trim() ?? '',
      minutes: max(
        1,
        ((end - (recent.firstOrNull?.startSeconds ?? end)) / 60).ceil(),
      ),
      providerName: provider.name,
      generatedAt: DateTime.now(),
    );
  }

  /// Translates each of [lines] into [language], keeping their order.
  Future<List<String>> translateLines({
    required AiProviderProfile provider,
    required List<String> lines,
    required String language,
    void Function(int done)? onProgress,
  }) => _mapLines(
    provider,
    lines,
    feature: 'translate',
    system:
        'You translate lines of a meeting transcript into $language. Keep '
        'names, numbers and technical terms. Translate each line on its own: '
        'never merge, split, skip or explain lines.',
    fallback: (_) => '',
    onProgress: onProgress,
  );

  /// Fixes speech-recognition errors in each of [lines], keeping their
  /// meaning, wording and language.
  Future<List<String>> polishLines({
    required AiProviderProfile provider,
    required List<String> lines,
    List<String> vocabulary = const [],
    void Function(int done)? onProgress,
  }) => _mapLines(
    provider,
    lines,
    feature: 'polish',
    system:
        'You proofread lines of a speech-recognition transcript. In each line '
        'fix misheard words (using the context${vocabulary.isEmpty ? '' : ' and these terms: ${vocabulary.join(', ')}'}), '
        'punctuation and capitalization, and remove filler words (um, uh, '
        '嗯, 呃) and false starts. Keep the speaker\'s meaning, wording and '
        'language: never summarize, translate, add content, or merge, split '
        'or skip lines. Return a line unchanged when it is already right.',
    fallback: (line) => line,
    onProgress: onProgress,
  );

  /// Sends [lines] to the cloud model in batches and returns one answer
  /// per line. A batch whose answer has the wrong number of lines is split
  /// in half and retried; a single line that still fails gets [fallback].
  Future<List<String>> _mapLines(
    AiProviderProfile provider,
    List<String> lines, {
    required String feature,
    required String system,
    required String Function(String line) fallback,
    void Function(int done)? onProgress,
  }) async {
    const maxBatchChars = 3000;
    const maxBatchLines = 40;
    final out = <String>[];

    Future<void> run(List<String> batch) async {
      final reply = await _askCloud(
        provider,
        feature: feature,
        system:
            '$system Input is JSON {"lines": [...]}. Reply with only JSON '
            '{"lines": [...]} holding exactly ${batch.length} strings, in '
            'the same order.',
        user: jsonEncode({'lines': batch}),
      );
      final answer = (_extractJsonMap(reply)?['lines'] as List?)
          ?.map((e) => e.toString())
          .toList();
      if (answer != null && answer.length == batch.length) {
        out.addAll(answer);
      } else if (batch.length == 1) {
        out.add(fallback(batch.single));
      } else {
        final half = batch.length ~/ 2;
        await run(batch.sublist(0, half));
        await run(batch.sublist(half));
        return;
      }
      onProgress?.call(out.length);
    }

    var batch = <String>[];
    var chars = 0;
    for (final line in lines) {
      if (batch.isNotEmpty &&
          (chars + line.length > maxBatchChars ||
              batch.length >= maxBatchLines)) {
        await run(batch);
        batch = [];
        chars = 0;
      }
      batch.add(line);
      chars += line.length;
    }
    if (batch.isNotEmpty) await run(batch);
    return out;
  }

  static Map<String, dynamic>? _extractJsonMap(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'^```(?:json)?\s*', multiLine: true), '')
        .replaceAll(RegExp(r'\s*```$', multiLine: true), '')
        .trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final decoded = jsonDecode(cleaned.substring(start, end + 1));
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  /// Hardware Advisor: detects CPU cores and estimates system
  /// RAM tier so model setup can recommend speech models.
  HardwareProfile detectHardwareProfile() {
    final cores = max(1, Platform.numberOfProcessors);
    final os = Platform.operatingSystem;
    int estimatedRamGb;
    if (os == 'ios' || os == 'android') {
      estimatedRamGb = cores >= 8 ? 8 : 6;
    } else {
      estimatedRamGb = cores >= 16
          ? 32
          : cores >= 8
          ? 16
          : 8;
    }
    final tier = estimatedRamGb >= 24
        ? 'High-RAM Desktop ($cores cores · ~${estimatedRamGb}GB)'
        : estimatedRamGb >= 12
        ? 'Standard Laptop/Desktop ($cores cores · ~${estimatedRamGb}GB)'
        : 'Compact / Mobile ($cores cores · ~${estimatedRamGb}GB)';
    return HardwareProfile(
      platform: os,
      cpuCores: cores,
      estimatedRamGb: estimatedRamGb,
      tierLabel: tier,
    );
  }

  ModelRecommendation recommendModels(
    HardwareProfile hw, {
    String preferredLocale = 'en',
    bool? chineseMeetings,
  }) {
    final isChinese = preferredLocale.toLowerCase().startsWith('zh');
    final isMobile = hw.platform == 'android' || hw.platform == 'ios';
    // Chinese meetings: SenseVoice on every device (it does them best).
    if (isMobile || (chineseMeetings ?? isChinese)) {
      return ModelRecommendation(
        asrModelId: 'sensevoice-small-int8',
        vadModelId: 'silero-vad',
        diarizerModelId: 'nemotron3-diarization',
        rationale: !isMobile
            ? (isChinese
                  ? '中文会议：SenseVoice Small 在真实会议中最准确，也最省电（+ Silero VAD + Nemotron 3）。'
                  : 'Chinese meetings: SenseVoice Small is the most accurate on real meetings, and the lightest (+ Silero VAD + Nemotron 3).')
            : isChinese
            ? '手机随身模式：采用轻量本地模型（SenseVoice Small 228MB + Silero VAD + Nemotron 3），兼顾中文/中英混说识别与省电内存占用。'
            : 'Phones: SenseVoice Small + Silero VAD + Nemotron 3 keep memory and battery use low.',
      );
    }
    if (hw.estimatedRamGb >= 24) {
      return const ModelRecommendation(
        asrModelId: 'cohere-transcribe-2-nano-q5_k',
        vadModelId: 'silero-vad',
        diarizerModelId: 'sortformer-4spk',
        rationale: 'Plenty of memory: Cohere Transcribe, Silero VAD and Sortformer 4-speaker diarization.',
      );
    }
    if (hw.estimatedRamGb >= 12) {
      return const ModelRecommendation(
        asrModelId: 'cohere-transcribe-2-nano-q5_k',
        vadModelId: 'silero-vad',
        diarizerModelId: 'sortformer-4spk',
        rationale: '16 GB tier: Cohere Transcribe + Silero VAD + Sortformer.',
      );
    }
    return ModelRecommendation(
      asrModelId: isChinese
          ? 'sensevoice-small-int8'
          : 'cohere-transcribe-2-nano-q5_k',
      vadModelId: 'silero-vad',
      diarizerModelId: 'nemotron3-diarization',
      rationale: isChinese
          ? '轻量内存档位：SenseVoice Small (228MB) + Silero VAD + Nemotron 3，低内存设备流畅运行。'
          : 'Compact memory envelope: Cohere Transcribe + Silero VAD + Nemotron 3 keep memory use low.',
    );
  }

  String _cleanSpokenText(String input) {
    final enFiller = RegExp(
      r'\b(um+|uh+|like,|you know,|basically,|actually,|sort of|kind of)\b\s*',
      caseSensitive: false,
    );
    final zhFiller = RegExp(r'(嗯+|呃+|那个[，,]?|就是说[，,]?|然后呢[，,]?)');
    var cleaned = input
        .replaceAll(enFiller, '')
        .replaceAll(zhFiller, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return input.trim();
    final hasCjk = RegExp(r'[\u4E00-\u9FFF]').hasMatch(cleaned);
    if (!hasCjk && RegExp(r'[a-z]').hasMatch(cleaned[0])) {
      cleaned = cleaned[0].toUpperCase() + cleaned.substring(1);
    }
    if (!RegExp(r'[.!?。！？]$').hasMatch(cleaned)) {
      cleaned = hasCjk ? '$cleaned。' : '$cleaned.';
    }
    return cleaned;
  }

  List<String> _extractTakeawaysLocally(
    SessionRecord session,
    List<TranscriptTurn> turns,
  ) {
    final results = <String>[];
    for (final t in turns) {
      if (t.text.trim().length > 24) {
        results.add('${t.speakerName}: ${_shortenSentence(t.text, 130)}');
      }
      if (results.length >= 4) break;
    }
    if (results.isEmpty && session.liveNotes.trim().isNotEmpty) {
      results.addAll(
        session.liveNotes
            .split('\n')
            .map((e) => e.replaceFirst(RegExp(r'^[\-•*]\s*'), '').trim())
            .where((e) => e.isNotEmpty)
            .take(4),
      );
    }
    return results;
  }

  List<ActionItem> _extractActionItemsLocally(
    SessionRecord session,
    List<TranscriptTurn> turns,
    DateTime now,
  ) {
    final items = <ActionItem>[];
    var idx = 0;
    for (final t in turns) {
      final raw = t.text;
      final lower = raw.toLowerCase();
      ActionItemKind? kind;
      if (lower.contains('?') ||
          raw.contains('？') ||
          lower.contains('whether') ||
          lower.contains('confirm if') ||
          raw.contains('是否') ||
          raw.contains('能不能')) {
        kind = ActionItemKind.question;
      } else if (lower.contains('decided') ||
          lower.contains('agreed') ||
          lower.contains('default') ||
          lower.contains('must ') ||
          raw.contains('决定') ||
          raw.contains('确定') ||
          raw.contains('达成一致') ||
          raw.contains('默认采用')) {
        kind = ActionItemKind.decision;
      } else if (lower.contains('follow up') ||
          lower.contains('follow-up') ||
          lower.contains('verify') ||
          lower.contains('check with') ||
          raw.contains('跟进') ||
          raw.contains('确认一下') ||
          raw.contains('核实') ||
          raw.contains('回访')) {
        kind = ActionItemKind.followUp;
      } else if (lower.contains('will ') ||
          lower.contains('need to') ||
          lower.contains('should ') ||
          lower.contains('action') ||
          raw.contains('需要') ||
          raw.contains('负责') ||
          raw.contains('待办') ||
          raw.contains('安排') ||
          raw.contains('完成')) {
        kind = ActionItemKind.task;
      }

      if (kind != null) {
        idx++;
        items.add(
          ActionItem(
            id: 'ai_${session.id}_${now.millisecondsSinceEpoch}_$idx',
            sessionId: session.id,
            projectId: session.projectId,
            kind: kind,
            title: _shortenSentence(t.text, 92),
            owner: t.speakerName,
            sourceQuote: t.text,
            status: kind == ActionItemKind.decision
                ? ActionItemStatus.done
                : ActionItemStatus.open,
            fromSummary: true,
            createdAt: now,
          ),
        );
      }
      if (items.length >= 6) break;
    }
    return items;
  }

  /// The meeting's top keywords (see [extractKeywordsLocally]).
  List<String> _extractTopicsLocally(
    SessionRecord session,
    List<TranscriptTurn> turns,
  ) => [
    for (final (word, _) in extractKeywordsLocally(
      session,
      turns,
      maxKeywords: 4,
    ))
      word,
  ];

  Set<String> _tokenize(String text) {
    final tokens = <String>{};
    for (final w
        in text
            .toLowerCase()
            .split(RegExp(r'[^a-z0-9]+'))
            .where((w) => w.length >= 2)) {
      tokens.add(w);
    }
    // Extract CJK runs and 2-character bigrams so Chinese RAG/search matching
    // works without requiring spaces between Chinese words.
    for (final m in RegExp(r'[\u4E00-\u9FFF]+').allMatches(text)) {
      final seg = m.group(0)!;
      if (seg.length <= 4) {
        tokens.add(seg);
      }
      for (var i = 0; i < seg.length - 1; i++) {
        tokens.add(seg.substring(i, i + 2));
      }
      if (seg.length == 1) {
        tokens.add(seg);
      }
    }
    return tokens;
  }

  String _shortenSentence(String text, int maxLen) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (oneLine.length <= maxLen) return oneLine;
    return '${oneLine.substring(0, maxLen - 3).trim()}...';
  }
}

/// Meeting notes as a model wrote them.
/// A source for a question: a whole meeting, a stretch of a transcript, or
/// part of a document, note or memory.
class _Passage {
  _Passage({
    required this.sourceType,
    required this.sourceId,
    required this.sourceTitle,
    required this.text,
    required this.excerpt,
    this.date,
  });

  final String sourceType;
  final String sourceId;
  final String sourceTitle;

  /// What the model reads.
  final String text;

  /// What the citation shows.
  final String excerpt;

  /// A meeting's date, for the latest-meetings fallback.
  final DateTime? date;
  double score = 0;
}
