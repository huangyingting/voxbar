import 'package:material_ui/material_ui.dart';

import '../models/domain_models.dart';

/// Accent color preset matching TalkBar's 9 selectable workspace accents.
class AccentColorSpec {
  const AccentColorSpec({
    required this.id,
    required this.label,
    required this.primary,
    required this.primaryLight,
    required this.primarySoft,
  });

  final String id;
  final String label;
  final Color primary;
  final Color primaryLight;
  final Color primarySoft;
}

class AccentPalette {
  const AccentPalette({
    required this.lightHex,
    required this.darkHex,
    required this.softLightHex,
    required this.softDarkHex,
  });

  final int lightHex;
  final int darkHex;
  final int softLightHex;
  final int softDarkHex;
}

/// Curated major Cloud LLM preset for 1-tap configuration.
class CloudLlmPreset {
  const CloudLlmPreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.providerType,
    required this.defaultBaseUrl,
    required this.defaultModelId,
    required this.suggestedModels,
    this.endpointHint,
    this.modelLabel = 'Model ID',
  });

  final String id;
  final String name;
  final String subtitle;
  final AiProviderType providerType;
  final String defaultBaseUrl;
  final String defaultModelId;
  final List<String> suggestedModels;
  final String? endpointHint;
  final String modelLabel;
}

/// Curated major Cloud STT (Speech-to-Text) preset for 1-tap configuration.
class CloudSttPreset {
  const CloudSttPreset({
    required this.mode,
    required this.name,
    required this.subtitle,
    required this.defaultEndpoint,
    required this.defaultModel,
    required this.suggestedModels,
    this.requiresRegion = false,
    this.defaultRegion = 'eastus',
  });

  final String mode;
  final String name;
  final String subtitle;
  final String defaultEndpoint;
  final String defaultModel;
  final List<String> suggestedModels;
  final bool requiresRegion;
  final String defaultRegion;
}

class AppCatalogs {
  static const List<AccentColorSpec> accentPresets = [
    AccentColorSpec(
      id: 'amber',
      label: 'Amber',
      primary: Color(0xFFD97706),
      primaryLight: Color(0xFFF59E0B),
      primarySoft: Color(0xFFFEF3C7),
    ),
    AccentColorSpec(
      id: 'blue',
      label: 'Blue',
      primary: Color(0xFF2563EB),
      primaryLight: Color(0xFF3B82F6),
      primarySoft: Color(0xFFDBEAFE),
    ),
    AccentColorSpec(
      id: 'violet',
      label: 'Violet',
      primary: Color(0xFF7C3AED),
      primaryLight: Color(0xFF8B5CF6),
      primarySoft: Color(0xFFEDE9FE),
    ),
    AccentColorSpec(
      id: 'graphite',
      label: 'Graphite',
      primary: Color(0xFF475569),
      primaryLight: Color(0xFF64748B),
      primarySoft: Color(0xFFE2E8F0),
    ),
    AccentColorSpec(
      id: 'teal',
      label: 'Teal',
      primary: Color(0xFF0D9488),
      primaryLight: Color(0xFF14B8A6),
      primarySoft: Color(0xFFCCFBF1),
    ),
    AccentColorSpec(
      id: 'emerald',
      label: 'Emerald',
      primary: Color(0xFF059669),
      primaryLight: Color(0xFF10B981),
      primarySoft: Color(0xFFD1FAE5),
    ),
    AccentColorSpec(
      id: 'indigo',
      label: 'Indigo',
      primary: Color(0xFF4F46E5),
      primaryLight: Color(0xFF6366F1),
      primarySoft: Color(0xFFE0E7FF),
    ),
    AccentColorSpec(
      id: 'slate',
      label: 'Slate',
      primary: Color(0xFF334155),
      primaryLight: Color(0xFF475569),
      primarySoft: Color(0xFFF1F5F9),
    ),
    AccentColorSpec(
      id: 'rose',
      label: 'Rose',
      primary: Color(0xFFE11D48),
      primaryLight: Color(0xFFF43F5E),
      primarySoft: Color(0xFFFFE4E6),
    ),
  ];

  static AccentColorSpec accentById(String id) => accentPresets.firstWhere(
        (a) => a.id == id,
        orElse: () => accentPresets.first,
      );

  static Color accentSwatch(AccentPreset preset) =>
      accentById(preset.name).primary;

  static AccentPalette accentPaletteFor(AccentPreset preset) {
    final spec = accentById(preset.name);
    final softDark = switch (preset) {
      AccentPreset.amber => 0xFF312413,
      AccentPreset.blue => 0xFF172554,
      AccentPreset.violet => 0xFF2E1065,
      AccentPreset.graphite => 0xFF1E293B,
      AccentPreset.teal => 0xFF134E4A,
      AccentPreset.emerald => 0xFF064E3B,
      AccentPreset.indigo => 0xFF1E1B4B,
      AccentPreset.slate => 0xFF1E293B,
      AccentPreset.rose => 0xFF4C0519,
    };
    return AccentPalette(
      lightHex: spec.primary.toARGB32(),
      darkHex: spec.primaryLight.toARGB32(),
      softLightHex: spec.primarySoft.toARGB32(),
      softDarkHex: softDark,
    );
  }

  static const List<SessionTemplate> sessionTemplates = [
    SessionTemplate(
      id: 'call',
      name: 'Call',
      description: 'Client, partner, or external phone & video calls.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: ['Overview', 'Key Takeaways', 'Action Items', 'Follow-ups'],
      iconName: 'call',
    ),
    SessionTemplate(
      id: 'meeting',
      name: 'Meeting',
      description: 'Team meetings and group discussions with speaker separation.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: ['Decisions', 'Action Items & Owners', 'Open Questions', 'Risks'],
      iconName: 'groups',
    ),
    SessionTemplate(
      id: 'podcast',
      name: 'Podcast',
      description: 'Interviews, webinars, and long-form system audio.',
      defaultAudioMode: AudioSourceMode.systemAudio,
      sections: ['Core Thesis', 'Notable Quotes', 'Topics', 'Takeaways'],
      iconName: 'podcasts',
    ),
    SessionTemplate(
      id: 'one_on_one',
      name: '1:1',
      description: 'Direct check-ins, coaching, and feedback sessions.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: ['Highlights', 'Blockers', 'Commitments', 'Next Check-in'],
      iconName: 'people_outline',
    ),
    SessionTemplate(
      id: 'in_person',
      name: 'In-person Meeting',
      description: 'Room microphone capture for face-to-face conversations.',
      defaultAudioMode: AudioSourceMode.microphone,
      sections: ['Summary', 'Decisions', 'Next Steps'],
      iconName: 'mic',
    ),
    SessionTemplate(
      id: 'interview',
      name: 'Interview',
      description: 'Candidate or customer discovery interviews with signals.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: ['Strengths', 'Concerns', 'Key Signals', 'Recommendation'],
      iconName: 'record_voice_over',
    ),
    SessionTemplate(
      id: 'standup',
      name: 'Daily Standup',
      description: 'Rapid progress updates, blockers, and daily priorities.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: ['Completed', 'Up Next', 'Blockers'],
      iconName: 'bolt',
    ),
    SessionTemplate(
      id: 'sales',
      name: 'Sales Discovery',
      description: 'Customer pain points, budget, timeline, and next steps.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: ['Pain Points', 'Requirements', 'Objections', 'Next Steps'],
      iconName: 'handshake',
    ),
  ];

