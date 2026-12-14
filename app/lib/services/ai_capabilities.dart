import 'dart:convert';

import '../data/ai_prompts.g.dart';

/// VoxBar's structured AI jobs: meeting notes, outputs (follow-up email,
/// minutes, flashcards…), a subject's state and a pre-meeting brief.
///
/// With VoxBar Cloud the server runs them (`POST /v1/ai/run`); with the
/// user's own key or a local model the app builds the very same prompts
/// from the same file (`server/internal/capabilities/prompts.json`, copied
/// by `tool/sync_ai_prompts.py`) and reads the reply the same way. The shapes
/// here mirror `server/internal/capabilities`.
class AiCapabilities {
  AiCapabilities._();

  static final Map<String, dynamic> _prompts =
      jsonDecode(aiPromptsJson) as Map<String, dynamic>;

  static Map<String, dynamic> get _notes =>
      _prompts['notes'] as Map<String, dynamic>;
  static Map<String, dynamic> get _output =>
      _prompts['output'] as Map<String, dynamic>;

  static const capNotes = 'notes';
  static const capOutput = 'output';
  static const capSubjectState = 'subject_state';
  static const capPrepBrief = 'prep_brief';

  /// The built-in outputs, in catalog order.
  static final List<OutputSpec> outputs = [
    for (final o in (_prompts['outputs'] as List))
      OutputSpec.fromJson(o as Map<String, dynamic>),
  ];

  static OutputSpec? output(String id) =>
      outputs.where((o) => o.id == id).firstOrNull;

  static String languageDirective(String lang) {
    final language = _prompts['language'] as Map<String, dynamic>;
    final l = lang.trim();
    if (l.isEmpty || l.toLowerCase() == 'auto') return '${language['auto']}';
    if (language.containsKey(l)) return '${language[l]}';
    return _fill('${language['other']}', {'language': l});
  }

  static String _fill(String template, Map<String, String> values) {
    var out = template;
    values.forEach((k, v) => out = out.replaceAll('{$k}', v));
    return out;
  }

  /// [mm:ss], or [h:mm:ss] from an hour.
  static String clock(num seconds) {
    var s = seconds.toInt();
    if (s < 0) s = 0;
    String two(int n) => n.toString().padLeft(2, '0');
    if (s >= 3600) return '[${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}]';
    return '[${two(s ~/ 60)}:${two(s % 60)}]';
  }

  static int _bytes(String s) => utf8.encode(s).length;

  // ---- notes ----

  /// The transcript as "[mm:ss] Speaker: text" lines.
  static List<String> transcriptLines(List<TranscriptLine> transcript) => [
    for (final l in transcript)
      if (l.text.trim().isNotEmpty)
        '${clock(l.seconds)} ${l.speaker.trim()}: ${l.text.trim()}',
  ];

  /// Up to this many characters of transcript go to the model whole; a longer
  /// one is condensed part by part first.
  static const notesSinglePassChars = 90000;
  static const notesPartChars = 45000;

  /// The transcript as evidence for the notes, when it fits in one pass
  /// (null when it must be condensed first).
  static String? singlePassEvidence(NotesRequest req) {
    final lines = transcriptLines(req.transcript);
    if (lines.isEmpty) return '${_notes['no_transcript']}';
    final size = lines.fold<int>(0, (n, l) => n + _bytes(l) + 1);
    if (size > notesSinglePassChars) return null;
    return '${_notes['transcript']}\n${lines.join('\n')}';
  }

  /// The parts of a long transcript, each condensed separately.
  static List<String> transcriptParts(NotesRequest req) {
    final parts = <String>[];
    final b = StringBuffer();
    var size = 0;
    for (final l in transcriptLines(req.transcript)) {
      if (size + _bytes(l) > notesPartChars && size > 0) {
        parts.add(b.toString());
        b.clear();
        size = 0;
      }
      b
        ..write(l)
        ..write('\n');
      size += _bytes(l) + 1;
    }
    if (size > 0) parts.add(b.toString());
    return parts;
  }

  static ({String system, String user}) condensePrompt(
    String title,
    int part,
    int parts,
    String chunk,
  ) => (
    system: '${_notes['condense_system']}',
    user:
        '${_fill('${_notes['condense_user']}', {'part': '$part', 'parts': '$parts', 'title': title})}\n$chunk',
  );

