import 'dart:convert';
import 'dart:math' as math;

import 'workspace_models.dart';

export 'workspace_models.dart';
export 'integration_models.dart';

List<dynamic> _safeDecodeList(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) return decoded;
  } catch (_) {}
  return const [];
}

/// A note format id; '' (adaptive) for none or the old default ids, which
/// never named a format.
String _formatId(String? id) =>
    const {null, 'tpl-general', 'general', 'tpl_general'}.contains(id)
    ? ''
    : id!;

Map<String, dynamic>? _safeDecodeMap(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return null;
}

List<String> _safeDecodeStringList(String? raw) =>
    _safeDecodeList(raw).map((e) => e.toString()).toList();

List<double> _safeDecodeDoubleList(String? raw) =>
    _safeDecodeList(raw).whereType<num>().map((e) => e.toDouble()).toList();

List<T> _safeDecodeObjectList<T>(
  String? raw,
  T Function(Map<String, dynamic>) builder,
) =>
    _safeDecodeList(raw)
        .whereType<Map>()
        .map((e) => builder(Map<String, dynamic>.from(e)))
        .toList();

enum SessionStatus { scheduled, recording, paused, completed }

enum AudioSourceMode { microphone, systemAudio, micAndSystem, uploadedFile }

extension AudioSourceModeX on AudioSourceMode {
  String get label => switch (this) {
    AudioSourceMode.microphone => 'Microphone',
    AudioSourceMode.systemAudio => 'System Audio',
    AudioSourceMode.micAndSystem => 'Mic + System Audio',
    AudioSourceMode.uploadedFile => 'Audio File',
  };
}

enum ActionItemKind { task, followUp, question, decision }

extension ActionItemKindX on ActionItemKind {
  String get label => switch (this) {
    ActionItemKind.task => 'Task',
    ActionItemKind.followUp => 'Follow-up',
    ActionItemKind.question => 'Question',
    ActionItemKind.decision => 'Decision',
  };

  String labelFor({required bool isChinese}) => !isChinese
      ? label
      : switch (this) {
          ActionItemKind.task => '任务',
          ActionItemKind.followUp => '跟进',
          ActionItemKind.question => '问题',
          ActionItemKind.decision => '决策',
        };
}

enum ActionItemStatus { open, done }

/// Per-session memory privacy mode controlling live recall, Ask AI memory
/// retrieval, knowledge suggestions, and cross-session workspace search.
enum SessionMemoryMode { normal, sessionOnly, manualOnly, sensitive }

extension SessionMemoryModeX on SessionMemoryMode {
  String get storageValue => switch (this) {
    SessionMemoryMode.normal => 'normal',
    SessionMemoryMode.sessionOnly => 'session_only',
    SessionMemoryMode.manualOnly => 'manual_only',
    SessionMemoryMode.sensitive => 'sensitive',
  };

  static SessionMemoryMode fromStorage(String? raw) => switch (raw) {
    'session_only' || 'sessionOnly' => SessionMemoryMode.sessionOnly,
    'manual_only' || 'manualOnly' => SessionMemoryMode.manualOnly,
    'sensitive' => SessionMemoryMode.sensitive,
    _ => SessionMemoryMode.normal,
  };

  String label({required bool isChinese}) => switch (this) {
    SessionMemoryMode.normal => isChinese ? '标准记忆' : 'Normal',
    SessionMemoryMode.sessionOnly => isChinese ? '仅限本会话' : 'Session Only',
    SessionMemoryMode.manualOnly => isChinese ? '仅手动保存' : 'Manual Only',
    SessionMemoryMode.sensitive => isChinese ? '敏感保密' : 'Sensitive',
  };

  String description({required bool isChinese}) => switch (this) {
    SessionMemoryMode.normal =>
      isChinese
          ? '参与实时记忆召回、AI 检索与知识建议'
          : 'Included in live recall, Ask AI, suggestions, and search',
    SessionMemoryMode.sessionOnly =>
      isChinese
          ? '仅使用本次会话内容，不召回历史记忆'
          : 'Uses only this session context; no cross-session recall',
    SessionMemoryMode.manualOnly =>
      isChinese
          ? '不自动提取记忆建议，仅保留手动保存的卡片'
          : 'No automatic memory suggestions; manual saves only',
    SessionMemoryMode.sensitive =>
      isChinese
          ? '完全隔离：禁止记忆召回、建议与全局搜索'
          : 'Isolated: excluded from recall, suggestions, and global search',
  };
}

/// What a memory card holds. Decisions, commitments and open questions are
/// tasks (Tasks › Decisions / Questions), not memories.
enum KnowledgeCategory {
  fact,
  preference,
  risk,
  relationshipContext,
  instruction,
  keyMoment,
  contractTerm,
  pricingDetail,
  technicalDetail,
}

extension KnowledgeCategoryX on KnowledgeCategory {
  String get label => switch (this) {
    KnowledgeCategory.fact => 'Fact',
    KnowledgeCategory.preference => 'Preference',
    KnowledgeCategory.risk => 'Risk',
    KnowledgeCategory.relationshipContext => 'Relationship Context',
    KnowledgeCategory.instruction => 'Instruction',
    KnowledgeCategory.keyMoment => 'Key Moment',
    KnowledgeCategory.contractTerm => 'Contract Term',
    KnowledgeCategory.pricingDetail => 'Pricing Detail',
    KnowledgeCategory.technicalDetail => 'Technical Detail',
  };

  String get labelZh => switch (this) {
    KnowledgeCategory.fact => '事实',
    KnowledgeCategory.preference => '偏好',
    KnowledgeCategory.risk => '风险',
    KnowledgeCategory.relationshipContext => '关系背景',
    KnowledgeCategory.instruction => '指令规范',
    KnowledgeCategory.keyMoment => '关键时刻',
    KnowledgeCategory.contractTerm => '合同条款',
    KnowledgeCategory.pricingDetail => '定价细节',
    KnowledgeCategory.technicalDetail => '技术细节',
  };
}

enum SuggestionStatus { pending, approved, dismissed, snoozed }

enum SuggestionEntityType { memory, person, company }

enum AiProviderType {
  /// VoxBar Cloud: the account-based AI service (the default).
  voxbarCloud,

  /// Bring your own key: any OpenAI-compatible API.
  openAiCompatible,
  anthropic,
  azureOpenAi,
}

enum AiOperation {
  summary,
  liveTimeline,
  groundedChat,
  knowledgeScan,
  transcription,
  dictationPolish,
  notesAi,
  briefing,
  skillRun,
  briefGeneration,
}

extension AiOperationX on AiOperation {
  String get label => switch (this) {
    AiOperation.summary => 'Session Summaries',
    AiOperation.liveTimeline => 'Live Timeline',
    AiOperation.groundedChat => 'Grounded Chat',
    AiOperation.knowledgeScan => 'Knowledge Scan',
    AiOperation.transcription => 'Transcription',
    AiOperation.dictationPolish => 'Dictation Polish',
    AiOperation.notesAi => 'Notes AI',
    AiOperation.briefing => 'Pre-Meeting Briefs',
    AiOperation.skillRun => 'Skills Runner',
    AiOperation.briefGeneration => 'Workspace Briefs',
  };
}

enum AudioChannel { mic, system }

/// What a skill works on: a piece of text (a document, a selection, a
/// dictation), one meeting, or the whole workspace (briefs).
enum SkillScope { text, meeting, workspace }

enum LocalModelKind { asr, vad, diarizer, speaker, denoiser }

enum ActionItemPriority { low, medium, high, urgent }

typedef TaskPriority = ActionItemPriority;

extension ActionItemPriorityX on ActionItemPriority {
  String get label => switch (this) {
    ActionItemPriority.low => 'Low',
    ActionItemPriority.medium => 'Medium',
    ActionItemPriority.high => 'High',
    ActionItemPriority.urgent => 'Urgent',
  };

  String labelFor({required bool isChinese}) => !isChinese
      ? label
      : switch (this) {
          ActionItemPriority.low => '低',
          ActionItemPriority.medium => '中',
          ActionItemPriority.high => '高',
          ActionItemPriority.urgent => '紧急',
        };
}

enum TaskBoardColumn { backlog, todo, inProgress, done }

extension TaskBoardColumnX on TaskBoardColumn {
  String get label => switch (this) {
    TaskBoardColumn.backlog => 'Backlog',
    TaskBoardColumn.todo => 'To Do',
    TaskBoardColumn.inProgress => 'In Progress',
    TaskBoardColumn.done => 'Done',
  };

  String labelFor({required bool isChinese}) => !isChinese
      ? label
      : switch (this) {
          TaskBoardColumn.backlog => '待规划',
          TaskBoardColumn.todo => '待处理',
          TaskBoardColumn.inProgress => '进行中',
          TaskBoardColumn.done => '已完成',
        };
}

enum ProposalStatus { pending, confirmed, dismissed }

enum AccentPreset {
  amber,
  blue,
  violet,
  graphite,
  teal,
  emerald,
  indigo,
  slate,
  rose,
}

extension AccentPresetX on AccentPreset {
  String get label => switch (this) {
    AccentPreset.amber => 'Amber',
    AccentPreset.blue => 'Ocean Blue',
    AccentPreset.violet => 'Violet',
    AccentPreset.graphite => 'Graphite',
    AccentPreset.teal => 'Teal',
    AccentPreset.emerald => 'Emerald',
    AccentPreset.indigo => 'Indigo',
    AccentPreset.slate => 'Slate',
    AccentPreset.rose => 'Rose',
  };
}

class SessionMarker {
  const SessionMarker({
    required this.id,
    required this.offsetSeconds,
    required this.label,
    this.kind = 'bookmark', // bookmark | decision | risk | chapter | action
    this.colorHex = '#D98A1C',
  });

  final String id;
  final int offsetSeconds;
  final String label;
  final String kind;
  final String colorHex;

  Map<String, dynamic> toJson() => {
    'id': id,
    'offsetSeconds': offsetSeconds,
    'label': label,
    'kind': kind,
    'colorHex': colorHex,
  };

  static SessionMarker fromJson(Map<String, dynamic> json) => SessionMarker(
    id: json['id'] as String,
    offsetSeconds: (json['offsetSeconds'] as int?) ?? 0,
    label: (json['label'] as String?) ?? '',
    kind: (json['kind'] as String?) ?? 'bookmark',
    colorHex: (json['colorHex'] as String?) ?? '#D98A1C',
  );
}

class AgendaItem {
  const AgendaItem({
    required this.id,
    required this.text,
    this.checked = false,
  });

  final String id;
  final String text;
  final bool checked;

  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'checked': checked};

  static AgendaItem fromJson(Map<String, dynamic> json) => AgendaItem(
    id: json['id'] as String,
    text: (json['text'] as String?) ?? '',
    checked: (json['checked'] as bool?) ?? false,
  );
}

class TranscriptEnhancementCandidate {
  const TranscriptEnhancementCandidate({
    required this.id,
    required this.engineLabel,
    required this.turns,
    required this.speakers,
    required this.createdAt,
    this.notes = '',
  });

  final String id;
  final String engineLabel;
  final List<TranscriptTurn> turns;
  final List<SessionSpeaker> speakers;
  final DateTime createdAt;
  final String notes;

  Map<String, dynamic> toJson() => {
    'id': id,
    'engineLabel': engineLabel,
    'turns': turns.map((t) => t.toMap()).toList(),
    'speakers': speakers.map((s) => s.toJson()).toList(),
    'createdAt': createdAt.millisecondsSinceEpoch,
    'notes': notes,
  };

  static TranscriptEnhancementCandidate? fromJsonString(String? raw) {
    final json = _safeDecodeMap(raw);
    if (json == null) return null;
    return TranscriptEnhancementCandidate(
      id: (json['id'] as String?) ?? 'enh',
      engineLabel: (json['engineLabel'] as String?) ?? 'Local ASR + Diarizer',
      turns: ((json['turns'] as List?) ?? const [])
          .map(
            (e) => TranscriptTurn.fromMap(Map<String, Object?>.from(e as Map)),
          )
          .toList(),
      speakers: ((json['speakers'] as List?) ?? const [])
          .map((e) => SessionSpeaker.fromJson(e as Map<String, dynamic>))
          .toList(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as int?) ?? 0,
      ),
      notes: (json['notes'] as String?) ?? '',
    );
  }
}

/// The kinds of folder. A folder of a kind other than [general] is a
/// subject: the meetings about one customer, course, project, hiring role or
/// research study, with its state, timeline and outputs.
class SubjectKind {
  const SubjectKind._();

  static const general = 'general';
  static const customer = 'customer';
  static const course = 'course';
  static const project = 'project';
  static const hiring = 'hiring';
  static const research = 'research';

  static const all = [general, customer, course, project, hiring, research];

  /// Kinds a meeting can be about (all but [general]).
  static const subjects = [customer, course, project, hiring, research];

  static bool isSubject(String kind) => subjects.contains(kind);

  static String label(String kind, {bool zh = false}) => switch (kind) {
    customer => zh ? '客户' : 'Customer',
    course => zh ? '课程' : 'Course',
    project => zh ? '项目' : 'Project',
    hiring => zh ? '招聘岗位' : 'Hiring',
    research => zh ? '调研' : 'Research',
    _ => zh ? '文件夹' : 'Folder',
  };
}

class Project {
  const Project({
    required this.id,
    required this.name,
    required this.colorHex,
    this.description = '',
    this.workspaceId = 'ws_default',
    this.isPinned = false,
    this.isTrashed = false,
    required this.createdAt,
    this.kind = SubjectKind.general,
    this.organizationId,
    this.pinnedFormatId = '',
    this.state = '',
    this.stateHighlights = const [],
    this.stateUpdatedAt,
  });

  final String id;
  final String name;
  final String colorHex;
  final String description;
  final String workspaceId;
  final bool isPinned;
  final bool isTrashed;
  final DateTime createdAt;

  /// [SubjectKind]: a plain folder, or a customer, course, project, hiring
  /// role or research study.
  final String kind;

  /// The company of a customer.
  final String? organizationId;

  /// Notes in this folder use this format instead of following the topics
  /// (empty: adaptive).
  final String pinnedFormatId;

  /// Where things stand, written from the folder's meetings.
  final String state;
  final List<String> stateHighlights;
  final DateTime? stateUpdatedAt;

  bool get isSubject => SubjectKind.isSubject(kind);

  Project copyWith({
    String? name,
    String? colorHex,
    String? description,
    String? workspaceId,
    bool? isPinned,
    bool? isTrashed,
    String? kind,
    String? organizationId,
    bool clearOrganization = false,
    String? pinnedFormatId,
    String? state,
    List<String>? stateHighlights,
    DateTime? stateUpdatedAt,
  }) => Project(
    id: id,
    name: name ?? this.name,
    colorHex: colorHex ?? this.colorHex,
    description: description ?? this.description,
    workspaceId: workspaceId ?? this.workspaceId,
    isPinned: isPinned ?? this.isPinned,
    isTrashed: isTrashed ?? this.isTrashed,
    createdAt: createdAt,
    kind: kind ?? this.kind,
    organizationId: clearOrganization
        ? null
        : (organizationId ?? this.organizationId),
    pinnedFormatId: pinnedFormatId ?? this.pinnedFormatId,
    state: state ?? this.state,
    stateHighlights: stateHighlights ?? this.stateHighlights,
    stateUpdatedAt: stateUpdatedAt ?? this.stateUpdatedAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'color_hex': colorHex,
    'description': description,
    'workspace_id': workspaceId,
    'is_pinned': isPinned ? 1 : 0,
    'is_trashed': isTrashed ? 1 : 0,
    'created_at': createdAt.millisecondsSinceEpoch,
    'kind': kind,
    'organization_id': organizationId,
    'pinned_format_id': pinnedFormatId,
    'state': state,
    'state_highlights_json': jsonEncode(stateHighlights),
    'state_updated_at': stateUpdatedAt?.millisecondsSinceEpoch,
  };