  static const List<String> noteTemplates = [
    'Blank note',
    'Discovery call',
    'Decision record',
    'Retrospective',
    'Weekly review',
    'Architecture brief',
    'Meeting prep',
    'Voice memo',
  ];

  static const List<String> supportedLanguages = [
    'auto',
    'en',
    'es',
    'fr',
    'de',
    'ja',
    'zh',
    'ko',
    'pt',
    'it',
  ];

  static const List<BriefPreset> briefPresets = [
    BriefPreset(
      id: 'brief_daily',
      name: 'Daily Executive Brief',
      description: 'Synthesize today’s sessions, open tasks, and upcoming meetings.',
      scope: 'daily',
      promptTemplate:
          'Summarize key outcomes, urgent open tasks, and decisions from recent sessions and notes.',
    ),
    BriefPreset(
      id: 'brief_weekly',
      name: 'Weekly Progress Digest',
      description: 'Roll up all decisions, milestones, and follow-ups from the past 7 days.',
      scope: 'weekly',
      promptTemplate:
          'Produce a concise weekly progress brief grouped by project, decisions made, and open risks.',
    ),
    BriefPreset(
      id: 'brief_prep',
      name: 'Upcoming Meeting Prep',
      description: 'Pull relevant memories, past sessions, and open items for the next call.',
      scope: 'meeting_prep',
      promptTemplate:
          'Prepare a structured pre-meeting briefing with context, open commitments, and suggested questions.',
    ),
    BriefPreset(
      id: 'brief_project',
      name: 'Project Status Snapshot',
      description: 'Current health, blockers, and recent decisions for a selected project.',
      scope: 'project',
      promptTemplate:
          'Write a crisp project status update covering goals, recent decisions, blockers, and next actions.',
    ),
  ];

  static List<TaskLabel> defaultTaskLabels(DateTime now) => [
        TaskLabel(id: 'lbl_urgent', name: 'Urgent', colorHex: '#DC2626', createdAt: now),
        TaskLabel(id: 'lbl_eng', name: 'Engineering', colorHex: '#2563EB', createdAt: now),
        TaskLabel(id: 'lbl_product', name: 'Product', colorHex: '#7C3AED', createdAt: now),
        TaskLabel(id: 'lbl_security', name: 'Security', colorHex: '#059669', createdAt: now),
        TaskLabel(id: 'lbl_followup', name: 'Follow-up', colorHex: '#D97706', createdAt: now),
      ];

  static List<SkillDefinition> defaultSkills(DateTime now) => [
        SkillDefinition(
          id: 'skill_exec_summary',
          name: 'Executive Recap',
          description: 'Distill a session into a 5-bullet executive brief with clear owners.',
          category: 'Summarize',
          promptTemplate:
              'Create a crisp executive recap: 1-paragraph summary, top 3 decisions, and owner-assigned next steps.',
          isBuiltIn: true,
          enabled: true,
          createdAt: now,
        ),
        SkillDefinition(
          id: 'skill_followup_email',
          name: 'Follow-up Email',
          description: 'Draft a ready-to-send recap email with commitments and open questions.',
          category: 'Communicate',
          promptTemplate:
              'Draft a concise, friendly follow-up email summarizing agreed outcomes, action items with owners, and next meeting date.',
          isBuiltIn: true,
          enabled: true,
          createdAt: now,
        ),
        SkillDefinition(
          id: 'skill_risk_audit',
          name: 'Risk & Gap Detector',
          description: 'Identify unowned commitments, contradictions, and unresolved risks.',
          category: 'Analyze',
          promptTemplate:
              'Audit the transcript for ambiguous ownership, unresolved questions, timeline risks, and dependencies.',
          isBuiltIn: true,
          enabled: true,
          createdAt: now,
        ),
        SkillDefinition(
          id: 'skill_prd_extract',
          name: 'Spec & Requirements',
          description: 'Extract functional requirements, constraints, and acceptance criteria.',
          category: 'Product',
          promptTemplate:
              'Extract user requirements, technical constraints, non-goals, and concrete acceptance criteria from the discussion.',
          isBuiltIn: true,
          enabled: true,
          createdAt: now,
        ),
        SkillDefinition(
          id: 'skill_coach',
          name: 'Communication Coach',
          description: 'Review talk-time balance, clarity, and question quality.',
          category: 'Coaching',
          promptTemplate:
              'Analyze talk-time balance, clarity of commitments, and suggest 3 concrete communication improvements.',
          isBuiltIn: true,
          enabled: true,
          createdAt: now,
        ),
      ];

  static List<WorkflowRule> defaultWorkflows(DateTime now) => [
        WorkflowRule(
          id: 'wf_auto_summary',
          name: 'Auto-summarize completed sessions',
          description: 'Generate structured summary, takeaways, and action items when recording stops.',
          trigger: WorkflowTrigger.sessionStopped,
          actionKind: 'generate_summary',
          enabled: true,
          createdAt: now,
        ),
        WorkflowRule(
          id: 'wf_memory_scan',
          name: 'Stage memories to Review Inbox',
          description: 'Extract durable facts, decisions, and contacts into the Knowledge approval inbox.',
          trigger: WorkflowTrigger.sessionStopped,
          actionKind: 'scan_knowledge',
          enabled: true,
          autoScanKnowledge: true,
          createdAt: now,
        ),
        WorkflowRule(
          id: 'wf_followup_draft',
          name: 'Draft Follow-up Email Note',
          description: 'Run the Follow-up Email skill and save a draft note after external calls.',
          trigger: WorkflowTrigger.sessionStopped,
          actionKind: 'run_skill',
          skillId: 'skill_followup_email',
          enabled: false,
          autoSaveNote: true,
          createdAt: now,
        ),
      ];

  static const List<AiProviderProfile> defaultProviders = [
    AiProviderProfile(
      id: 'builtin-local',
      name: 'Built-in Local AI (llama.cpp)',
      type: AiProviderType.builtInLocal,
      baseUrl: 'http://127.0.0.1:8081',
      modelId: 'Qwen3.5 4B (Local GGUF)',
      isLocal: true,
      enabled: true,
    ),
    AiProviderProfile(
      id: 'ollama-local',
      name: 'Ollama (Local)',
      type: AiProviderType.ollama,
      baseUrl: 'http://127.0.0.1:11434',
      modelId: 'qwen2.5:7b',
      isLocal: true,
      enabled: true,
    ),
    AiProviderProfile(
      id: 'lmstudio-local',
      name: 'LM Studio / Local OpenAI',
      type: AiProviderType.openAiCompatible,
      baseUrl: 'http://127.0.0.1:1234/v1',
      modelId: 'qwen2.5-7b-instruct',
      isLocal: true,
      enabled: false,
    ),
    AiProviderProfile(
      id: 'openai-byok',
      name: 'OpenAI (GPT-4o / 4.1)',
      type: AiProviderType.openAiCompatible,
      baseUrl: 'https://api.openai.com/v1',
      modelId: 'gpt-4o-mini',
      apiKey: '',
      isLocal: false,
      enabled: false,
    ),
    AiProviderProfile(
      id: 'azure-openai-byok',
      name: 'Azure OpenAI',
      type: AiProviderType.azureOpenAi,
      baseUrl: 'https://YOUR-RESOURCE.openai.azure.com',
      modelId: 'gpt-4o-mini',
      apiKey: '',
      isLocal: false,
      enabled: false,
    ),
    AiProviderProfile(
      id: 'cohere-transcribe-byok',
      name: 'Cohere Transcribe 2.0 Nano (Cloud STT · BYOK)',
      type: AiProviderType.openAiCompatible,
      baseUrl: 'https://api.cohere.com/v2',
      modelId: 'cohere-transcribe-2.0-nano',
      apiKey: '',
      isLocal: false,
      enabled: false,
    ),
    AiProviderProfile(
      id: 'anthropic-byok',
      name: 'Anthropic Claude',
      type: AiProviderType.anthropic,
      baseUrl: 'https://api.anthropic.com',
      modelId: 'claude-sonnet-4-20250514',
      apiKey: '',
      isLocal: false,
      enabled: false,
    ),
  ];