  /// The evidence made of condensed parts, in order.
  static String condensedEvidence(List<String> condensedParts) =>
      '${_notes['condensed']}\n\n${[for (var i = 0; i < condensedParts.length; i++) 'Part ${i + 1}:\n${condensedParts[i].trim()}'].join('\n\n')}';

  static ({String system, String user}) notesPrompt(
    NotesRequest req,
    String evidence,
  ) {
    final p = _notes;
    final lengths = p['length'] as Map<String, dynamic>;
    final length = '${lengths[req.length] ?? lengths['balanced']}';
    final parts = <String>['Meeting: ${req.title} (${req.date})'];
    final format = req.format;
    if (format != null && format.sections.isNotEmpty) {
      parts.add(
        _fill('${p['fixed']}', {
          'name': format.name,
          'sections': format.sections.join(', '),
        }),
      );
      if (format.guidance.trim().isNotEmpty) {
        parts.add(
          _fill('${p['guidance']}', {'guidance': format.guidance.trim()}),
        );
      }
    } else {
      parts.add('${p['adaptive']}');
    }
    if (req.prepNotes.trim().isNotEmpty) {
      parts.add('${p['prep_notes']}\n${req.prepNotes.trim()}');
    }
    if (req.userNotes.trim().isNotEmpty) {
      parts.add('${p['user_notes']}\n${req.userNotes.trim()}');
    }
    parts
      ..add(evidence)
      ..add('$length ${p['rules']}');
    if (req.outputs.isNotEmpty) {
      parts.add(
        '${p['outputs']}\n${[for (final o in req.outputs) '- ${o.id}: ${o.name} (${o.description})'].join('\n')}',
      );
    }
    var subjectHint = '${p['subject']}';
    subjectHint += req.subjects.isEmpty
        ? ' (none yet)'
        : '\n${[for (final s in req.subjects) '- ${s.name} (${s.kind})'].join('\n')}';
    parts
      ..add(subjectHint)
      ..add('${p['shape']}');
    return (
      system: '${p['system']} ${languageDirective(req.language)}',
      user: parts.join('\n\n'),
    );
  }

  // ---- outputs ----

  static const _outputTranscriptChars = 100000;
  static const _subjectMaterialChars = 120000;

  static ({String system, String user}) outputPrompt(OutputRequest req) {
    final spec = output(req.id);
    final String task;
    if (spec != null) {
      task = spec.prompt;
    } else if (req.instructions.trim().isNotEmpty) {
      task = _fill('${_output['custom']}', {
        'instructions': req.instructions.trim(),
      });
    } else {
      throw ArgumentError('unknown output ${req.id}');
    }
    if (req.meetings.isEmpty) throw ArgumentError('no meetings');
    final material = req.meetings.length == 1 && req.subject == null
        ? _meetingMaterial(req.meetings.first, _outputTranscriptChars)
        : _subjectMaterial(req.subject, req.meetings, _subjectMaterialChars);
    return (
      system: '${_output['system']} ${languageDirective(req.language)}',
      user: '$material\n\n${_output['task']}\n$task',
    );
  }

  static String _meetingMaterial(MeetingDoc m, int transcriptChars) {
    final b = StringBuffer()
      ..write(
        '${_fill('${_output['meeting']}', {'title': m.title, 'date': m.date})}\n',
      );
    _writeNotes(b, m);
    if (m.transcript.isNotEmpty) {
      b.write('\nTranscript:\n');
      var used = 0;
      for (final l in m.transcript) {
        final line = '${clock(l.seconds)} ${l.speaker}: ${l.text.trim()}\n';
        if (used + _bytes(line) > transcriptChars) {
          b.write('[transcript shortened]\n');
          break;
        }
        used += _bytes(line);
        b.write(line);
      }
    }
    return b.toString();
  }