  static Project fromMap(Map<String, Object?> map) => Project(
    id: map['id']! as String,
    name: map['name']! as String,
    colorHex: (map['color_hex'] as String?) ?? '#D98A1C',
    description: (map['description'] as String?) ?? '',
    workspaceId: (map['workspace_id'] as String?) ?? 'ws_default',
    isPinned: ((map['is_pinned'] as int?) ?? 0) == 1,
    isTrashed: ((map['is_trashed'] as int?) ?? 0) == 1,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
    kind: SubjectKind.all.contains(map['kind'])
        ? map['kind']! as String
        : SubjectKind.general,
    organizationId: map['organization_id'] as String?,
    pinnedFormatId: (map['pinned_format_id'] as String?) ?? '',
    state: (map['state'] as String?) ?? '',
    stateHighlights: [
      for (final h in _safeDecodeList(map['state_highlights_json'] as String?))
        '$h',
    ],
    stateUpdatedAt: map['state_updated_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(map['state_updated_at']! as int),
  );
}

class SessionTemplate {
  const SessionTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.defaultAudioMode,
    required this.sections,
    required this.iconName,
  });

  final String id;
  final String name;
  final String description;
  final AudioSourceMode defaultAudioMode;
  final List<String> sections;
  final String iconName;
}

class SessionSpeaker {
  /// Labels the recorder gives a voice it couldn't name.
  static final _unnamed = RegExp(
    r'^(Speaker ?\d+|Others|Guest|Unknown|说话人 ?\d+|其他人)$',
    caseSensitive: false,
  );

  /// Whether [name] is such a label.
  static bool isUnnamed(String name) => _unnamed.hasMatch(name.trim());

  const SessionSpeaker({
    required this.id,
    required this.name,
    required this.colorHex,
    this.role = '',
    this.talkSeconds = 0,
    this.contactId,
    this.isExcluded = false,
    this.voiceprint = const [],
  });

  final String id;
  final String name;
  final String colorHex;
  final String role;
  final int talkSeconds;
  final String? contactId;
  final bool isExcluded;

  /// Normalized WeSpeaker embedding of this speaker's voice (empty if none).
  final List<double> voiceprint;

  SessionSpeaker copyWith({
    String? name,
    String? colorHex,
    String? role,
    int? talkSeconds,
    String? contactId,
    bool clearContact = false,
    bool? isExcluded,
    List<double>? voiceprint,
  }) => SessionSpeaker(
    id: id,
    name: name ?? this.name,
    colorHex: colorHex ?? this.colorHex,
    role: role ?? this.role,
    talkSeconds: talkSeconds ?? this.talkSeconds,
    contactId: clearContact ? null : (contactId ?? this.contactId),
    isExcluded: isExcluded ?? this.isExcluded,
    voiceprint: voiceprint ?? this.voiceprint,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colorHex': colorHex,
    'role': role,
    'talkSeconds': talkSeconds,
    'contactId': contactId,
    'isExcluded': isExcluded,
    if (voiceprint.isNotEmpty)
      'voiceprint': [
        for (final v in voiceprint) double.parse(v.toStringAsFixed(5)),
      ],
  };

  static SessionSpeaker fromJson(Map<String, dynamic> json) => SessionSpeaker(
    id: json['id'] as String,
    name: json['name'] as String,
    colorHex: (json['colorHex'] as String?) ?? '#D98A1C',
    role: (json['role'] as String?) ?? '',
    talkSeconds: (json['talkSeconds'] as int?) ?? 0,
    contactId: json['contactId'] as String?,
    isExcluded: (json['isExcluded'] as bool?) ?? false,
    voiceprint: [
      for (final v in (json['voiceprint'] as List? ?? const []))
        (v as num).toDouble(),
    ],
  );
}

/// A speaker's voice: the normalized mean of their speech embeddings.
class Voiceprint {
  const Voiceprint({
    required this.name,
    required this.vector,
    this.count = 1,
    this.contactId,
    this.isYou = false,
  });

  factory Voiceprint.fromJson(Map<String, dynamic> json) => Voiceprint(
    name: json['name'] as String? ?? '',
    vector: [
      for (final v in (json['vector'] as List? ?? const []))
        (v as num).toDouble(),
    ],
    count: json['count'] as int? ?? 1,
    contactId: json['contactId'] as String?,
    isYou: json['isYou'] as bool? ?? false,
  );

  /// Weight cap, so long-known voices still adapt to new recordings.
  static const int maxCount = 50;

  final String name;
  final List<double> vector;
  final int count;
  final String? contactId;
  final bool isYou;

  /// This voiceprint with [other] (weighted by [weight] embeddings) averaged in.
  Voiceprint merge(List<double> other, {int weight = 1}) {
    if (vector.length != other.length) {
      return copyWith(vector: List<double>.from(other), count: weight);
    }
    final w = math.min(count, maxCount);
    final mixed = [
      for (var i = 0; i < vector.length; i++) vector[i] * w + other[i] * weight,
    ];
    final norm = math.sqrt(mixed.fold<double>(0, (s, v) => s + v * v));
    return copyWith(
      vector: [for (final v in mixed) norm > 0 ? v / norm : 0.0],
      count: math.min(count + weight, maxCount),
    );
  }

  Voiceprint copyWith({
    String? name,
    List<double>? vector,
    int? count,
    String? contactId,
  }) => Voiceprint(
    name: name ?? this.name,
    vector: vector ?? this.vector,
    count: count ?? this.count,
    contactId: contactId ?? this.contactId,
    isYou: isYou,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'vector': [for (final v in vector) double.parse(v.toStringAsFixed(5))],
    'count': count,
    if (contactId != null) 'contactId': contactId,
    if (isYou) 'isYou': true,
  };
}

/// One section of AI meeting notes: a heading from the notes template and
/// its bullet points.
class SummarySection {
  const SummarySection({required this.title, required this.bullets});

  final String title;
  final List<String> bullets;

  Map<String, dynamic> toJson() => {'title': title, 'bullets': bullets};

  static SummarySection fromJson(Map<String, dynamic> json) => SummarySection(
    title: (json['title'] as String?) ?? '',
    bullets: [
      for (final b in (json['bullets'] as List?) ?? const [])
        if ('$b'.trim().isNotEmpty) '$b'.trim(),
    ],
  );
}

/// A concrete detail worth finding again (an amount, a date, a name), with
/// when it was said.
class KeyFact {
  const KeyFact({required this.text, this.seconds = 0});

  final String text;
  final int seconds;

  Map<String, dynamic> toJson() => {'text': text, 't': seconds};

  static KeyFact fromJson(Map<String, dynamic> json) => KeyFact(
    text: '${json['text'] ?? ''}'.trim(),
    seconds: (json['t'] as num?)?.round() ?? 0,
  );
}

/// An output (follow-up email, minutes, flashcards…) the notes suggest
/// producing next.
class SuggestedOutput {
  const SuggestedOutput({required this.skillId, this.reason = ''});

  final String skillId;
  final String reason;

  Map<String, dynamic> toJson() => {'id': skillId, 'reason': reason};

  static SuggestedOutput fromJson(Map<String, dynamic> json) => SuggestedOutput(
    skillId: '${json['id'] ?? ''}',
    reason: '${json['reason'] ?? ''}'.trim(),
  );
}

/// What a meeting is about: a customer, course, project, hiring role or
/// research study (see [SubjectKind]).
class SubjectRef {
  const SubjectRef({required this.name, required this.kind});

  final String name;
  final String kind;

  Map<String, dynamic> toJson() => {'name': name, 'kind': kind};

  static SubjectRef? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = '${json['name'] ?? ''}'.trim();
    final kind = '${json['kind'] ?? ''}'.trim();
    if (name.isEmpty || !SubjectKind.isSubject(kind)) return null;
    return SubjectRef(name: name, kind: kind);
  }
}

/// AI meeting notes: an overview, the template's sections, decisions and
/// open questions. Action items live on the session's [ActionItem]s.
class SessionSummary {
  const SessionSummary({
    required this.overview,
    this._takeaways = const [],
    this.sections = const [],
    required this.decisions,
    this.openQuestions = const [],
    required this.topics,
    required this.templateName,
    required this.generatedBy,
    required this.updatedAt,
    this.summaryLength = 'balanced',
    this.summaryLanguage = 'auto',
    this.keyFacts = const [],
    this.suggestedOutputs = const [],
    this.subject,
    this.cloudPending = false,
  });

  final String overview;
  final List<String> _takeaways;

  /// Basic on-device notes, written because the cloud couldn't be reached;
  /// the AI notes follow when it can.
  final bool cloudPending;

  /// Amounts, dates, names… worth finding again, with when they were said.
  final List<KeyFact> keyFacts;

  /// Outputs worth producing next, most useful first.
  final List<SuggestedOutput> suggestedOutputs;

  /// What the meeting is about, as the notes saw it (a suggestion until the
  /// meeting is in that subject's folder).
  final SubjectRef? subject;

  /// The notes by section. Empty for on-device notes, which only have
  /// [takeaways].
  final List<SummarySection> sections;
  final List<String> decisions;
  final List<String> openQuestions;
  final List<String> topics;
  final String templateName;
  final String generatedBy;
  final DateTime updatedAt;
  final String summaryLength;
  final String summaryLanguage;

  /// Every point of the notes, flattened across [sections].
  List<String> get takeaways =>
      sections.isEmpty ? _takeaways : [for (final s in sections) ...s.bullets];

  SessionSummary copyWith({
    String? overview,
    List<String>? takeaways,
    List<SummarySection>? sections,
    List<String>? decisions,
    List<String>? openQuestions,
    List<String>? topics,
    String? templateName,
    String? generatedBy,
    DateTime? updatedAt,
    String? summaryLength,
    String? summaryLanguage,
    List<KeyFact>? keyFacts,
    List<SuggestedOutput>? suggestedOutputs,
    SubjectRef? subject,
    bool clearSubject = false,
    bool? cloudPending,
  }) => SessionSummary(
    cloudPending: cloudPending ?? this.cloudPending,
    keyFacts: keyFacts ?? this.keyFacts,
    suggestedOutputs: suggestedOutputs ?? this.suggestedOutputs,
    subject: clearSubject ? null : (subject ?? this.subject),
    overview: overview ?? this.overview,
    takeaways: takeaways ?? _takeaways,
    // New takeaways replace the sections they were flattened from.
    sections: sections ?? (takeaways != null ? const [] : this.sections),
    decisions: decisions ?? this.decisions,
    openQuestions: openQuestions ?? this.openQuestions,
    topics: topics ?? this.topics,
    templateName: templateName ?? this.templateName,
    generatedBy: generatedBy ?? this.generatedBy,
    updatedAt: updatedAt ?? this.updatedAt,
    summaryLength: summaryLength ?? this.summaryLength,
    summaryLanguage: summaryLanguage ?? this.summaryLanguage,
  );

  /// The sections (or takeaways) as editable Markdown: `## Title` lines
  /// followed by `- point` lines.
  String get sectionsMarkdown {
    if (sections.isEmpty) {
      return [for (final t in _takeaways) '- $t'].join('\n');
    }
    return [
      for (final s in sections)
        [
          if (s.title.isNotEmpty) '## ${s.title}',
          for (final b in s.bullets) '- $b',
        ].join('\n'),
    ].join('\n\n');
  }

  /// Reads [sectionsMarkdown] back: a heading starts a section, other
  /// non-empty lines are its points.
  static List<SummarySection> parseSections(String markdown) {
    final result = <SummarySection>[];
    String? title;
    var bullets = <String>[];
    void close() {
      if (bullets.isNotEmpty || (title ?? '').isNotEmpty) {
        result.add(SummarySection(title: title ?? '', bullets: bullets));
      }
    }

    for (final raw in markdown.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) {
        close();
        title = line.replaceFirst(RegExp(r'^#+\s*'), '');
        bullets = [];
      } else {
        bullets.add(line.replaceFirst(RegExp(r'^([-•*]|\d+[.)])\s+'), ''));
      }
    }
    close();
    return result.where((s) => s.bullets.isNotEmpty).toList();
  }

  /// The notes as Markdown, headings at [level] (overview first, without a
  /// heading).
  String toMarkdown({int level = 2, bool chinese = false}) {
    final h = '#' * level;
    final buf = StringBuffer();
    if (overview.trim().isNotEmpty) {
      buf
        ..writeln(overview.trim())
        ..writeln();
    }
    void list(String title, List<String> items) {
      if (items.isEmpty) return;
      if (title.isNotEmpty) buf.writeln('$h $title');
      for (final i in items) {
        buf.writeln('- $i');
      }
      buf.writeln();
    }

    if (sections.isNotEmpty) {
      for (final s in sections) {
        list(s.title, s.bullets);
      }
    } else {
      list(chinese ? '要点' : 'Key takeaways', _takeaways);
    }
    list(chinese ? '关键信息' : 'Key facts', [for (final f in keyFacts) f.text]);
    list(chinese ? '决定' : 'Decisions', decisions);
    list(chinese ? '待解决的问题' : 'Open questions', openQuestions);
    return buf.toString().trimRight();
  }

  Map<String, dynamic> toJson() => {
    'overview': overview,
    'takeaways': takeaways,
    if (sections.isNotEmpty) 'sections': [for (final s in sections) s.toJson()],
    'decisions': decisions,
    if (openQuestions.isNotEmpty) 'openQuestions': openQuestions,
    'topics': topics,
    'templateName': templateName,
    'generatedBy': generatedBy,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'summaryLength': summaryLength,
    'summaryLanguage': summaryLanguage,
    if (keyFacts.isNotEmpty) 'keyFacts': [for (final f in keyFacts) f.toJson()],
    if (suggestedOutputs.isNotEmpty)
      'suggestedOutputs': [for (final o in suggestedOutputs) o.toJson()],
    if (subject != null) 'subject': subject!.toJson(),
    if (cloudPending) 'cloudPending': true,
  };

  static SessionSummary fromJson(Map<String, dynamic> json) => SessionSummary(
    cloudPending: json['cloudPending'] == true,
    keyFacts: [
      for (final f in (json['keyFacts'] as List?) ?? const [])
        if (f is Map<String, dynamic>) KeyFact.fromJson(f),
    ].where((f) => f.text.isNotEmpty).toList(),
    suggestedOutputs: [
      for (final o in (json['suggestedOutputs'] as List?) ?? const [])
        if (o is Map<String, dynamic>) SuggestedOutput.fromJson(o),
    ].where((o) => o.skillId.isNotEmpty).toList(),
    subject: SubjectRef.fromJson(json['subject']),
    overview: (json['overview'] as String?) ?? '',
    takeaways: List<String>.from((json['takeaways'] as List?) ?? const []),
    sections: [
      for (final s in (json['sections'] as List?) ?? const [])
        if (s is Map<String, dynamic>) SummarySection.fromJson(s),
    ],
    decisions: List<String>.from((json['decisions'] as List?) ?? const []),
    openQuestions: List<String>.from(
      (json['openQuestions'] as List?) ?? const [],
    ),
    topics: List<String>.from((json['topics'] as List?) ?? const []),
    templateName: (json['templateName'] as String?) ?? 'Meeting',
    generatedBy: (json['generatedBy'] as String?) ?? 'On-device summary',
    updatedAt: DateTime.fromMillisecondsSinceEpoch(
      (json['updatedAt'] as int?) ?? 0,
    ),
    summaryLength: (json['summaryLength'] as String?) ?? 'balanced',
    summaryLanguage: (json['summaryLanguage'] as String?) ?? 'auto',
  );

  static SessionSummary? fromJsonString(String? raw) {
    final json = _safeDecodeMap(raw);
    if (json == null) return null;
    return fromJson(json);
  }
}