  /// Curated major Cloud LLM presets for quick 1-tap configuration alongside
  /// the default built-in on-device models.
  static const List<CloudLlmPreset> cloudLlmPresets = [
    CloudLlmPreset(
      id: 'openai-byok',
      name: 'OpenAI',
      subtitle: 'GPT-4o mini / GPT-4o / GPT-4.1',
      providerType: AiProviderType.openAiCompatible,
      defaultBaseUrl: 'https://api.openai.com/v1',
      defaultModelId: 'gpt-4o-mini',
      suggestedModels: ['gpt-4o-mini', 'gpt-4o', 'gpt-4.1-mini', 'gpt-4.1'],
    ),
    CloudLlmPreset(
      id: 'azure-openai-byok',
      name: 'Azure OpenAI',
      subtitle: 'Enterprise Azure OpenAI deployment',
      providerType: AiProviderType.azureOpenAi,
      defaultBaseUrl: 'https://YOUR-RESOURCE.openai.azure.com',
      defaultModelId: 'gpt-4o-mini',
      suggestedModels: ['gpt-4o-mini', 'gpt-4o', 'gpt-4.1-mini'],
      endpointHint: 'https://<resource>.openai.azure.com',
      modelLabel: 'Deployment Name',
    ),
    CloudLlmPreset(
      id: 'anthropic-byok',
      name: 'Anthropic Claude',
      subtitle: 'Claude Sonnet 4 / Haiku',
      providerType: AiProviderType.anthropic,
      defaultBaseUrl: 'https://api.anthropic.com',
      defaultModelId: 'claude-sonnet-4-20250514',
      suggestedModels: [
        'claude-sonnet-4-20250514',
        'claude-3-5-haiku-latest',
        'claude-3-5-sonnet-latest',
      ],
    ),
    CloudLlmPreset(
      id: 'gemini-byok',
      name: 'Google Gemini',
      subtitle: 'Gemini 2.5 Flash / Pro (OpenAI-compatible)',
      providerType: AiProviderType.openAiCompatible,
      defaultBaseUrl:
          'https://generativelanguage.googleapis.com/v1beta/openai',
      defaultModelId: 'gemini-2.5-flash',
      suggestedModels: ['gemini-2.5-flash', 'gemini-2.5-pro'],
    ),
    CloudLlmPreset(
      id: 'deepseek-byok',
      name: 'DeepSeek',
      subtitle: 'DeepSeek V3 / R1',
      providerType: AiProviderType.openAiCompatible,
      defaultBaseUrl: 'https://api.deepseek.com/v1',
      defaultModelId: 'deepseek-chat',
      suggestedModels: ['deepseek-chat', 'deepseek-reasoner'],
    ),
    CloudLlmPreset(
      id: 'groq-llm-byok',
      name: 'Groq',
      subtitle: 'Ultra-fast Llama 3.3 70B',
      providerType: AiProviderType.openAiCompatible,
      defaultBaseUrl: 'https://api.groq.com/openai/v1',
      defaultModelId: 'llama-3.3-70b-versatile',
      suggestedModels: ['llama-3.3-70b-versatile', 'llama-3.1-8b-instant'],
    ),
    CloudLlmPreset(
      id: 'openrouter-byok',
      name: 'OpenRouter',
      subtitle: 'Multi-model gateway',
      providerType: AiProviderType.openAiCompatible,
      defaultBaseUrl: 'https://openrouter.ai/api/v1',
      defaultModelId: 'openai/gpt-4o-mini',
      suggestedModels: [
        'openai/gpt-4o-mini',
        'anthropic/claude-sonnet-4',
        'google/gemini-2.5-flash',
      ],
    ),
  ];

  /// Curated major Cloud STT presets (Speech-to-Text) alongside default local
  /// on-device ASR.
  static const List<CloudSttPreset> cloudSttPresets = [
    CloudSttPreset(
      mode: 'openai',
      name: 'OpenAI Speech',
      subtitle: 'gpt-4o-mini-transcribe / Whisper',
      defaultEndpoint: 'https://api.openai.com/v1/audio/transcriptions',
      defaultModel: 'gpt-4o-mini-transcribe',
      suggestedModels: [
        'gpt-4o-mini-transcribe',
        'gpt-4o-transcribe',
        'whisper-1',
      ],
    ),
    CloudSttPreset(
      mode: 'azure',
      name: 'Azure AI Speech STT',
      subtitle: 'Microsoft Azure Speech-to-Text (Region + Key)',
      defaultEndpoint: '',
      defaultModel: 'conversation',
      suggestedModels: ['conversation'],
      requiresRegion: true,
      defaultRegion: 'eastus',
    ),
    CloudSttPreset(
      mode: 'groq',
      name: 'Groq Whisper',
      subtitle: 'Whisper Large v3 Turbo (ultra-low latency)',
      defaultEndpoint: 'https://api.groq.com/openai/v1/audio/transcriptions',
      defaultModel: 'whisper-large-v3-turbo',
      suggestedModels: ['whisper-large-v3-turbo', 'whisper-large-v3'],
    ),
    CloudSttPreset(
      mode: 'deepgram',
      name: 'Deepgram Nova-3',
      subtitle: 'High-accuracy multilingual streaming & batch STT',
      defaultEndpoint: 'https://api.deepgram.com/v1/listen',
      defaultModel: 'nova-3',
      suggestedModels: ['nova-3', 'nova-2'],
    ),
    CloudSttPreset(
      mode: 'custom',
      name: 'Custom OpenAI-Compatible STT',
      subtitle: 'Self-hosted Whisper, vLLM, or gateway',
      defaultEndpoint: 'https://api.openai.com/v1/audio/transcriptions',
      defaultModel: 'whisper-1',
      suggestedModels: ['whisper-1'],
    ),
  ];