  static String _subjectMaterial(
    SubjectRefJson? subject,
    List<MeetingDoc> meetings,
    int limit,
  ) {
    final blocks = [
      for (final m in meetings)
        (() {
          final b = StringBuffer()..write('## ${m.title} (${m.date})\n');
          _writeNotes(b, m);
          return b.toString();
        })(),
    ];
    var used = 0;
    var from = blocks.length;
    while (from > 0 && used + _bytes(blocks[from - 1]) <= limit) {
      from--;
      used += _bytes(blocks[from]);
    }
    final b = StringBuffer();
    if (subject != null) {
      b
        ..write(
          _fill('${_output['subject']}', {
            'kind': subject.kind,
            'name': subject.name,
          }),
        )
        ..write('\n\n');
    }
    if (from > 0) b.write('($from older meetings left out)\n\n');
    b.write(blocks.sublist(from).join('\n'));
    return b.toString();
  }

  static void _writeNotes(StringBuffer b, MeetingDoc m) {
    if (m.attendees.isNotEmpty) {
      b.write('Attendees: ${m.attendees.join(', ')}\n');
    }
    if (m.overview.isNotEmpty) b.write('Overview: ${m.overview}\n');
    for (final s in m.sections) {
      b.write('${s.title}:\n');
      for (final p in s.bullets) {
        b.write('- $p\n');
      }
    }
    if (m.keyFacts.isNotEmpty) {
      b.write('Key facts:\n');
      for (final f in m.keyFacts) {
        b.write('- ${clock(f.seconds)} ${f.text}\n');
      }
    }
    if (m.decisions.isNotEmpty) {
      b.write('Decisions:\n');
      for (final d in m.decisions) {
        b.write('- $d\n');
      }
    }
    if (m.actionItems.isNotEmpty) {
      b.write('Action items:\n');
      for (final a in m.actionItems) {
        var line = '- ${a.title}';
        if (a.owner.isNotEmpty) line += ' (${a.owner})';
        if (a.due.isNotEmpty) line += ' due ${a.due}';
        b.write('$line\n');
      }
    }
    if (m.openQuestions.isNotEmpty) {
      b.write('Open questions:\n');
      for (final q in m.openQuestions) {
        b.write('- $q\n');
      }
    }
    if (m.userNotes.trim().isNotEmpty) {
      b.write("User's notes:\n${m.userNotes.trim()}\n");
    }
  }

  // ---- subject state and brief ----

  static ({String system, String user}) subjectStatePrompt(
    SubjectStateRequest req,
  ) {
    final p = _prompts['subject_state'] as Map<String, dynamic>;
    final kind =
        const [
          'customer',
          'course',
          'project',
          'hiring',
          'research',
        ].contains(req.subject.kind)
        ? req.subject.kind
        : 'project';
    final values = {'kind': kind, 'name': req.subject.name};
    final parts = <String>[_fill('${p['user']}', values)];
    if (req.previous.trim().isNotEmpty) {
      parts.add('${p['previous']}\n${req.previous.trim()}');
    }
    parts
      ..add(
        '${p['meetings']}\n${_subjectMaterial(null, req.meetings, _subjectMaterialChars)}',
      )
      ..add('${p['shape']}');
    return (
      system:
          '${_fill('${p['system']}', values)} ${languageDirective(req.language)}',
      user: parts.join('\n\n'),
    );
  }

  static ({String system, String user}) prepBriefPrompt(PrepBriefRequest req) {
    final p = _prompts['prep_brief'] as Map<String, dynamic>;
    final attendees = req.attendees.isEmpty
        ? 'the attendees'
        : req.attendees.join(', ');
    final parts = <String>[
      _fill('${p['user']}', {
        'title': req.title,
        'time': req.startsAt,
        'attendees': attendees,
      }),
    ];
    final subject = req.subject;
    if (subject != null && subject.name.isNotEmpty) {
      parts.add('It is about ${subject.kind} "${subject.name}".');
    }
    if (req.state.trim().isNotEmpty) {
      parts.add('Where things stand:\n${req.state.trim()}');
    }
    if (req.openItems.isNotEmpty) {
      parts.add('Open items:\n- ${req.openItems.join('\n- ')}');
    }
    if (req.meetings.isNotEmpty) {
      parts.add(
        'Earlier meetings:\n${_subjectMaterial(null, req.meetings, _subjectMaterialChars ~/ 2)}',
      );
    } else if (req.state.trim().isEmpty) {
      parts.add('${p['none']}');
    }
    return (
      system: '${p['system']} ${languageDirective(req.language)}',
      user: parts.join('\n\n'),
    );
  }