class TimelineBeat {
  const TimelineBeat({
    required this.id,
    required this.offsetSeconds,
    required this.text,
  });

  final String id;
  final int offsetSeconds;
  final String text;

  Map<String, dynamic> toJson() => {
    'id': id,
    'offsetSeconds': offsetSeconds,
    'text': text,
  };

  static TimelineBeat fromJson(Map<String, dynamic> json) => TimelineBeat(
    id: json['id'] as String,
    offsetSeconds: (json['offsetSeconds'] as int?) ?? 0,
    text: (json['text'] as String?) ?? '',
  );
}

class SessionRecord {
  const SessionRecord({
    required this.id,
    required this.title,
    required this.templateId,
    required this.status,
    required this.audioMode,
    required this.createdAt,
    this.scheduledFor,
    this.durationSeconds = 0,
    this.projectId,
    this.seriesName = '',
    this.isPinned = false,
    this.privateAiOnly = true,
    this.memoryMode = SessionMemoryMode.normal,
    this.topics = const [],
    this.speakers = const [],
    this.prepNotes = '',
    this.liveNotes = '',
    this.summary,
    this.timeline = const [],
    this.audioFilePath,
    this.waveform = const [],
    this.agendaItems = const [],
    this.markers = const [],
    this.calendarEventId,
    this.seriesId,
    this.language = 'auto',
    this.translationTarget = '',
    this.enhancementCandidate,
    this.workspaceId = 'ws_default',
    this.isTrashed = false,
    this.summaryLength = 'balanced',
    this.summaryLanguage = 'auto',
    this.attachedNoteIds = const [],
    this.attachedMemoryIds = const [],
  });

  final String id;
  final String title;
  final String templateId;
  final SessionStatus status;
  final AudioSourceMode audioMode;
  final DateTime createdAt;
  final DateTime? scheduledFor;
  final int durationSeconds;
  final String? projectId;
  final String seriesName;
  final bool isPinned;
  final bool privateAiOnly;
  final SessionMemoryMode memoryMode;
  final List<String> topics;
  final List<SessionSpeaker> speakers;
  final String prepNotes;
  final String liveNotes;
  final SessionSummary? summary;
  final List<TimelineBeat> timeline;
  final String? audioFilePath;
  final List<double> waveform;
  final List<AgendaItem> agendaItems;
  final List<SessionMarker> markers;
  final String? calendarEventId;
  final String? seriesId;
  final String language;
  final String translationTarget;
  final TranscriptEnhancementCandidate? enhancementCandidate;
  final String workspaceId;
  final bool isTrashed;
  final String summaryLength;
  final String summaryLanguage;
  final List<String> attachedNoteIds;
  final List<String> attachedMemoryIds;

  String get durationLabel => formatDurationLabel(durationSeconds);

  /// Compact `1h 05m` / `3m 07s` / `42s` label for [seconds].
  static String formatDurationLabel(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) {
      return '${h}h ${m.toString().padLeft(2, '0')}m';
    }
    if (m > 0) {
      return '${m}m ${s.toString().padLeft(2, '0')}s';
    }
    return '${s}s';
  }

  SessionRecord copyWith({
    String? title,
    String? templateId,
    SessionStatus? status,
    AudioSourceMode? audioMode,
    DateTime? scheduledFor,
    int? durationSeconds,
    String? projectId,
    bool clearProject = false,
    String? seriesName,
    bool? isPinned,
    bool? privateAiOnly,
    SessionMemoryMode? memoryMode,
    List<String>? topics,
    List<SessionSpeaker>? speakers,
    String? prepNotes,
    String? liveNotes,
    SessionSummary? summary,
    List<TimelineBeat>? timeline,
    String? audioFilePath,
    bool clearAudioFilePath = false,
    List<double>? waveform,
    List<AgendaItem>? agendaItems,
    List<SessionMarker>? markers,
    String? calendarEventId,
    String? seriesId,
    String? language,
    String? translationTarget,
    TranscriptEnhancementCandidate? enhancementCandidate,
    bool clearEnhancementCandidate = false,
    String? workspaceId,
    bool? isTrashed,
    String? summaryLength,
    String? summaryLanguage,
    List<String>? attachedNoteIds,
    List<String>? attachedMemoryIds,
  }) => SessionRecord(
    id: id,
    title: title ?? this.title,
    templateId: templateId ?? this.templateId,
    status: status ?? this.status,
    audioMode: audioMode ?? this.audioMode,
    createdAt: createdAt,
    scheduledFor: scheduledFor ?? this.scheduledFor,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    projectId: clearProject ? null : (projectId ?? this.projectId),
    seriesName: seriesName ?? this.seriesName,
    isPinned: isPinned ?? this.isPinned,
    privateAiOnly: privateAiOnly ?? this.privateAiOnly,
    memoryMode: memoryMode ?? this.memoryMode,
    topics: topics ?? this.topics,
    speakers: speakers ?? this.speakers,
    prepNotes: prepNotes ?? this.prepNotes,
    liveNotes: liveNotes ?? this.liveNotes,
    summary: summary ?? this.summary,
    timeline: timeline ?? this.timeline,
    audioFilePath: clearAudioFilePath
        ? null
        : (audioFilePath ?? this.audioFilePath),
    waveform: waveform ?? this.waveform,
    agendaItems: agendaItems ?? this.agendaItems,
    markers: markers ?? this.markers,
    calendarEventId: calendarEventId ?? this.calendarEventId,
    seriesId: seriesId ?? this.seriesId,
    language: language ?? this.language,
    translationTarget: translationTarget ?? this.translationTarget,
    enhancementCandidate: clearEnhancementCandidate
        ? null
        : (enhancementCandidate ?? this.enhancementCandidate),
    workspaceId: workspaceId ?? this.workspaceId,
    isTrashed: isTrashed ?? this.isTrashed,
    summaryLength: summaryLength ?? this.summaryLength,
    summaryLanguage: summaryLanguage ?? this.summaryLanguage,
    attachedNoteIds: attachedNoteIds ?? this.attachedNoteIds,
    attachedMemoryIds: attachedMemoryIds ?? this.attachedMemoryIds,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'template_id': templateId,
    'status': status.name,
    'audio_mode': audioMode.name,
    'created_at': createdAt.millisecondsSinceEpoch,
    'scheduled_for': scheduledFor?.millisecondsSinceEpoch,
    'duration_seconds': durationSeconds,
    'project_id': projectId,
    'series_name': seriesName,
    'is_pinned': isPinned ? 1 : 0,
    'private_ai_only': privateAiOnly ? 1 : 0,
    'memory_mode': memoryMode.storageValue,
    'topics_json': jsonEncode(topics),
    'speakers_json': jsonEncode(speakers.map((s) => s.toJson()).toList()),
    'prep_notes': prepNotes,
    'live_notes': liveNotes,
    'summary_json': summary == null ? null : jsonEncode(summary!.toJson()),
    'timeline_json': jsonEncode(timeline.map((t) => t.toJson()).toList()),
    'audio_file_path': audioFilePath,
    'waveform_json': jsonEncode(waveform),
    'agenda_json': jsonEncode(agendaItems.map((a) => a.toJson()).toList()),
    'markers_json': jsonEncode(markers.map((m) => m.toJson()).toList()),
    'calendar_event_id': calendarEventId,
    'series_id': seriesId,
    'language': language,
    'translation_target': translationTarget,
    'enhancement_json': enhancementCandidate == null
        ? null
        : jsonEncode(enhancementCandidate!.toJson()),
    'workspace_id': workspaceId,
    'is_trashed': isTrashed ? 1 : 0,
    'summary_length': summaryLength,
    'summary_language': summaryLanguage,
    'attached_note_ids_json': jsonEncode(attachedNoteIds),
    'attached_memory_ids_json': jsonEncode(attachedMemoryIds),
  };

  static SessionRecord fromMap(Map<String, Object?> map) {
    final speakersRaw = (map['speakers_json'] as String?) ?? '[]';
    final timelineRaw = (map['timeline_json'] as String?) ?? '[]';
    final topicsRaw = (map['topics_json'] as String?) ?? '[]';
    final waveformRaw = (map['waveform_json'] as String?) ?? '[]';
    final agendaRaw = (map['agenda_json'] as String?) ?? '[]';
    final markersRaw = (map['markers_json'] as String?) ?? '[]';
    return SessionRecord(
      id: map['id']! as String,
      title: map['title']! as String,
      templateId: (map['template_id'] as String?) ?? 'meeting',
      status: SessionStatus.values.firstWhere(
        (e) => e.name == map['status'],
        orElse: () => SessionStatus.completed,
      ),
      audioMode: AudioSourceMode.values.firstWhere(
        (e) => e.name == map['audio_mode'],
        orElse: () => AudioSourceMode.micAndSystem,
      ),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as int?) ?? 0,
      ),
      scheduledFor: map['scheduled_for'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(map['scheduled_for']! as int),
      durationSeconds: (map['duration_seconds'] as int?) ?? 0,
      projectId: map['project_id'] as String?,
      seriesName: (map['series_name'] as String?) ?? '',
      isPinned: ((map['is_pinned'] as int?) ?? 0) == 1,
      privateAiOnly: ((map['private_ai_only'] as int?) ?? 1) == 1,
      memoryMode: SessionMemoryModeX.fromStorage(map['memory_mode'] as String?),
      topics: _safeDecodeStringList(topicsRaw),
      speakers: _safeDecodeObjectList(speakersRaw, SessionSpeaker.fromJson),
      prepNotes: (map['prep_notes'] as String?) ?? '',
      liveNotes: (map['live_notes'] as String?) ?? '',
      summary: SessionSummary.fromJsonString(map['summary_json'] as String?),
      timeline: _safeDecodeObjectList(timelineRaw, TimelineBeat.fromJson),
      audioFilePath: map['audio_file_path'] as String?,
      waveform: _safeDecodeDoubleList(waveformRaw),
      agendaItems: _safeDecodeObjectList(agendaRaw, AgendaItem.fromJson),
      markers: _safeDecodeObjectList(markersRaw, SessionMarker.fromJson),
      calendarEventId: map['calendar_event_id'] as String?,
      seriesId: map['series_id'] as String?,
      language: (map['language'] as String?) ?? 'auto',
      translationTarget: (map['translation_target'] as String?) ?? '',
      enhancementCandidate: TranscriptEnhancementCandidate.fromJsonString(
        map['enhancement_json'] as String?,
      ),
      workspaceId: (map['workspace_id'] as String?) ?? 'ws_default',
      isTrashed: ((map['is_trashed'] as int?) ?? 0) == 1,
      summaryLength: (map['summary_length'] as String?) ?? 'balanced',
      summaryLanguage: (map['summary_language'] as String?) ?? 'auto',
      attachedNoteIds: _safeDecodeStringList(
        map['attached_note_ids_json'] as String?,
      ),
      attachedMemoryIds: _safeDecodeStringList(
        map['attached_memory_ids_json'] as String?,
      ),
    );
  }
}

class TranscriptTurn {
  const TranscriptTurn({
    required this.id,
    required this.sessionId,
    required this.speakerId,
    required this.speakerName,
    required this.startSeconds,
    required this.endSeconds,
    required this.text,
    this.isBookmarked = false,
    this.channel = 'mic',
    this.translatedText = '',
    this.isEdited = false,
    this.isExcluded = false,
    this.isInterim = false,
    this.confidence = 0.94,
    this.continuesPrevious = false,
    this.joinsMidSentence = false,
  });

  final String id;
  final String sessionId;
  final String speakerId;
  final String speakerName;
  final int startSeconds;
  final int endSeconds;
  final String text;
  final bool isBookmarked;
  final String channel; // 'mic' | 'system' | 'file'
  final String translatedText;
  final bool isEdited;
  final bool isExcluded;
  final bool isInterim;
  final double confidence;

  /// Live only, not stored: the same voice going on after a short pause, so
  /// the text belongs to the previous turn.
  final bool continuesPrevious;

  /// Live only: the previous segment was cut mid-speech, so its closing
  /// full stop isn't the end of a sentence.
  final bool joinsMidSentence;

  /// [next]'s text added to this turn's (see [continuesPrevious]).
  TranscriptTurn joinedWith(TranscriptTurn next) {
    var head = text.trimRight();
    if (next.joinsMidSentence) {
      head = head.replaceFirst(RegExp(r'[.。．]$'), '');
    }
    final tail = next.text.trimLeft();
    final cjk = RegExp(
      r'[\u3000-\u30FF\u3400-\u9FFF\uAC00-\uD7AF\uFF00-\uFFEF]',
    );
    final glue =
        head.isEmpty ||
            tail.isEmpty ||
            (cjk.hasMatch(head[head.length - 1]) && cjk.hasMatch(tail[0]))
        ? ''
        : ' ';
    return copyWith(text: '$head$glue$tail', endSeconds: next.endSeconds);
  }

