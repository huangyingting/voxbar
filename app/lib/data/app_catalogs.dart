import 'package:material_ui/material_ui.dart';

import '../models/domain_models.dart';
import '../services/ai_capabilities.dart';

/// The 9 selectable workspace accent colors.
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

/// A ready-made set of on-device speech models with everything a recording
/// needs: speech recognition, speaker separation and voice identity. Silero
/// VAD ships with the app; AI notes come from VoxBar Cloud.
class ModelPreset {
  const ModelPreset({
    required this.id,
    required this.asrModelId,
    required this.diarizationModel,
    required this.diarizerModelId,
    required this.minRamGb,
  });

  final String id;
  final String asrModelId;

  /// The diarizer setting (`nemotron3` / `sortformer`) and its model.
  final String diarizationModel;
  final String diarizerModelId;

  /// Memory the preset needs to run comfortably.
  final int minRamGb;

  /// Models the preset downloads, in order: speech recognition first.
  List<String> get modelIds => [
    asrModelId,
    diarizerModelId,
    'wespeaker-voxceleb-resnet34-LM',
    'dpdfnet-baseline',
  ];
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

  /// Notes follow the topics discussed unless a format is chosen for the
  /// note, its folder or its calendar series. The id of "no format".
  static const String adaptiveFormatId = '';

  /// The note shown as "Adaptive" in the format picker.
  static const SessionTemplate adaptiveFormat = SessionTemplate(
    id: adaptiveFormatId,
    name: 'Adaptive',
    description: 'Sections follow the topics discussed and your own notes.',
    defaultAudioMode: AudioSourceMode.micAndSystem,
    sections: [],
    iconName: 'auto_awesome',
  );