  /// TalkBar 0.3.7 21-model local catalog plus SenseVoice Small INT8 and
  /// Cohere Transcribe 2.0 Nano (GGUF Q5_K/Q8_0 via CrispASR + INT4 ONNX via
  /// sherpa-onnx), with pinned Hugging Face URLs, verified SHA-256 digests,
  /// and exact byte sizes across all 5 runtime categories: 8 LLMs, 1 Embedding
  /// (BGE-M3), 11 ASR engines, and 5 VAD & Diarization models.
  static const List<LocalModelSpec> localModels = [
    // ---- Local LLMs (8 GGUF models, llama.cpp) ----
    LocalModelSpec(
      id: 'qwen3-0.6b',
      name: 'Qwen3 0.6B',
      family: 'Qwen3',
      kind: LocalModelKind.llm,
      sizeLabel: '378 MB',
      sizeBytes: 396705472,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/50968a4468ef4233ed78cd7c3de230dd1d61a56b/Qwen3-0.6B-Q4_K_M.gguf',
      fileName: 'Qwen3-0.6B-Q4_K_M.gguf',
      sha256:
          'ac2d97712095a558e31573f62f466a3f9d93990898b0ec79d7c974c1780d524a',
      runtimeEngine: 'llama.cpp',
      languages: ['Multilingual'],
      description:
          'Ultra-lightweight Qwen3 0.6B Q4_K_M for fast live timeline bullets and dictation cleanup on mobile/low-RAM machines.',
    ),
    LocalModelSpec(
      id: 'qwen3.5-2b',
      name: 'Qwen3.5 2B',
      family: 'Qwen3.5',
      kind: LocalModelKind.llm,
      sizeLabel: '1.19 GB',
      sizeBytes: 1280835840,
      ramRequirementGb: 4,
      downloadUrl:
          'https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/f6d5376be1edb4d416d56da11e5397a961aca8ae/Qwen3.5-2B-Q4_K_M.gguf',
      fileName: 'Qwen3.5-2B-Q4_K_M.gguf',
      sha256:
          'aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223',
      runtimeEngine: 'llama.cpp',
      languages: ['Multilingual'],
      description:
          'Balanced Qwen3.5 2B Q4_K_M for iOS, Android, and compact Windows laptops.',
    ),
    LocalModelSpec(
      id: 'qwen3.5-4b',
      name: 'Qwen3.5 4B',
      family: 'Qwen3.5',
      kind: LocalModelKind.llm,
      sizeLabel: '2.55 GB',
      sizeBytes: 2740937888,
      ramRequirementGb: 8,
      downloadUrl:
          'https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf',
      fileName: 'Qwen3.5-4B-Q4_K_M.gguf',
      sha256:
          '00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4',
      runtimeEngine: 'llama.cpp',
      languages: ['Multilingual'],
      description:
          'TalkBar recommended default LLM for structured summaries, grounded chat, and knowledge scans.',
    ),
    LocalModelSpec(
      id: 'qwen3.5-9b',
      name: 'Qwen3.5 9B',
      family: 'Qwen3.5',
      kind: LocalModelKind.llm,
      sizeLabel: '5.29 GB',
      sizeBytes: 5680522464,
      ramRequirementGb: 16,
      downloadUrl:
          'https://huggingface.co/unsloth/Qwen3.5-9B-GGUF/resolve/3885219b6810b007914f3a7950a8d1b469d598a5/Qwen3.5-9B-Q4_K_M.gguf',
      fileName: 'Qwen3.5-9B-Q4_K_M.gguf',
      sha256:
          '03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8',
      runtimeEngine: 'llama.cpp',
      languages: ['Multilingual'],
      description:
          'High-accuracy Qwen3.5 9B Q4_K_M for deep synthesis and multi-session briefs on 16GB+ systems.',
    ),
    LocalModelSpec(
      id: 'gemma4-e4b',
      name: 'Gemma 4 E4B',
      family: 'Gemma 4',
      kind: LocalModelKind.llm,
      sizeLabel: '4.64 GB',
      sizeBytes: 4977169568,
      ramRequirementGb: 12,
      downloadUrl:
          'https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/e1d90e5fb9f61d8dc71ef016580784a054e5c787/gemma-4-E4B-it-Q4_K_M.gguf',
      fileName: 'gemma-4-E4B-it-Q4_K_M.gguf',
      sha256:
          '519b9793ed6ce0ff530f1b7c96e848e08e49e7af4d57bb97f76215963a54146d',
      runtimeEngine: 'llama.cpp',
      languages: ['Multilingual'],
      description:
          'Google Gemma 4 E4B Instruct Q4_K_M with strong multilingual reasoning and structured note synthesis.',
    ),
    LocalModelSpec(
      id: 'ministral3-3b',
      name: 'Ministral 3 3B Instruct',
      family: 'Ministral 3',
      kind: LocalModelKind.llm,
      sizeLabel: '2.00 GB',
      sizeBytes: 2146497824,
      ramRequirementGb: 6,
      downloadUrl:
          'https://huggingface.co/unsloth/Ministral-3-3B-Instruct-2512-GGUF/resolve/7564922f37fa5bbb62b87f09a55c12f1f91d7a6a/Ministral-3-3B-Instruct-2512-Q4_K_M.gguf',
      fileName: 'Ministral-3-3B-Instruct-2512-Q4_K_M.gguf',
      sha256:
          'fd46fc371ff0509bfa8657ac956b7de8534d7d9baaa4947975c0648c3aa397f4',
      runtimeEngine: 'llama.cpp',
      languages: ['Multilingual', 'European'],
      description:
          'Mistral Ministral-3 3B Instruct (2512) Q4_K_M — fast European-language summarization and task extraction.',
    ),
    LocalModelSpec(
      id: 'lfm2.5-1.2b-thinking',
      name: 'LFM2.5 1.2B Thinking',
      family: 'LiquidAI LFM2.5',
      kind: LocalModelKind.llm,
      sizeLabel: '697 MB',
      sizeBytes: 730895360,
      ramRequirementGb: 3,
      downloadUrl:
          'https://huggingface.co/LiquidAI/LFM2.5-1.2B-Thinking-GGUF/resolve/74ddb49ac3dbd31c744afaa7061530c6466de6a0/LFM2.5-1.2B-Thinking-Q4_K_M.gguf',
      fileName: 'LFM2.5-1.2B-Thinking-Q4_K_M.gguf',
      sha256:
          '7223a2202405b02e8e1e6c5baa543c43dc98c1d9741a5c2a0ee1583212e1231b',
      runtimeEngine: 'llama.cpp',
      languages: ['Multilingual'],
      description:
          'LiquidAI LFM2.5 1.2B Thinking Q4_K_M — compact reasoning model for mobile and edge hardware.',
    ),
    LocalModelSpec(
      id: 'lfm2.5-2.6b',
      name: 'LFM2.5 2.6B',
      family: 'LiquidAI LFM2.5',
      kind: LocalModelKind.llm,
      sizeLabel: '1.56 GB',
      sizeBytes: 1674455040,
      ramRequirementGb: 6,
      downloadUrl:
          'https://huggingface.co/LiquidAI/LFM2.5-2.6B-GGUF/resolve/5b4a064e446f1d3127263642a2f65253688971ea/LFM2.5-2.6B-Q4_K_M.gguf',
      fileName: 'LFM2.5-2.6B-Q4_K_M.gguf',
      sha256:
          '02a8b7e17487d326e46d68ce0ba24211e1b80a14c4cd0597fa73c1cd697f52ed',
      runtimeEngine: 'llama.cpp',
      languages: ['Multilingual'],
      description:
          'LiquidAI LFM2.5 2.6B Q4_K_M — low-latency hybrid architecture for crisp note polishing and chat.',
    ),

    // ---- Embeddings (1 GGUF model, llama.cpp --embeddings) ----
    LocalModelSpec(
      id: 'bge-m3-q4-k-m',
      name: 'BGE-M3 Embeddings (Q4_K_M)',
      family: 'BGE-M3',
      kind: LocalModelKind.embedding,
      sizeLabel: '417 MB',
      sizeBytes: 437778464,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/a8e7b69fb18552232f39c2bdc47ed08cd6f02243/bge-m3-q4_k_m.gguf',
      fileName: 'bge-m3-q4_k_m.gguf',
      sha256:
          '44620fdb0a8d23b5ed57fe5eb8f3842eb9632b4c1363dd602246ac24bd6d1be4',
      runtimeEngine: 'llama.cpp-embed',
      languages: ['100+ languages'],
      description:
          'TalkBar BGE-M3 GGUF embedding model powering local vector RAG retrieval across sessions, docs, and knowledge.',
    ),

    // ---- ASR / Speech-to-Text (7 models: 2 whisper.cpp + 5 ONNX ASR) ----
    LocalModelSpec(
      id: 'whisperSmall',
      name: 'Whisper Small (GGML)',
      family: 'Whisper.cpp',
      kind: LocalModelKind.asr,
      sizeLabel: '465 MB',
      sizeBytes: 487601967,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/61367dbfbb3598f94cb50b3b05ca9f885e6398dd/ggml-small.bin',
      fileName: 'ggml-small.bin',
      sha256:
          '1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b',
      runtimeEngine: 'whisper.cpp',
      languages: ['99 languages'],
      description:
          'Fast on-device multilingual Whisper Small GGML for real-time meetings and voice dictation.',
    ),
    LocalModelSpec(
      id: 'whisperTurbo',
      name: 'Whisper Large v3 Turbo (GGML)',
      family: 'Whisper.cpp',
      kind: LocalModelKind.asr,
      sizeLabel: '1.51 GB',
      sizeBytes: 1624555275,
      ramRequirementGb: 4,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/61367dbfbb3598f94cb50b3b05ca9f885e6398dd/ggml-large-v3-turbo.bin',
      fileName: 'ggml-large-v3-turbo.bin',
      sha256:
          '1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69',
      runtimeEngine: 'whisper.cpp',
      languages: ['99 languages'],
      description:
          'High-accuracy Whisper Large v3 Turbo GGML — TalkBar default multilingual meeting transcription engine.',
    ),
    LocalModelSpec(
      id: 'parakeetV3',
      name: 'Parakeet TDT v3 (INT8 ONNX)',
      family: 'NVIDIA Parakeet',
      kind: LocalModelKind.asr,
      sizeLabel: '456 MB',
      sizeBytes: 478517071,
      ramRequirementGb: 4,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/61367dbfbb3598f94cb50b3b05ca9f885e6398dd/parakeet-v3-int8.tar.gz',
      fileName: 'parakeet-v3-int8.tar.gz',
      sha256:
          '43d37191602727524a7d8c6da0eef11c4ba24320f5b4730f1a2497befc2efa77',
      isArchive: true,
      runtimeEngine: 'onnx-asr',
      languages: ['25 European languages'],
      description:
          'NVIDIA Parakeet TDT 0.6B v3 INT8 ONNX archive — ultra-fast CPU/GPU streaming ASR with native punctuation.',
    ),
    LocalModelSpec(
      id: 'orukeet-int8',
      name: 'Orukeet Combined v0.1.0 (INT8 ONNX)',
      family: 'Orukeet',
      kind: LocalModelKind.asr,
      sizeLabel: '641 MB',
      sizeBytes: 671619022,
      ramRequirementGb: 4,
      downloadUrl:
          'https://huggingface.co/oruk/orukeet/resolve/b59c13a733fce5cf193230d0fa317ee7f145a108/onnx/combined-v0.1.0-int8/encoder-model.int8.onnx',
      fileName: 'encoder-model.int8.onnx',
      sha256:
          '7b55f2a504a20a8e462899f5befd45f4a1784948d76ed0127902d9cf39405487',
      runtimeEngine: 'onnx-asr',
      languages: ['English', 'Russian', 'Multilingual'],
      files: [
        ModelFileArtifact(
          fileName: 'encoder-model.int8.onnx',
          downloadUrl:
              'https://huggingface.co/oruk/orukeet/resolve/b59c13a733fce5cf193230d0fa317ee7f145a108/onnx/combined-v0.1.0-int8/encoder-model.int8.onnx',
          sizeBytes: 653182378,
          sha256:
              '7b55f2a504a20a8e462899f5befd45f4a1784948d76ed0127902d9cf39405487',
        ),
        ModelFileArtifact(
          fileName: 'decoder_joint-model.int8.onnx',
          downloadUrl:
              'https://huggingface.co/oruk/orukeet/resolve/b59c13a733fce5cf193230d0fa317ee7f145a108/onnx/combined-v0.1.0-int8/decoder_joint-model.int8.onnx',
          sizeBytes: 18202844,
          sha256:
              '95d3b1f53f9aadc5ef58e63664a3681a2184ee228b5010e1ef975a1c4ea8318a',
        ),
        ModelFileArtifact(
          fileName: 'nemo128.onnx',
          downloadUrl:
              'https://huggingface.co/oruk/orukeet/resolve/b59c13a733fce5cf193230d0fa317ee7f145a108/onnx/combined-v0.1.0-int8/nemo128.onnx',
          sizeBytes: 139764,
          sha256:
              'a9fde1486ebfcc08f328d75ad4610c67835fea58c73ba57e3209a6f6cf019e9f',
        ),
        ModelFileArtifact(
          fileName: 'vocab.txt',
          downloadUrl:
              'https://huggingface.co/oruk/orukeet/resolve/b59c13a733fce5cf193230d0fa317ee7f145a108/onnx/combined-v0.1.0-int8/vocab.txt',
          sizeBytes: 93939,
          sha256:
              'd58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d',
        ),
        ModelFileArtifact(
          fileName: 'config.json',
          downloadUrl:
              'https://huggingface.co/oruk/orukeet/resolve/b59c13a733fce5cf193230d0fa317ee7f145a108/onnx/combined-v0.1.0-int8/config.json',
          sizeBytes: 97,
          sha256:
              '666903c76b9798caf2c210afd4f6cd60b08a8dbf9800ec8d7a3bc0d2148ac466',
        ),
      ],
      description:
          '5-file Orukeet NeMo-128 INT8 ONNX transducer bundle for accurate bilingual/mixed speech.',
    ),
    LocalModelSpec(
      id: 'gigaamV3',
      name: 'GigaAM v3 (INT8 ONNX)',
      family: 'GigaAM',
      kind: LocalModelKind.asr,
      sizeLabel: '214 MB',
      sizeBytes: 224895354,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/61367dbfbb3598f94cb50b3b05ca9f885e6398dd/giga-am-v3.int8.onnx',
      fileName: 'giga-am-v3.int8.onnx',
      sha256:
          '2e3fcb7a7b66030336fd10c2fcfb033bd1dc7e1bf238fe5cfd83b1d0cfc9d28e',
      runtimeEngine: 'onnx-asr',
      languages: ['Russian'],
      files: [
        ModelFileArtifact(
          fileName: 'giga-am-v3.int8.onnx',
          downloadUrl:
              'https://huggingface.co/TalkBar/voice-models/resolve/61367dbfbb3598f94cb50b3b05ca9f885e6398dd/giga-am-v3.int8.onnx',
          sizeBytes: 224893347,
          sha256:
              '2e3fcb7a7b66030336fd10c2fcfb033bd1dc7e1bf238fe5cfd83b1d0cfc9d28e',
        ),
        ModelFileArtifact(
          fileName: 'tokens.txt',
          downloadUrl:
              'https://huggingface.co/istupakov/gigaam-v3-onnx/resolve/main/v3_e2e_ctc_vocab.txt',
          sizeBytes: 2007,
          sha256:
              '142de7570b3de5b3035ce111a89c228e80e6085273731d944093ddf24fa539cd',
        ),
      ],
      description:
          'Compact GigaAM v3 INT8 ONNX model specialized for high-accuracy Russian speech recognition.',
    ),
    LocalModelSpec(
      id: 'canary-180m-flash',
      name: 'Canary 180M Flash (ONNX)',
      family: 'NVIDIA Canary',
      kind: LocalModelKind.asr,
      sizeLabel: '146 MB',
      sizeBytes: 153194652,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/61367dbfbb3598f94cb50b3b05ca9f885e6398dd/canary-180m-flash.tar.gz',
      fileName: 'canary-180m-flash.tar.gz',
      sha256:
          '6d9cfca6118b296e196eaedc1c8fa9788305a7b0f1feafdb6dc91932ab6e53f7',
      isArchive: true,
      runtimeEngine: 'onnx-asr',
      languages: ['EN', 'DE', 'ES', 'FR'],
      description:
          'NVIDIA Canary 180M Flash ONNX archive — ultra-low-latency EN/DE/ES/FR transcription & speech translation.',
    ),
    LocalModelSpec(
      id: 'sensevoice-small-int8',
      name: 'SenseVoice Small (INT8 ONNX · 中文/手机推荐)',
      family: 'FunAudioLLM SenseVoice',
      kind: LocalModelKind.asr,
      sizeLabel: '228 MB',
      sizeBytes: 239549735,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main/model.int8.onnx',
      fileName: 'sensevoice-small.int8.onnx',
      sha256:
          'c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51',
      runtimeEngine: 'onnx-asr',
      languages: ['中文 (zh)', '粤语 (yue)', 'English', '日本語', '한국어'],
      files: [
        ModelFileArtifact(
          fileName: 'sensevoice-small.int8.onnx',
          downloadUrl:
              'https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main/model.int8.onnx',
          sizeBytes: 239233841,
          sha256:
              'c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51',
        ),
        ModelFileArtifact(
          fileName: 'tokens.txt',
          downloadUrl:
              'https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main/tokens.txt',
          sizeBytes: 315894,
          sha256:
              'f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc',
        ),
      ],
      description:
          'Ultra-light 228 MB INT8 ONNX multilingual ASR tuned for Mandarin, Cantonese, English, Japanese, and Korean — ideal for pocket phone recording.',
    ),
    LocalModelSpec(
      id: 'canary-1b-v2',
      name: 'Canary 1B v2 (ONNX)',
      family: 'NVIDIA Canary',
      kind: LocalModelKind.asr,
      sizeLabel: '692 MB',
      sizeBytes: 725374161,
      ramRequirementGb: 6,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/61367dbfbb3598f94cb50b3b05ca9f885e6398dd/canary-1b-v2.tar.gz',
      fileName: 'canary-1b-v2.tar.gz',
      sha256:
          '02305b2a25f9cf3e7deaffa7f94df00efa44f442cd55c101c2cb9c000f904666',
      isArchive: true,
      runtimeEngine: 'onnx-asr',
      languages: ['25 European languages'],
      description:
          'NVIDIA Canary 1B v2 ONNX archive — high-accuracy 25-language European ASR and speech-to-text translation.',
    ),
    LocalModelSpec(
      id: 'cohere-transcribe-2-nano-q5_k',
      name: 'Cohere Transcribe 2.0 Nano (Q5_K GGUF · 14语言推荐)',
      family: 'Cohere Transcribe',
      kind: LocalModelKind.asr,
      sizeLabel: '339 MB',
      sizeBytes: 338856000,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/cstr/cohere-transcribe-2.0-nano-GGUF/resolve/main/cohere-transcribe-2-nano-q5_k.gguf',
      fileName: 'cohere-transcribe-2-nano-q5_k.gguf',
      sha256:
          '3382370e11f8bc6bf69e98873af20fc8fdb04f30bdc57521640f740405f5acbe',
      runtimeEngine: 'crispasr',
      languages: [
        'English',
        '中文 (zh)',
        '日本語',
        '한국어',
        'Deutsch',
        'Français',
        'Español',
        'Italiano',
        'Português',
        'Nederlands',
        'Polski',
        'Ελληνικά',
        'العربية',
        'Tiếng Việt',
      ],
      description:
          'Apache-2.0 339 MB Q5_K GGUF of Cohere Transcribe 2.0 Nano (14 languages, high accuracy-to-size ratio) — runs via CrispASR HTTP server or libcrispasr FFI on desktop & Android.',
    ),
    LocalModelSpec(
      id: 'cohere-transcribe-2-nano-q8_0',
      name: 'Cohere Transcribe 2.0 Nano (Q8_0 GGUF)',
      family: 'Cohere Transcribe',
      kind: LocalModelKind.asr,
      sizeLabel: '504 MB',
      sizeBytes: 504498240,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/cstr/cohere-transcribe-2.0-nano-GGUF/resolve/main/cohere-transcribe-2-nano-q8_0.gguf',
      fileName: 'cohere-transcribe-2-nano-q8_0.gguf',
      sha256:
          '190d17c4cc5eb57cea55d4b8dae41ec1c033c6f7e8a7bd1efcd526d0cc4e9037',
      runtimeEngine: 'crispasr',
      languages: [
        'English',
        '中文 (zh)',
        '日本語',
        '한국어',
        'Deutsch',
        'Français',
        'Español',
        'Italiano',
        'Português',
        'Nederlands',
        'Polski',
        'Ελληνικά',
        'العربية',
        'Tiếng Việt',
      ],
      description:
          'Apache-2.0 504 MB Q8_0 near-lossless GGUF of Cohere Transcribe 2.0 Nano (14 languages) — runs via CrispASR HTTP server or libcrispasr FFI.',
    ),
    LocalModelSpec(
      id: 'cohere-transcribe-2-nano-int4',
      name: 'Cohere Transcribe 2.0 Nano (INT4 ONNX · sherpa-onnx)',
      family: 'Cohere Transcribe',
      kind: LocalModelKind.asr,
      sizeLabel: '480 MB',
      sizeBytes: 479912093,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/Sporer/sherpa-onnx-cohere-transcribe-2.0-nano-int4/resolve/main/encoder.onnx',
      fileName: 'encoder.onnx',
      sha256:
          'fe9533c8ca1751a387f953dee23630b93af3a4200753e8c9adc024fb8d13f8c2',
      runtimeEngine: 'onnx-asr',
      languages: [
        'English',
        '中文 (zh)',
        '日本語',
        '한국어',
        'Deutsch',
        'Français',
        'Español',
        'Italiano',
        'Português',
        'Nederlands',
        'Polski',
        'Ελληνικά',
        'العربية',
        'Tiếng Việt',
      ],
      files: [
        ModelFileArtifact(
          fileName: 'encoder.onnx',
          downloadUrl:
              'https://huggingface.co/Sporer/sherpa-onnx-cohere-transcribe-2.0-nano-int4/resolve/main/encoder.onnx',
          sizeBytes: 378953,
          sha256:
              'fe9533c8ca1751a387f953dee23630b93af3a4200753e8c9adc024fb8d13f8c2',
        ),
        ModelFileArtifact(
          fileName: 'encoder.onnx.data',
          downloadUrl:
              'https://huggingface.co/Sporer/sherpa-onnx-cohere-transcribe-2.0-nano-int4/resolve/main/encoder.onnx.data',
          sizeBytes: 375134208,
          sha256:
              '11578f6b291907a062353bdd0fdfb96d68bf12283b007d9638e5fbd0ae24d984',
        ),
        ModelFileArtifact(
          fileName: 'decoder.onnx',
          downloadUrl:
              'https://huggingface.co/Sporer/sherpa-onnx-cohere-transcribe-2.0-nano-int4/resolve/main/decoder.onnx',
          sizeBytes: 329228,
          sha256:
              'f0db3d94f839be3df57a68ae9141d5581b9ce3925abc3af9a5ff1d7cdffaa8ba',
        ),
        ModelFileArtifact(
          fileName: 'decoder.onnx.data',
          downloadUrl:
              'https://huggingface.co/Sporer/sherpa-onnx-cohere-transcribe-2.0-nano-int4/resolve/main/decoder.onnx.data',
          sizeBytes: 103862272,
          sha256:
              'd920308c540eda9bbd5b704ceb0abfc4bc89c8621c86903418baf24c3a786369',
        ),
        ModelFileArtifact(
          fileName: 'tokens.txt',
          downloadUrl:
              'https://huggingface.co/Sporer/sherpa-onnx-cohere-transcribe-2.0-nano-int4/resolve/main/tokens.txt',
          sizeBytes: 207432,
          sha256:
              '21ab6cd6f8e45f78021764f2e904e66434ff3a82508463a7f0a218eada320899',
        ),
      ],
      description:
          'Apache-2.0 5-file INT4 sherpa-onnx bundle of Cohere Transcribe 2.0 Nano (14 languages) — runs via local ONNX Speech Worker or sherpa-onnx FFI on desktop & Android.',
    ),

    // ---- VAD & Speaker Diarization (5 ONNX models) ----
    LocalModelSpec(
      id: 'silero-vad',
      name: 'Silero VAD (ONNX)',
      family: 'Silero',
      kind: LocalModelKind.vad,
      sizeLabel: '1.72 MB',
      sizeBytes: 1807522,
      ramRequirementGb: 1,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/fd407079db7fc501d7f1d8ced7ebcec3eae12c5e/silero_vad.onnx',
      fileName: 'silero_vad.onnx',
      sha256:
          'a35ebf52fd3ce5f1469b2a36158dba761bc47b973ea3382b3186ca15b1f5af28',
      runtimeEngine: 'onnx-vad',
      languages: ['Language-agnostic'],
      description:
          'TalkBar pinned Silero VAD ONNX for low-latency dual-channel utterance detection and silence gating.',
    ),
    LocalModelSpec(
      id: 'wespeaker-voxceleb-resnet34-LM',
      name: 'WeSpeaker ResNet34-LM (ONNX)',
      family: 'WeSpeaker',
      kind: LocalModelKind.diarizer,
      sizeLabel: '25.3 MB',
      sizeBytes: 26530309,
      ramRequirementGb: 1,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/fd407079db7fc501d7f1d8ced7ebcec3eae12c5e/voxceleb_resnet34_LM.onnx',
      fileName: 'voxceleb_resnet34_LM.onnx',
      sha256:
          '7bb2f06e9df17cdf1ef14ee8a15ab08ed28e8d0ef5054ee135741560df2ec068',
      runtimeEngine: 'onnx-diarizer',
      languages: ['Language-agnostic'],
      description:
          'Lightweight WeSpeaker VoxCeleb ResNet34-LM speaker embedding extractor for fast voice clustering.',
    ),
    LocalModelSpec(
      id: 'sortformer-4spk',
      name: 'Sortformer Streaming 4-Speaker v2.1',
      family: 'NVIDIA Sortformer',
      kind: LocalModelKind.diarizer,
      sizeLabel: '469 MB',
      sizeBytes: 492243003,
      ramRequirementGb: 4,
      downloadUrl:
          'https://huggingface.co/TalkBar/voice-models/resolve/fd407079db7fc501d7f1d8ced7ebcec3eae12c5e/diar_streaming_sortformer_4spk-v2.1.onnx',
      fileName: 'diar_streaming_sortformer_4spk-v2.1.onnx',
      sha256:
          'f010a62654fd6d2adb70166265df2e53f5a766e354d2cce152b4c7966a04d02d',
      runtimeEngine: 'onnx-diarizer',
      languages: ['Language-agnostic'],
      description:
          'End-to-end streaming neural speaker diarizer supporting up to 4 concurrent meeting speakers.',
    ),
    LocalModelSpec(
      id: 'ultra-sortformer-8spk',
      name: 'Ultra Sortformer 8-Speaker v1',
      family: 'TalkBar Sortformer',
      kind: LocalModelKind.diarizer,
      sizeLabel: '469 MB',
      sizeBytes: 492246192,
      ramRequirementGb: 4,
      downloadUrl:
          'https://huggingface.co/TalkBar/ultra-sortformer-8spk/resolve/e8b756639ea6291642912b2acbc2fe80b69560e6/diar_streaming_sortformer_8spk-v1.onnx',
      fileName: 'diar_streaming_sortformer_8spk-v1.onnx',
      sha256:
          'f8dda3268c0a7009446b44edea789b25e4a01aae921c28da712050c74b75a252',
      runtimeEngine: 'onnx-diarizer',
      languages: ['Language-agnostic'],
      description:
          'TalkBar Ultra Sortformer neural diarizer scaling to 8 speakers for large team calls.',
    ),
    LocalModelSpec(
      id: 'nemotron3-diarization',
      name: 'Nemotron-3 Streaming Diarizer (INT8)',
      family: 'TalkBar Nemotron-3',
      kind: LocalModelKind.diarizer,
      sizeLabel: '101 MB',
      sizeBytes: 105561475,
      ramRequirementGb: 2,
      downloadUrl:
          'https://huggingface.co/TalkBar/nemotron3-diarization/resolve/e914ffa909091ebf8b723a3e4fbdbcc1defa43a2/step_int8.onnx',
      fileName: 'step_int8.onnx',
      sha256:
          '1f18a5aed4909677d3618c9e6ed6e3003720b6d6e766f0f8b337aa4fcb0a9d2a',
      runtimeEngine: 'onnx-diarizer',
      languages: ['Language-agnostic'],
      files: [
        ModelFileArtifact(
          fileName: 'step_int8.onnx',
          downloadUrl:
              'https://huggingface.co/TalkBar/nemotron3-diarization/resolve/e914ffa909091ebf8b723a3e4fbdbcc1defa43a2/step_int8.onnx',
          sizeBytes: 103325385,
          sha256:
              '1f18a5aed4909677d3618c9e6ed6e3003720b6d6e766f0f8b337aa4fcb0a9d2a',
        ),
        ModelFileArtifact(
          fileName: 'embed.onnx',
          downloadUrl:
              'https://huggingface.co/TalkBar/nemotron3-diarization/resolve/e914ffa909091ebf8b723a3e4fbdbcc1defa43a2/embed.onnx',
          sizeBytes: 2102458,
          sha256:
              '2e8796e42286abe2e2d7d44a97fab7e5a7d06b2d4cbee82a3a0f730cfff84a33',
        ),
        ModelFileArtifact(
          fileName: 'mel_filters.bin',
          downloadUrl:
              'https://huggingface.co/TalkBar/nemotron3-diarization/resolve/e914ffa909091ebf8b723a3e4fbdbcc1defa43a2/mel_filters.bin',
          sizeBytes: 131584,
          sha256:
              'bce5ec5f194a5913f6508cee5a85512e7bad2352db8fc28f5c6ff75af8b09137',
        ),
        ModelFileArtifact(
          fileName: 'silence_embeds.bin',
          downloadUrl:
              'https://huggingface.co/TalkBar/nemotron3-diarization/resolve/e914ffa909091ebf8b723a3e4fbdbcc1defa43a2/silence_embeds.bin',
          sizeBytes: 2048,
          sha256:
              'd4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7',
        ),
      ],
      description:
          '4-file compact INT8 Nemotron-3 streaming speaker diarizer for efficient real-time speaker tracking.',
    ),
  ];