  String get timestampLabel {
    final m = (startSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (startSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  TranscriptTurn copyWith({
    String? speakerId,
    String? speakerName,
    int? startSeconds,
    int? endSeconds,
    String? text,
    bool? isBookmarked,
    String? channel,
    String? translatedText,
    bool? isEdited,
    bool? isExcluded,
    bool? isInterim,
    double? confidence,
  }) => TranscriptTurn(
    id: id,
    sessionId: sessionId,
    speakerId: speakerId ?? this.speakerId,
    speakerName: speakerName ?? this.speakerName,
    startSeconds: startSeconds ?? this.startSeconds,
    endSeconds: endSeconds ?? this.endSeconds,
    text: text ?? this.text,
    isBookmarked: isBookmarked ?? this.isBookmarked,
    channel: channel ?? this.channel,
    translatedText: translatedText ?? this.translatedText,
    isEdited: isEdited ?? this.isEdited,
    isExcluded: isExcluded ?? this.isExcluded,
    isInterim: isInterim ?? this.isInterim,
    confidence: confidence ?? this.confidence,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'session_id': sessionId,
    'speaker_id': speakerId,
    'speaker_name': speakerName,
    'start_seconds': startSeconds,
    'end_seconds': endSeconds,
    'text': text,
    'is_bookmarked': isBookmarked ? 1 : 0,
    'channel': channel,
    'translated_text': translatedText,
    'is_edited': isEdited ? 1 : 0,
    'is_excluded': isExcluded ? 1 : 0,
    'confidence': confidence,
  };

  static TranscriptTurn fromMap(Map<String, Object?> map) => TranscriptTurn(
    id: map['id']! as String,
    sessionId: map['session_id']! as String,
    speakerId: (map['speaker_id'] as String?) ?? 'sp1',
    speakerName: (map['speaker_name'] as String?) ?? 'Speaker',
    startSeconds: (map['start_seconds'] as int?) ?? 0,
    endSeconds: (map['end_seconds'] as int?) ?? 0,
    text: (map['text'] as String?) ?? '',
    isBookmarked: ((map['is_bookmarked'] as int?) ?? 0) == 1,
    channel: (map['channel'] as String?) ?? 'mic',
    translatedText: (map['translated_text'] as String?) ?? '',
    isEdited: ((map['is_edited'] as int?) ?? 0) == 1,
    isExcluded: ((map['is_excluded'] as int?) ?? 0) == 1,
    confidence: ((map['confidence'] as num?) ?? 0.94).toDouble(),
  );
}

class ActionItem {
  const ActionItem({
    required this.id,
    this.sessionId,
    this.projectId,
    required this.kind,
    required this.title,
    this.detail = '',
    this.answer = '',
    this.owner = '',
    this.dueDate,
    this.sourceQuote = '',
    this.status = ActionItemStatus.open,
    this.fromSummary = false,
    required this.createdAt,
    this.priority = ActionItemPriority.medium,
    this.boardColumn = TaskBoardColumn.todo,
    this.labelIds = const [],
    this.assigneeContactId,
    this.carriedOverFromSessionId,
  });

  final String id;
  final String? sessionId;
  final String? projectId;
  final ActionItemKind kind;
  final String title;
  final String detail;
  final String answer;
  final String owner;
  final DateTime? dueDate;
  final String sourceQuote;
  final ActionItemStatus status;
  final bool fromSummary;
  final DateTime createdAt;
  final ActionItemPriority priority;
  final TaskBoardColumn boardColumn;
  final List<String> labelIds;
  final String? assigneeContactId;
  final String? carriedOverFromSessionId;

  bool get isDone => status == ActionItemStatus.done;

  ActionItem copyWith({
    ActionItemKind? kind,
    String? title,
    String? detail,
    String? answer,
    String? owner,
    DateTime? dueDate,
    bool clearDueDate = false,
    String? sourceQuote,
    ActionItemStatus? status,
    ActionItemPriority? priority,
    TaskBoardColumn? boardColumn,
    List<String>? labelIds,
    String? assigneeContactId,
    String? carriedOverFromSessionId,
    String? projectId,
    bool clearProject = false,
  }) => ActionItem(
    id: id,
    sessionId: sessionId,
    projectId: clearProject ? null : (projectId ?? this.projectId),
    kind: kind ?? this.kind,
    title: title ?? this.title,
    detail: detail ?? this.detail,
    answer: answer ?? this.answer,
    owner: owner ?? this.owner,
    dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
    sourceQuote: sourceQuote ?? this.sourceQuote,
    status: status ?? this.status,
    fromSummary: fromSummary,
    createdAt: createdAt,
    priority: priority ?? this.priority,
    boardColumn:
        boardColumn ??
        (status == ActionItemStatus.done
            ? TaskBoardColumn.done
            : this.boardColumn),
    labelIds: labelIds ?? this.labelIds,
    assigneeContactId: assigneeContactId ?? this.assigneeContactId,
    carriedOverFromSessionId:
        carriedOverFromSessionId ?? this.carriedOverFromSessionId,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'session_id': sessionId,
    'project_id': projectId,
    'kind': kind.name,
    'title': title,
    'detail': detail,
    'answer': answer,
    'owner': owner,
    'due_date': dueDate?.millisecondsSinceEpoch,
    'source_quote': sourceQuote,
    'status': status.name,
    'from_summary': fromSummary ? 1 : 0,
    'created_at': createdAt.millisecondsSinceEpoch,
    'priority': priority.name,
    'board_column': boardColumn.name,
    'label_ids_json': jsonEncode(labelIds),
    'assignee_contact_id': assigneeContactId,
    'carried_over_from_session_id': carriedOverFromSessionId,
  };

  static ActionItem fromMap(Map<String, Object?> map) {
    final status = ActionItemStatus.values.firstWhere(
      (e) => e.name == map['status'],
      orElse: () => ActionItemStatus.open,
    );
    final rawColumn = map['board_column'] as String?;
    final column = rawColumn != null
        ? TaskBoardColumn.values.firstWhere(
            (e) => e.name == rawColumn,
            orElse: () => status == ActionItemStatus.done
                ? TaskBoardColumn.done
                : TaskBoardColumn.todo,
          )
        : (status == ActionItemStatus.done
              ? TaskBoardColumn.done
              : TaskBoardColumn.todo);
    return ActionItem(
      id: map['id']! as String,
      sessionId: map['session_id'] as String?,
      projectId: map['project_id'] as String?,
      kind: ActionItemKind.values.firstWhere(
        (e) => e.name == map['kind'],
        orElse: () => ActionItemKind.task,
      ),
      title: map['title']! as String,
      detail: (map['detail'] as String?) ?? '',
      answer: (map['answer'] as String?) ?? '',
      owner: (map['owner'] as String?) ?? '',
      dueDate: map['due_date'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(map['due_date']! as int),
      sourceQuote: (map['source_quote'] as String?) ?? '',
      status: status,
      fromSummary: ((map['from_summary'] as int?) ?? 0) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as int?) ?? 0,
      ),
      priority: ActionItemPriority.values.firstWhere(
        (e) => e.name == map['priority'],
        orElse: () => ActionItemPriority.medium,
      ),
      boardColumn: column,
      labelIds: _safeDecodeStringList(map['label_ids_json'] as String?),
      assigneeContactId: map['assignee_contact_id'] as String?,
      carriedOverFromSessionId: map['carried_over_from_session_id'] as String?,
    );
  }
}

class NoteAttachment {
  const NoteAttachment({
    required this.id,
    required this.fileName,
    required this.filePath,
    this.mimeType = 'application/octet-stream',
    this.sizeBytes = 0,
    required this.createdAt,
  });

  final String id;
  final String fileName;
  final String filePath;
  final String mimeType;
  final int sizeBytes;
  final DateTime createdAt;

  bool get isImage {
    final lower = fileName.toLowerCase();
    return mimeType.startsWith('image/') ||
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif');
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'fileName': fileName,
    'filePath': filePath,
    'mimeType': mimeType,
    'sizeBytes': sizeBytes,
    'createdAt': createdAt.millisecondsSinceEpoch,
  };

  static NoteAttachment fromJson(Map<String, dynamic> json) => NoteAttachment(
    id: (json['id'] as String?) ?? '',
    fileName: (json['fileName'] as String?) ?? 'attachment',
    filePath: (json['filePath'] as String?) ?? '',
    mimeType: (json['mimeType'] as String?) ?? 'application/octet-stream',
    sizeBytes: (json['sizeBytes'] as int?) ?? 0,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (json['createdAt'] as int?) ?? 0,
    ),
  );
}

class NoteRecord {
  const NoteRecord({
    required this.id,
    required this.title,
    required this.content,
    this.projectId,
    this.templateName = 'Note',
    this.isPinned = false,
    required this.createdAt,
    required this.updatedAt,
    bool isTrashed = false,
    bool? isDeleted,
    this.deletedAt,
    this.isVoiceMemo = false,
    String? voiceMemoPath,
    String? audioPath,
    int voiceMemoDurationSeconds = 0,
    int? audioDurationSeconds,
    this.tags = const [],
    this.attachments = const [],
  }) : isTrashed = isDeleted ?? isTrashed,
       voiceMemoPath = audioPath ?? voiceMemoPath,
       voiceMemoDurationSeconds =
           audioDurationSeconds ?? voiceMemoDurationSeconds;

  final String id;
  final String title;
  final String content;
  final String? projectId;
  final String templateName;
  final bool isPinned;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isTrashed;
  final DateTime? deletedAt;
  final bool isVoiceMemo;
  final String? voiceMemoPath;
  final int voiceMemoDurationSeconds;
  final List<String> tags;
  final List<NoteAttachment> attachments;

  bool get isDeleted => isTrashed || deletedAt != null;

  NoteRecord copyWith({
    String? title,
    String? content,
    String? projectId,
    bool clearProject = false,
    String? templateName,
    bool? isPinned,
    DateTime? updatedAt,
    bool? isTrashed,
    bool? isDeleted,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    bool? isVoiceMemo,
    String? voiceMemoPath,
    String? audioPath,
    int? voiceMemoDurationSeconds,
    int? audioDurationSeconds,
    List<String>? tags,
    List<NoteAttachment>? attachments,
  }) {
    final nextDeletedAt = clearDeletedAt ? null : (deletedAt ?? this.deletedAt);
    final nextTrashed =
        isDeleted ?? isTrashed ?? (clearDeletedAt ? false : this.isTrashed);
    return NoteRecord(
      id: id,
      title: title ?? this.title,
      content: content ?? this.content,
      projectId: clearProject ? null : (projectId ?? this.projectId),
      templateName: templateName ?? this.templateName,
      isPinned: isPinned ?? this.isPinned,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isTrashed: nextTrashed,
      deletedAt: nextDeletedAt,
      isVoiceMemo: isVoiceMemo ?? this.isVoiceMemo,
      voiceMemoPath: audioPath ?? voiceMemoPath ?? this.voiceMemoPath,
      voiceMemoDurationSeconds:
          audioDurationSeconds ??
          voiceMemoDurationSeconds ??
          this.voiceMemoDurationSeconds,
      tags: tags ?? this.tags,
      attachments: attachments ?? this.attachments,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'content': content,
    'project_id': projectId,
    'template_name': templateName,
    'is_pinned': isPinned ? 1 : 0,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
    'is_trashed': isDeleted ? 1 : 0,
    'voice_memo_path': voiceMemoPath,
    'voice_memo_duration': voiceMemoDurationSeconds,
    'tags_json': jsonEncode(tags),
    'attachments_json': jsonEncode(attachments.map((a) => a.toJson()).toList()),
  };

  static NoteRecord fromMap(Map<String, Object?> map) {
    final trashed = ((map['is_trashed'] as int?) ?? 0) == 1;
    final memoPath = map['voice_memo_path'] as String?;
    final memoDur = (map['voice_memo_duration'] as int?) ?? 0;
    final rawAttachments = map['attachments_json'] as String?;
    final parsedAttachments = <NoteAttachment>[];
    if (rawAttachments != null && rawAttachments.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAttachments);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              parsedAttachments.add(NoteAttachment.fromJson(item));
            } else if (item is Map) {
              parsedAttachments.add(
                NoteAttachment.fromJson(Map<String, dynamic>.from(item)),
              );
            }
          }
        }
      } catch (_) {}
    }
    return NoteRecord(
      id: map['id']! as String,
      title: map['title']! as String,
      content: (map['content'] as String?) ?? '',
      projectId: map['project_id'] as String?,
      templateName: (map['template_name'] as String?) ?? 'Note',
      isPinned: ((map['is_pinned'] as int?) ?? 0) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as int?) ?? 0,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (map['updated_at'] as int?) ?? 0,
      ),
      isTrashed: trashed,
      deletedAt: trashed
          ? DateTime.fromMillisecondsSinceEpoch(
              (map['updated_at'] as int?) ?? 0,
            )
          : null,
      isVoiceMemo: (memoPath != null && memoPath.isNotEmpty) || memoDur > 0,
      voiceMemoPath: memoPath,
      voiceMemoDurationSeconds: memoDur,
      tags: _safeDecodeStringList(map['tags_json'] as String?),
      attachments: parsedAttachments,
    );
  }
}