  /// Fixed note formats, for teams that want the same sections every time.
  static const List<SessionTemplate> sessionTemplates = [
    SessionTemplate(
      id: 'meeting',
      name: 'Meeting',
      description:
          'Team meetings and group discussions with speaker separation.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: [
        'Discussion',
        'Decisions',
        'Action Items & Owners',
        'Open Questions',
        'Risks',
      ],
      iconName: 'groups',
    ),
    SessionTemplate(
      id: 'sales',
      name: 'Sales Call',
      description: 'Discovery and deal calls: needs, budget, decision process, objections.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: [
        'Customer & Context',
        'Pain Points & Goals',
        'Budget & Timeline',
        'Decision Process & Stakeholders',
        'Objections & Competitors',
        'Next Steps',
      ],
      iconName: 'handshake',
    ),
    SessionTemplate(
      id: 'lecture',
      name: 'Lecture',
      description: 'Classes, courses and talks: concepts, definitions and what to review.',
      defaultAudioMode: AudioSourceMode.microphone,
      sections: [
        'Key Concepts',
        'Definitions & Terms',
        'Examples & Formulas',
        'Assignments & Deadlines',
        'Questions to Review',
      ],
      iconName: 'school',
    ),
    SessionTemplate(
      id: 'interview',
      name: 'Job Interview',
      description:
          'Hiring interviews: background, evidence and a recommendation.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: [
        'Candidate Background',
        'Strengths & Evidence',
        'Concerns',
        'Questions Asked',
        'Recommendation',
      ],
      iconName: 'record_voice_over',
    ),
    SessionTemplate(
      id: 'research',
      name: 'User Research',
      description:
          'Customer and user interviews: workflows, pains, quotes, insights.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: [
        'Participant & Context',
        'Current Workflow',
        'Pain Points',
        'Notable Quotes',
        'Insights & Opportunities',
      ],
      iconName: 'manage_search',
    ),
    SessionTemplate(
      id: 'formal',
      name: 'Formal Minutes',
      description: 'Agenda items, discussion, resolutions, owners and dates.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: [
        'Attendees',
        'Agenda',
        'Discussion by Item',
        'Resolutions',
        'Action Items, Owners & Deadlines',
      ],
      iconName: 'gavel',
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
      id: 'standup',
      name: 'Daily Standup',
      description: 'Rapid progress updates, blockers, and daily priorities.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: ['Completed', 'Up Next', 'Blockers'],
      iconName: 'bolt',
    ),
    SessionTemplate(
      id: 'call',
      name: 'Call',
      description: 'Client, partner, or external phone & video calls.',
      defaultAudioMode: AudioSourceMode.micAndSystem,
      sections: ['Overview', 'Key Takeaways', 'Action Items', 'Follow-ups'],
      iconName: 'call',
    ),
    SessionTemplate(
      id: 'in_person',
      name: 'In-person Meeting',
      description: 'Room microphone capture for face-to-face conversations.',
      defaultAudioMode: AudioSourceMode.microphone,
      sections: ['Discussion', 'Decisions', 'Next Steps'],
      iconName: 'mic',
    ),
    SessionTemplate(
      id: 'podcast',
      name: 'Podcast',
      description: 'Interviews, webinars, and long-form system audio.',
      defaultAudioMode: AudioSourceMode.systemAudio,
      sections: ['Core Thesis', 'Notable Quotes', 'Topics', 'Takeaways'],
      iconName: 'podcasts',
    ),
  ];

  static const List<String> noteTemplates = [
    'Blank note',
    'Discovery call',
    'Decision record',
    'Retrospective',
    'Weekly review',
    'Architecture brief',
  ];

  /// Built-in skills. Text skills rewrite a document, a selection or a
  /// dictation; meeting skills work on one meeting; workspace skills write
  /// briefs across meetings. `{language}` is the translation language.
  static final List<SkillDefinition> builtInSkills = [
    for (final (id, name, description, prompt) in const [
      (
        'rw_clean',
        'Clean up',
        'Remove filler words and fix grammar and punctuation.',
        'Remove filler words (um, uh, like, you know), fix grammar and punctuation, and keep the meaning and every detail.',
      ),
      (
        'rw_concise',
        'Make concise',
        'A shorter version without repetition.',
        'Make the text significantly shorter and crisper without losing decisions, tasks or facts.',
      ),
      (
        'rw_expand',
        'Expand',
        'A fuller, structured document.',
        'Expand into a well-structured document with clear Markdown headings and next steps.',
      ),
      (
        'rw_formal',
        'Formal',
        'Polished, professional wording.',
        'Rewrite in a polished, formal business tone.',
      ),
      (
        'rw_casual',
        'Casual',
        'Friendly, conversational wording.',
        'Rewrite in a friendly, approachable, conversational tone.',
      ),
      (
        'rw_bullets',
        'Bullet points',
        'Every key point as a Markdown list.',
        'Convert into clean Markdown bullet points capturing every key point.',
      ),
      (
        'rw_email',
        'Email draft',
        'A ready-to-send email.',
        'Format as a concise, ready-to-send email with a subject line, greeting, body and sign-off.',
      ),
      (
        'rw_tasks',
        'Extract tasks',
        'Tasks and follow-ups as a checklist.',
        'Extract all concrete tasks and follow-ups as a Markdown checklist (- [ ] ...).',
      ),
      (
        'rw_summary',
        'Summarize',
        'A short summary and key points.',
        'Write a crisp 2-3 sentence summary followed by key bullet points.',
      ),
      (
        'rw_translate',
        'Translate',
        'Into your translation language.',
        'Translate accurately into {language}, keeping names, numbers and Markdown formatting.',
      ),
    ])
      SkillDefinition(
        id: id,
        name: name,
        description: description,
        promptTemplate: prompt,
        scope: SkillScope.text,
        isBuiltIn: true,
        createdAt: DateTime(2026),
      ),
    // Outputs from one meeting, and outputs across a subject's meetings:
    // their prompts are VoxBar Cloud's (prompts.json), shared with the app.
    for (final o in AiCapabilities.outputs)
      SkillDefinition(
        id: o.id,
        name: o.name,
        description: o.description,
        promptTemplate: o.prompt,
        scope: o.scope == 'subject' ? SkillScope.workspace : SkillScope.meeting,
        subjectKinds: o.kinds,
        isBuiltIn: true,
        createdAt: DateTime(2026),
      ),
    for (final (id, name, description, prompt) in const [
      (
        'brief_daily',
        'Daily brief',
        "Today's meetings, open tasks and what's coming up.",
        'Summarize key outcomes from recent meetings, urgent open tasks, decisions, and upcoming meetings.',
      ),
      (
        'brief_weekly',
        'Weekly digest',
        'Decisions, milestones and follow-ups from the past 7 days.',
        'Write a concise weekly progress brief grouped by project: decisions made, milestones, open risks and follow-ups.',
      ),
    ])
      SkillDefinition(
        id: id,
        name: name,
        description: description,
        promptTemplate: prompt,
        scope: SkillScope.workspace,
        isBuiltIn: true,
        createdAt: DateTime(2026),
      ),
  ];

  /// VoxBar Cloud first (the default for AI features), then providers for
  /// bring-your-own-key use.
  static const List<AiProviderProfile> defaultProviders = [
    voxbarCloudProvider,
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
      modelId: 'claude-opus-5-5',
      apiKey: '',
      isLocal: false,
      enabled: false,
    ),
  ];

  /// Model files an earlier catalog downloaded (path under the models
  /// folder) and the files that replaced them; the old ones are deleted once
  /// the new ones are downloaded.
  static const Map<String, String> supersededModelFiles = {
    'diar_streaming_sortformer_4spk-v2.1.onnx':
        'diar_streaming_sortformer_4spk-v2.1.int8.onnx',
    'diar_streaming_sortformer_8spk-v1.onnx':
        'diar_streaming_sortformer_8spk-v1.int8.onnx',
    'sensevoice-small-int8/sensevoice-small.int8.onnx':
        'sensevoice-small-int8/sensevoice-small.s8.int8.onnx',
  };

  static const String voxbarCloudProviderId = 'voxbar-cloud';

  /// Where VoxBar Cloud runs.
  static const String voxbarCloudUrl = 'https://voxbar.genisisiq.com';

  /// Addresses VoxBar Cloud never answered at; saved settings move on.
  static const Set<String> retiredVoxbarCloudUrls = {'https://api.voxbar.app'};

  /// The VoxBar Cloud API.
  static const AiProviderProfile voxbarCloudProvider = AiProviderProfile(
    id: voxbarCloudProviderId,
    name: 'VoxBar Cloud',
    type: AiProviderType.voxbarCloud,
    baseUrl: voxbarCloudUrl,
    modelId: 'auto',
    isLocal: false,
  );

  /// Provider ids of removed local AI runtimes, dropped from saved data.
  static const Set<String> removedProviderIds = {
    'builtin-local',
    'ollama-local',
    'lmstudio-local',
  };

  /// Curated major Cloud LLM presets for bring-your-own-key setup.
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
      subtitle: 'Claude Opus / Sonnet / Haiku',
      providerType: AiProviderType.anthropic,
      defaultBaseUrl: 'https://api.anthropic.com',
      defaultModelId: 'claude-opus-5-5',
      suggestedModels: [
        'claude-opus-5-5',
        'claude-sonnet-5-5',
        'claude-haiku-5-5',
      ],
    ),
    CloudLlmPreset(
      id: 'gemini-byok',
      name: 'Google Gemini',
      subtitle: 'Gemini 2.5 Flash / Pro (OpenAI-compatible)',
      providerType: AiProviderType.openAiCompatible,
      defaultBaseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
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

  /// On-device speech model catalog with pinned Hugging Face URLs, verified
  /// SHA-256 digests, and exact byte sizes: 4 ASR models (Cohere Transcribe 2.0 Nano / full via CrispASR, SenseVoice and
  /// GigaAM via sherpa-onnx), and 5 VAD & diarization models.
  static const List<LocalModelSpec> localModels = [
    // ---- ASR / Speech-to-Text (CrispASR GGUF + sherpa-onnx ONNX models) ----
    LocalModelSpec(
      id: 'gigaamV3',
      name: 'GigaAM v3 (INT8 ONNX)',
      family: 'GigaAM',
      kind: LocalModelKind.asr,
      sizeLabel: '215 MB',
      sizeBytes: 224895668,
      ramRequirementGb: 2,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/gigaam-v3/model.int8.onnx',
      fileName: 'model.int8.onnx',
      sha256:
          'd5fea8df94263c285e54b21e5774b707c707192d3bdbeffd7b1eb07fb6743b35',
      runtimeEngine: 'onnx-asr',
      languages: ['Russian'],
      files: [
        ModelFileArtifact(
          fileName: 'model.int8.onnx',
          downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/gigaam-v3/model.int8.onnx',
          sizeBytes: 224893661,
          sha256: 'd5fea8df94263c285e54b21e5774b707c707192d3bdbeffd7b1eb07fb6743b35',
        ),
        ModelFileArtifact(
          fileName: 'tokens.txt',
          downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/gigaam-v3/tokens.txt',
          sizeBytes: 2007,
          sha256: '142de7570b3de5b3035ce111a89c228e80e6085273731d944093ddf24fa539cd',
        ),
      ],
      description: 'GigaAM v3 CTC with punctuation, INT8 (sherpa-onnx export) — compact, high-accuracy Russian speech recognition.',
    ),
    LocalModelSpec(
      id: 'sensevoice-small-int8',
      name: 'SenseVoice Small (INT8 ONNX)',
      family: 'FunAudioLLM SenseVoice',
      kind: LocalModelKind.asr,
      sizeLabel: '230 MB',
      sizeBytes: 241289063,
      ramRequirementGb: 2,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/sensevoice-small-int8/model.s8.int8.onnx',
      fileName: 'sensevoice-small.s8.int8.onnx',
      sha256:
          '184282d558eafaf63bfee6918c4b5f63847893735d81a691da3c95084cb8ac2b',
      runtimeEngine: 'onnx-asr',
      languages: ['中文 (zh)', '粤语 (yue)', 'English', '日本語', '한국어'],
      files: [
        ModelFileArtifact(
          fileName: 'sensevoice-small.s8.int8.onnx',
          downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/sensevoice-small-int8/model.s8.int8.onnx',
          sizeBytes: 240973169,
          sha256: '184282d558eafaf63bfee6918c4b5f63847893735d81a691da3c95084cb8ac2b',
        ),
        ModelFileArtifact(
          fileName: 'tokens.txt',
          downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/sensevoice-small-int8/tokens.txt',
          sizeBytes: 315894,
          sha256: 'f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc',
        ),
      ],
      description: 'Ultra-light 230 MB INT8 ONNX multilingual ASR tuned for Mandarin, Cantonese, English, Japanese, and Korean — ideal for pocket phone recording.',
    ),
    LocalModelSpec(
      id: 'cohere-transcribe-2-nano-q5_k',
      name: 'Cohere Transcribe 2.0 Nano (Q5_K GGUF)',
      family: 'Cohere Transcribe',
      kind: LocalModelKind.asr,
      sizeLabel: '339 MB',
      sizeBytes: 338856000,
      ramRequirementGb: 2,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/cohere-transcribe-2-nano/cohere-transcribe-2-nano-q5_k.gguf',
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
      description: 'Apache-2.0 339 MB Q5_K GGUF of Cohere Transcribe 2.0 Nano (14 languages, high accuracy-to-size ratio) — runs via CrispASR HTTP server or libcrispasr FFI on desktop & Android.',
    ),
    LocalModelSpec(
      id: 'cohere-transcribe-2-q5_k',
      name: 'Cohere Transcribe 2.0 (Q5_K GGUF)',
      family: 'Cohere Transcribe',
      kind: LocalModelKind.asr,
      sizeLabel: '1.52 GB',
      sizeBytes: 1517371360,
      ramRequirementGb: 4,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/cohere-transcribe-2/cohere-transcribe-2-q5_k.gguf',
      fileName: 'cohere-transcribe-2-q5_k.gguf',
      sha256:
          'f13ebce25f139a2cff7055b185a54238bc63f47f849ca41cedc5592a9761bb41',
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
      description: 'Apache-2.0 2B-parameter Cohere Transcribe 2.0, Q5_K GGUF (14 languages) — the most accurate local model in our evaluation (Chinese 2.6% CER, English 3.2% WER) but ~3.5× slower than Nano; for fast desktops.',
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
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/silero-vad/silero_vad.onnx',
      fileName: 'silero_vad.onnx',
      sha256:
          'a35ebf52fd3ce5f1469b2a36158dba761bc47b973ea3382b3186ca15b1f5af28',
      runtimeEngine: 'onnx-vad',
      languages: ['Language-agnostic'],
      description: 'Detects when someone is speaking and cuts live and imported audio into speech segments before transcription.',
    ),
    LocalModelSpec(
      id: 'wespeaker-voxceleb-resnet34-LM',
      name: 'WeSpeaker ResNet34-LM (ONNX)',
      family: 'WeSpeaker',
      kind: LocalModelKind.speaker,
      sizeLabel: '25.3 MB',
      sizeBytes: 26530309,
      ramRequirementGb: 1,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/wespeaker-voxceleb-resnet34-LM/voxceleb_resnet34_LM.onnx',
      fileName: 'voxceleb_resnet34_LM.onnx',
      sha256:
          '7bb2f06e9df17cdf1ef14ee8a15ab08ed28e8d0ef5054ee135741560df2ec068',
      runtimeEngine: 'onnx-diarizer',
      languages: ['Language-agnostic'],
      description: 'Recognizes voices: keeps speakers consistent across pauses and names people you have identified before.',
    ),
    LocalModelSpec(
      id: 'dpdfnet-baseline',
      name: 'DPDFNet Baseline (ONNX)',
      family: 'DPDFNet',
      kind: LocalModelKind.denoiser,
      sizeLabel: '8.3 MB',
      sizeBytes: 8722707,
      ramRequirementGb: 1,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/dpdfnet/baseline.onnx',
      fileName: 'dpdfnet_baseline.onnx',
      sha256:
          '371d26182aff0e1e0d31354e24c81f79cd57458f5a7dd003fc10a7ebf64255e0',
      runtimeEngine: 'onnx-denoiser',
      languages: ['Language-agnostic'],
      description: "In noisy places (street, café, bus, open office) speech detection hears the microphone denoised, so noise isn't transcribed and fewer words are lost. Transcription still uses the audio as recorded.",
    ),
    LocalModelSpec(
      id: 'sortformer-4spk',
      name: 'Sortformer Streaming 4-Speaker v2.1 (INT8)',
      family: 'NVIDIA Sortformer',
      kind: LocalModelKind.diarizer,
      sizeLabel: '174 MB',
      sizeBytes: 182478940,
      ramRequirementGb: 2,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/sortformer-4spk/diar_streaming_sortformer_4spk-v2.1.int8.onnx',
      fileName: 'diar_streaming_sortformer_4spk-v2.1.int8.onnx',
      sha256:
          '8002b0387464c7b170c274367dcc9a1bad711502270a361d4855979b780b3eb9',
      runtimeEngine: 'onnx-diarizer',
      languages: ['Language-agnostic'],
      description: 'Separates up to 4 speakers live during recordings (NVIDIA Streaming Sortformer v2.1).',
    ),
    LocalModelSpec(
      id: 'ultra-sortformer-8spk',
      name: 'Ultra Sortformer 8-Speaker v1 (INT8)',
      family: 'NVIDIA Sortformer',
      kind: LocalModelKind.diarizer,
      sizeLabel: '174 MB',
      sizeBytes: 182479845,
      ramRequirementGb: 2,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/ultra-sortformer-8spk/diar_streaming_sortformer_8spk-v1.int8.onnx',
      fileName: 'diar_streaming_sortformer_8spk-v1.int8.onnx',
      sha256:
          'c9ec79e1def170b8a3e2a13def55f35fb870f6c0515a300418c4a90754f1ab8a',
      runtimeEngine: 'onnx-diarizer',
      languages: ['Language-agnostic'],
      description: 'Separates up to 8 speakers live, for meetings with more than 4 voices.',
    ),
    LocalModelSpec(
      id: 'nemotron3-diarization',
      name: 'Nemotron-3 Streaming Diarizer (INT8)',
      family: 'NVIDIA Nemotron-3',
      kind: LocalModelKind.diarizer,
      sizeLabel: '101 MB',
      sizeBytes: 105561475,
      ramRequirementGb: 2,
      downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/nemotron3-diarization/step_int8.onnx',
      fileName: 'step_int8.onnx',
      sha256:
          '1f18a5aed4909677d3618c9e6ed6e3003720b6d6e766f0f8b337aa4fcb0a9d2a',
      runtimeEngine: 'onnx-diarizer',
      languages: ['Language-agnostic'],
      files: [
        ModelFileArtifact(
          fileName: 'step_int8.onnx',
          downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/nemotron3-diarization/step_int8.onnx',
          sizeBytes: 103325385,
          sha256: '1f18a5aed4909677d3618c9e6ed6e3003720b6d6e766f0f8b337aa4fcb0a9d2a',
        ),
        ModelFileArtifact(
          fileName: 'embed.onnx',
          downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/nemotron3-diarization/embed.onnx',
          sizeBytes: 2102458,
          sha256: '2e8796e42286abe2e2d7d44a97fab7e5a7d06b2d4cbee82a3a0f730cfff84a33',
        ),
        ModelFileArtifact(
          fileName: 'mel_filters.bin',
          downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/nemotron3-diarization/mel_filters.bin',
          sizeBytes: 131584,
          sha256: 'bce5ec5f194a5913f6508cee5a85512e7bad2352db8fc28f5c6ff75af8b09137',
        ),
        ModelFileArtifact(
          fileName: 'silence_embeds.bin',
          downloadUrl: 'https://huggingface.co/huangyingting/voxbar-models/resolve/3e8a457e6995d276eb4162216bafc858c6d6cbd8/nemotron3-diarization/silence_embeds.bin',
          sizeBytes: 2048,
          sha256: 'd4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7',
        ),
      ],
      description: 'Detects up to 8 speakers (NVIDIA Nemotron 3, INT8); Automatic mode uses it when a session expects more than 4 voices.',
    ),
  ];

  /// On-device model sets, lightest first.
  static const List<ModelPreset> modelPresets = [
    ModelPreset(
      id: 'light',
      asrModelId: 'sensevoice-small-int8',
      diarizationModel: 'nemotron3',
      diarizerModelId: 'nemotron3-diarization',
      minRamGb: 4,
    ),
    ModelPreset(
      id: 'balanced',
      asrModelId: 'cohere-transcribe-2-nano-q5_k',
      diarizationModel: 'nemotron3',
      diarizerModelId: 'nemotron3-diarization',
      minRamGb: 12,
    ),
    ModelPreset(
      id: 'best',
      asrModelId: 'cohere-transcribe-2-q5_k',
      diarizationModel: 'sortformer',
      diarizerModelId: 'sortformer-4spk',
      minRamGb: 24,
    ),
  ];

  static ModelPreset? modelPresetById(String id) =>
      modelPresets.where((p) => p.id == id).firstOrNull;

  static LocalModelSpec? modelById(String id) {
    for (final m in localModels) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// [settings] with every active model that is no longer in the catalog
  /// (removed in an update) replaced by that slot's default, and AI routed
  /// to removed local runtimes moved to VoxBar Cloud.
  static WorkspaceSettings withKnownModels(WorkspaceSettings settings) {
    const defaults = WorkspaceSettings();
    String known(String id, String fallback) =>
        modelById(id) != null ? id : fallback;
    // AI that ran on removed local runtimes now runs on VoxBar Cloud.
    final routes = {
      for (final e in settings.operationProviderMap.entries)
        e.key: removedProviderIds.contains(e.value)
            ? voxbarCloudProviderId
            : e.value,
    };
    return settings.copyWith(
      operationProviderMap: routes,
      activeAsrModelId: known(
        settings.activeAsrModelId,
        defaults.activeAsrModelId,
      ),
      activeVadModelId: known(
        settings.activeVadModelId,
        defaults.activeVadModelId,
      ),
    );
  }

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

  /// Tags shared by notes and tasks.
  static List<TopicRecord> defaultTopics(DateTime now) => [
    TopicRecord(
      id: 'tag_urgent',
      name: 'Urgent',
      colorHex: '#DC2626',
      createdAt: now,
    ),
    TopicRecord(
      id: 'tag_followup',
      name: 'Follow-up',
      colorHex: '#D97706',
      createdAt: now,
    ),
    TopicRecord(
      id: 'topic_local_ai',
      name: 'On-device speech',
      colorHex: '#D97706',
      description: 'Speech recognition, VAD and speaker models on the device.',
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
      description:
          'WASAPI loopback, AudioPlaybackCapture, VAD, and diarization.',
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
}
