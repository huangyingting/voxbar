import 'dart:convert';

List<String> _safeWorkspaceStringList(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded.map((e) => e.toString()).toList();
    }
  } catch (_) {}
  return const [];
}

Map<String, dynamic> _safeWorkspaceMap(String? raw) {
  if (raw == null || raw.isEmpty) return const {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return const {};
}

/// Supported TalkBar 0.3.7 UI locales (matching all 15 shipped locale packs).
class SupportedLocaleInfo {
  const SupportedLocaleInfo({
    required this.code,
    required this.label,
    required this.nativeName,
  });

  final String code;
  final String label;
  final String nativeName;

  /// Resolves a BCP-47/platform locale tag (e.g. `zh_Hans_CN`, `pt_BR`, `en-US`)
  /// to the closest supported UI locale, defaulting to English.
  static SupportedLocaleInfo fromCode(String rawCode) {
    final normalized = rawCode.trim().replaceAll('_', '-').toLowerCase();
    if (normalized.isEmpty) return all.first;
    for (final info in all) {
      if (info.code.toLowerCase() == normalized) return info;
    }
    if (normalized.startsWith('zh')) {
      if (normalized.contains('hant') ||
          normalized.contains('-tw') ||
          normalized.contains('-hk') ||
          normalized.contains('-mo')) {
        return all.firstWhere((e) => e.code == 'zh-TW');
      }
      return all.firstWhere((e) => e.code == 'zh-CN');
    }
    if (normalized.startsWith('pt')) {
      if (normalized.contains('-pt')) {
        return all.firstWhere((e) => e.code == 'pt-PT');
      }
      return all.firstWhere((e) => e.code == 'pt-BR');
    }
    final primary = normalized.split('-').first;
    for (final info in all) {
      if (info.code.toLowerCase() == primary) return info;
    }
    return all.first;
  }

  static const List<SupportedLocaleInfo> all = [
    SupportedLocaleInfo(code: 'en', label: 'English', nativeName: 'English'),
    SupportedLocaleInfo(code: 'zh-CN', label: 'Chinese (Simplified)', nativeName: '简体中文'),
    SupportedLocaleInfo(code: 'zh-TW', label: 'Chinese (Traditional)', nativeName: '繁體中文'),
    SupportedLocaleInfo(code: 'ja', label: 'Japanese', nativeName: '日本語'),
    SupportedLocaleInfo(code: 'ko', label: 'Korean', nativeName: '한국어'),
    SupportedLocaleInfo(code: 'es', label: 'Spanish', nativeName: 'Español'),
    SupportedLocaleInfo(code: 'fr', label: 'French', nativeName: 'Français'),
    SupportedLocaleInfo(code: 'de', label: 'German', nativeName: 'Deutsch'),
    SupportedLocaleInfo(code: 'it', label: 'Italian', nativeName: 'Italiano'),
    SupportedLocaleInfo(code: 'pt-BR', label: 'Portuguese (Brazil)', nativeName: 'Português (Brasil)'),
    SupportedLocaleInfo(code: 'pt-PT', label: 'Portuguese (Portugal)', nativeName: 'Português'),
    SupportedLocaleInfo(code: 'pl', label: 'Polish', nativeName: 'Polski'),
    SupportedLocaleInfo(code: 'ru', label: 'Russian', nativeName: 'Русский'),
    SupportedLocaleInfo(code: 'uk', label: 'Ukrainian', nativeName: 'Українська'),
    SupportedLocaleInfo(code: 'tr', label: 'Turkish', nativeName: 'Türkçe'),
  ];
}

enum MemoryLifecycleStatus {
  active,
  confirmed,
  outdated,
  superseded,
  archived,
}

enum MemoryScope {
  session,
  project,
  workspace,
  global,
}

enum ExportDestinationKind {
  localFolder,
  webhook,
  obsidianVault,
  notionWebhook,
}

enum NotificationChannelKind {
  desktop,
  webhook,
  telegramBot,
}

class WorkspaceRecord {
  const WorkspaceRecord({
    required this.id,
    required this.name,
    this.profile = 'general', // general | engineering | sales | consulting | personal
    this.icon = 'workspace',
    this.defaultTemplateId = 'meeting',
    this.defaultLanguage = 'auto',
    this.isDefault = false,
    this.isTrashed = false,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String profile;
  final String icon;
  final String defaultTemplateId;
  final String defaultLanguage;
  final bool isDefault;
  final bool isTrashed;
  final DateTime createdAt;

  WorkspaceRecord copyWith({
    String? name,
    String? profile,
    String? icon,
    String? defaultTemplateId,
    String? defaultLanguage,
    bool? isDefault,
    bool? isTrashed,
  }) =>
      WorkspaceRecord(
        id: id,
        name: name ?? this.name,
        profile: profile ?? this.profile,
        icon: icon ?? this.icon,
        defaultTemplateId: defaultTemplateId ?? this.defaultTemplateId,
        defaultLanguage: defaultLanguage ?? this.defaultLanguage,
        isDefault: isDefault ?? this.isDefault,
        isTrashed: isTrashed ?? this.isTrashed,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'profile': profile,
        'icon': icon,
        'default_template_id': defaultTemplateId,
        'default_language': defaultLanguage,
        'is_default': isDefault ? 1 : 0,
        'is_trashed': isTrashed ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static WorkspaceRecord fromMap(Map<String, Object?> map) => WorkspaceRecord(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? 'Workspace',
        profile: (map['profile'] as String?) ?? 'general',
        icon: (map['icon'] as String?) ?? 'workspace',
        defaultTemplateId: (map['default_template_id'] as String?) ?? 'meeting',
        defaultLanguage: (map['default_language'] as String?) ?? 'auto',
        isDefault: ((map['is_default'] as int?) ?? 0) == 1,
        isTrashed: ((map['is_trashed'] as int?) ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class TopicRecord {
  const TopicRecord({
    required this.id,
    required this.name,
    this.workspaceId = 'ws_default',
    this.description = '',
    this.colorHex = '#D97706',
    this.sessionIds = const [],
    this.noteIds = const [],
    required this.createdAt,
  });

  final String id;
  final String name;
  final String workspaceId;
  final String description;
  final String colorHex;
  final List<String> sessionIds;
  final List<String> noteIds;
  final DateTime createdAt;

  int get usageCount => sessionIds.length + noteIds.length;

  TopicRecord copyWith({
    String? name,
    String? workspaceId,
    String? description,
    String? colorHex,
    List<String>? sessionIds,
    List<String>? noteIds,
  }) =>
      TopicRecord(
        id: id,
        name: name ?? this.name,
        workspaceId: workspaceId ?? this.workspaceId,
        description: description ?? this.description,
        colorHex: colorHex ?? this.colorHex,
        sessionIds: sessionIds ?? this.sessionIds,
        noteIds: noteIds ?? this.noteIds,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'workspace_id': workspaceId,
        'description': description,
        'color_hex': colorHex,
        'session_ids_json': jsonEncode(sessionIds),
        'note_ids_json': jsonEncode(noteIds),
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static TopicRecord fromMap(Map<String, Object?> map) => TopicRecord(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? '',
        workspaceId: (map['workspace_id'] as String?) ?? 'ws_default',
        description: (map['description'] as String?) ?? '',
        colorHex: (map['color_hex'] as String?) ?? '#D97706',
        sessionIds: _safeWorkspaceStringList(map['session_ids_json'] as String?),
        noteIds: _safeWorkspaceStringList(map['note_ids_json'] as String?),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class IdentityProfile {
  const IdentityProfile({
    required this.id,
    required this.name,
    this.role = '',
    this.email = '',
    this.organization = '',
    this.bio = '',
    this.isDefault = false,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String role;
  final String email;
  final String organization;
  final String bio;
  final bool isDefault;
  final DateTime createdAt;

  IdentityProfile copyWith({
    String? name,
    String? role,
    String? email,
    String? organization,
    String? bio,
    bool? isDefault,
  }) =>
      IdentityProfile(
        id: id,
        name: name ?? this.name,
        role: role ?? this.role,
        email: email ?? this.email,
        organization: organization ?? this.organization,
        bio: bio ?? this.bio,
        isDefault: isDefault ?? this.isDefault,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'role': role,
        'email': email,
        'organization': organization,
        'bio': bio,
        'is_default': isDefault ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static IdentityProfile fromMap(Map<String, Object?> map) => IdentityProfile(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? 'Me',
        role: (map['role'] as String?) ?? '',
        email: (map['email'] as String?) ?? '',
        organization: (map['organization'] as String?) ?? '',
        bio: (map['bio'] as String?) ?? '',
        isDefault: ((map['is_default'] as int?) ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class CustomTemplate {
  const CustomTemplate({
    required this.id,
    required this.kind, // session | note
    required this.name,
    this.description = '',
    this.sections = const [],
    this.bodyTemplate = '',
    this.promptHint = '',
    this.isPinned = false,
    required this.createdAt,
  });

  final String id;
  final String kind;
  final String name;
  final String description;
  final List<String> sections;
  final String bodyTemplate;
  final String promptHint;
  final bool isPinned;
  final DateTime createdAt;

  CustomTemplate copyWith({
    String? name,
    String? description,
    List<String>? sections,
    String? bodyTemplate,
    String? promptHint,
    bool? isPinned,
  }) =>
      CustomTemplate(
        id: id,
        kind: kind,
        name: name ?? this.name,
        description: description ?? this.description,
        sections: sections ?? this.sections,
        bodyTemplate: bodyTemplate ?? this.bodyTemplate,
        promptHint: promptHint ?? this.promptHint,
        isPinned: isPinned ?? this.isPinned,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'kind': kind,
        'name': name,
        'description': description,
        'sections_json': jsonEncode(sections),
        'body_template': bodyTemplate,
        'prompt_hint': promptHint,
        'is_pinned': isPinned ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  Map<String, dynamic> toExportJson() => {
        'id': id,
        'kind': kind,
        'name': name,
        'description': description,
        'sections': sections,
        'bodyTemplate': bodyTemplate,
        'promptHint': promptHint,
        'isPinned': isPinned,
      };

  static CustomTemplate fromMap(Map<String, Object?> map) => CustomTemplate(
        id: map['id']! as String,
        kind: (map['kind'] as String?) ?? 'session',
        name: (map['name'] as String?) ?? 'Custom Template',
        description: (map['description'] as String?) ?? '',
        sections: _safeWorkspaceStringList(map['sections_json'] as String?),
        bodyTemplate: (map['body_template'] as String?) ?? '',
        promptHint: (map['prompt_hint'] as String?) ?? '',
        isPinned: ((map['is_pinned'] as int?) ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class NoteAiCommand {
  const NoteAiCommand({
    required this.id,
    required this.name,
    required this.instruction,
    this.isPinned = false,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String instruction;
  final bool isPinned;
  final DateTime createdAt;

  NoteAiCommand copyWith({
    String? name,
    String? instruction,
    bool? isPinned,
  }) =>
      NoteAiCommand(
        id: id,
        name: name ?? this.name,
        instruction: instruction ?? this.instruction,
        isPinned: isPinned ?? this.isPinned,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'instruction': instruction,
        'is_pinned': isPinned ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static NoteAiCommand fromMap(Map<String, Object?> map) => NoteAiCommand(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? '',
        instruction: (map['instruction'] as String?) ?? '',
        isPinned: ((map['is_pinned'] as int?) ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class MemoryCategoryRecord {
  const MemoryCategoryRecord({
    required this.id,
    required this.name,
    this.colorHex = '#6366F1',
    this.description = '',
    required this.createdAt,
  });

  final String id;
  final String name;
  final String colorHex;
  final String description;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'color_hex': colorHex,
        'description': description,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static MemoryCategoryRecord fromMap(Map<String, Object?> map) =>
      MemoryCategoryRecord(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? '',
        colorHex: (map['color_hex'] as String?) ?? '#6366F1',
        description: (map['description'] as String?) ?? '',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class KnowledgeRelation {
  const KnowledgeRelation({
    required this.id,
    required this.sourceType, // memory | person | organization | session | note | topic
    required this.sourceId,
    required this.sourceLabel,
    required this.relationType, // mentions | works_at | decides | blocks | relates_to | supersedes | owned_by
    required this.targetType,
    required this.targetId,
    required this.targetLabel,
    this.note = '',
    required this.createdAt,
  });

  final String id;
  final String sourceType;
  final String sourceId;
  final String sourceLabel;
  final String relationType;
  final String targetType;
  final String targetId;
  final String targetLabel;
  final String note;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'source_type': sourceType,
        'source_id': sourceId,
        'source_label': sourceLabel,
        'relation_type': relationType,
        'target_type': targetType,
        'target_id': targetId,
        'target_label': targetLabel,
        'note': note,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static KnowledgeRelation fromMap(Map<String, Object?> map) =>
      KnowledgeRelation(
        id: map['id']! as String,
        sourceType: (map['source_type'] as String?) ?? 'memory',
        sourceId: (map['source_id'] as String?) ?? '',
        sourceLabel: (map['source_label'] as String?) ?? '',
        relationType: (map['relation_type'] as String?) ?? 'relates_to',
        targetType: (map['target_type'] as String?) ?? 'memory',
        targetId: (map['target_id'] as String?) ?? '',
        targetLabel: (map['target_label'] as String?) ?? '',
        note: (map['note'] as String?) ?? '',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class TranscriptRevision {
  const TranscriptRevision({
    required this.id,
    required this.sessionId,
    required this.label,
    required this.turnsJson,
    required this.turnCount,
    required this.createdAt,
  });

  final String id;
  final String sessionId;
  final String label;
  final String turnsJson;
  final int turnCount;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'session_id': sessionId,
        'label': label,
        'turns_json': turnsJson,
        'turn_count': turnCount,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static TranscriptRevision fromMap(Map<String, Object?> map) =>
      TranscriptRevision(
        id: map['id']! as String,
        sessionId: (map['session_id'] as String?) ?? '',
        label: (map['label'] as String?) ?? 'Snapshot',
        turnsJson: (map['turns_json'] as String?) ?? '[]',
        turnCount: (map['turn_count'] as int?) ?? 0,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class SavedBrief {
  const SavedBrief({
    required this.id,
    required this.presetId,
    required this.title,
    required this.scope,
    required this.content,
    this.workspaceId = 'ws_default',
    this.projectId,
    required this.createdAt,
  });

  final String id;
  final String presetId;
  final String title;
  final String scope;
  final String content;
  final String workspaceId;
  final String? projectId;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'preset_id': presetId,
        'title': title,
        'scope': scope,
        'content': content,
        'workspace_id': workspaceId,
        'project_id': projectId,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static SavedBrief fromMap(Map<String, Object?> map) => SavedBrief(
        id: map['id']! as String,
        presetId: (map['preset_id'] as String?) ?? 'daily-brief',
        title: (map['title'] as String?) ?? 'Brief',
        scope: (map['scope'] as String?) ?? 'daily',
        content: (map['content'] as String?) ?? '',
        workspaceId: (map['workspace_id'] as String?) ?? 'ws_default',
        projectId: map['project_id'] as String?,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class CustomBriefPreset {
  const CustomBriefPreset({
    required this.id,
    required this.name,
    required this.description,
    required this.scope,
    required this.promptTemplate,
    this.sections = const [],
    required this.createdAt,
  });

  final String id;
  final String name;
  final String description;
  final String scope;
  final String promptTemplate;
  final List<String> sections;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'description': description,
        'scope': scope,
        'prompt_template': promptTemplate,
        'sections_json': jsonEncode(sections),
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static CustomBriefPreset fromMap(Map<String, Object?> map) =>
      CustomBriefPreset(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? '',
        description: (map['description'] as String?) ?? '',
        scope: (map['scope'] as String?) ?? 'daily',
        promptTemplate: (map['prompt_template'] as String?) ?? '',
        sections: _safeWorkspaceStringList(map['sections_json'] as String?),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class LiveLayoutPreset {
  const LiveLayoutPreset({
    required this.id,
    required this.name,
    this.showTranscript = true,
    this.showTimeline = true,
    this.showNotes = true,
    this.showKnowledgeCues = true,
    this.compactHeader = false,
    this.isBuiltIn = false,
  });

  final String id;
  final String name;
  final bool showTranscript;
  final bool showTimeline;
  final bool showNotes;
  final bool showKnowledgeCues;
  final bool compactHeader;
  final bool isBuiltIn;

  static const List<LiveLayoutPreset> builtIns = [
    LiveLayoutPreset(
      id: 'layout-balanced',
      name: 'Balanced Workspace',
      showTranscript: true,
      showTimeline: true,
      showNotes: true,
      showKnowledgeCues: true,
      isBuiltIn: true,
    ),
    LiveLayoutPreset(
      id: 'layout-transcript-focus',
      name: 'Transcript Focus',
      showTranscript: true,
      showTimeline: false,
      showNotes: false,
      showKnowledgeCues: true,
      compactHeader: true,
      isBuiltIn: true,
    ),
    LiveLayoutPreset(
      id: 'layout-notes-split',
      name: 'Live Notes + Cues',
      showTranscript: true,
      showTimeline: false,
      showNotes: true,
      showKnowledgeCues: true,
      isBuiltIn: true,
    ),
    LiveLayoutPreset(
      id: 'layout-minimal-hud',
      name: 'Minimal HUD',
      showTranscript: true,
      showTimeline: false,
      showNotes: false,
      showKnowledgeCues: false,
      compactHeader: true,
      isBuiltIn: true,
    ),
  ];

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'show_transcript': showTranscript ? 1 : 0,
        'show_timeline': showTimeline ? 1 : 0,
        'show_notes': showNotes ? 1 : 0,
        'show_knowledge_cues': showKnowledgeCues ? 1 : 0,
        'compact_header': compactHeader ? 1 : 0,
        'is_built_in': isBuiltIn ? 1 : 0,
      };

  static LiveLayoutPreset fromMap(Map<String, Object?> map) => LiveLayoutPreset(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? 'Layout',
        showTranscript: ((map['show_transcript'] as int?) ?? 1) == 1,
        showTimeline: ((map['show_timeline'] as int?) ?? 1) == 1,
        showNotes: ((map['show_notes'] as int?) ?? 1) == 1,
        showKnowledgeCues: ((map['show_knowledge_cues'] as int?) ?? 1) == 1,
        compactHeader: ((map['compact_header'] as int?) ?? 0) == 1,
        isBuiltIn: ((map['is_built_in'] as int?) ?? 0) == 1,
      );
}

class ExportDestination {
  const ExportDestination({
    required this.id,
    required this.name,
    required this.kind,
    required this.targetPathOrUrl,
    this.authHeader = '',
    this.enabled = true,
    required this.createdAt,
  });

  final String id;
  final String name;
  final ExportDestinationKind kind;
  final String targetPathOrUrl;
  final String authHeader;
  final bool enabled;
  final DateTime createdAt;

  ExportDestination copyWith({
    String? name,
    ExportDestinationKind? kind,
    String? targetPathOrUrl,
    String? authHeader,
    bool? enabled,
  }) =>
      ExportDestination(
        id: id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        targetPathOrUrl: targetPathOrUrl ?? this.targetPathOrUrl,
        authHeader: authHeader ?? this.authHeader,
        enabled: enabled ?? this.enabled,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'target_path_or_url': targetPathOrUrl,
        'auth_header': authHeader,
        'enabled': enabled ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static ExportDestination fromMap(Map<String, Object?> map) =>
      ExportDestination(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? '',
        kind: ExportDestinationKind.values.firstWhere(
          (e) => e.name == map['kind'],
          orElse: () => ExportDestinationKind.localFolder,
        ),
        targetPathOrUrl: (map['target_path_or_url'] as String?) ?? '',
        authHeader: (map['auth_header'] as String?) ?? '',
        enabled: ((map['enabled'] as int?) ?? 1) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class ExportRule {
  const ExportRule({
    required this.id,
    required this.name,
    required this.destinationId,
    this.format = 'markdown', // markdown | json | html | srt | vtt | txt
    this.anonymize = false,
    this.autoOnSessionEnd = true,
    this.enabled = true,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String destinationId;
  final String format;
  final bool anonymize;
  final bool autoOnSessionEnd;
  final bool enabled;
  final DateTime createdAt;

  ExportRule copyWith({
    String? name,
    String? destinationId,
    String? format,
    bool? anonymize,
    bool? autoOnSessionEnd,
    bool? enabled,
  }) =>
      ExportRule(
        id: id,
        name: name ?? this.name,
        destinationId: destinationId ?? this.destinationId,
        format: format ?? this.format,
        anonymize: anonymize ?? this.anonymize,
        autoOnSessionEnd: autoOnSessionEnd ?? this.autoOnSessionEnd,
        enabled: enabled ?? this.enabled,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'destination_id': destinationId,
        'format': format,
        'anonymize': anonymize ? 1 : 0,
        'auto_on_session_end': autoOnSessionEnd ? 1 : 0,
        'enabled': enabled ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static ExportRule fromMap(Map<String, Object?> map) => ExportRule(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? '',
        destinationId: (map['destination_id'] as String?) ?? '',
        format: (map['format'] as String?) ?? 'markdown',
        anonymize: ((map['anonymize'] as int?) ?? 0) == 1,
        autoOnSessionEnd: ((map['auto_on_session_end'] as int?) ?? 1) == 1,
        enabled: ((map['enabled'] as int?) ?? 1) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class ExportHistoryEntry {
  const ExportHistoryEntry({
    required this.id,
    required this.sessionId,
    required this.sessionTitle,
    required this.destinationId,
    required this.destinationName,
    required this.format,
    required this.status, // succeeded | failed | blocked
    this.outputLocation = '',
    this.detail = '',
    required this.createdAt,
  });

  final String id;
  final String sessionId;
  final String sessionTitle;
  final String destinationId;
  final String destinationName;
  final String format;
  final String status;
  final String outputLocation;
  final String detail;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'session_id': sessionId,
        'session_title': sessionTitle,
        'destination_id': destinationId,
        'destination_name': destinationName,
        'format': format,
        'status': status,
        'output_location': outputLocation,
        'detail': detail,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static ExportHistoryEntry fromMap(Map<String, Object?> map) =>
      ExportHistoryEntry(
        id: map['id']! as String,
        sessionId: (map['session_id'] as String?) ?? '',
        sessionTitle: (map['session_title'] as String?) ?? '',
        destinationId: (map['destination_id'] as String?) ?? '',
        destinationName: (map['destination_name'] as String?) ?? '',
        format: (map['format'] as String?) ?? 'markdown',
        status: (map['status'] as String?) ?? 'succeeded',
        outputLocation: (map['output_location'] as String?) ?? '',
        detail: (map['detail'] as String?) ?? '',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class ShareBranding {
  const ShareBranding({
    this.brandName = 'VoxBar',
    this.handle = '',
    this.accentHex = '#D97706',
    this.footerNote = 'Generated locally with VoxBar',
    this.hideParticipantNames = false,
  });

  final String brandName;
  final String handle;
  final String accentHex;
  final String footerNote;
  final bool hideParticipantNames;

  ShareBranding copyWith({
    String? brandName,
    String? handle,
    String? accentHex,
    String? footerNote,
    bool? hideParticipantNames,
  }) =>
      ShareBranding(
        brandName: brandName ?? this.brandName,
        handle: handle ?? this.handle,
        accentHex: accentHex ?? this.accentHex,
        footerNote: footerNote ?? this.footerNote,
        hideParticipantNames: hideParticipantNames ?? this.hideParticipantNames,
      );

  Map<String, dynamic> toJson() => {
        'brandName': brandName,
        'handle': handle,
        'accentHex': accentHex,
        'footerNote': footerNote,
        'hideParticipantNames': hideParticipantNames,
      };

  static ShareBranding fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ShareBranding();
    return ShareBranding(
      brandName: (json['brandName'] as String?) ?? 'VoxBar',
      handle: (json['handle'] as String?) ?? '',
      accentHex: (json['accentHex'] as String?) ?? '#D97706',
      footerNote:
          (json['footerNote'] as String?) ?? 'Generated locally with VoxBar',
      hideParticipantNames: (json['hideParticipantNames'] as bool?) ?? false,
    );
  }
}

class ShareLinkRecord {
  const ShareLinkRecord({
    required this.id,
    required this.entityType, // session | note | brief
    required this.entityId,
    required this.title,
    required this.format, // html | markdown
    required this.anonymized,
    required this.filePath,
    this.revoked = false,
    required this.createdAt,
  });

  final String id;
  final String entityType;
  final String entityId;
  final String title;
  final String format;
  final bool anonymized;
  final String filePath;
  final bool revoked;
  final DateTime createdAt;

  ShareLinkRecord copyWith({bool? revoked}) => ShareLinkRecord(
        id: id,
        entityType: entityType,
        entityId: entityId,
        title: title,
        format: format,
        anonymized: anonymized,
        filePath: filePath,
        revoked: revoked ?? this.revoked,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'entity_type': entityType,
        'entity_id': entityId,
        'title': title,
        'format': format,
        'anonymized': anonymized ? 1 : 0,
        'file_path': filePath,
        'revoked': revoked ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static ShareLinkRecord fromMap(Map<String, Object?> map) => ShareLinkRecord(
        id: map['id']! as String,
        entityType: (map['entity_type'] as String?) ?? 'session',
        entityId: (map['entity_id'] as String?) ?? '',
        title: (map['title'] as String?) ?? '',
        format: (map['format'] as String?) ?? 'html',
        anonymized: ((map['anonymized'] as int?) ?? 0) == 1,
        filePath: (map['file_path'] as String?) ?? '',
        revoked: ((map['revoked'] as int?) ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class NotificationChannel {
  const NotificationChannel({
    required this.id,
    required this.name,
    required this.kind,
    this.endpointOrChatId = '',
    this.secretToken = '',
    this.enabled = true,
    this.notifyOnSessionSummary = true,
    this.notifyOnBrief = true,
    this.notifyOnCalendarReminder = true,
    this.lastStatus = '',
    required this.createdAt,
  });

  final String id;
  final String name;
  final NotificationChannelKind kind;
  final String endpointOrChatId;
  final String secretToken;
  final bool enabled;
  final bool notifyOnSessionSummary;
  final bool notifyOnBrief;
  final bool notifyOnCalendarReminder;
  final String lastStatus;
  final DateTime createdAt;

  NotificationChannel copyWith({
    String? name,
    NotificationChannelKind? kind,
    String? endpointOrChatId,
    String? secretToken,
    bool? enabled,
    bool? notifyOnSessionSummary,
    bool? notifyOnBrief,
    bool? notifyOnCalendarReminder,
    String? lastStatus,
  }) =>
      NotificationChannel(
        id: id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        endpointOrChatId: endpointOrChatId ?? this.endpointOrChatId,
        secretToken: secretToken ?? this.secretToken,
        enabled: enabled ?? this.enabled,
        notifyOnSessionSummary:
            notifyOnSessionSummary ?? this.notifyOnSessionSummary,
        notifyOnBrief: notifyOnBrief ?? this.notifyOnBrief,
        notifyOnCalendarReminder:
            notifyOnCalendarReminder ?? this.notifyOnCalendarReminder,
        lastStatus: lastStatus ?? this.lastStatus,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'endpoint_or_chat_id': endpointOrChatId,
        'secret_token': secretToken,
        'enabled': enabled ? 1 : 0,
        'notify_on_summary': notifyOnSessionSummary ? 1 : 0,
        'notify_on_brief': notifyOnBrief ? 1 : 0,
        'notify_on_reminder': notifyOnCalendarReminder ? 1 : 0,
        'last_status': lastStatus,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static NotificationChannel fromMap(Map<String, Object?> map) =>
      NotificationChannel(
        id: map['id']! as String,
        name: (map['name'] as String?) ?? '',
        kind: NotificationChannelKind.values.firstWhere(
          (e) => e.name == map['kind'],
          orElse: () => NotificationChannelKind.desktop,
        ),
        endpointOrChatId: (map['endpoint_or_chat_id'] as String?) ?? '',
        secretToken: (map['secret_token'] as String?) ?? '',
        enabled: ((map['enabled'] as int?) ?? 1) == 1,
        notifyOnSessionSummary: ((map['notify_on_summary'] as int?) ?? 1) == 1,
        notifyOnBrief: ((map['notify_on_brief'] as int?) ?? 1) == 1,
        notifyOnCalendarReminder:
            ((map['notify_on_reminder'] as int?) ?? 1) == 1,
        lastStatus: (map['last_status'] as String?) ?? '',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

class HardwareBenchmarkResult {
  const HardwareBenchmarkResult({
    required this.platform,
    required this.cpuCores,
    required this.totalRamGb,
    required this.gpuAccelerator,
    required this.cpuScoreOpsPerSec,
    required this.recommendedComputeMode,
    required this.recommendedLlmId,
    required this.recommendedAsrId,
    required this.recommendedEmbeddingId,
    required this.recommendedVadId,
    required this.recommendedDiarizerId,
    required this.tierLabel,
    required this.summary,
    required this.measuredAt,
  });

  final String platform;
  final int cpuCores;
  final int totalRamGb;
  final String gpuAccelerator;
  final int cpuScoreOpsPerSec;
  final String recommendedComputeMode;
  final String recommendedLlmId;
  final String recommendedAsrId;
  final String recommendedEmbeddingId;
  final String recommendedVadId;
  final String recommendedDiarizerId;
  final String tierLabel;
  final String summary;
  final DateTime measuredAt;
}

class McpToolDescriptor {
  const McpToolDescriptor({
    required this.name,
    required this.talkbarAlias,
    required this.description,
    required this.inputSchema,
  });

  final String name;
  final String talkbarAlias;
  final String description;
  final Map<String, dynamic> inputSchema;
}

/// Cached summary variant per (session, template, length, language),
/// matching TalkBar's `session_summary_variants` table.
class SessionSummaryVariant {
  const SessionSummaryVariant({
    required this.id,
    required this.sessionId,
    required this.templateId,
    this.summaryLength = 'balanced',
    this.summaryLanguage = 'auto',
    required this.summaryJson,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String sessionId;
  final String templateId;
  final String summaryLength; // concise | balanced | detailed
  final String summaryLanguage; // auto | en | zh-CN | ja | es | fr | de | ...
  final Map<String, dynamic> summaryJson;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get variantKey => '$templateId|$summaryLength|$summaryLanguage';

  SessionSummaryVariant copyWith({
    Map<String, dynamic>? summaryJson,
    DateTime? updatedAt,
  }) =>
      SessionSummaryVariant(
        id: id,
        sessionId: sessionId,
        templateId: templateId,
        summaryLength: summaryLength,
        summaryLanguage: summaryLanguage,
        summaryJson: summaryJson ?? this.summaryJson,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'session_id': sessionId,
        'template_id': templateId,
        'summary_length': summaryLength,
        'summary_language': summaryLanguage,
        'summary_json': jsonEncode(summaryJson),
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  static SessionSummaryVariant fromMap(Map<String, Object?> map) =>
      SessionSummaryVariant(
        id: map['id']! as String,
        sessionId: (map['session_id'] as String?) ?? '',
        templateId: (map['template_id'] as String?) ?? 'meeting',
        summaryLength: (map['summary_length'] as String?) ?? 'balanced',
        summaryLanguage: (map['summary_language'] as String?) ?? 'auto',
        summaryJson: _safeWorkspaceMap(map['summary_json'] as String?),
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (map['updated_at'] as int?) ?? 0,
        ),
      );
}

/// Extracted keyword/facet for a session (dismissible or promotable to a Topic),
/// matching TalkBar's `session_keywords` table.
class SessionKeyword {
  const SessionKeyword({
    required this.id,
    required this.sessionId,
    required this.keyword,
    this.score = 1.0,
    this.dismissed = false,
    this.topicId,
    required this.createdAt,
  });

  final String id;
  final String sessionId;
  final String keyword;
  final double score;
  final bool dismissed;
  final String? topicId;
  final DateTime createdAt;

  SessionKeyword copyWith({
    double? score,
    bool? dismissed,
    String? topicId,
  }) =>
      SessionKeyword(
        id: id,
        sessionId: sessionId,
        keyword: keyword,
        score: score ?? this.score,
        dismissed: dismissed ?? this.dismissed,
        topicId: topicId ?? this.topicId,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'session_id': sessionId,
        'keyword': keyword,
        'score': score,
        'dismissed': dismissed ? 1 : 0,
        'topic_id': topicId,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static SessionKeyword fromMap(Map<String, Object?> map) => SessionKeyword(
        id: map['id']! as String,
        sessionId: (map['session_id'] as String?) ?? '',
        keyword: (map['keyword'] as String?) ?? '',
        score: ((map['score'] as num?) ?? 1.0).toDouble(),
        dismissed: ((map['dismissed'] as int?) ?? 0) == 1,
        topicId: map['topic_id'] as String?,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? 0,
        ),
      );
}