  static LocalModelSpec? modelById(String id) {
    final normalized = WorkspaceSettings.normalizeLegacyModelId(id);
    for (final m in localModels) {
      if (m.id == normalized) return m;
    }
    return null;
  }

  static SessionTemplate templateById(String id) =>
      sessionTemplates.firstWhere(
        (t) => t.id == id,
        orElse: () => sessionTemplates[1],
      );

  static const String defaultDictationPolishPrompt =
      'Clean up filler words (uh, um, like), fix punctuation, capitalization, '
      'and grammar while preserving the speaker\'s exact meaning, technical terms, '
      'and tone. Return only the polished text without commentary.';

  static List<WorkspaceRecord> defaultWorkspaces(DateTime now) => [
        WorkspaceRecord(
          id: 'ws_default',
          name: 'VoxBar Workspace',
          profile: 'engineering',
          icon: 'workspace',
          defaultTemplateId: 'meeting',
          defaultLanguage: 'auto',
          isDefault: true,
          createdAt: now,
        ),
      ];

  static List<IdentityProfile> defaultIdentityProfiles(DateTime now) => [
        IdentityProfile(
          id: 'id_me_default',
          name: 'Alex',
          role: 'Product & Engineering',
          organization: 'Northstar Systems',
          email: 'alex@northstar.example',
          bio: 'Primary workspace owner for speaker attribution and AI context.',
          isDefault: true,
          createdAt: now,
        ),
      ];

