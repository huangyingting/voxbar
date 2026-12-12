import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/domain_models.dart';
import 'native_ffi_engine_service.dart';

/// Cooperative cancellation token for streaming AI generations.
class AiStreamCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() {
    _cancelled = true;
  }
}

/// Real-time coaching card surfaced during a live meeting.
class LiveCoachCue {
  const LiveCoachCue({
    required this.kind, // question | objection | reference
    required this.headline,
    required this.suggestion,
    this.sourceTitle = '',
  });

  final String kind;
  final String headline;
  final String suggestion;
  final String sourceTitle;
}

/// Instant catch-up recap of the most recent live meeting turns.
class LiveCatchUpResult {
  const LiveCatchUpResult({
    required this.summary,
    required this.bullets,
    required this.turnCount,
    required this.usedLlm,
    required this.generatedAt,
  });

  final String summary;
  final List<String> bullets;
  final int turnCount;
  final bool usedLlm;
  final DateTime generatedAt;
}

class PrivateAiBlockedException implements Exception {
  const PrivateAiBlockedException(this.providerName);

  final String providerName;

  @override
  String toString() =>
      'Private AI Mode blocked "$providerName". Switch to a local provider (Built-in Local AI, localhost Ollama/LM Studio, or a Trusted Local Host) or disable Private AI Mode in Settings.';
}

class GroundedAnswer {
  const GroundedAnswer({
    required this.content,
    required this.citations,
    required this.modelLabel,
    required this.usedRemoteEndpoint,
    this.actionProposals = const [],
  });

  final String content;
  final List<Citation> citations;
  final String modelLabel;
  final bool usedRemoteEndpoint;
  final List<ChatActionProposal> actionProposals;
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
  });

  final SessionSummary summary;
  final List<ActionItem> extractedItems;
  final bool usedRemoteEndpoint;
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

/// Central AI router that enforces Private AI Mode, supports Ollama, local
/// llama-server (OpenAI-compatible loopback), and BYOK cloud providers, while
/// providing a full offline deterministic intelligence engine when no local
/// inference daemon is reachable.
class AiRouterService {
  AiRouterService({
    http.Client? httpClient,
    this.ffiEngine,
    this.activeLlmModelPathResolver,
  }) : _http = httpClient ?? http.Client();

  final http.Client _http;
  final NativeFfiEngineService? ffiEngine;
  final String? Function(String modelId)? activeLlmModelPathResolver;

  static const int _maxEmbeddingCacheEntries = 256;
  static const int _maxPromptChars = 24000;
  final Map<String, List<double>> _embeddingCache = {};