  // ---- reading replies ----

  /// The JSON object in a reply (bare, fenced, or among other text).
  static Map<String, dynamic>? extractJson(String text) {
    final t = text.trim();
    try {
      final v = jsonDecode(t);
      if (v is Map<String, dynamic>) return v;
    } catch (_) {}
    final start = t.indexOf('{');
    final end = t.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final v = jsonDecode(t.substring(start, end + 1));
      if (v is Map<String, dynamic>) return v;
    } catch (_) {}
    return null;
  }

  /// A Markdown reply without a fence around the whole of it.
  static String stripFence(String text) {
    final t = text.trim();
    if (t.startsWith('```') && t.endsWith('```')) {
      final nl = t.indexOf('\n');
      if (nl > 0) return t.substring(nl + 1, t.length - 3).trim();
    }
    return t;
  }
}

String _str(Object? v) => switch (v) {
  String s => s.trim(),
  num n => n == n.roundToDouble() ? '${n.toInt()}' : '$n',
  _ => '',
};

/// A list of strings, or of objects with a text-like field.
List<String> _strs(Object? v) {
  final out = <String>[];
  if (v is! List) return out;
  for (final item in v) {
    if (item is String && item.trim().isNotEmpty) {
      out.add(item.trim());
    } else if (item is Map) {
      for (final key in const ['text', 'title', 'question', 'decision']) {
        if (_str(item[key]).isNotEmpty) {
          out.add(_str(item[key]));
          break;
        }
      }
    }
  }
  return out;
}

/// "mm:ss", "h:mm:ss" or a number, as seconds.
int _seconds(Object? v) {
  if (v is num) return v < 0 ? 0 : v.round();
  if (v is String) {
    var total = 0;
    for (final part in v.trim().replaceAll(RegExp(r'[\[\]]'), '').split(':')) {
      final n = int.tryParse(part);
      if (n == null) return 0;
      total = total * 60 + n;
    }
    return total;
  }
  return 0;
}

// ---- request shapes (JSON as the server expects) ----

class TranscriptLine {
  const TranscriptLine({
    required this.seconds,
    required this.speaker,
    required this.text,
  });
  final num seconds;
  final String speaker;
  final String text;
  Map<String, dynamic> toJson() => {
    't': seconds,
    'speaker': speaker,
    'text': text,
  };
}

class FormatSpec {
  const FormatSpec({
    required this.name,
    required this.sections,
    this.guidance = '',
  });
  final String name;
  final List<String> sections;
  final String guidance;
  Map<String, dynamic> toJson() => {
    'name': name,
    'sections': sections,
    'guidance': guidance,
  };
}

class OutputRefJson {
  const OutputRefJson({
    required this.id,
    required this.name,
    required this.description,
  });
  final String id;
  final String name;
  final String description;
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
  };
}

class SubjectRefJson {
  const SubjectRefJson({required this.name, required this.kind});
  final String name;
  final String kind;
  Map<String, dynamic> toJson() => {'name': name, 'kind': kind};
}

class NotesRequest {
  const NotesRequest({
    required this.title,
    required this.date,
    this.language = 'auto',
    this.length = 'balanced',
    this.format,
    this.userNotes = '',
    this.prepNotes = '',
    this.transcript = const [],
    this.outputs = const [],
    this.subjects = const [],
  });
  final String title;
  final String date;
  final String language;
  final String length;
  final FormatSpec? format;
  final String userNotes;
  final String prepNotes;
  final List<TranscriptLine> transcript;
  final List<OutputRefJson> outputs;
  final List<SubjectRefJson> subjects;

  Map<String, dynamic> toJson() => {
    'title': title,
    'date': date,
    'language': language,
    'length': length,
    if (format != null) 'format': format!.toJson(),
    'user_notes': userNotes,
    'prep_notes': prepNotes,
    'transcript': [for (final l in transcript) l.toJson()],
    'outputs': [for (final o in outputs) o.toJson()],
    'subjects': [for (final s in subjects) s.toJson()],
  };
}