  static List<TopicRecord> defaultTopics(DateTime now) => [
        TopicRecord(
          id: 'topic_local_ai',
          name: 'Local AI',
          colorHex: '#D97706',
          description: 'On-device GGUF models, ONNX ASR, and llama.cpp runtime.',
          createdAt: now,
        ),
        TopicRecord(
          id: 'topic_privacy',
          name: 'Privacy & Security',
          colorHex: '#059669',
          description: 'Private AI Mode, air-gapped workflows, and zero egress.',
          createdAt: now,
        ),
        TopicRecord(
          id: 'topic_audio',
          name: 'Audio Capture',
          colorHex: '#2563EB',
          description: 'WASAPI loopback, AudioPlaybackCapture, VAD, and diarization.',
          createdAt: now,
        ),
      ];

  static List<MemoryCategoryRecord> defaultMemoryCategories(DateTime now) => [
        MemoryCategoryRecord(
          id: 'memcat_architecture',
          name: 'Architecture',
          colorHex: '#2563EB',
          description: 'System architecture, APIs, and technical constraints.',
          createdAt: now,
        ),
        MemoryCategoryRecord(
          id: 'memcat_customer',
          name: 'Customer Insights',
          colorHex: '#059669',
          description: 'Customer requirements, objections, and feedback.',
          createdAt: now,
        ),
        MemoryCategoryRecord(
          id: 'memcat_policy',
          name: 'Security & Policy',
          colorHex: '#DC2626',
          description: 'Compliance, privacy rules, and approval gates.',
          createdAt: now,
        ),
      ];