  void clearEmbeddingCache() => _embeddingCache.clear();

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
    _embeddingCache.clear();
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
      message: provider.type == AiProviderType.builtInLocal
          ? 'Built-in llama-server not running at ${provider.baseUrl} — offline fallback engine active'
          : 'Unreachable at ${provider.baseUrl} — check server or API key',
    );
  }

  /// Resolves the provider for a given task and throws
  /// [PrivateAiBlockedException] if Private AI Mode is active and the selected
  /// provider is not trusted-local.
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
        'builtin-local';
    final selected = providers.firstWhere(
      (p) => p.id == targetId,
      orElse: () => providers.first,
    );
    final enforcePrivate = settings.privateAiMode || sessionPrivateOnly;
    if (enforcePrivate &&
        !selected.isTrustedWithHosts(settings.trustedLocalHosts)) {
      throw PrivateAiBlockedException(selected.name);
    }
    return selected;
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

  /// Checks whether a local Ollama or llama.cpp OpenAI-compatible server is
  /// currently listening on the configured loopback endpoint.
  Future<bool> probeEndpoint(AiProviderProfile provider) async {
    try {
      final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = switch (provider.type) {
        AiProviderType.ollama => Uri.parse('$base/api/tags'),
        AiProviderType.builtInLocal => Uri.parse('$base/health'),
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

  /// Queries Ollama's `/api/ps` endpoint for currently loaded models in VRAM/RAM
  /// (TalkBar parity: Ollama running models inspector).
  Future<List<OllamaRunningModel>> listOllamaRunningModels(
    AiProviderProfile provider,
  ) async {
    try {
      final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final resp = await _http
          .get(Uri.parse('$base/api/ps'))
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final rawModels = (decoded['models'] as List?) ?? const [];
      return rawModels
          .whereType<Map<String, dynamic>>()
          .map(OllamaRunningModel.fromJson)
          .where((m) => m.name.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Requests Ollama to unload [modelName] from memory (`keep_alive: 0`).
  Future<bool> unloadOllamaModel(
    AiProviderProfile provider,
    String modelName,
  ) async {
    if (modelName.trim().isEmpty) return false;
    try {
      final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final resp = await _http
          .post(
            Uri.parse('$base/api/generate'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'model': modelName.trim(), 'keep_alive': 0}),
          )
          .timeout(const Duration(seconds: 5));
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// Computes dense embeddings via the configured local BGE-M3 embedding server
  /// (`/v1/embeddings`), enforcing Private AI Mode & Trusted Local Hosts.
  /// Returns `null` if the embedding server is disabled, blocked, or offline.
  Future<List<List<double>>?> embedTexts(
    List<String> inputs,
    WorkspaceSettings settings,
  ) async {
    if (inputs.isEmpty) return const [];
    final rawBase = settings.embeddingServerUrl.trim();
    if (rawBase.isEmpty) return null;
    if (settings.privateAiMode && !settings.isUrlTrustedLocal(rawBase)) {
      return null;
    }
    final modelKey = settings.activeEmbeddingModelId;
    final resolved = List<List<double>?>.filled(inputs.length, null);
    final missingIndices = <int>[];
    final missingInputs = <String>[];

    for (var i = 0; i < inputs.length; i++) {
      final cacheKey = '$modelKey\x00${inputs[i]}';
      final cached = _embeddingCache.remove(cacheKey);
      if (cached != null) {
        // Re-insert at tail to preserve LRU order.
        _embeddingCache[cacheKey] = cached;
        resolved[i] = cached;
      } else {
        missingIndices.add(i);
        missingInputs.add(inputs[i]);
      }
    }

    if (missingInputs.isEmpty) {
      return [for (final v in resolved) v!];
    }

    final base = rawBase.replaceAll(RegExp(r'/+$'), '');
    final endpoint = base.endsWith('/embeddings')
        ? base
        : base.endsWith('/v1')
        ? '$base/embeddings'
        : '$base/v1/embeddings';
    try {
      final resp = await _http
          .post(
            Uri.parse(endpoint),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'model': modelKey, 'input': missingInputs}),
          )
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      List<dynamic>? rawData;
      if (decoded is Map<String, dynamic>) {
        rawData = decoded['data'] as List?;
      }
      if (rawData == null || rawData.length != missingInputs.length) {
        return null;
      }

      final indexed = <int, List<double>>{};
      for (var i = 0; i < rawData.length; i++) {
        final item = rawData[i];
        if (item is! Map<String, dynamic>) return null;
        final idx = (item['index'] as num?)?.toInt() ?? i;
        final rawEmb = item['embedding'];
        List<dynamic>? vecList;
        if (rawEmb is List && rawEmb.isNotEmpty && rawEmb.first is List) {
          vecList = rawEmb.first as List;
        } else if (rawEmb is List) {
          vecList = rawEmb;
        }
        if (vecList == null || vecList.isEmpty) return null;
        final vec = vecList.map((v) => (v as num).toDouble()).toList();
        if (vec.any((v) => !v.isFinite)) return null;
        indexed[idx] = vec;
      }
      if (indexed.length != missingInputs.length) return null;
      for (var i = 0; i < missingInputs.length; i++) {
        final vec = indexed[i]!;
        final origIdx = missingIndices[i];
        resolved[origIdx] = vec;
        final cacheKey = '$modelKey\x00${missingInputs[i]}';
        _embeddingCache[cacheKey] = vec;
        while (_embeddingCache.length > _maxEmbeddingCacheEntries) {
          _embeddingCache.remove(_embeddingCache.keys.first);
        }
      }
      return [for (var i = 0; i < inputs.length; i++) resolved[i]!];
    } catch (_) {
      return null;
    }
  }

  static double cosineSimilarity(List<double> a, List<double> b) {
    final len = min(a.length, b.length);
    if (len == 0) return 0.0;
    var dot = 0.0;
    var normA = 0.0;
    var normB = 0.0;
    for (var i = 0; i < len; i++) {
      final av = a[i];
      final bv = b[i];
      if (!av.isFinite || !bv.isFinite) return 0.0;
      dot += av * bv;
      normA += av * av;
      normB += bv * bv;
    }
    if (normA <= 0.0 || normB <= 0.0) return 0.0;
    final score = dot / (sqrt(normA) * sqrt(normB));
    return score.isFinite ? score.clamp(-1.0, 1.0) : 0.0;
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
  }) async {
    final isTrusted = provider.isTrustedWithHosts(trustedLocalHosts);
    if (privateMode && !isTrusted) {
      throw PrivateAiBlockedException(provider.name);
    }

    final safeSystem = _truncatePromptContext(systemPrompt, maxChars: 6000);
    final safeUser = _truncatePromptContext(userPrompt);

    // Priority 0: In-process Native llama.cpp FFI for Built-in Local AI
    if (provider.type == AiProviderType.builtInLocal && ffiEngine != null) {
      if (ffiEngine!.lastSnapshot == null) {
        await ffiEngine!.probeAllEnginesAsync();
      }
      if (ffiEngine!.isLlamaFfiReady) {
        final modelPath = activeLlmModelPathResolver?.call(provider.modelId);
        if (modelPath != null && modelPath.isNotEmpty) {
          final ffiResp = await ffiEngine!.generateLlamaCompletion(
            modelPath: modelPath,
            systemPrompt: safeSystem,
            userPrompt: safeUser,
          );
          if (ffiResp != null && ffiResp.text.trim().isNotEmpty) {
            return ffiResp.text.trim();
          }
        }
      }
    }

    final base = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
    try {
      if (provider.type == AiProviderType.ollama) {
        final resp = await _postWithRetry(
          Uri.parse('$base/api/chat'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'model': provider.modelId,
            'stream': false,
            'messages': [
              {'role': 'system', 'content': safeSystem},
              {'role': 'user', 'content': safeUser},
            ],
          }),
          timeout: const Duration(seconds: 25),
        );
        if (resp != null && resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final message = data['message'] as Map<String, dynamic>?;
          final text = message?['content'] as String?;
          if (text != null && text.trim().isNotEmpty) return text.trim();
        }
        return null;
      }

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
            'max_tokens': 1024,
            'system': safeSystem,
            'messages': [
              {'role': 'user', 'content': safeUser},
            ],
          }),
          timeout: const Duration(seconds: 25),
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
            'temperature': 0.2,
            'messages': [
              {'role': 'system', 'content': safeSystem},
              {'role': 'user', 'content': safeUser},
            ],
          }),
          timeout: const Duration(seconds: 25),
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

      // OpenAI-compatible (cloud BYOK, LM Studio, or local llama-server).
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
          'temperature': 0.2,
          'messages': [
            {'role': 'system', 'content': safeSystem},
            {'role': 'user', 'content': safeUser},
          ],
        }),
        timeout: const Duration(seconds: 25),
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

  /// Generates a structured session summary and extracts action items,
  /// follow-ups, open questions, and decisions. Uses the configured live LLM
  /// when reachable (subject to Private AI Mode) and falls back cleanly to the
  /// built-in on-device extractive engine.
  Future<AiSummaryResult> summarizeSession({
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required SessionTemplate template,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String customPromptGuidance = '',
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

    final transcriptText = includedTurns
        .map((t) => '[${t.timestampLabel}] ${t.speakerName}: ${t.text}')
        .join('\n');

    final hasCjkTranscript =
        RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF]').hasMatch(transcriptText) ||
        RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF]').hasMatch(session.title);
    final effectiveLang =
        session.summaryLanguage.isNotEmpty && session.summaryLanguage != 'auto'
        ? session.summaryLanguage
        : (settings.uiLocale.toLowerCase().startsWith('zh') || hasCjkTranscript
              ? (settings.uiLocale == 'zh-TW' ? 'zh-TW' : 'zh-CN')
              : 'auto');
    final useChinese =
        effectiveLang.toLowerCase().startsWith('zh') ||
        effectiveLang.contains('中文');
    final isTraditionalZh =
        effectiveLang == 'zh-TW' || effectiveLang.contains('繁體');

    final lengthDirective = switch (session.summaryLength) {
      'concise' =>
        'Keep the overview to 1 crisp sentence and at most 3 bullet takeaways.',
      'detailed' => 'Write a thorough 4-5 sentence overview and 6-8 detailed bullet takeaways.',
      _ => 'Write a 2-3 sentence executive overview followed by 4-5 bullet takeaways.',
    };
    final languageDirective = effectiveLang != 'auto'
        ? (isTraditionalZh
              ? ' Write the entire summary in Traditional Chinese (繁體中文).'
              : useChinese
              ? ' Write the entire summary in Simplified Chinese (简体中文).'
              : ' Write the entire summary in $effectiveLang.')
        : '';
    final customDirective = customPromptGuidance.trim().isNotEmpty
        ? '\nCustom Template Guidance: ${customPromptGuidance.trim()}'
        : '';

    String? llmText;
    if (transcriptText.isNotEmpty) {
      llmText = await _tryChatCompletion(
        provider: provider,
        privateMode: settings.privateAiMode || session.privateAiOnly,
        trustedLocalHosts: settings.trustedLocalHosts,
        systemPrompt:
            'You are VoxBar, a concise local-first meeting analyst. Summarize transcripts clearly using the requested template sections without fabricating facts.$languageDirective',
        userPrompt:
            'Session: ${session.title}\nTemplate: ${template.name} (${template.sections.join(", ")})$customDirective\nPrep Notes: ${session.prepNotes}\nLive Notes: ${session.liveNotes}\n\nTranscript:\n$transcriptText\n\n$lengthDirective',
      );
    }

    final now = DateTime.now();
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

    if (llmText != null) {
      final lines = llmText
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      final bullets = lines
          .where(
            (l) => l.startsWith('-') || l.startsWith('•') || l.startsWith('*'),
          )
          .map((l) => l.replaceFirst(RegExp(r'^[\-•*]\s*'), ''))
          .take(maxBullets)
          .toList();
      final overviewLines = lines
          .where(
            (l) =>
                !l.startsWith('-') &&
                !l.startsWith('•') &&
                !l.startsWith('*') &&
                !l.startsWith('#'),
          )
          .toList();

      return AiSummaryResult(
        summary: SessionSummary(
          overview: overviewLines.isNotEmpty
              ? overviewLines.join(' ')
              : llmText,
          takeaways: bullets.isNotEmpty
              ? bullets
              : _extractTakeawaysLocally(
                  session,
                  includedTurns,
                ).take(maxBullets).toList(),
          decisions: decisions,
          topics: topics,
          templateName: template.name,
          summaryLength: session.summaryLength,
          summaryLanguage: session.summaryLanguage,
          generatedBy: '${provider.name} · ${provider.modelId}',
          updatedAt: now,
        ),
        extractedItems: extractedItems,
        usedRemoteEndpoint: !provider.isTrustedLocal,
      );
    }

    // Built-in offline extractive fallback (runs 100% locally with zero network).
    final allTakeaways = _extractTakeawaysLocally(session, includedTurns);
    final takeaways = allTakeaways.take(maxBullets).toList();
    final activeSpeakers = session.speakers
        .where((s) => !s.isExcluded)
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
    );
  }

  /// Regenerates a single summary section (`overview` | `takeaways` | `decisions`).
  Future<SessionSummary> regenerateSummarySection({
    required SessionRecord session,
    required List<TranscriptTurn> turns,
    required String section,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      sessionPrivateOnly: session.privateAiOnly,
    );
    final existing =
        session.summary ??
        SessionSummary(
          overview: '',
          takeaways: const [],
          decisions: const [],
          topics: session.topics,
          templateName: session.templateId,
          summaryLength: session.summaryLength,
          summaryLanguage: session.summaryLanguage,
          generatedBy: provider.name,
          updatedAt: DateTime.now(),
        );
    final transcriptText = turns
        .map((t) => '[${t.timestampLabel}] ${t.speakerName}: ${t.text}')
        .join('\n');
    final hasCjk =
        RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF]').hasMatch(transcriptText) ||
        RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF]').hasMatch(session.title);
    final effectiveLang =
        session.summaryLanguage.isNotEmpty && session.summaryLanguage != 'auto'
        ? session.summaryLanguage
        : (settings.uiLocale.toLowerCase().startsWith('zh') || hasCjk
              ? (settings.uiLocale == 'zh-TW' ? 'zh-TW' : 'zh-CN')
              : 'auto');
    final langHint = effectiveLang != 'auto'
        ? (effectiveLang == 'zh-TW'
              ? ' Respond in Traditional Chinese (繁體中文).'
              : effectiveLang.toLowerCase().startsWith('zh')
              ? ' Respond in Simplified Chinese (简体中文).'
              : ' Respond in $effectiveLang.')
        : '';

    String? llmText;
    if (transcriptText.isNotEmpty) {
      llmText = await _tryChatCompletion(
        provider: provider,
        privateMode: settings.privateAiMode || session.privateAiOnly,
        trustedLocalHosts: settings.trustedLocalHosts,
        systemPrompt:
            'You are VoxBar. Regenerate ONLY the "$section" section concisely from the transcript without inventing facts.$langHint',
        userPrompt:
            'Session: ${session.title}\nLength: ${session.summaryLength}\nTranscript:\n$transcriptText\n\nReturn only the regenerated $section.',
      );
    }

    final now = DateTime.now();
    if (section == 'overview') {
      final fallback = turns.isEmpty
          ? 'Updated overview for "${session.title}" (no included transcript turns).'
          : 'Refreshed synthesis of ${turns.length} turns in "${session.title}": ${_shortenSentence(turns.first.text, 140)}';
      return existing.copyWith(
        overview: (llmText != null && llmText.trim().isNotEmpty)
            ? llmText.trim()
            : fallback,
        updatedAt: now,
      );
    }
    if (section == 'takeaways') {
      final parsed = llmText
          ?.split('\n')
          .map((l) => l.trim().replaceFirst(RegExp(r'^[-*•]\s*'), ''))
          .where((l) => l.isNotEmpty)
          .toList();
      final fallback = _extractTakeawaysLocally(session, turns);
      return existing.copyWith(
        takeaways: (parsed != null && parsed.isNotEmpty) ? parsed : fallback,
        updatedAt: now,
      );
    }
    if (section == 'decisions') {
      final parsed = llmText
          ?.split('\n')
          .map((l) => l.trim().replaceFirst(RegExp(r'^[-*•]\s*'), ''))
          .where((l) => l.isNotEmpty)
          .toList();
      final fallback = _extractActionItemsLocally(session, turns, now)
          .where((e) => e.kind == ActionItemKind.decision)
          .map((e) => e.title)
          .toList();
      return existing.copyWith(
        decisions: (parsed != null && parsed.isNotEmpty) ? parsed : fallback,
        updatedAt: now,
      );
    }
    return existing.copyWith(updatedAt: now);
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
    for (final topic in session.topics) {
      if (topic.trim().length >= 3) {
        counts[topic.trim()] = (counts[topic.trim()] ?? 0.0) + 2.0;
      }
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
      if (lower.contains('decided') ||
          lower.contains('agreed') ||
          lower.contains('must ') ||
          lower.contains('default') ||
          raw.contains('决定') ||
          raw.contains('确定') ||
          raw.contains('默认') ||
          raw.contains('达成一致')) {
        addCandidate(
          entityType: SuggestionEntityType.memory,
          category: KnowledgeCategory.decision,
          title: _shortenSentence(turn.text, 74),
          detail: turn.text,
          rationale: 'Detected a team decision from ${turn.speakerName}.',
          quote: turn.text,
        );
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

  /// Answers a question grounded strictly in the selected sessions, documents,
  /// notes, and knowledge cards, returning inline `[#n]` citations and optional
  /// actionable proposals.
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
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.groundedChat,
      overrideProviderId: overrideProviderId,
    );

    final queryTokens = _tokenize(question);
    final candidates = <_RagCandidate>[];

    if (groundingMode != 'assistant' ||
        sessions.isNotEmpty ||
        documents.isNotEmpty ||
        notes.isNotEmpty ||
        cards.isNotEmpty) {
      for (final session in sessions) {
        final excludedSpeakerIds = session.speakers
            .where((s) => s.isExcluded)
            .map((s) => s.id)
            .toSet();
        final turns = (turnsBySession[session.id] ?? const []).where(
          (t) => !t.isExcluded && !excludedSpeakerIds.contains(t.speakerId),
        );
        for (final turn in turns) {
          final searchable = '${session.title} ${turn.text}';
          candidates.add(
            _RagCandidate(
              searchableText: searchable,
              lexicalScore: _overlapScore(queryTokens, searchable),
              sourceBonus: 0.15,
              sourceType: 'session',
              sourceId: session.id,
              sourceTitle: session.title,
              speaker: turn.speakerName,
              excerpt: turn.text,
            ),
          );
        }
        if (session.summary != null) {
          final text =
              '${session.summary!.overview} ${session.summary!.takeaways.join(" ")}';
          final searchable = '${session.title} $text';
          candidates.add(
            _RagCandidate(
              searchableText: searchable,
              lexicalScore: _overlapScore(queryTokens, searchable),
              sourceBonus: 0.0,
              sourceType: 'session',
              sourceId: session.id,
              sourceTitle: session.title,
              excerpt: session.summary!.overview,
            ),
          );
        }
      }
    }

    for (final card in cards) {
      final searchable =
          '${card.title} ${card.body} ${card.keywords.join(" ")}';
      candidates.add(
        _RagCandidate(
          searchableText: searchable,
          lexicalScore: _overlapScore(queryTokens, searchable),
          sourceBonus: 0.2,
          sourceType: 'knowledge_card',
          sourceId: card.id,
          sourceTitle: card.title,
          excerpt: card.body,
        ),
      );
    }

    for (final doc in documents) {
      final searchable = '${doc.title} ${doc.content}';
      candidates.add(
        _RagCandidate(
          searchableText: searchable,
          lexicalScore: _overlapScore(queryTokens, searchable),
          sourceBonus: 0.1,
          sourceType: 'document',
          sourceId: doc.id,
          sourceTitle: doc.title,
          excerpt: _shortenSentence(doc.content, 200),
        ),
      );
    }

    for (final note in notes) {
      final searchable = '${note.title} ${note.content}';
      candidates.add(
        _RagCandidate(
          searchableText: searchable,
          lexicalScore: _overlapScore(queryTokens, searchable),
          sourceBonus: 0.0,
          sourceType: 'note',
          sourceId: note.id,
          sourceTitle: note.title,
          excerpt: _shortenSentence(note.content, 200),
        ),
      );
    }

    // Attempt BGE-M3 dense vector embeddings for hybrid semantic + lexical RAG
    // (TalkBar parity: 0.65 cosine + 0.35 keyword overlap).
    var usedVectorHybrid = false;
    final scoredChunks = <_ScoredSource>[];
    if (candidates.isNotEmpty) {
      // Bound embedding batch size to 48 candidates prioritized by lexical hit.
      final sortedForEmbed = List<_RagCandidate>.from(candidates)
        ..sort((a, b) => b.lexicalScore.compareTo(a.lexicalScore));
      final embedPool = sortedForEmbed.take(48).toList();
      final vectors = await embedTexts([
        question,
        ...embedPool.map((c) => _shortenSentence(c.searchableText, 512)),
      ], settings);

      if (vectors != null && vectors.length == embedPool.length + 1) {
        usedVectorHybrid = true;
        final queryVec = vectors.first;
        for (var i = 0; i < embedPool.length; i++) {
          final cand = embedPool[i];
          final cos = max(0.0, cosineSimilarity(queryVec, vectors[i + 1]));
          if (cos >= 0.25 || cand.lexicalScore > 0) {
            final hybridScore =
                (0.65 * cos) + (0.35 * cand.lexicalScore) + cand.sourceBonus;
            scoredChunks.add(
              _ScoredSource(
                score: hybridScore,
                sourceType: cand.sourceType,
                sourceId: cand.sourceId,
                sourceTitle: cand.sourceTitle,
                speaker: cand.speaker,
                excerpt: cand.excerpt,
              ),
            );
          }
        }
      } else {
        for (final cand in candidates) {
          if (cand.lexicalScore > 0) {
            scoredChunks.add(
              _ScoredSource(
                score: cand.lexicalScore + cand.sourceBonus,
                sourceType: cand.sourceType,
                sourceId: cand.sourceId,
                sourceTitle: cand.sourceTitle,
                speaker: cand.speaker,
                excerpt: cand.excerpt,
              ),
            );
          }
        }
      }
    }

    scoredChunks.sort((a, b) => b.score.compareTo(a.score));
    final top = scoredChunks.take(4).toList();
    final citations = <Citation>[];
    for (var i = 0; i < top.length; i++) {
      final s = top[i];
      citations.add(
        Citation(
          index: i + 1,
          sourceType: s.sourceType,
          sourceId: s.sourceId,
          sourceTitle: s.sourceTitle,
          speaker: s.speaker ?? '',
          excerpt: s.excerpt,
        ),
      );
    }

    if (citations.isEmpty) {
      if (groundingMode == 'assistant') {
        final skillPrefix = activeSkill != null
            ? 'Apply skill "${activeSkill.name}": ${activeSkill.promptTemplate}\n\n'
            : '';
        final llmReply = await _tryChatCompletion(
          provider: provider,
          privateMode: settings.privateAiMode,
          trustedLocalHosts: settings.trustedLocalHosts,
          systemPrompt:
              '${skillPrefix}You are VoxBar Assistant, a helpful local-first AI assistant. Answer clearly and concisely.',
          userPrompt: question,
        );
        if (llmReply != null) {
          return GroundedAnswer(
            content: llmReply,
            citations: const [],
            modelLabel: '${provider.name} · ${provider.modelId} (Assistant)',
            usedRemoteEndpoint: !provider.isTrustedWithHosts(
              settings.trustedLocalHosts,
            ),
            actionProposals: proposeChatActions(
              question: question,
              answerText: llmReply,
            ),
          );
        }
        return GroundedAnswer(
          content:
              'Assistant Mode (offline fallback): Start the local Qwen3.5 runtime or Ollama in Settings → Models Hub for open-ended reasoning on "$question", or switch to Workspace/Sources mode for cited answers.',
          citations: const [],
          modelLabel: '${provider.name} · Assistant Mode',
          usedRemoteEndpoint: false,
        );
      }

      final modeHint = groundingMode == 'sources'
          ? 'Sources Only mode is active: attach relevant sessions, notes, or documents to this thread.'
          : 'Try attaching additional sessions, notes, or turning on All Knowledge.';
      return GroundedAnswer(
        content:
            'I could not find matching evidence in the scoped workspace sources for "$question". $modeHint',
        citations: const [],
        modelLabel: '${provider.name} · Grounded Retrieval ($groundingMode)',
        usedRemoteEndpoint: false,
      );
    }

    final contextBlock = citations
        .map(
          (c) =>
              '[#${c.index}] (${c.sourceType}) ${c.sourceTitle}${c.speaker.isNotEmpty ? " — ${c.speaker}" : ""}: ${c.excerpt}',
        )
        .join('\n\n');

    final skillPrefix = activeSkill != null
        ? 'Apply skill "${activeSkill.name}": ${activeSkill.promptTemplate}\n\n'
        : '';
    final llmReply = await _tryChatCompletion(
      provider: provider,
      privateMode: settings.privateAiMode,
      trustedLocalHosts: settings.trustedLocalHosts,
      systemPrompt:
          '${skillPrefix}You are VoxBar Grounded Chat. Answer ONLY using the numbered workspace sources below, citing facts with [#1], [#2], etc.',
      userPrompt: 'Sources:\n$contextBlock\n\nQuestion: $question',
    );

    if (llmReply != null) {
      final proposals = proposeChatActions(
        question: question,
        answerText: llmReply,
        citations: citations,
      );
      return GroundedAnswer(
        content: llmReply,
        citations: citations,
        modelLabel: usedVectorHybrid
            ? '${provider.name} · ${provider.modelId} (BGE-M3 Hybrid)'
            : '${provider.name} · ${provider.modelId}',
        usedRemoteEndpoint: !provider.isTrustedWithHosts(
          settings.trustedLocalHosts,
        ),
        actionProposals: proposals,
      );
    }

    final buffer = StringBuffer(
      activeSkill != null
          ? 'Using **${activeSkill.name}** on your local workspace sources:\n\n'
          : 'Based on your local workspace sources, here is what was recorded:\n\n',
    );
    for (final c in citations) {
      final prefix = c.speaker.isNotEmpty ? '**${c.speaker}** noted: ' : '';
      buffer.writeln('• $prefix${c.excerpt} [#${c.index}]');
    }
    final content = buffer.toString().trim();
    final proposals = proposeChatActions(
      question: question,
      answerText: content,
      citations: citations,
    );
    return GroundedAnswer(
      content: content,
      citations: citations,
      modelLabel: usedVectorHybrid
          ? '${provider.name} · BGE-M3 Hybrid Grounded'
          : '${provider.name} · On-Device Grounded',
      usedRemoteEndpoint: false,
      actionProposals: proposals,
    );
  }

  /// Extracts one-click chat action proposals (Create Task / Save Note / Save
  /// Memory) matching TalkBar's grounded chat workflow.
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

  /// Polishes raw voice dictation according to TalkBar's 6 dictation styles
  /// (`clean`, `concise`, `formal`, `bulletPoints`, `email`, `raw`).
  Future<String> polishDictation({
    required String rawText,
    required DictationStyle style,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty || style == DictationStyle.raw) return trimmed;

    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.dictationPolish,
    );

    final styleInstruction = switch (style) {
      DictationStyle.clean => 'Remove filler words (um, uh, like, you know), fix grammar and punctuation, preserve original meaning.',
      DictationStyle.concise =>
        'Tighten into a crisp, short version removing repetition and fillers.',
      DictationStyle.formal => 'Rewrite in clear, polished professional prose suitable for executive communication.',
      DictationStyle.bulletPoints =>
        'Convert into clean Markdown bullet points capturing every key point.',
      DictationStyle.email => 'Format as a concise, ready-to-send email with Subject, greeting, body, and sign-off.',
      DictationStyle.raw => 'Return unchanged.',
    };

    final llm = await _tryChatCompletion(
      provider: provider,
      privateMode: settings.privateAiMode,
      trustedLocalHosts: settings.trustedLocalHosts,
      systemPrompt:
          'You are VoxBar Voice Dictation Polisher. $styleInstruction',
      userPrompt: trimmed,
    );
    if (llm != null && llm.trim().isNotEmpty) return llm.trim();

    // Deterministic offline fallback
    final cleaned = _cleanSpokenText(trimmed);
    switch (style) {
      case DictationStyle.raw:
        return trimmed;
      case DictationStyle.clean:
        return cleaned;
      case DictationStyle.concise:
        final sentences = cleaned
            .split(RegExp(r'(?<=[.!?])\s+'))
            .where((s) => s.trim().isNotEmpty)
            .toList();
        if (sentences.length <= 2) return cleaned;
        return '${sentences.first} ${sentences.last}';
      case DictationStyle.formal:
        return cleaned
            .replaceAll(RegExp(r"\bcan't\b", caseSensitive: false), 'cannot')
            .replaceAll(RegExp(r"\bwon't\b", caseSensitive: false), 'will not')
            .replaceAll(RegExp(r"\bdon't\b", caseSensitive: false), 'do not')
            .replaceAll(RegExp(r"\blet's\b", caseSensitive: false), 'let us');
      case DictationStyle.bulletPoints:
        final parts = cleaned
            .split(RegExp(r'(?<=[.!?])\s+|\s*;\s*|\s+and then\s+'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        return parts.map((p) => '- $p').join('\n');
      case DictationStyle.email:
        final subject = _shortenSentence(
          cleaned,
          52,
        ).replaceAll(RegExp(r'[.!?]$'), '');
        return 'Subject: $subject\n\nHi team,\n\n$cleaned\n\nBest regards,\n${settings.userName}';
    }
  }

  /// Runs TalkBar's Notes AI transformations (`notes-ai:*` commands).
  Future<String> runNotesAiAction({
    required NotesAiAction action,
    required String noteTitle,
    required String noteContent,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    String targetLanguage = 'Spanish',
  }) async {
    final trimmed = noteContent.trim();
    if (trimmed.isEmpty) return noteContent;

    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.notesAi,
    );

    final instruction = switch (action) {
      NotesAiAction.improve => 'Improve clarity, structure, and grammar while keeping all factual details.',
      NotesAiAction.concise => 'Make the note significantly more concise without losing decisions or tasks.',
      NotesAiAction.expand => 'Expand into a well-structured document with clear Markdown headings and next steps.',
      NotesAiAction.actionItems => 'Extract all concrete tasks and follow-ups as a Markdown checklist (- [ ] ...).',
      NotesAiAction.summarize => 'Write a crisp 2-3 sentence executive summary followed by key bullet points.',
      NotesAiAction.toneProfessional =>
        'Rewrite in a polished, formal business tone.',
      NotesAiAction.toneCasual =>
        'Rewrite in a friendly, approachable, conversational tone.',
      NotesAiAction.translate =>
        'Translate the note accurately into $targetLanguage while preserving Markdown formatting.',
    };

    final llm = await _tryChatCompletion(
      provider: provider,
      privateMode: settings.privateAiMode,
      trustedLocalHosts: settings.trustedLocalHosts,
      systemPrompt: 'You are VoxBar Notes AI. $instruction',
      userPrompt: 'Title: $noteTitle\n\n$trimmed',
    );
    if (llm != null && llm.trim().isNotEmpty) return llm.trim();

    // Deterministic offline fallback
    final lines = trimmed
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    switch (action) {
      case NotesAiAction.improve:
        return lines.map(_cleanSpokenText).join('\n\n');
      case NotesAiAction.concise:
        final top = lines
            .take(4)
            .map((l) => _shortenSentence(l, 110))
            .join('\n');
        return '## Key Points\n$top';
      case NotesAiAction.expand:
        return '# $noteTitle\n\n## Overview\n$trimmed\n\n## Next Steps\n- [ ] Review and confirm open items with stakeholders\n- [ ] Share updated summary with the team';
      case NotesAiAction.actionItems:
        final items = lines
            .where((l) => !l.startsWith('#'))
            .take(6)
            .map(
              (l) =>
                  '- [ ] ${l.replaceFirst(RegExp(r'^[-*•]\s*(\[[ xX]\]\s*)?'), '')}',
            )
            .join('\n');
        return '## Extracted Action Items\n${items.isEmpty ? "- [ ] Follow up on $noteTitle" : items}';
      case NotesAiAction.summarize:
        final first = lines.isNotEmpty
            ? _shortenSentence(lines.first, 140)
            : noteTitle;
        final bullets = lines
            .skip(1)
            .take(3)
            .map((l) => '- ${_shortenSentence(l, 100)}')
            .join('\n');
        return '## Summary\n$first${bullets.isNotEmpty ? "\n\n$bullets" : ""}';
      case NotesAiAction.toneProfessional:
        return _cleanSpokenText(trimmed)
            .replaceAll(RegExp(r"\bcan't\b", caseSensitive: false), 'cannot')
            .replaceAll(RegExp(r"\bwon't\b", caseSensitive: false), 'will not')
            .replaceAll(RegExp(r"\bdon't\b", caseSensitive: false), 'do not');
      case NotesAiAction.toneCasual:
        return 'Quick update on $noteTitle:\n\n$trimmed\n\nLet me know what you think!';
      case NotesAiAction.translate:
        return '[$targetLanguage translation — connect local Qwen3.5 / Ollama for full neural translation]\n\n$trimmed';
    }
  }

  /// Executes a reusable [SkillDefinition] prompt over arbitrary context text.
  Future<String> runSkill({
    required SkillDefinition skill,
    required String contextText,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) async {
    final provider = resolveProvider(
      settings: settings,
      providers: providers,
      operation: AiOperation.skillRun,
    );

    final llm = await _tryChatCompletion(
      provider: provider,
      privateMode: settings.privateAiMode,
      trustedLocalHosts: settings.trustedLocalHosts,
      systemPrompt:
          'You are VoxBar executing skill "${skill.name}". Follow the skill instructions strictly using only the provided workspace context.',
      userPrompt:
          'Skill instructions:\n${skill.promptTemplate}\n\nWorkspace context:\n$contextText',
    );
    if (llm != null && llm.trim().isNotEmpty) return llm.trim();

    final lines = contextText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .take(6)
        .toList();
    final bullets = lines
        .map((l) => '- ${_shortenSentence(l, 120)}')
        .join('\n');
    return '## ${skill.name}\n\n*Generated locally (${provider.name})*\n\n${bullets.isEmpty ? "No matching context lines supplied." : bullets}';
  }

  /// Generates a Daily, Weekly, Pre-Meeting, or Project Brief from workspace data.
  Future<String> generateBrief({
    required BriefPreset preset,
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
      ..writeln('Sessions (${sessions.length}):')
      ..writeln(
        sessions
            .take(5)
            .map((s) => '- ${s.title}: ${s.summary?.overview ?? s.liveNotes}')
            .join('\n'),
      )
      ..writeln('\nCalendar events (${calendarEvents.length}):')
      ..writeln(
        calendarEvents
            .take(5)
            .map((e) => '- ${e.title} (${e.startsAt.toIso8601String()})')
            .join('\n'),
      )
      ..writeln('\nOpen tasks (${openTasks.length}):')
      ..writeln(
        openTasks
            .take(8)
            .map((t) => '- [${t.priority.label}] ${t.title} (${t.owner})')
            .join('\n'),
      )
      ..writeln('\nKnowledge cards (${knowledgeCards.length}):')
      ..writeln(
        knowledgeCards.take(5).map((k) => '- ${k.title}: ${k.body}').join('\n'),
      );

    final llm = await _tryChatCompletion(
      provider: provider,
      privateMode: settings.privateAiMode,
      trustedLocalHosts: settings.trustedLocalHosts,
      systemPrompt:
          'You are VoxBar Brief Generator. Write a structured Markdown brief with sections: ${preset.sections.join(", ")}. Stay strictly grounded in the provided data.',
      userPrompt: rawContext.toString(),
    );
    if (llm != null && llm.trim().isNotEmpty) return llm.trim();

    final out = StringBuffer()
      ..writeln('# ${preset.name}')
      ..writeln()
      ..writeln('*Generated locally for ${settings.workspaceName}*')
      ..writeln();

    for (final section in preset.sections) {
      out.writeln('## $section');
      final low = section.toLowerCase();
      if (low.contains('schedule') ||
          low.contains('meeting') ||
          low.contains('context')) {
        if (calendarEvents.isEmpty) {
          out.writeln('- No upcoming calendar events scheduled.');
        } else {
          for (final e in calendarEvents.take(4)) {
            out.writeln(
              '- **${e.title}** (${e.attendees.isEmpty ? "Solo" : e.attendees.join(", ")})',
            );
          }
        }
      } else if (low.contains('priority') ||
          low.contains('task') ||
          low.contains('follow') ||
          low.contains('commitment')) {
        if (openTasks.isEmpty) {
          out.writeln('- All tracked tasks are currently completed.');
        } else {
          for (final t in openTasks.take(5)) {
            out.writeln(
              '- [ ] **[${t.priority.label}]** ${t.title}${t.owner.isNotEmpty ? " (@${t.owner})" : ""}',
            );
          }
        }
      } else if (low.contains('decision') ||
          low.contains('win') ||
          low.contains('summary')) {
        if (decisions.isEmpty && sessions.isEmpty) {
          out.writeln('- No recent decisions recorded yet.');
        } else {
          for (final d in decisions) {
            out.writeln('- ${d.title}');
          }
          for (final s in sessions.take(2)) {
            if (s.summary != null) {
              out.writeln(
                '- **${s.title}:** ${_shortenSentence(s.summary!.overview, 110)}',
              );
            }
          }
        }
      } else if (low.contains('question') ||
          low.contains('risk') ||
          low.contains('blocker')) {
        if (questions.isEmpty) {
          out.writeln('- No unresolved questions or blockers flagged.');
        } else {
          for (final q in questions) {
            out.writeln('- ${q.title}');
          }
        }
      } else {
        for (final k in knowledgeCards.take(3)) {
          out.writeln('- **${k.title}:** ${_shortenSentence(k.body, 100)}');
        }
      }
      out.writeln();
    }
    return out.toString().trim();
  }

  /// Translates a transcript turn or snippet into [targetLanguage].
  Future<String?> translateText({
    required String text,
    required String targetLanguage,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) async {
    if (text.trim().isEmpty || targetLanguage.trim().isEmpty) return null;
    try {
      final provider = resolveProvider(
        settings: settings,
        providers: providers,
        operation: AiOperation.translation,
      );
      final llm = await _tryChatCompletion(
        provider: provider,
        privateMode: settings.privateAiMode,
        trustedLocalHosts: settings.trustedLocalHosts,
        systemPrompt:
            'Translate the text faithfully into $targetLanguage. Return only the translation.',
        userPrompt: text.trim(),
      );
      if (llm != null && llm.trim().isNotEmpty) return llm.trim();
      return '[$targetLanguage] ${text.trim()}';
    } on PrivateAiBlockedException {
      return null;
    }
  }

  /// Streams tokens from the resolved LLM provider using OpenAI-compatible SSE
  /// or Ollama NDJSON streaming, with graceful chunked fallback for FFI or
  /// non-streaming endpoints. Returns an empty stream if no live provider is
  /// reachable (caller falls back to local deterministic output).
  Stream<String> streamChatCompletion({
    required AiProviderProfile provider,
    required bool privateMode,
    required List<String> trustedLocalHosts,
    required String systemPrompt,
    required String userPrompt,
    AiStreamCancelToken? cancelToken,
  }) async* {
    if (privateMode && !provider.isTrustedWithHosts(trustedLocalHosts)) {
      throw PrivateAiBlockedException(provider.name);
    }

    // Built-in FFI / Anthropic -> run single-shot then stream smoothly in chunks.
    if (provider.type == AiProviderType.builtInLocal && ffiEngine != null) {
      if (ffiEngine!.lastSnapshot == null) {
        await ffiEngine!.probeAllEnginesAsync();
      }
      if (ffiEngine!.isLlamaFfiReady) {
        final full = await _tryChatCompletion(
          provider: provider,
          privateMode: privateMode,
          trustedLocalHosts: trustedLocalHosts,
          systemPrompt: systemPrompt,
          userPrompt: userPrompt,
        );
        if (full != null && full.isNotEmpty) {
          yield* _chunkTextStream(full, cancelToken: cancelToken);
          return;
        }
      }
    }

    if (provider.type == AiProviderType.anthropic) {
      final full = await _tryChatCompletion(
        provider: provider,
        privateMode: privateMode,
        trustedLocalHosts: trustedLocalHosts,
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
      );
      if (full != null && full.isNotEmpty) {
        yield* _chunkTextStream(full, cancelToken: cancelToken);
      }
      return;
    }

    if (!provider.isLocal &&
        provider.apiKey.trim().isEmpty &&
        provider.type != AiProviderType.ollama &&
        provider.type != AiProviderType.builtInLocal) {
      return;
    }

    final base = provider.baseUrl.replaceAll(RegExp(r'/$'), '');
    final isOllama = provider.type == AiProviderType.ollama;
    final isAzure = provider.type == AiProviderType.azureOpenAi;
    final uri = isOllama
        ? Uri.parse('$base/api/chat')
        : isAzure
        ? resolveAzureOpenAiChatUri(base, provider.modelId)
        : Uri.parse(
            base.endsWith('/v1')
                ? '$base/chat/completions'
                : '$base/v1/chat/completions',
          );

    final req = http.Request('POST', uri)
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = isOllama
          ? 'application/x-ndjson'
          : 'text/event-stream';
    if (isAzure && provider.apiKey.trim().isNotEmpty) {
      req.headers['api-key'] = provider.apiKey.trim();
    } else if (!isOllama && provider.apiKey.trim().isNotEmpty) {
      req.headers['Authorization'] = 'Bearer ${provider.apiKey.trim()}';
    }
    req.body = jsonEncode({
      if (!isAzure) 'model': provider.modelId,
      'stream': true,
      if (!isOllama) 'temperature': 0.25,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userPrompt},
      ],
    });

    try {
      final streamed = await _http
          .send(req)
          .timeout(const Duration(seconds: 12));
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        return;
      }

      final lineStream = streamed.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final rawLine in lineStream) {
        if (cancelToken?.isCancelled ?? false) break;
        final line = rawLine.trim();
        if (line.isEmpty) continue;

        if (isOllama) {
          try {
            final obj = jsonDecode(line) as Map<String, dynamic>;
            final msg = obj['message'] as Map<String, dynamic>?;
            final delta = msg?['content'] as String?;
            if (delta != null && delta.isNotEmpty) {
              yield delta;
            }
            if (obj['done'] == true) break;
          } catch (_) {
            // Ignore malformed NDJSON chunk.
          }
        } else {
          if (!line.startsWith('data:')) continue;
          final payload = line.substring(5).trim();
          if (payload == '[DONE]') break;
          try {
            final obj = jsonDecode(payload) as Map<String, dynamic>;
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
      }
    } catch (_) {
      // Network unreachable -> caller falls back cleanly.
    }
  }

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

  /// Streaming variant of [answerGroundedQuestion]. Immediately emits retrieved
  /// citations via [onCitationsReady], streams answer tokens via [onToken],
  /// respects [cancelToken], and returns the complete [GroundedAnswer].
  Future<GroundedAnswer> streamGroundedQuestion({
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

    final queryTokens = _tokenize(question);
    final candidates = <_RagCandidate>[];

    if (groundingMode != 'assistant' ||
        sessions.isNotEmpty ||
        documents.isNotEmpty ||
        notes.isNotEmpty ||
        cards.isNotEmpty) {
      for (final session in sessions) {
        final excludedSpeakerIds = session.speakers
            .where((s) => s.isExcluded)
            .map((s) => s.id)
            .toSet();
        final turns = (turnsBySession[session.id] ?? const []).where(
          (t) => !t.isExcluded && !excludedSpeakerIds.contains(t.speakerId),
        );
        for (final turn in turns) {
          final searchable = '${session.title} ${turn.text}';
          candidates.add(
            _RagCandidate(
              searchableText: searchable,
              lexicalScore: _overlapScore(queryTokens, searchable),
              sourceBonus: 0.15,
              sourceType: 'session',
              sourceId: session.id,
              sourceTitle: session.title,
              speaker: turn.speakerName,
              excerpt: turn.text,
            ),
          );
        }
        if (session.summary != null) {
          final text =
              '${session.summary!.overview} ${session.summary!.takeaways.join(" ")}';
          final searchable = '${session.title} $text';
          candidates.add(
            _RagCandidate(
              searchableText: searchable,
              lexicalScore: _overlapScore(queryTokens, searchable),
              sourceBonus: 0.0,
              sourceType: 'session',
              sourceId: session.id,
              sourceTitle: session.title,
              excerpt: session.summary!.overview,
            ),
          );
        }
      }
    }

    for (final card in cards) {
      final searchable =
          '${card.title} ${card.body} ${card.keywords.join(" ")}';
      candidates.add(
        _RagCandidate(
          searchableText: searchable,
          lexicalScore: _overlapScore(queryTokens, searchable),
          sourceBonus: 0.2,
          sourceType: 'knowledge_card',
          sourceId: card.id,
          sourceTitle: card.title,
          excerpt: card.body,
        ),
      );
    }

    for (final doc in documents) {
      final searchable = '${doc.title} ${doc.content}';
      candidates.add(
        _RagCandidate(
          searchableText: searchable,
          lexicalScore: _overlapScore(queryTokens, searchable),
          sourceBonus: 0.1,
          sourceType: 'document',
          sourceId: doc.id,
          sourceTitle: doc.title,
          excerpt: _shortenSentence(doc.content, 200),
        ),
      );
    }

    for (final note in notes) {
      final searchable = '${note.title} ${note.content}';
      candidates.add(
        _RagCandidate(
          searchableText: searchable,
          lexicalScore: _overlapScore(queryTokens, searchable),
          sourceBonus: 0.0,
          sourceType: 'note',
          sourceId: note.id,
          sourceTitle: note.title,
          excerpt: _shortenSentence(note.content, 200),
        ),
      );
    }

    var usedVectorHybrid = false;
    final scoredChunks = <_ScoredSource>[];
    if (candidates.isNotEmpty) {
      final sortedForEmbed = List<_RagCandidate>.from(candidates)
        ..sort((a, b) => b.lexicalScore.compareTo(a.lexicalScore));
      final embedPool = sortedForEmbed.take(48).toList();
      final vectors = await embedTexts([
        question,
        ...embedPool.map((c) => _shortenSentence(c.searchableText, 512)),
      ], settings);
      if (vectors != null && vectors.length == embedPool.length + 1) {
        usedVectorHybrid = true;
        final queryVec = vectors.first;
        for (var i = 0; i < embedPool.length; i++) {
          final cand = embedPool[i];
          final cos = max(0.0, cosineSimilarity(queryVec, vectors[i + 1]));
          if (cos >= 0.25 || cand.lexicalScore > 0) {
            scoredChunks.add(
              _ScoredSource(
                score:
                    (0.65 * cos) +
                    (0.35 * cand.lexicalScore) +
                    cand.sourceBonus,
                sourceType: cand.sourceType,
                sourceId: cand.sourceId,
                sourceTitle: cand.sourceTitle,
                speaker: cand.speaker,
                excerpt: cand.excerpt,
              ),
            );
          }
        }
      } else {
        for (final cand in candidates) {
          if (cand.lexicalScore > 0) {
            scoredChunks.add(
              _ScoredSource(
                score: cand.lexicalScore + cand.sourceBonus,
                sourceType: cand.sourceType,
                sourceId: cand.sourceId,
                sourceTitle: cand.sourceTitle,
                speaker: cand.speaker,
                excerpt: cand.excerpt,
              ),
            );
          }
        }
      }
    }

    scoredChunks.sort((a, b) => b.score.compareTo(a.score));
    final top = scoredChunks.take(4).toList();
    final citations = <Citation>[
      for (var i = 0; i < top.length; i++)
        Citation(
          index: i + 1,
          sourceType: top[i].sourceType,
          sourceId: top[i].sourceId,
          sourceTitle: top[i].sourceTitle,
          speaker: top[i].speaker ?? '',
          excerpt: top[i].excerpt,
        ),
    ];
    onCitationsReady?.call(citations);

    final skillPrefix = activeSkill != null
        ? 'Apply skill "${activeSkill.name}": ${activeSkill.promptTemplate}\n\n'
        : '';

    final systemPrompt = citations.isEmpty && groundingMode == 'assistant'
        ? '${skillPrefix}You are VoxBar Assistant, a helpful local-first AI assistant. Answer clearly and concisely.'
        : '${skillPrefix}You are VoxBar Grounded Chat. Answer ONLY using the numbered workspace sources below, citing facts with [#1], [#2], etc.';

    if (citations.isNotEmpty || groundingMode == 'assistant') {
      final contextBlock = citations
          .map(
            (c) =>
                '[#${c.index}] (${c.sourceType}) ${c.sourceTitle}${c.speaker.isNotEmpty ? " — ${c.speaker}" : ""}: ${c.excerpt}',
          )
          .join('\n\n');
      final userPrompt = citations.isEmpty
          ? question
          : 'Sources:\n$contextBlock\n\nQuestion: $question';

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
          modelLabel: usedVectorHybrid
              ? '${provider.name} · ${provider.modelId} (BGE-M3 Hybrid · Stream)'
              : '${provider.name} · ${provider.modelId} (Stream)',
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

    // Deterministic offline fallback streamed in short chunks so UI stays fluid.
    final fallback = citations.isEmpty
        ? (groundingMode == 'assistant'
              ? 'Assistant Mode (offline fallback): Start the local Qwen3.5 runtime or Ollama in Settings → Models Hub for open-ended reasoning on "$question", or switch to Workspace/Sources mode for cited answers.'
              : 'I could not find matching evidence in the scoped workspace sources for "$question".')
        : (() {
            final b = StringBuffer(
              activeSkill != null
                  ? 'Using **${activeSkill.name}** on your local workspace sources:\n\n'
                  : 'Based on your local workspace sources, here is what was recorded:\n\n',
            );
            for (final c in citations) {
              final prefix = c.speaker.isNotEmpty
                  ? '**${c.speaker}** noted: '
                  : '';
              b.writeln('• $prefix${c.excerpt} [#${c.index}]');
            }
            return b.toString().trim();
          })();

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
      modelLabel: citations.isEmpty
          ? '${provider.name} · Grounded Retrieval ($groundingMode)'
          : '${provider.name} · Grounded Local Synthesis',
      usedRemoteEndpoint: false,
      actionProposals: citations.isEmpty
          ? const []
          : proposeChatActions(
              question: question,
              answerText: finalContent,
              citations: citations,
            ),
    );
  }

  /// Live "Catch me up" ("我刚才走神了") recap of the most recent live turns.
  Future<LiveCatchUpResult> generateLiveCatchUp({
    required List<TranscriptTurn> recentTurns,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
    int maxTurns = 12,
  }) async {
    final now = DateTime.now();
    final slice = recentTurns.length > maxTurns
        ? recentTurns.sublist(recentTurns.length - maxTurns)
        : recentTurns;
    final isZh =
        settings.uiLocale.toLowerCase().startsWith('zh') ||
        slice.any((t) => RegExp(r'[\u4E00-\u9FFF]').hasMatch(t.text));

    if (slice.isEmpty) {
      return LiveCatchUpResult(
        summary: isZh ? '当前还没有实时发言记录，开始说话后可随时点击“刚才说了啥”获取速览。' : 'No live transcript turns yet. Once speakers start talking, tap Catch Up for an instant recap.',
        bullets: const [],
        turnCount: 0,
        usedLlm: false,
        generatedAt: now,
      );
    }

    final transcriptBlock = slice
        .map((t) => '[${t.timestampLabel}] ${t.speakerName}: ${t.text}')
        .join('\n');

    try {
      final provider = resolveProvider(
        settings: settings,
        providers: providers,
        operation: AiOperation.summary,
      );
      final llm = await _tryChatCompletion(
        provider: provider,
        privateMode: settings.privateAiMode,
        trustedLocalHosts: settings.trustedLocalHosts,
        systemPrompt: isZh
            ? '你是实时会议速记助手。用简明中文总结最近几分钟的核心讨论，返回 JSON：{"summary":"一句话总览","bullets":["要点1","要点2","要点3"]}，不超过4条要点。'
            : 'You are a live meeting catch-up assistant. Summarize the recent discussion concisely as JSON: {"summary":"one-sentence overview","bullets":["point 1","point 2","point 3"]} (max 4 bullets).',
        userPrompt: transcriptBlock,
      );
      if (llm != null) {
        final parsed = _extractJsonMap(llm);
        if (parsed != null) {
          final summary = (parsed['summary'] as String?)?.trim() ?? '';
          final bullets = ((parsed['bullets'] as List?) ?? const [])
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .take(4)
              .toList();
          if (summary.isNotEmpty || bullets.isNotEmpty) {
            return LiveCatchUpResult(
              summary: summary.isNotEmpty ? summary : bullets.first,
              bullets: bullets,
              turnCount: slice.length,
              usedLlm: true,
              generatedAt: now,
            );
          }
        }
      }
    } on PrivateAiBlockedException {
      // Fall through to deterministic local recap.
    }

    // Deterministic offline instant recap.
    final speakers = slice
        .map((t) => t.speakerName)
        .toSet()
        .join(isZh ? '、' : ', ');
    final bullets = <String>[];
    for (final t in slice.reversed) {
      if (t.text.trim().length < 6) continue;
      bullets.add(
        '[${t.timestampLabel}] ${t.speakerName}: ${_shortenSentence(t.text, 88)}',
      );
      if (bullets.length >= 4) break;
    }
    final summary = isZh
        ? '最近 ${slice.length} 条发言（参与人：$speakers），核心聚焦以下要点：'
        : 'Last ${slice.length} turns ($speakers) focused on:';
    return LiveCatchUpResult(
      summary: summary,
      bullets: bullets.reversed.toList(),
      turnCount: slice.length,
      usedLlm: false,
      generatedAt: now,
    );
  }

  /// Live Meeting Coach: inspects recent transcript turns for direct questions,
  /// objections, and topic matches against local Knowledge Cards & Documents.
  Future<List<LiveCoachCue>> generateLiveCoachCues({
    required List<TranscriptTurn> recentTurns,
    required List<KnowledgeCard> cards,
    required List<DocumentRecord> documents,
    required WorkspaceSettings settings,
    required List<AiProviderProfile> providers,
  }) async {
    final slice = recentTurns.length > 6
        ? recentTurns.sublist(recentTurns.length - 6)
        : recentTurns;
    if (slice.isEmpty) return const [];

    final combined = slice.map((t) => t.text).join(' ');
    final queryTokens = _tokenize(combined);
    final isZh =
        settings.uiLocale.toLowerCase().startsWith('zh') ||
        RegExp(r'[\u4E00-\u9FFF]').hasMatch(combined);
    final cues = <LiveCoachCue>[];

    // 1. Detect recent questions or objections in the last 3 turns.
    for (final turn in slice.reversed.take(3)) {
      final text = turn.text.trim();
      final lower = text.toLowerCase();
      final isQuestion =
          text.contains('?') ||
          text.contains('？') ||
          lower.startsWith('how ') ||
          lower.startsWith('why ') ||
          lower.startsWith('what ') ||
          text.contains('怎么') ||
          text.contains('为什么') ||
          text.contains('是否');
      final isObjection =
          lower.contains('concern') ||
          lower.contains('too expensive') ||
          lower.contains('risk') ||
          lower.contains('blocker') ||
          text.contains('担心') ||
          text.contains('风险') ||
          text.contains('成本太高') ||
          text.contains('阻塞');

      if (isQuestion || isObjection) {
        cues.add(
          LiveCoachCue(
            kind: isObjection ? 'objection' : 'question',
            headline: isObjection
                ? (isZh ? '检测到疑虑/风险点' : 'Potential objection detected')
                : (isZh ? '实时待回应问题' : 'Open question raised'),
            suggestion:
                '${turn.speakerName}: "${_shortenSentence(text, 96)}" — ${isZh ? '建议先复述确认边界，再给出明确时间点或数据依据。' : 'Clarify constraints first, then anchor with concrete metrics or a target owner/date.'}',
            sourceTitle: '${turn.speakerName} · ${turn.timestampLabel}',
          ),
        );
        break;
      }
    }

    // 2. Match local Knowledge Cards by keyword/token overlap.
    final rankedCards = <(KnowledgeCard, double)>[];
    for (final card in cards) {
      var score = _overlapScore(
        queryTokens,
        '${card.title} ${card.body} ${card.keywords.join(" ")}',
      );
      for (final kw in card.keywords) {
        if (kw.trim().isNotEmpty &&
            combined.toLowerCase().contains(kw.trim().toLowerCase())) {
          score += 0.5;
        }
      }
      if (score > 0.12) rankedCards.add((card, score));
    }
    rankedCards.sort((a, b) => b.$2.compareTo(a.$2));
    for (final entry in rankedCards.take(2)) {
      cues.add(
        LiveCoachCue(
          kind: 'reference',
          headline: entry.$1.title,
          suggestion: _shortenSentence(entry.$1.body, 150),
          sourceTitle: isZh ? '知识卡' : 'Knowledge Card',
        ),
      );
    }

    // 3. Match Documents if we still have room.
    if (cues.length < 3) {
      final rankedDocs = <(DocumentRecord, double)>[];
      for (final doc in documents) {
        final score = _overlapScore(queryTokens, '${doc.title} ${doc.content}');
        if (score > 0.15) rankedDocs.add((doc, score));
      }
      rankedDocs.sort((a, b) => b.$2.compareTo(a.$2));
      for (final entry in rankedDocs.take(3 - cues.length)) {
        cues.add(
          LiveCoachCue(
            kind: 'reference',
            headline: entry.$1.title,
            suggestion: _shortenSentence(entry.$1.content, 150),
            sourceTitle: isZh ? '本地文档' : 'Workspace Doc',
          ),
        );
      }
    }

    // 4. Optional LLM refinement when a local/permitted model is live and we have a question.
    if (cues.isNotEmpty && cues.first.kind != 'reference') {
      try {
        final provider = resolveProvider(
          settings: settings,
          providers: providers,
          operation: AiOperation.groundedChat,
        );
        final refText = cues
            .where((c) => c.kind == 'reference')
            .map((c) => '${c.headline}: ${c.suggestion}')
            .join('\n');
        final llm = await _tryChatCompletion(
          provider: provider,
          privateMode: settings.privateAiMode,
          trustedLocalHosts: settings.trustedLocalHosts,
          systemPrompt: isZh
              ? '你是实时会议发言教练。基于最近对话和参考资料，给出1条不超过45字的直接回应建议，不要废话。'
              : 'You are a live meeting coach. Give one crisp, actionable reply tip (<= 30 words) based on the latest question and references.',
          userPrompt:
              'Recent:\n${slice.map((t) => '${t.speakerName}: ${t.text}').join('\n')}\n\nReferences:\n$refText',
        );
        if (llm != null && llm.trim().isNotEmpty) {
          cues[0] = LiveCoachCue(
            kind: cues[0].kind,
            headline: cues[0].headline,
            suggestion: llm.trim(),
            sourceTitle: provider.name,
          );
        }
      } on PrivateAiBlockedException {
        // Keep deterministic cue.
      }
    }

    return cues.take(3).toList();
  }

  Map<String, dynamic>? _extractJsonMap(String raw) {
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

  /// Hardware Advisor (TalkBar parity): detects CPU cores and estimates system
  /// RAM tier so Models Hub can recommend the best local LLM/ASR/VAD/Diarizer.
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
  }) {
    final isChinese = preferredLocale.toLowerCase().startsWith('zh');
    final isMobile = hw.platform == 'android' || hw.platform == 'ios';
    if (isMobile) {
      return ModelRecommendation(
        llmModelId: hw.estimatedRamGb >= 12 ? 'qwen3.5-2b' : 'qwen3-0.6b',
        asrModelId: isChinese ? 'sensevoice-small-int8' : 'whisperSmall',
        vadModelId: 'silero-vad',
        diarizerModelId: 'wespeaker-voxceleb-resnet34-LM',
        rationale: isChinese
            ? '手机随身模式：采用轻量本地模型（Qwen3 + SenseVoice Small 228MB + Silero VAD + WeSpeaker），兼顾中文/中英混说识别与省电内存占用。'
            : 'Pocket mobile envelope: Qwen3 + SenseVoice/Whisper Small + Silero VAD + WeSpeaker keeps phone memory & battery footprint ultra-lean.',
      );
    }
    if (hw.estimatedRamGb >= 24) {
      return const ModelRecommendation(
        llmModelId: 'qwen3.5-9b',
        asrModelId: 'whisperTurbo',
        vadModelId: 'silero-vad',
        diarizerModelId: 'sortformer-4spk',
        rationale: '24+ GB RAM supports Qwen3.5 9B alongside Whisper Large v3 Turbo, BGE-M3 embeddings, Silero VAD, and Sortformer 4-speaker diarization.',
      );
    }
    if (hw.estimatedRamGb >= 12) {
      return const ModelRecommendation(
        llmModelId: 'qwen3.5-4b',
        asrModelId: 'whisperTurbo',
        vadModelId: 'silero-vad',
        diarizerModelId: 'sortformer-4spk',
        rationale: '16 GB tier matches TalkBar 0.3.7 default: Qwen3.5 4B Q4_K_M + Whisper Large v3 Turbo + BGE-M3 + Silero VAD + Sortformer.',
      );
    }
    return ModelRecommendation(
      llmModelId: 'qwen3.5-2b',
      asrModelId: isChinese ? 'sensevoice-small-int8' : 'whisperSmall',
      vadModelId: 'silero-vad',
      diarizerModelId: 'wespeaker-voxceleb-resnet34-LM',
      rationale: isChinese
          ? '轻量内存档位：Qwen3.5 2B + SenseVoice Small (228MB) + Silero VAD + WeSpeaker，低内存设备流畅运行。'
          : 'Compact/mobile memory envelope: Qwen3.5 2B + Whisper Small + Silero VAD + WeSpeaker keeps local memory footprint lean.',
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
            id: 'ai_${session.id}_$idx',
            sessionId: session.id,
            projectId: session.projectId,
            kind: kind,
            title: _shortenSentence(t.text, 92),
            owner: t.speakerName,
            dueDate: kind == ActionItemKind.decision
                ? null
                : now.add(const Duration(days: 3)),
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

  List<String> _extractTopicsLocally(
    SessionRecord session,
    List<TranscriptTurn> turns,
  ) {
    if (session.topics.isNotEmpty) return session.topics;
    const stop = {
      'the',
      'and',
      'for',
      'that',
      'this',
      'with',
      'from',
      'have',
      'will',
      'your',
      'about',
      'into',
      'they',
      'them',
      'what',
      'when',
      'where',
      'should',
      'would',
      'could',
      'there',
      'their',
      'been',
      'also',
      'more',
    };
    final freq = <String, int>{};
    for (final t in turns) {
      for (final word in _tokenize(t.text)) {
        final isCjk = RegExp(r'[\u4E00-\u9FFF]').hasMatch(word);
        if ((isCjk && word.length >= 2) ||
            (!isCjk && word.length >= 4 && !stop.contains(word))) {
          freq[word] = (freq[word] ?? 0) + 1;
        }
      }
    }
    final ranked = freq.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ranked
        .take(4)
        .map(
          (e) => RegExp(r'[a-z]').hasMatch(e.key[0])
              ? '${e.key[0].toUpperCase()}${e.key.substring(1)}'
              : e.key,
        )
        .toList();
  }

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

  double _overlapScore(Set<String> query, String candidate) {
    if (query.isEmpty) return 0;
    final cand = _tokenize(candidate);
    var hits = 0;
    for (final token in query) {
      if (cand.contains(token)) {
        hits++;
      } else if (cand.any((w) => w.startsWith(token) || token.startsWith(w))) {
        hits++;
      }
    }
    return hits / query.length;
  }

  String _shortenSentence(String text, int maxLen) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (oneLine.length <= maxLen) return oneLine;
    return '${oneLine.substring(0, maxLen - 3).trim()}...';
  }
}

class _RagCandidate {
  const _RagCandidate({
    required this.searchableText,
    required this.lexicalScore,
    required this.sourceBonus,
    required this.sourceType,
    required this.sourceId,
    required this.sourceTitle,
    required this.excerpt,
    this.speaker,
  });

  final String searchableText;
  final double lexicalScore;
  final double sourceBonus;
  final String sourceType;
  final String sourceId;
  final String sourceTitle;
  final String? speaker;
  final String excerpt;
}

class _ScoredSource {
  const _ScoredSource({
    required this.score,
    required this.sourceType,
    required this.sourceId,
    required this.sourceTitle,
    required this.excerpt,
    this.speaker,
  });

  final double score;
  final String sourceType;
  final String sourceId;
  final String sourceTitle;
  final String? speaker;
  final String excerpt;
}