class DocumentRecord {
  const DocumentRecord({
    required this.id,
    required this.title,
    required this.fileType,
    required this.content,
    this.projectId,
    this.sessionId,
    this.filePath,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String fileType;
  final String content;
  final String? projectId;
  final String? sessionId;
  final String? filePath;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'file_type': fileType,
    'content': content,
    'project_id': projectId,
    'session_id': sessionId,
    'file_path': filePath,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static DocumentRecord fromMap(Map<String, Object?> map) => DocumentRecord(
    id: map['id']! as String,
    title: map['title']! as String,
    fileType: (map['file_type'] as String?) ?? 'md',
    content: (map['content'] as String?) ?? '',
    projectId: map['project_id'] as String?,
    sessionId: map['session_id'] as String?,
    filePath: map['file_path'] as String?,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
  );
}

class KnowledgeCard {
  const KnowledgeCard({
    required this.id,
    required this.title,
    required this.body,
    required this.category,
    this.keywords = const [],
    this.projectId,
    this.sourceSessionId,
    this.sourceQuote = '',
    this.isPinned = false,
    this.lifecycleStatus = MemoryLifecycleStatus.active,
    this.confidence = 0.85,
    this.scope = MemoryScope.workspace,
    this.customCategoryId,
    this.supersededById,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String body;
  final KnowledgeCategory category;
  final List<String> keywords;
  final String? projectId;
  final String? sourceSessionId;
  final String sourceQuote;
  final bool isPinned;
  final MemoryLifecycleStatus lifecycleStatus;
  final double confidence;
  final MemoryScope scope;
  final String? customCategoryId;
  final String? supersededById;
  final DateTime createdAt;

  KnowledgeCard copyWith({
    String? title,
    String? body,
    KnowledgeCategory? category,
    List<String>? keywords,
    String? projectId,
    bool clearProject = false,
    String? sourceSessionId,
    String? sourceQuote,
    bool? isPinned,
    MemoryLifecycleStatus? lifecycleStatus,
    double? confidence,
    MemoryScope? scope,
    String? customCategoryId,
    bool clearCustomCategory = false,
    String? supersededById,
  }) => KnowledgeCard(
    id: id,
    title: title ?? this.title,
    body: body ?? this.body,
    category: category ?? this.category,
    keywords: keywords ?? this.keywords,
    projectId: clearProject ? null : (projectId ?? this.projectId),
    sourceSessionId: sourceSessionId ?? this.sourceSessionId,
    sourceQuote: sourceQuote ?? this.sourceQuote,
    isPinned: isPinned ?? this.isPinned,
    lifecycleStatus: lifecycleStatus ?? this.lifecycleStatus,
    confidence: confidence ?? this.confidence,
    scope: scope ?? this.scope,
    customCategoryId: clearCustomCategory
        ? null
        : (customCategoryId ?? this.customCategoryId),
    supersededById: supersededById ?? this.supersededById,
    createdAt: createdAt,
  );

  bool matchesText(String text) {
    final lower = text.toLowerCase();
    for (final kw in keywords) {
      if (kw.trim().length >= 3 && lower.contains(kw.toLowerCase())) {
        return true;
      }
    }
    final titleWords = title
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.length >= 5);
    return titleWords.any(lower.contains);
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'body': body,
    'category': category.name,
    'keywords_json': jsonEncode(keywords),
    'project_id': projectId,
    'source_session_id': sourceSessionId,
    'source_quote': sourceQuote,
    'is_pinned': isPinned ? 1 : 0,
    'lifecycle_status': lifecycleStatus.name,
    'confidence': confidence,
    'scope': scope.name,
    'custom_category_id': customCategoryId,
    'superseded_by_id': supersededById,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static KnowledgeCard fromMap(Map<String, Object?> map) => KnowledgeCard(
    id: map['id']! as String,
    title: map['title']! as String,
    body: (map['body'] as String?) ?? '',
    category: KnowledgeCategory.values.firstWhere(
      (e) => e.name == map['category'],
      orElse: () => KnowledgeCategory.fact,
    ),
    keywords: _safeDecodeStringList(map['keywords_json'] as String?),
    projectId: map['project_id'] as String?,
    sourceSessionId: map['source_session_id'] as String?,
    sourceQuote: (map['source_quote'] as String?) ?? '',
    isPinned: ((map['is_pinned'] as int?) ?? 0) == 1,
    lifecycleStatus: MemoryLifecycleStatus.values.firstWhere(
      (e) => e.name == map['lifecycle_status'],
      orElse: () => MemoryLifecycleStatus.active,
    ),
    confidence: ((map['confidence'] as num?) ?? 0.85).toDouble(),
    scope: MemoryScope.values.firstWhere(
      (e) => e.name == map['scope'],
      orElse: () => MemoryScope.workspace,
    ),
    customCategoryId: map['custom_category_id'] as String?,
    supersededById: map['superseded_by_id'] as String?,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
  );
}

class ContactRecord {
  const ContactRecord({
    required this.id,
    required this.name,
    this.role = '',
    this.company = '',
    this.email = '',
    this.notes = '',
    this.speakerAliases = const [],
    this.tags = const [],
    this.isArchived = false,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String role;
  final String company;
  final String email;
  final String notes;
  final List<String> speakerAliases;
  final List<String> tags;
  final bool isArchived;
  final DateTime createdAt;

  bool matchesSpeaker(String speakerName) {
    final norm = speakerName.trim().toLowerCase();
    if (norm.isEmpty) return false;
    if (name.trim().toLowerCase() == norm) return true;
    if (email.trim().isNotEmpty && email.trim().toLowerCase() == norm) {
      return true;
    }
    return speakerAliases.any((a) => a.trim().toLowerCase() == norm);
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'role': role,
    'company': company,
    'email': email,
    'notes': notes,
    'speaker_aliases_json': jsonEncode(speakerAliases),
    'tags_json': jsonEncode(tags),
    'is_archived': isArchived ? 1 : 0,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static ContactRecord fromMap(Map<String, Object?> map) {
    List<String> decodeList(String? raw) {
      if (raw == null || raw.isEmpty) return const [];
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded.map((e) => e.toString()).toList(growable: false);
        }
      } catch (_) {}
      return const [];
    }

    return ContactRecord(
      id: map['id']! as String,
      name: map['name']! as String,
      role: (map['role'] as String?) ?? '',
      company: (map['company'] as String?) ?? '',
      email: (map['email'] as String?) ?? '',
      notes: (map['notes'] as String?) ?? '',
      speakerAliases: decodeList(map['speaker_aliases_json'] as String?),
      tags: decodeList(map['tags_json'] as String?),
      isArchived: ((map['is_archived'] as int?) ?? 0) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as int?) ?? 0,
      ),
    );
  }
}

class OrganizationRecord {
  const OrganizationRecord({
    required this.id,
    required this.name,
    this.industry = '',
    this.website = '',
    this.notes = '',
    required this.createdAt,
  });

  final String id;
  final String name;
  final String industry;
  final String website;
  final String notes;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'industry': industry,
    'website': website,
    'notes': notes,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static OrganizationRecord fromMap(Map<String, Object?> map) =>
      OrganizationRecord(
        id: map['id']! as String,
        name: map['name']! as String,
        industry: (map['industry'] as String?) ?? '',
        website: (map['website'] as String?) ?? '',
        notes: (map['notes'] as String?) ?? '',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class KnowledgeSuggestion {
  const KnowledgeSuggestion({
    required this.id,
    required this.entityType,
    required this.category,
    required this.title,
    required this.detail,
    required this.rationale,
    required this.sourceTitle,
    this.sourceSessionId,
    this.sourceQuote = '',
    this.projectId,
    this.status = SuggestionStatus.pending,
    this.snoozedUntil,
    required this.dedupeKey,
    required this.createdAt,
  });

  final String id;
  final SuggestionEntityType entityType;
  final KnowledgeCategory category;
  final String title;
  final String detail;
  final String rationale;
  final String sourceTitle;
  final String? sourceSessionId;
  final String sourceQuote;
  final String? projectId;
  final SuggestionStatus status;
  final DateTime? snoozedUntil;
  final String dedupeKey;
  final DateTime createdAt;

  KnowledgeSuggestion copyWith({
    String? title,
    String? detail,
    String? projectId,
    bool clearProject = false,
    SuggestionStatus? status,
    DateTime? snoozedUntil,
  }) => KnowledgeSuggestion(
    id: id,
    entityType: entityType,
    category: category,
    title: title ?? this.title,
    detail: detail ?? this.detail,
    rationale: rationale,
    sourceTitle: sourceTitle,
    sourceSessionId: sourceSessionId,
    sourceQuote: sourceQuote,
    projectId: clearProject ? null : (projectId ?? this.projectId),
    status: status ?? this.status,
    snoozedUntil: snoozedUntil ?? this.snoozedUntil,
    dedupeKey: dedupeKey,
    createdAt: createdAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'entity_type': entityType.name,
    'category': category.name,
    'title': title,
    'detail': detail,
    'rationale': rationale,
    'source_title': sourceTitle,
    'source_session_id': sourceSessionId,
    'source_quote': sourceQuote,
    'project_id': projectId,
    'status': status.name,
    'snoozed_until': snoozedUntil?.millisecondsSinceEpoch,
    'dedupe_key': dedupeKey,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static KnowledgeSuggestion fromMap(Map<String, Object?> map) =>
      KnowledgeSuggestion(
        id: map['id']! as String,
        entityType: SuggestionEntityType.values.firstWhere(
          (e) => e.name == map['entity_type'],
          orElse: () => SuggestionEntityType.memory,
        ),
        category: KnowledgeCategory.values.firstWhere(
          (e) => e.name == map['category'],
          orElse: () => KnowledgeCategory.fact,
        ),
        title: map['title']! as String,
        detail: (map['detail'] as String?) ?? '',
        rationale: (map['rationale'] as String?) ?? '',
        sourceTitle: (map['source_title'] as String?) ?? '',
        sourceSessionId: map['source_session_id'] as String?,
        sourceQuote: (map['source_quote'] as String?) ?? '',
        projectId: map['project_id'] as String?,
        status: SuggestionStatus.values.firstWhere(
          (e) => e.name == map['status'],
          orElse: () => SuggestionStatus.pending,
        ),
        snoozedUntil: map['snoozed_until'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['snoozed_until']! as int),
        dedupeKey: (map['dedupe_key'] as String?) ?? '',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class Citation {
  const Citation({
    required this.index,
    required this.sourceType,
    required this.sourceId,
    required this.sourceTitle,
    required this.excerpt,
    this.speaker = '',
    this.isDisputed = false,
    this.disputeNote = '',
  });

  final int index;
  final String sourceType;
  final String sourceId;
  final String sourceTitle;
  final String excerpt;
  final String speaker;
  final bool isDisputed;
  final String disputeNote;

  Map<String, dynamic> toJson() => {
    'index': index,
    'sourceType': sourceType,
    'sourceId': sourceId,
    'sourceTitle': sourceTitle,
    'excerpt': excerpt,
    'speaker': speaker,
    'isDisputed': isDisputed,
    'disputeNote': disputeNote,
  };

  static Citation fromJson(Map<String, dynamic> json) => Citation(
    index: (json['index'] as int?) ?? 1,
    sourceType: (json['sourceType'] as String?) ?? 'session',
    sourceId: (json['sourceId'] as String?) ?? '',
    sourceTitle: (json['sourceTitle'] as String?) ?? '',
    excerpt: (json['excerpt'] as String?) ?? '',
    speaker: (json['speaker'] as String?) ?? '',
    isDisputed: (json['isDisputed'] as bool?) ?? false,
    disputeNote: (json['disputeNote'] as String?) ?? '',
  );
}

class ChatActionProposal {
  const ChatActionProposal({
    required this.id,
    required this.kind, // 'create_task' | 'create_note' | 'create_memory'
    required this.title,
    this.detail = '',
    this.owner = '',
    this.status = ProposalStatus.pending,
  });

  final String id;
  final String kind;
  final String title;
  final String detail;
  final String owner;
  final ProposalStatus status;

  ChatActionProposal copyWith({ProposalStatus? status}) => ChatActionProposal(
    id: id,
    kind: kind,
    title: title,
    detail: detail,
    owner: owner,
    status: status ?? this.status,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'title': title,
    'detail': detail,
    'owner': owner,
    'status': status.name,
  };

  static ChatActionProposal fromJson(Map<String, dynamic> json) =>
      ChatActionProposal(
        id: (json['id'] as String?) ?? '',
        kind: (json['kind'] as String?) ?? 'create_task',
        title: (json['title'] as String?) ?? '',
        detail: (json['detail'] as String?) ?? '',
        owner: (json['owner'] as String?) ?? '',
        status: ProposalStatus.values.firstWhere(
          (e) => e.name == json['status'],
          orElse: () => ProposalStatus.pending,
        ),
      );
}

class ChatThread {
  const ChatThread({
    required this.id,
    required this.title,
    this.attachedSessionIds = const [],
    this.attachedDocumentIds = const [],
    this.attachedNoteIds = const [],
    this.includeAllKnowledge = true,
    this.groundingMode = 'workspace', // workspace | sources | assistant
    this.isPinned = false,
    this.isTrashed = false,
    this.workspaceId = 'ws_default',
    String? modelOverrideProviderId,
    String? modelOverrideId,
    String? skillId,
    String? activeSkillId,
    required this.createdAt,
    required this.updatedAt,
  }) : modelOverrideProviderId = modelOverrideId ?? modelOverrideProviderId,
       skillId = activeSkillId ?? skillId;

  final String id;
  final String title;
  final List<String> attachedSessionIds;
  final List<String> attachedDocumentIds;
  final List<String> attachedNoteIds;
  final bool includeAllKnowledge;
  final String groundingMode;
  final bool isPinned;
  final bool isTrashed;
  final String workspaceId;
  final String? modelOverrideProviderId;
  final String? skillId;
  final DateTime createdAt;
  final DateTime updatedAt;

  ChatThread copyWith({
    String? title,
    List<String>? attachedSessionIds,
    List<String>? attachedDocumentIds,
    List<String>? attachedNoteIds,
    bool? includeAllKnowledge,
    String? groundingMode,
    bool? isPinned,
    bool? isTrashed,
    String? workspaceId,
    String? modelOverrideProviderId,
    String? modelOverrideId,
    bool clearModelOverride = false,
    String? skillId,
    String? activeSkillId,
    bool clearSkill = false,
    bool clearActiveSkill = false,
    DateTime? updatedAt,
  }) => ChatThread(
    id: id,
    title: title ?? this.title,
    attachedSessionIds: attachedSessionIds ?? this.attachedSessionIds,
    attachedDocumentIds: attachedDocumentIds ?? this.attachedDocumentIds,
    attachedNoteIds: attachedNoteIds ?? this.attachedNoteIds,
    includeAllKnowledge: includeAllKnowledge ?? this.includeAllKnowledge,
    groundingMode: groundingMode ?? this.groundingMode,
    isPinned: isPinned ?? this.isPinned,
    isTrashed: isTrashed ?? this.isTrashed,
    workspaceId: workspaceId ?? this.workspaceId,
    modelOverrideProviderId: clearModelOverride
        ? null
        : (modelOverrideId ??
              modelOverrideProviderId ??
              this.modelOverrideProviderId),
    skillId: (clearSkill || clearActiveSkill)
        ? null
        : (activeSkillId ?? skillId ?? this.skillId),
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'attached_sessions_json': jsonEncode(attachedSessionIds),
    'attached_documents_json': jsonEncode(attachedDocumentIds),
    'attached_notes_json': jsonEncode(attachedNoteIds),
    'include_all_knowledge': includeAllKnowledge ? 1 : 0,
    'grounding_mode': groundingMode,
    'is_pinned': isPinned ? 1 : 0,
    'is_trashed': isTrashed ? 1 : 0,
    'workspace_id': workspaceId,
    'model_override_provider_id': modelOverrideProviderId,
    'skill_id': skillId,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
  };

  static ChatThread fromMap(Map<String, Object?> map) => ChatThread(
    id: map['id']! as String,
    title: map['title']! as String,
    attachedSessionIds: _safeDecodeStringList(
      map['attached_sessions_json'] as String?,
    ),
    attachedDocumentIds: _safeDecodeStringList(
      map['attached_documents_json'] as String?,
    ),
    attachedNoteIds: _safeDecodeStringList(
      map['attached_notes_json'] as String?,
    ),
    includeAllKnowledge: ((map['include_all_knowledge'] as int?) ?? 1) == 1,
    groundingMode: (map['grounding_mode'] as String?) ?? 'workspace',
    isPinned: ((map['is_pinned'] as int?) ?? 0) == 1,
    isTrashed: ((map['is_trashed'] as int?) ?? 0) == 1,
    workspaceId: (map['workspace_id'] as String?) ?? 'ws_default',
    modelOverrideProviderId: map['model_override_provider_id'] as String?,
    skillId: map['skill_id'] as String?,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(
      (map['updated_at'] as int?) ?? 0,
    ),
  );
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.threadId,
    required this.role,
    required this.content,
    this.citations = const [],
    List<ChatActionProposal>? proposals,
    List<ChatActionProposal>? actionProposals,
    this.modelLabel = '',
    required this.createdAt,
  }) : proposals = actionProposals ?? proposals ?? const [];

  final String id;
  final String threadId;
  final String role; // 'user' | 'assistant'
  final String content;
  final List<Citation> citations;
  final List<ChatActionProposal> proposals;
  final String modelLabel;
  final DateTime createdAt;

  ChatMessage copyWith({
    String? content,
    List<Citation>? citations,
    List<ChatActionProposal>? proposals,
    List<ChatActionProposal>? actionProposals,
  }) => ChatMessage(
    id: id,
    threadId: threadId,
    role: role,
    content: content ?? this.content,
    citations: citations ?? this.citations,
    proposals: actionProposals ?? proposals ?? this.proposals,
    modelLabel: modelLabel,
    createdAt: createdAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'thread_id': threadId,
    'role': role,
    'content': content,
    'citations_json': jsonEncode(citations.map((c) => c.toJson()).toList()),
    'proposals_json': jsonEncode(proposals.map((p) => p.toJson()).toList()),
    'model_label': modelLabel,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static ChatMessage fromMap(Map<String, Object?> map) => ChatMessage(
    id: map['id']! as String,
    threadId: map['thread_id']! as String,
    role: (map['role'] as String?) ?? 'user',
    content: (map['content'] as String?) ?? '',
    citations: _safeDecodeObjectList(
      map['citations_json'] as String?,
      Citation.fromJson,
    ),
    proposals: _safeDecodeObjectList(
      map['proposals_json'] as String?,
      ChatActionProposal.fromJson,
    ),
    modelLabel: (map['model_label'] as String?) ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
  );
}

class AiProviderProfile {
  const AiProviderProfile({
    required this.id,
    required this.name,
    required this.type,
    required this.baseUrl,
    required this.modelId,
    this.apiKey = '',
    this.isLocal = true,
    this.enabled = true,
  });

  final String id;
  final String name;
  final AiProviderType type;
  final String baseUrl;
  final String modelId;
  final String apiKey;
  final bool isLocal;
  final bool enabled;

  bool get isTrustedLocal => isTrustedWithHosts(const []);

  bool isTrustedWithHosts(List<String> trustedLocalHosts) {
    if (_isLoopbackUrl(baseUrl)) return true;
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || uri.host.isEmpty) return false;
    final host = uri.host.toLowerCase();
    for (final raw in trustedLocalHosts) {
      final cleaned = raw.trim().toLowerCase();
      if (cleaned.isEmpty) continue;
      if (cleaned == host) return true;
      if (cleaned.startsWith('*.') && host.endsWith(cleaned.substring(1))) {
        return true;
      }
    }
    return false;
  }

  static bool _isLoopbackUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == 'localhost' || host == '127.0.0.1' || host == '::1';
  }

  AiProviderProfile copyWith({
    String? name,
    AiProviderType? type,
    String? baseUrl,
    String? modelId,
    String? apiKey,
    bool? isLocal,
    bool? enabled,
  }) => AiProviderProfile(
    id: id,
    name: name ?? this.name,
    type: type ?? this.type,
    baseUrl: baseUrl ?? this.baseUrl,
    modelId: modelId ?? this.modelId,
    apiKey: apiKey ?? this.apiKey,
    isLocal: isLocal ?? this.isLocal,
    enabled: enabled ?? this.enabled,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type.name,
    'baseUrl': baseUrl,
    'modelId': modelId,
    'apiKey': apiKey,
    'isLocal': isLocal,
    'enabled': enabled,
  };

  static AiProviderProfile fromJson(Map<String, dynamic> json) =>
      AiProviderProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        type: AiProviderType.values.firstWhere(
          (e) => e.name == json['type'],
          orElse: () => AiProviderType.openAiCompatible,
        ),
        baseUrl: (json['baseUrl'] as String?) ?? '',
        modelId: (json['modelId'] as String?) ?? '',
        apiKey: (json['apiKey'] as String?) ?? '',
        isLocal: (json['isLocal'] as bool?) ?? true,
        enabled: (json['enabled'] as bool?) ?? true,
      );
}

class ModelFileArtifact {
  const ModelFileArtifact({
    required this.fileName,
    required this.downloadUrl,
    required this.sizeBytes,
    this.sha256 = '',
    this.isArchive = false,
  });

  final String fileName;
  final String downloadUrl;
  final int sizeBytes;
  final String sha256;
  final bool isArchive;
}

class LocalModelSpec {
  const LocalModelSpec({
    required this.id,
    required this.name,
    required this.family,
    required this.kind,
    required this.sizeLabel,
    required this.sizeBytes,
    required this.ramRequirementGb,
    required this.downloadUrl,
    required this.fileName,
    required this.description,
    this.sha256 = '',
    this.isArchive = false,
    this.files = const [],
    this.runtimeEngine = 'crispasr',
    this.languages = const ['Multilingual'],
    this.isInstalled = false,
    this.isVerified = false,
    this.verifiedBytes = 0,
    this.localPath,
    this.downloadProgress,
    this.downloadError,
  });

  final String id;
  final String name;
  final String family;
  final LocalModelKind kind;
  final String sizeLabel;
  final int sizeBytes;
  final int ramRequirementGb;
  final String downloadUrl;
  final String fileName;
  final String description;
  final String sha256;
  final bool isArchive;
  final List<ModelFileArtifact> files;
  final String runtimeEngine;
  final List<String> languages;
  final bool isInstalled;
  final bool isVerified;
  final int verifiedBytes;
  final String? localPath;
  final double? downloadProgress;
  final String? downloadError;

  bool get isMultiFile => files.length > 1;

  List<ModelFileArtifact> get artifacts => files.isNotEmpty
      ? files
      : [
          ModelFileArtifact(
            fileName: fileName,
            downloadUrl: downloadUrl,
            sizeBytes: sizeBytes,
            sha256: sha256,
            isArchive: isArchive,
          ),
        ];

  LocalModelSpec copyWith({
    bool? isInstalled,
    bool? isVerified,
    int? verifiedBytes,
    String? localPath,
    bool clearLocalPath = false,
    double? downloadProgress,
    bool clearProgress = false,
    String? downloadError,
    bool clearError = false,
  }) => LocalModelSpec(
    id: id,
    name: name,
    family: family,
    kind: kind,
    sizeLabel: sizeLabel,
    sizeBytes: sizeBytes,
    ramRequirementGb: ramRequirementGb,
    downloadUrl: downloadUrl,
    fileName: fileName,
    description: description,
    sha256: sha256,
    isArchive: isArchive,
    files: files,
    runtimeEngine: runtimeEngine,
    languages: languages,
    isInstalled: isInstalled ?? this.isInstalled,
    isVerified: isVerified ?? this.isVerified,
    verifiedBytes: verifiedBytes ?? this.verifiedBytes,
    localPath: clearLocalPath ? null : (localPath ?? this.localPath),
    downloadProgress: clearProgress
        ? null
        : (downloadProgress ?? this.downloadProgress),
    downloadError: clearError ? null : (downloadError ?? this.downloadError),
  );
}

class WorkspaceSettings {
  const WorkspaceSettings({
    this.workspaceName = 'Personal Workspace',
    this.userName = 'Alex',
    this.themeMode = 'system', // light | dark | system
    this.accentPreset = AccentPreset.amber,
    this.privateAiMode = false,
    this.trustedLocalHosts = const ['127.0.0.1', 'localhost'],
    this.keepAudioLocally = true,
    this.activeAsrModelId = 'cohere-transcribe-2-nano-q5_k',
    this.activeVadModelId = 'silero-vad',
    this.diarizationModel = 'auto',
    this.speakerMode = 'normal',
    this.transcriptionLanguage = 'auto',
    this.translationLanguage = '',
    this.cloudAiProviderId = '',
    this.vadSpeechThreshold = 0.015,
    this.recordingEnvironment = 'normal',
    this.vadSilenceTailMs = 1100,
    this.vadMaxSegmentMs = 14000,
    this.silenceReminderMinutes = 30,
    this.silenceStopMinutes = 60,
    this.compactBarEnabled = true,
    this.checkForUpdates = true,
    this.shareUsageStats = false,
    this.dictationSkillId = 'rw_clean',
    this.anonymizeSharesByDefault = false,
    this.preferredMicDeviceId = 'default-mic',
    this.preferredSystemDeviceId = 'default-system',
    this.operationProviderMap = const {
      'summary': 'voxbar-cloud',
      'liveTimeline': 'voxbar-cloud',
      'groundedChat': 'voxbar-cloud',
      'knowledgeScan': 'voxbar-cloud',
      'transcription': 'voxbar-cloud',
      'dictationPolish': 'voxbar-cloud',
      'notesAi': 'voxbar-cloud',
      'briefing': 'voxbar-cloud',
      'skillRun': 'voxbar-cloud',
      'briefGeneration': 'voxbar-cloud',
    },
    this.customVocabulary = const [],
    this.activeWorkspaceId = 'ws_default',
    this.uiLocale = 'en',
    this.computeMode = 'auto', // auto | gpu | cpu
    this.gpuDeviceLabel = 'Auto-detect',
    this.modelBudgetProfile = 'balanced', // compact | balanced | max
    this.audioRetentionDays = 0, // 0 = keep forever
    this.trashRetentionDays = 30,
    this.dictationLanguageLock = 'auto',
    this.activeLiveLayoutId = 'layout-standard',
    this.onboardingCompleted = false,
    this.dismissedHints = const [],
    this.mcpServerEnabled = false,
    this.mcpServerPort = 39812,
    this.shareBranding = const ShareBranding(),
    this.pocketMode = false,
    this.wifiOnlyModelDownloads = true,
    this.keepScreenAwakeWhileRecording = true,
    this.huggingFaceMirror = 'official',
    this.glossaryReplacements = const {},
    this.meetingDetectorEnabled = true,
    this.meetingRemindersEnabled = true,
    this.lowPowerMode = false,
    this.speechGain = true,
    this.asrHotwords = true,
    this.platformVoiceProcessing = false,
    this.modelIdleUnloadMinutes = 5,
    this.sttBackendMode =
        'local', // local | openai | azure | groq | deepgram | custom
    this.cloudSttApiKey = '',
    this.cloudSttModel = 'gpt-4o-mini-transcribe',
    this.cloudSttEndpoint = '',
    this.azureSpeechKey = '',
    this.azureSpeechRegion = 'eastus',
    this.azureSpeechEndpoint = '',
    this.defaultAudioMode = AudioSourceMode.micAndSystem,
    this.defaultTemplateId = '',
  });

  final String workspaceName;
  final String userName;
  final String themeMode;
  final AccentPreset accentPreset;
  final bool privateAiMode;
  final List<String> trustedLocalHosts;
  final bool keepAudioLocally;
  final String activeAsrModelId;
  final String activeVadModelId;

  /// The diarizer: `auto` (Sortformer for up to four speakers,
  /// Nemotron 3 for more), `sortformer`, or `nemotron3`.
  final String diarizationModel;

  /// Expected speakers: `solo` (no speaker separation), `normal` (up to
  /// four) or `large` (more than four).
  final String speakerMode;

  /// Local speech-recognition HTTP server (e.g. `crispasr --server`).
  final String transcriptionLanguage;

  /// The language transcripts were last translated into (Cloud AI).
  final String translationLanguage;

  /// The cloud model behind the Cloud AI features; empty picks the first
  /// connected one.
  final String cloudAiProviderId;
  final double vadSpeechThreshold;

  /// Where the user records, which tunes how speech is told from noise:
  /// quiet, normal, noisy (a café, an open office) or far (a lecture hall).
  final String recordingEnvironment;
  final int vadSilenceTailMs;
  final int vadMaxSegmentMs;

  /// A recording without speech for this long asks "Still recording?"
  /// (0: never); speech or "Keep" starts the count again.
  final int silenceReminderMinutes;

  /// ...and stops after this long (0: never). Silence never pauses a
  /// recording: talk after a quiet stretch is transcribed as it comes.
  final int silenceStopMinutes;
  final bool compactBarEnabled;

  /// Look for a newer release (GitHub) once a day.
  final bool checkForUpdates;

  /// Send anonymous usage and health statistics weekly (opt-in).
  final bool shareUsageStats;

  /// The text skill that polishes dictation; empty keeps it as spoken.
  final String dictationSkillId;
  final bool anonymizeSharesByDefault;
  final String preferredMicDeviceId;
  final String preferredSystemDeviceId;
  final Map<String, String> operationProviderMap;
  final List<String> customVocabulary;
  final String activeWorkspaceId;
  final String uiLocale;
  final String computeMode;
  final String gpuDeviceLabel;
  final String modelBudgetProfile;
  final int audioRetentionDays;
  final int trashRetentionDays;
  final String dictationLanguageLock;
  final String activeLiveLayoutId;
  final bool onboardingCompleted;

  /// Ids of first-run hint banners the user has dismissed.
  final List<String> dismissedHints;
  final bool mcpServerEnabled;
  final int mcpServerPort;
  final ShareBranding shareBranding;
  final bool pocketMode;
  final bool wifiOnlyModelDownloads;
  final bool keepScreenAwakeWhileRecording;

  /// Hugging Face download source: `'official'`, `'hf_mirror'`, or a custom
  /// `https://...` mirror origin.
  final String huggingFaceMirror;

  /// Mistake -> canonical post-ASR glossary replacements (e.g. `非书 -> 飞书`).
  final Map<String, String> glossaryReplacements;

  /// Auto-detect active desktop conferencing apps (Zoom, Teams, WeMeet, Feishu).
  final bool meetingDetectorEnabled;

  /// Notify when a calendar meeting is about to start, with a Record
  /// action.
  final bool meetingRemindersEnabled;

  /// Saves CPU/battery while recording: no interim captions, fewer ASR
  /// threads.
  final bool lowPowerMode;

  /// Quiet speech (a room recorded from across the table) is raised for
  /// speech detection (`SpeechGain`); the recognizer, speaker separation and
  /// the recording keep the audio as it was.
  final bool speechGain;

  /// The recognizer favours the glossary's words and the names of people
  /// in the meeting (Cohere Transcribe models).
  final bool asrHotwords;

  /// Phones: record through the system's voice processing (echo
  /// cancelling, noise suppression and gain, often on a low-power audio
  /// chip) instead of the plain microphone. Off: it is tuned for calls, and
  /// whether it helps recognition depends on the phone.
  final bool platformVoiceProcessing;

  /// Frees local AI models from memory after this many idle minutes
  /// (0 keeps them loaded until recording stops or the app exits).
  final int modelIdleUnloadMinutes;

  /// Speech-to-text backend selection: `'local'` (default on-device),
  /// `'openai'`, `'azure'` (Azure AI Speech), `'groq'`, `'deepgram'`, or
  /// `'custom'` (OpenAI-compatible).
  final String sttBackendMode;
  final String cloudSttApiKey;
  final String cloudSttModel;
  final String cloudSttEndpoint;
  final String azureSpeechKey;
  final String azureSpeechRegion;
  final String azureSpeechEndpoint;
  final AudioSourceMode defaultAudioMode;
  final String defaultTemplateId;

  WorkspaceSettings copyWith({
    String? workspaceName,
    String? userName,
    String? themeMode,
    AccentPreset? accentPreset,
    bool? privateAiMode,
    List<String>? trustedLocalHosts,
    bool? keepAudioLocally,
    String? activeAsrModelId,
    String? activeVadModelId,
    String? diarizationModel,
    String? speakerMode,
    String? transcriptionLanguage,
    String? translationLanguage,
    String? cloudAiProviderId,
    double? vadSpeechThreshold,
    String? recordingEnvironment,
    int? vadSilenceTailMs,
    int? vadMaxSegmentMs,
    int? silenceReminderMinutes,
    int? silenceStopMinutes,
    bool? compactBarEnabled,
    bool? checkForUpdates,
    bool? shareUsageStats,
    String? dictationSkillId,
    bool? anonymizeSharesByDefault,
    String? preferredMicDeviceId,
    String? preferredSystemDeviceId,
    Map<String, String>? operationProviderMap,
    List<String>? customVocabulary,
    String? activeWorkspaceId,
    String? uiLocale,
    String? computeMode,
    String? gpuDeviceLabel,
    String? modelBudgetProfile,
    int? audioRetentionDays,
    int? trashRetentionDays,
    String? dictationLanguageLock,
    String? activeLiveLayoutId,
    bool? onboardingCompleted,
    List<String>? dismissedHints,
    bool? mcpServerEnabled,
    int? mcpServerPort,
    ShareBranding? shareBranding,
    bool? pocketMode,
    bool? wifiOnlyModelDownloads,
    bool? keepScreenAwakeWhileRecording,
    String? huggingFaceMirror,
    Map<String, String>? glossaryReplacements,
    bool? meetingDetectorEnabled,
    bool? meetingRemindersEnabled,
    bool? lowPowerMode,
    bool? speechGain,
    bool? asrHotwords,
    bool? platformVoiceProcessing,
    int? modelIdleUnloadMinutes,
    String? sttBackendMode,
    String? cloudSttApiKey,
    String? cloudSttModel,
    String? cloudSttEndpoint,
    String? azureSpeechKey,
    String? azureSpeechRegion,
    String? azureSpeechEndpoint,
    AudioSourceMode? defaultAudioMode,
    String? defaultTemplateId,
  }) => WorkspaceSettings(
    workspaceName: workspaceName ?? this.workspaceName,
    userName: userName ?? this.userName,
    themeMode: themeMode ?? this.themeMode,
    accentPreset: accentPreset ?? this.accentPreset,
    privateAiMode: privateAiMode ?? this.privateAiMode,
    trustedLocalHosts: trustedLocalHosts ?? this.trustedLocalHosts,
    keepAudioLocally: keepAudioLocally ?? this.keepAudioLocally,
    activeAsrModelId: activeAsrModelId ?? this.activeAsrModelId,
    activeVadModelId: activeVadModelId ?? this.activeVadModelId,
    diarizationModel: diarizationModel ?? this.diarizationModel,
    speakerMode: speakerMode ?? this.speakerMode,
    transcriptionLanguage: transcriptionLanguage ?? this.transcriptionLanguage,
    translationLanguage: translationLanguage ?? this.translationLanguage,
    cloudAiProviderId: cloudAiProviderId ?? this.cloudAiProviderId,
    vadSpeechThreshold: vadSpeechThreshold ?? this.vadSpeechThreshold,
    recordingEnvironment: recordingEnvironment ?? this.recordingEnvironment,
    vadSilenceTailMs: vadSilenceTailMs ?? this.vadSilenceTailMs,
    vadMaxSegmentMs: vadMaxSegmentMs ?? this.vadMaxSegmentMs,
    silenceReminderMinutes:
        silenceReminderMinutes ?? this.silenceReminderMinutes,
    silenceStopMinutes: silenceStopMinutes ?? this.silenceStopMinutes,
    compactBarEnabled: compactBarEnabled ?? this.compactBarEnabled,
    checkForUpdates: checkForUpdates ?? this.checkForUpdates,
    shareUsageStats: shareUsageStats ?? this.shareUsageStats,
    dictationSkillId: dictationSkillId ?? this.dictationSkillId,
    anonymizeSharesByDefault:
        anonymizeSharesByDefault ?? this.anonymizeSharesByDefault,
    preferredMicDeviceId: preferredMicDeviceId ?? this.preferredMicDeviceId,
    preferredSystemDeviceId:
        preferredSystemDeviceId ?? this.preferredSystemDeviceId,
    operationProviderMap: operationProviderMap ?? this.operationProviderMap,
    customVocabulary: customVocabulary ?? this.customVocabulary,
    activeWorkspaceId: activeWorkspaceId ?? this.activeWorkspaceId,
    uiLocale: uiLocale ?? this.uiLocale,
    computeMode: computeMode ?? this.computeMode,
    gpuDeviceLabel: gpuDeviceLabel ?? this.gpuDeviceLabel,
    modelBudgetProfile: modelBudgetProfile ?? this.modelBudgetProfile,
    audioRetentionDays: audioRetentionDays ?? this.audioRetentionDays,
    trashRetentionDays: trashRetentionDays ?? this.trashRetentionDays,
    dictationLanguageLock: dictationLanguageLock ?? this.dictationLanguageLock,
    activeLiveLayoutId: activeLiveLayoutId ?? this.activeLiveLayoutId,
    onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
    dismissedHints: dismissedHints ?? this.dismissedHints,
    mcpServerEnabled: mcpServerEnabled ?? this.mcpServerEnabled,
    mcpServerPort: mcpServerPort ?? this.mcpServerPort,
    shareBranding: shareBranding ?? this.shareBranding,
    pocketMode: pocketMode ?? this.pocketMode,
    wifiOnlyModelDownloads:
        wifiOnlyModelDownloads ?? this.wifiOnlyModelDownloads,
    keepScreenAwakeWhileRecording:
        keepScreenAwakeWhileRecording ?? this.keepScreenAwakeWhileRecording,
    huggingFaceMirror: huggingFaceMirror ?? this.huggingFaceMirror,
    glossaryReplacements: glossaryReplacements ?? this.glossaryReplacements,
    meetingDetectorEnabled:
        meetingDetectorEnabled ?? this.meetingDetectorEnabled,
    meetingRemindersEnabled:
        meetingRemindersEnabled ?? this.meetingRemindersEnabled,
    lowPowerMode: lowPowerMode ?? this.lowPowerMode,
    speechGain: speechGain ?? this.speechGain,
    asrHotwords: asrHotwords ?? this.asrHotwords,
    platformVoiceProcessing:
        platformVoiceProcessing ?? this.platformVoiceProcessing,
    modelIdleUnloadMinutes:
        modelIdleUnloadMinutes ?? this.modelIdleUnloadMinutes,
    sttBackendMode: sttBackendMode ?? this.sttBackendMode,
    cloudSttApiKey: cloudSttApiKey ?? this.cloudSttApiKey,
    cloudSttModel: cloudSttModel ?? this.cloudSttModel,
    cloudSttEndpoint: cloudSttEndpoint ?? this.cloudSttEndpoint,
    azureSpeechKey: azureSpeechKey ?? this.azureSpeechKey,
    azureSpeechRegion: azureSpeechRegion ?? this.azureSpeechRegion,
    azureSpeechEndpoint: azureSpeechEndpoint ?? this.azureSpeechEndpoint,
    defaultAudioMode: defaultAudioMode ?? this.defaultAudioMode,
    defaultTemplateId: defaultTemplateId ?? this.defaultTemplateId,
  );

  Map<String, dynamic> toJson() => {
    'workspaceName': workspaceName,
    'userName': userName,
    'themeMode': themeMode,
    'accentPreset': accentPreset.name,
    'privateAiMode': privateAiMode,
    'trustedLocalHosts': trustedLocalHosts,
    'keepAudioLocally': keepAudioLocally,
    'activeAsrModelId': activeAsrModelId,
    'activeVadModelId': activeVadModelId,
    'diarizationModel': diarizationModel,
    'speakerMode': speakerMode,
    'transcriptionLanguage': transcriptionLanguage,
    'translationLanguage': translationLanguage,
    'cloudAiProviderId': cloudAiProviderId,
    'vadSpeechThreshold': vadSpeechThreshold,
    'recordingEnvironment': recordingEnvironment,
    'vadSilenceTailMs': vadSilenceTailMs,
    'vadMaxSegmentMs': vadMaxSegmentMs,
    'silenceReminderMinutes': silenceReminderMinutes,
    'silenceStopMinutes': silenceStopMinutes,
    'compactBarEnabled': compactBarEnabled,
    'checkForUpdates': checkForUpdates,
    'shareUsageStats': shareUsageStats,
    'dictationSkillId': dictationSkillId,
    'anonymizeSharesByDefault': anonymizeSharesByDefault,
    'preferredMicDeviceId': preferredMicDeviceId,
    'preferredSystemDeviceId': preferredSystemDeviceId,
    'operationProviderMap': operationProviderMap,
    'customVocabulary': customVocabulary,
    'activeWorkspaceId': activeWorkspaceId,
    'uiLocale': uiLocale,
    'computeMode': computeMode,
    'gpuDeviceLabel': gpuDeviceLabel,
    'modelBudgetProfile': modelBudgetProfile,
    'audioRetentionDays': audioRetentionDays,
    'trashRetentionDays': trashRetentionDays,
    'dictationLanguageLock': dictationLanguageLock,
    'activeLiveLayoutId': activeLiveLayoutId,
    'onboardingCompleted': onboardingCompleted,
    'dismissedHints': dismissedHints,
    'mcpServerEnabled': mcpServerEnabled,
    'mcpServerPort': mcpServerPort,
    'shareBranding': shareBranding.toJson(),
    'pocketMode': pocketMode,
    'wifiOnlyModelDownloads': wifiOnlyModelDownloads,
    'keepScreenAwakeWhileRecording': keepScreenAwakeWhileRecording,
    'huggingFaceMirror': huggingFaceMirror,
    'glossaryReplacements': glossaryReplacements,
    'meetingDetectorEnabled': meetingDetectorEnabled,
    'meetingRemindersEnabled': meetingRemindersEnabled,
    'lowPowerMode': lowPowerMode,
    'speechGain': speechGain,
    'asrHotwords': asrHotwords,
    'platformVoiceProcessing': platformVoiceProcessing,
    'modelIdleUnloadMinutes': modelIdleUnloadMinutes,
    'sttBackendMode': sttBackendMode,
    'cloudSttApiKey': cloudSttApiKey,
    'cloudSttModel': cloudSttModel,
    'cloudSttEndpoint': cloudSttEndpoint,
    'azureSpeechKey': azureSpeechKey,
    'azureSpeechRegion': azureSpeechRegion,
    'azureSpeechEndpoint': azureSpeechEndpoint,
    'defaultAudioMode': defaultAudioMode.name,
    'defaultTemplateId': defaultTemplateId,
  };

  static WorkspaceSettings fromJson(
    Map<String, dynamic> json,
  ) => WorkspaceSettings(
    workspaceName: (json['workspaceName'] as String?) ?? 'Personal Workspace',
    userName: (json['userName'] as String?) ?? 'Alex',
    themeMode: (json['themeMode'] as String?) ?? 'system',
    accentPreset: AccentPreset.values.firstWhere(
      (e) => e.name == json['accentPreset'],
      orElse: () => AccentPreset.amber,
    ),
    privateAiMode: (json['privateAiMode'] as bool?) ?? false,
    trustedLocalHosts: List<String>.from(
      (json['trustedLocalHosts'] as List?) ?? const ['127.0.0.1', 'localhost'],
    ),
    keepAudioLocally: (json['keepAudioLocally'] as bool?) ?? true,
    activeAsrModelId:
        (json['activeAsrModelId'] as String?) ??
        'cohere-transcribe-2-nano-q5_k',
    activeVadModelId: (json['activeVadModelId'] as String?) ?? 'silero-vad',
    diarizationModel: (json['diarizationModel'] as String?) ?? 'auto',
    speakerMode: (json['speakerMode'] as String?) ?? 'normal',
    transcriptionLanguage: (json['transcriptionLanguage'] as String?) ?? 'auto',
    translationLanguage: (json['translationLanguage'] as String?) ?? '',
    cloudAiProviderId: (json['cloudAiProviderId'] as String?) ?? '',
    vadSpeechThreshold: ((json['vadSpeechThreshold'] as num?) ?? 0.015)
        .toDouble(),
    recordingEnvironment: (json['recordingEnvironment'] as String?) ?? 'normal',
    vadSilenceTailMs: (json['vadSilenceTailMs'] as int?) ?? 1100,
    vadMaxSegmentMs: (json['vadMaxSegmentMs'] as int?) ?? 14000,
    silenceReminderMinutes: (json['silenceReminderMinutes'] as int?) ?? 30,
    silenceStopMinutes: (json['silenceStopMinutes'] as int?) ?? 60,
    compactBarEnabled: (json['compactBarEnabled'] as bool?) ?? true,
    checkForUpdates: (json['checkForUpdates'] as bool?) ?? true,
    shareUsageStats: (json['shareUsageStats'] as bool?) ?? false,
    dictationSkillId: (json['dictationSkillId'] as String?) ?? 'rw_clean',
    anonymizeSharesByDefault:
        (json['anonymizeSharesByDefault'] as bool?) ?? false,
    preferredMicDeviceId:
        (json['preferredMicDeviceId'] as String?) ?? 'default-mic',
    preferredSystemDeviceId:
        (json['preferredSystemDeviceId'] as String?) ?? 'default-system',
    operationProviderMap: Map<String, String>.from(
      (json['operationProviderMap'] as Map?) ??
          const {
            'summary': 'voxbar-cloud',
            'liveTimeline': 'voxbar-cloud',
            'groundedChat': 'voxbar-cloud',
            'knowledgeScan': 'voxbar-cloud',
            'transcription': 'voxbar-cloud',
            'dictationPolish': 'voxbar-cloud',
            'notesAi': 'voxbar-cloud',
            'briefing': 'voxbar-cloud',
            'skillRun': 'voxbar-cloud',
            'briefGeneration': 'voxbar-cloud',
          },
    ),
    customVocabulary: List<String>.from(
      (json['customVocabulary'] as List?) ?? const [],
    ),
    activeWorkspaceId: (json['activeWorkspaceId'] as String?) ?? 'ws_default',
    uiLocale: (json['uiLocale'] as String?) ?? 'en',
    computeMode: (json['computeMode'] as String?) ?? 'auto',
    gpuDeviceLabel: (json['gpuDeviceLabel'] as String?) ?? 'Auto-detect',
    modelBudgetProfile: (json['modelBudgetProfile'] as String?) ?? 'balanced',
    audioRetentionDays: (json['audioRetentionDays'] as int?) ?? 0,
    trashRetentionDays: (json['trashRetentionDays'] as int?) ?? 30,
    dictationLanguageLock: (json['dictationLanguageLock'] as String?) ?? 'auto',
    activeLiveLayoutId:
        (json['activeLiveLayoutId'] as String?) ?? 'layout-standard',
    onboardingCompleted: (json['onboardingCompleted'] as bool?) ?? false,
    dismissedHints: ((json['dismissedHints'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList(),
    mcpServerEnabled: (json['mcpServerEnabled'] as bool?) ?? false,
    mcpServerPort: (json['mcpServerPort'] as int?) ?? 39812,
    shareBranding: json['shareBranding'] is Map<String, dynamic>
        ? ShareBranding.fromJson(json['shareBranding']! as Map<String, dynamic>)
        : const ShareBranding(),
    pocketMode: (json['pocketMode'] as bool?) ?? false,
    wifiOnlyModelDownloads: (json['wifiOnlyModelDownloads'] as bool?) ?? true,
    keepScreenAwakeWhileRecording:
        (json['keepScreenAwakeWhileRecording'] as bool?) ?? true,
    huggingFaceMirror: (json['huggingFaceMirror'] as String?) ?? 'official',
    glossaryReplacements: json['glossaryReplacements'] is Map
        ? Map<String, String>.from(
            (json['glossaryReplacements'] as Map).map(
              (k, v) => MapEntry(k.toString(), v.toString()),
            ),
          )
        : const {},
    meetingDetectorEnabled: (json['meetingDetectorEnabled'] as bool?) ?? true,
    meetingRemindersEnabled: (json['meetingRemindersEnabled'] as bool?) ?? true,
    lowPowerMode: (json['lowPowerMode'] as bool?) ?? false,
    speechGain: (json['speechGain'] as bool?) ?? true,
    asrHotwords: (json['asrHotwords'] as bool?) ?? true,
    platformVoiceProcessing:
        (json['platformVoiceProcessing'] as bool?) ?? false,
    modelIdleUnloadMinutes:
        ((json['modelIdleUnloadMinutes'] as num?)?.toInt() ?? 5).clamp(0, 240),
    sttBackendMode: (json['sttBackendMode'] as String?) ?? 'local',
    cloudSttApiKey: (json['cloudSttApiKey'] as String?) ?? '',
    cloudSttModel:
        (json['cloudSttModel'] as String?) ?? 'gpt-4o-mini-transcribe',
    cloudSttEndpoint: (json['cloudSttEndpoint'] as String?) ?? '',
    azureSpeechKey: (json['azureSpeechKey'] as String?) ?? '',
    azureSpeechRegion: (json['azureSpeechRegion'] as String?) ?? 'eastus',
    azureSpeechEndpoint: (json['azureSpeechEndpoint'] as String?) ?? '',
    defaultAudioMode: AudioSourceMode.values.firstWhere(
      (e) => e.name == json['defaultAudioMode'],
      orElse: () => AudioSourceMode.micAndSystem,
    ),
    defaultTemplateId: _formatId(json['defaultTemplateId'] as String?),
  );
}

class DictationEntry {
  const DictationEntry({
    required this.id,
    required this.rawText,
    required this.polishedText,
    this.skillId = '',
    this.language = 'auto',
    this.durationMs = 0,
    this.audioPath,
    this.noteId,
    this.sessionId,
    this.targetApp = '',
    this.isStarred = false,
    required this.createdAt,
  });

  final String id;
  final String rawText;
  final String polishedText;

  /// The text skill that polished it; empty when kept as spoken.
  final String skillId;
  final String language;
  final int durationMs;
  final String? audioPath;
  final String? noteId;
  final String? sessionId;
  final String targetApp;
  final bool isStarred;
  final DateTime createdAt;

  String get displayText =>
      polishedText.trim().isNotEmpty ? polishedText : rawText;
  int get durationSeconds => (durationMs / 1000).round();

  DictationEntry copyWith({
    String? rawText,
    String? polishedText,
    String? skillId,
    String? language,
    int? durationMs,
    String? audioPath,
    String? noteId,
    String? sessionId,
    String? targetApp,
    bool? isStarred,
  }) => DictationEntry(
    id: id,
    rawText: rawText ?? this.rawText,
    polishedText: polishedText ?? this.polishedText,
    skillId: skillId ?? this.skillId,
    language: language ?? this.language,
    durationMs: durationMs ?? this.durationMs,
    audioPath: audioPath ?? this.audioPath,
    noteId: noteId ?? this.noteId,
    sessionId: sessionId ?? this.sessionId,
    targetApp: targetApp ?? this.targetApp,
    isStarred: isStarred ?? this.isStarred,
    createdAt: createdAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'raw_text': rawText,
    'polished_text': polishedText,
    'style': skillId,
    'language': language,
    'duration_ms': durationMs,
    'audio_path': audioPath,
    'note_id': noteId,
    'session_id': sessionId,
    'is_starred': isStarred ? 1 : 0,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static DictationEntry fromMap(Map<String, Object?> map) => DictationEntry(
    id: map['id']! as String,
    rawText: (map['raw_text'] as String?) ?? '',
    polishedText: (map['polished_text'] as String?) ?? '',
    skillId: (map['style'] as String?) ?? '',
    language: (map['language'] as String?) ?? 'auto',
    durationMs: (map['duration_ms'] as int?) ?? 0,
    audioPath: map['audio_path'] as String?,
    noteId: map['note_id'] as String?,
    sessionId: map['session_id'] as String?,
    isStarred: ((map['is_starred'] as int?) ?? 0) == 1,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
  );
}

class CalendarSeries {
  const CalendarSeries({
    required this.id,
    required this.name,
    this.description = '',
    this.cadence = 'weekly',
    this.defaultTemplateId = '',
    String? defaultProjectId,
    String? projectId,
    List<String>? participantIds,
    List<String>? participants,
    List<String>? defaultAttendees,
    this.colorHex = '#D97706',
    required this.createdAt,
  }) : defaultProjectId = projectId ?? defaultProjectId,
       participantIds =
           defaultAttendees ?? participants ?? participantIds ?? const [];

  final String id;
  final String name;
  final String description;
  final String cadence;
  final String defaultTemplateId;
  final String? defaultProjectId;
  final List<String> participantIds;
  final String colorHex;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'description': description,
    'cadence': cadence,
    'default_template_id': defaultTemplateId,
    'default_project_id': defaultProjectId,
    'participants_json': jsonEncode(participantIds),
    'color_hex': colorHex,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static CalendarSeries fromMap(Map<String, Object?> map) => CalendarSeries(
    id: map['id']! as String,
    name: (map['name'] as String?) ?? '',
    description: (map['description'] as String?) ?? '',
    cadence: (map['cadence'] as String?) ?? 'weekly',
    defaultTemplateId: _formatId(map['default_template_id'] as String?),
    defaultProjectId: map['default_project_id'] as String?,
    participantIds: _safeDecodeStringList(map['participants_json'] as String?),
    colorHex: (map['color_hex'] as String?) ?? '#D97706',
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
  );
}

/// A calendar attendee as stored on an event: `Name <email>`, a name, or an
/// email.
class Attendee {
  const Attendee._();

  static final _angle = RegExp(r'^(.*?)\s*<([^<>\s]+@[^<>\s]+)>$');

  static String format(String name, String email) {
    final n = name.trim();
    final e = email.trim();
    if (e.isEmpty || n == e) return n.isEmpty ? e : n;
    return n.isEmpty ? e : '$n <$e>';
  }

  /// The person's name; from the email when there is none.
  static String name(String attendee) {
    final a = attendee.trim();
    final m = _angle.firstMatch(a);
    if (m != null) {
      final n = m.group(1)!.replaceAll('"', '').trim();
      return n.isNotEmpty ? n : nameFromEmail(m.group(2)!);
    }
    return a.contains('@') && !a.contains(' ') ? nameFromEmail(a) : a;
  }

  /// The email, or empty.
  static String email(String attendee) {
    final a = attendee.trim();
    final m = _angle.firstMatch(a);
    if (m != null) return m.group(2)!;
    return a.contains('@') && !a.contains(' ') ? a : '';
  }

  /// "jo.lee@acme.com" → "Jo Lee".
  static String nameFromEmail(String email) {
    final local = email.split('@').first;
    final name = local
        .split(RegExp(r'[._-]+'))
        .where((p) => p.isNotEmpty)
        .map((p) => p[0].toUpperCase() + p.substring(1))
        .join(' ');
    return name.isEmpty ? email : name;
  }
}

class CalendarEventRecord {
  const CalendarEventRecord({
    required this.id,
    required this.title,
    required this.startsAt,
    required this.endsAt,
    this.location = '',
    this.meetingUrl = '',
    this.notes = '',
    this.attendees = const [],
    this.seriesId,
    this.projectId,
    this.linkedSessionId,
    this.prepBrief = '',
    this.reminderMinutes = 5,
    this.source = 'local', // local | ics
    this.occurrenceStatus = 'scheduled', // scheduled | skipped | cancelled
    this.snoozedUntil,
    required this.createdAt,
  });

  final String id;
  final String title;
  final DateTime startsAt;
  final DateTime endsAt;
  final String location;
  final String meetingUrl;
  final String notes;
  final List<String> attendees;
  final String? seriesId;
  final String? projectId;
  final String? linkedSessionId;
  final String prepBrief;
  final int reminderMinutes;
  final String source;
  final String occurrenceStatus;
  final DateTime? snoozedUntil;
  final DateTime createdAt;

  int get durationMinutes =>
      endsAt.difference(startsAt).inMinutes.clamp(1, 1440);

  CalendarEventRecord copyWith({
    String? title,
    DateTime? startsAt,
    DateTime? endsAt,
    String? location,
    String? meetingUrl,
    String? notes,
    List<String>? attendees,
    String? seriesId,
    String? projectId,
    String? linkedSessionId,
    String? prepBrief,
    int? reminderMinutes,
    String? occurrenceStatus,
    DateTime? snoozedUntil,
    bool clearSnooze = false,
  }) => CalendarEventRecord(
    id: id,
    title: title ?? this.title,
    startsAt: startsAt ?? this.startsAt,
    endsAt: endsAt ?? this.endsAt,
    location: location ?? this.location,
    meetingUrl: meetingUrl ?? this.meetingUrl,
    notes: notes ?? this.notes,
    attendees: attendees ?? this.attendees,
    seriesId: seriesId ?? this.seriesId,
    projectId: projectId ?? this.projectId,
    linkedSessionId: linkedSessionId ?? this.linkedSessionId,
    prepBrief: prepBrief ?? this.prepBrief,
    reminderMinutes: reminderMinutes ?? this.reminderMinutes,
    source: source,
    occurrenceStatus: occurrenceStatus ?? this.occurrenceStatus,
    snoozedUntil: clearSnooze ? null : (snoozedUntil ?? this.snoozedUntil),
    createdAt: createdAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'starts_at': startsAt.millisecondsSinceEpoch,
    'ends_at': endsAt.millisecondsSinceEpoch,
    'location': location,
    'meeting_url': meetingUrl,
    'notes': notes,
    'attendees_json': jsonEncode(attendees),
    'series_id': seriesId,
    'project_id': projectId,
    'linked_session_id': linkedSessionId,
    'prep_brief': prepBrief,
    'reminder_minutes': reminderMinutes,
    'source': source,
    'occurrence_status': occurrenceStatus,
    'snoozed_until': snoozedUntil?.millisecondsSinceEpoch,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static CalendarEventRecord fromMap(Map<String, Object?> map) =>
      CalendarEventRecord(
        id: map['id']! as String,
        title: (map['title'] as String?) ?? '',
        startsAt: DateTime.fromMillisecondsSinceEpoch(
          (map['starts_at'] as int?) ?? 0,
        ),
        endsAt: DateTime.fromMillisecondsSinceEpoch(
          (map['ends_at'] as int?) ?? 0,
        ),
        location: (map['location'] as String?) ?? '',
        meetingUrl: (map['meeting_url'] as String?) ?? '',
        notes: (map['notes'] as String?) ?? '',
        attendees: _safeDecodeStringList(map['attendees_json'] as String?),
        seriesId: map['series_id'] as String?,
        projectId: map['project_id'] as String?,
        linkedSessionId: map['linked_session_id'] as String?,
        prepBrief: (map['prep_brief'] as String?) ?? '',
        reminderMinutes: (map['reminder_minutes'] as int?) ?? 5,
        source: (map['source'] as String?) ?? 'local',
        occurrenceStatus: (map['occurrence_status'] as String?) ?? 'scheduled',
        snoozedUntil: map['snoozed_until'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['snoozed_until']! as int),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class SkillDefinition {
  const SkillDefinition({
    required this.id,
    required this.name,
    required this.description,
    required this.promptTemplate,
    this.scope = SkillScope.meeting,
    this.isBuiltIn = false,
    required this.createdAt,
    this.subjectKinds = const [],
  });

  final String id;
  final String name;
  final String description;

  /// The instruction; `{language}` becomes the translation language.
  final String promptTemplate;
  final SkillScope scope;
  final bool isBuiltIn;
  final DateTime createdAt;

  /// A workspace skill made for a kind of subject (customer history for a
  /// customer, exam review for a course…); empty: any folder.
  final List<String> subjectKinds;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'description': description,
    'prompt_template': promptTemplate,
    'scope': scope.name,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static SkillDefinition fromMap(Map<String, Object?> map) => SkillDefinition(
    id: map['id']! as String,
    name: (map['name'] as String?) ?? '',
    description: (map['description'] as String?) ?? '',
    promptTemplate: (map['prompt_template'] as String?) ?? '',
    scope: SkillScope.values.asNameMap()[map['scope']] ?? SkillScope.meeting,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
  );
}

/// An output the user made: which, for what kind of subject, when.
class OutputUsage {
  const OutputUsage({
    required this.skillId,
    this.subjectKind = '',
    this.projectId,
    this.sessionId,
    required this.createdAt,
  });

  final String skillId;
  final String subjectKind;
  final String? projectId;
  final String? sessionId;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
    'skill_id': skillId,
    'subject_kind': subjectKind,
    'project_id': projectId,
    'session_id': sessionId,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static OutputUsage fromMap(Map<String, Object?> map) => OutputUsage(
    skillId: map['skill_id']! as String,
    subjectKind: (map['subject_kind'] as String?) ?? '',
    projectId: map['project_id'] as String?,
    sessionId: map['session_id'] as String?,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
  );
}

/// Runs after each meeting ends: a skill whose result is saved as a note,
/// and/or the meeting notes sent to destinations.
class AutomationRule {
  const AutomationRule({
    required this.id,
    required this.name,
    this.skillId,
    this.saveAsNote = true,
    this.destinationIds = const [],
    this.anonymize = false,
    this.enabled = true,
    this.runCount = 0,
    this.lastRunAt,
    this.lastStatus = '',
    required this.createdAt,
    this.conditionKind,
    this.conditionProjectId,
  });

  final String id;
  final String name;
  final String? skillId;
  final bool saveAsNote;
  final List<String> destinationIds;

  /// Runs only after meetings about this kind of subject ([SubjectKind]),
  /// or only after meetings in this folder; after every meeting otherwise.
  final String? conditionKind;
  final String? conditionProjectId;

  /// Whether the rule runs after a meeting in [folder] (null: no folder).
  bool appliesTo(Project? folder) {
    if (conditionProjectId != null && conditionProjectId != folder?.id) {
      return false;
    }
    if (conditionKind != null && conditionKind != folder?.kind) return false;
    return true;
  }

  /// Replace people and company names in what is sent.
  final bool anonymize;
  final bool enabled;
  final int runCount;
  final DateTime? lastRunAt;
  final String lastStatus;
  final DateTime createdAt;

  AutomationRule copyWith({
    String? name,
    String? skillId,
    bool clearSkill = false,
    bool? saveAsNote,
    List<String>? destinationIds,
    bool? anonymize,
    bool? enabled,
    int? runCount,
    DateTime? lastRunAt,
    String? lastStatus,
    String? conditionKind,
    String? conditionProjectId,
    bool clearCondition = false,
  }) => AutomationRule(
    conditionKind: clearCondition
        ? null
        : (conditionKind ?? this.conditionKind),
    conditionProjectId: clearCondition
        ? null
        : (conditionProjectId ?? this.conditionProjectId),
    id: id,
    name: name ?? this.name,
    skillId: clearSkill ? null : (skillId ?? this.skillId),
    saveAsNote: saveAsNote ?? this.saveAsNote,
    destinationIds: destinationIds ?? this.destinationIds,
    anonymize: anonymize ?? this.anonymize,
    enabled: enabled ?? this.enabled,
    runCount: runCount ?? this.runCount,
    lastRunAt: lastRunAt ?? this.lastRunAt,
    lastStatus: lastStatus ?? this.lastStatus,
    createdAt: createdAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'skill_id': skillId,
    'save_as_note': saveAsNote ? 1 : 0,
    'destination_ids_json': jsonEncode(destinationIds),
    'anonymize': anonymize ? 1 : 0,
    'enabled': enabled ? 1 : 0,
    'run_count': runCount,
    'last_run_at': lastRunAt?.millisecondsSinceEpoch,
    'last_status': lastStatus,
    'created_at': createdAt.millisecondsSinceEpoch,
    'condition_kind': conditionKind,
    'condition_project_id': conditionProjectId,
  };

  static AutomationRule fromMap(Map<String, Object?> map) => AutomationRule(
    conditionKind: map['condition_kind'] as String?,
    conditionProjectId: map['condition_project_id'] as String?,
    id: map['id']! as String,
    name: (map['name'] as String?) ?? '',
    skillId: map['skill_id'] as String?,
    saveAsNote: ((map['save_as_note'] as int?) ?? 1) == 1,
    destinationIds: [
      for (final id in (jsonDecode(
        (map['destination_ids_json'] as String?) ?? '[]',
      ) as List))
        '$id',
    ],
    anonymize: ((map['anonymize'] as int?) ?? 0) == 1,
    enabled: ((map['enabled'] as int?) ?? 1) == 1,
    runCount: (map['run_count'] as int?) ?? 0,
    lastRunAt: map['last_run_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(map['last_run_at']! as int),
    lastStatus: (map['last_status'] as String?) ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      (map['created_at'] as int?) ?? 0,
    ),
  );
}

class HardwareProfile {
  const HardwareProfile({
    required this.platform,
    required this.cpuCores,
    required this.estimatedRamGb,
    required this.tierLabel,
  });

  final String platform;
  final int cpuCores;
  final int estimatedRamGb;
  final String tierLabel;
}

class ModelRecommendation {
  const ModelRecommendation({
    required this.asrModelId,
    required this.vadModelId,
    required this.diarizerModelId,
    required this.rationale,
  });

  final String asrModelId;
  final String vadModelId;
  final String diarizerModelId;
  final String rationale;
}

class SearchHit {
  const SearchHit({
    required this.entityType,
    required this.entityId,
    required this.title,
    required this.snippet,
  });

  final String entityType;
  final String entityId;
  final String title;
  final String snippet;
}