class SectionJson {
  const SectionJson({required this.title, required this.bullets});
  final String title;
  final List<String> bullets;
  Map<String, dynamic> toJson() => {'title': title, 'bullets': bullets};
}

class KeyFactJson {
  const KeyFactJson({required this.text, this.seconds = 0});
  final String text;
  final int seconds;
  Map<String, dynamic> toJson() => {'text': text, 't': seconds};
}

class ActionItemJson {
  const ActionItemJson({required this.title, this.owner = '', this.due = ''});
  final String title;
  final String owner;

  /// YYYY-MM-DD or empty.
  final String due;
  Map<String, dynamic> toJson() => {'title': title, 'owner': owner, 'due': due};
}

/// A meeting as material for an output, a subject's state or a brief.
class MeetingDoc {
  const MeetingDoc({
    required this.title,
    required this.date,
    this.overview = '',
    this.sections = const [],
    this.keyFacts = const [],
    this.decisions = const [],
    this.actionItems = const [],
    this.openQuestions = const [],
    this.userNotes = '',
    this.attendees = const [],
    this.transcript = const [],
  });
  final String title;
  final String date;
  final String overview;
  final List<SectionJson> sections;
  final List<KeyFactJson> keyFacts;
  final List<String> decisions;
  final List<ActionItemJson> actionItems;
  final List<String> openQuestions;
  final String userNotes;
  final List<String> attendees;
  final List<TranscriptLine> transcript;

  Map<String, dynamic> toJson() => {
    'title': title,
    'date': date,
    'overview': overview,
    'sections': [for (final s in sections) s.toJson()],
    'key_facts': [for (final f in keyFacts) f.toJson()],
    'decisions': decisions,
    'action_items': [for (final a in actionItems) a.toJson()],
    'open_questions': openQuestions,
    'user_notes': userNotes,
    'attendees': attendees,
    'transcript': [for (final l in transcript) l.toJson()],
  };
}

class OutputRequest {
  const OutputRequest({
    required this.id,
    this.instructions = '',
    this.language = 'auto',
    this.subject,
    required this.meetings,
  });
  final String id;
  final String instructions;
  final String language;
  final SubjectRefJson? subject;
  final List<MeetingDoc> meetings;
  Map<String, dynamic> toJson() => {
    'id': id,
    'instructions': instructions,
    'language': language,
    if (subject != null) 'subject': subject!.toJson(),
    'meetings': [for (final m in meetings) m.toJson()],
  };
}

class SubjectStateRequest {
  const SubjectStateRequest({
    required this.subject,
    this.language = 'auto',
    this.previous = '',
    required this.meetings,
  });
  final SubjectRefJson subject;
  final String language;
  final String previous;
  final List<MeetingDoc> meetings;
  Map<String, dynamic> toJson() => {
    'subject': subject.toJson(),
    'language': language,
    'previous': previous,
    'meetings': [for (final m in meetings) m.toJson()],
  };
}

class PrepBriefRequest {
  const PrepBriefRequest({
    required this.title,
    required this.startsAt,
    this.attendees = const [],
    this.language = 'auto',
    this.subject,
    this.state = '',
    this.meetings = const [],
    this.openItems = const [],
  });
  final String title;
  final String startsAt;
  final List<String> attendees;
  final String language;
  final SubjectRefJson? subject;
  final String state;
  final List<MeetingDoc> meetings;
  final List<String> openItems;
  Map<String, dynamic> toJson() => {
    'title': title,
    'starts_at': startsAt,
    'attendees': attendees,
    'language': language,
    if (subject != null) 'subject': subject!.toJson(),
    'state': state,
    'meetings': [for (final m in meetings) m.toJson()],
    'open_items': openItems,
  };
}

// ---- results ----

/// A built-in output from prompts.json.
class OutputSpec {
  const OutputSpec({
    required this.id,
    required this.name,
    required this.description,
    required this.scope,
    required this.kinds,
    required this.prompt,
  });
  final String id;
  final String name;
  final String description;

  /// "meeting" (from one meeting) or "subject" (from a subject's meetings).
  final String scope;

  /// For subject outputs: the kinds of subject it is for.
  final List<String> kinds;
  final String prompt;