  static List<LiveLayoutPreset> defaultLiveLayouts(DateTime now) =>
      LiveLayoutPreset.builtIns;

  static List<NoteAiCommand> defaultNoteAiCommands(DateTime now) => [
        NoteAiCommand(
          id: 'nac_exec_brief',
          name: 'Executive 3-Bullet Brief',
          instruction:
              'Condense this note into exactly 3 executive bullet points highlighting impact, decision, and next step.',
          isPinned: true,
          createdAt: now,
        ),
        NoteAiCommand(
          id: 'nac_risks',
          name: 'Extract Risks & Blockers',
          instruction:
              'List every risk, dependency, and blocker mentioned or implied in this note with a suggested mitigation for each.',
          isPinned: true,
          createdAt: now,
        ),
        NoteAiCommand(
          id: 'nac_followup',
          name: 'Draft Follow-Up Email',
          instruction:
              'Rewrite this note as a concise, polite stakeholder follow-up email with a clear subject line and next steps.',
          isPinned: false,
          createdAt: now,
        ),
      ];

  static List<CustomBriefPreset> defaultCustomBriefPresets(DateTime now) => [
        CustomBriefPreset(
          id: 'brief_preset_meeting',
          name: 'Pre-Meeting Prep',
          description: 'Context from prior sessions, open action items, and attendees.',
          scope: 'meeting',
          promptTemplate:
              'Prepare a structured pre-meeting brief with prior context, open commitments, key risks, and 3 smart questions to ask.',
          sections: const ['Context', 'Open Commitments', 'Risks', 'Questions'],
          createdAt: now,
        ),
        CustomBriefPreset(
          id: 'brief_preset_weekly',
          name: 'Weekly Executive Digest',
          description: 'Cross-project decisions, momentum, and blockers from the past week.',
          scope: 'weekly',
          promptTemplate:
              'Synthesize the past 7 days of sessions and tasks into an executive weekly digest: Highlights, Decisions, Blockers, and Next Week Priorities.',
          sections: const ['Highlights', 'Decisions', 'Blockers', 'Next Week'],
          createdAt: now,
        ),
      ];
}