  static OutputSpec fromJson(Map<String, dynamic> json) => OutputSpec(
    id: '${json['id']}',
    name: '${json['name']}',
    description: '${json['description'] ?? ''}',
    scope: '${json['scope']}',
    kinds: [for (final k in (json['kinds'] as List?) ?? const []) '$k'],
    prompt: '${json['prompt']}',
  );
}

/// Meeting notes, read the way the server reads them.
class NotesResult {
  const NotesResult({
    required this.overview,
    required this.sections,
    required this.keyFacts,
    required this.decisions,
    required this.actionItems,
    required this.openQuestions,
    required this.topics,
    required this.suggestedOutputs,
    this.subject,
  });

  final String overview;
  final List<SectionJson> sections;
  final List<KeyFactJson> keyFacts;
  final List<String> decisions;
  final List<ActionItemJson> actionItems;
  final List<String> openQuestions;
  final List<String> topics;
  final List<({String id, String reason})> suggestedOutputs;
  final SubjectRefJson? subject;

  static final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}');

  /// Reads a model's (or the server's) notes: missing parts are empty,
  /// suggestions are limited to [offered], and a subject needs a name and a
  /// known kind (matched to [subjects] by name).
  static NotesResult read(
    Map<String, dynamic> obj, {
    required Set<String> offered,
    List<SubjectRefJson> subjects = const [],
  }) {
    final sections = <SectionJson>[];
    for (final s in (obj['sections'] as List?) ?? const []) {
      if (s is! Map) continue;
      var bullets = _strs(s['bullets']);
      if (bullets.isEmpty) bullets = _strs(s['points']);
      final title = _str(s['title']);
      if (title.isNotEmpty && bullets.isNotEmpty) {
        sections.add(SectionJson(title: title, bullets: bullets));
      }
    }
    final facts = <KeyFactJson>[];
    for (final f in (obj['key_facts'] as List?) ?? const []) {
      if (f is Map && _str(f['text']).isNotEmpty) {
        facts.add(
          KeyFactJson(text: _str(f['text']), seconds: _seconds(f['t'])),
        );
      } else if (f is String && f.trim().isNotEmpty) {
        facts.add(KeyFactJson(text: f.trim()));
      }
    }
    final items = <ActionItemJson>[];
    for (final a in (obj['action_items'] as List?) ?? const []) {
      if (a is Map && _str(a['title']).isNotEmpty) {
        final due = _str(a['due']);
        items.add(
          ActionItemJson(
            title: _str(a['title']),
            owner: _str(a['owner']),
            due: _isoDate.hasMatch(due) ? due.substring(0, 10) : '',
          ),
        );
      } else if (a is String && a.trim().isNotEmpty) {
        items.add(ActionItemJson(title: a.trim()));
      }
    }
    final suggested = <({String id, String reason})>[];
    for (final s in (obj['suggested_outputs'] as List?) ?? const []) {
      final id = s is Map ? _str(s['id']) : (s is String ? s.trim() : '');
      final reason = s is Map ? _str(s['reason']) : '';
      if (offered.contains(id) &&
          !suggested.any((x) => x.id == id) &&
          suggested.length < 3) {
        suggested.add((id: id, reason: reason));
      }
    }
    SubjectRefJson? subject;
    final raw = obj['subject'];
    if (raw is Map) {
      var name = _str(raw['name']);
      final kind = _str(raw['kind']).toLowerCase();
      if (name.isNotEmpty &&
          const [
            'customer',
            'course',
            'project',
            'hiring',
            'research',
          ].contains(kind)) {
        for (final known in subjects) {
          if (known.name.toLowerCase() == name.toLowerCase()) name = known.name;
        }
        subject = SubjectRefJson(name: name, kind: kind);
      }
    }
    final topics = _strs(obj['topics']);
    return NotesResult(
      overview: _str(obj['overview']),
      sections: sections,
      keyFacts: facts,
      decisions: _strs(obj['decisions']),
      actionItems: items,
      openQuestions: _strs(obj['open_questions']),
      topics: topics.length > 5 ? topics.sublist(0, 5) : topics,
      suggestedOutputs: suggested,
      subject: subject,
    );
  }
}
