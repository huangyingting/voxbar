import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/data/ai_prompts.g.dart';
import 'package:voxbar/services/ai_capabilities.dart';

/// The app builds the same prompts as VoxBar Cloud: both are checked
/// against server/internal/capabilities/testdata/prompts_golden.json.
const _golden = '../server/internal/capabilities/testdata/prompts_golden.json';
const _serverPrompts = '../server/internal/capabilities/prompts.json';

List<TranscriptLine> _lines(Object? v) => [
  for (final l in (v as List?) ?? const [])
    TranscriptLine(
      seconds: (l['t'] as num?) ?? 0,
      speaker: '${l['speaker'] ?? ''}',
      text: '${l['text'] ?? ''}',
    ),
];

List<String> _strings(Object? v) => [
  for (final s in (v as List?) ?? const []) '$s',
];

SubjectRefJson? _subject(Object? v) => v is Map
    ? SubjectRefJson(name: '${v['name']}', kind: '${v['kind']}')
    : null;

MeetingDoc _meeting(Map m) => MeetingDoc(
  title: '${m['title'] ?? ''}',
  date: '${m['date'] ?? ''}',
  overview: '${m['overview'] ?? ''}',
  attendees: _strings(m['attendees']),
  sections: [
    for (final s in (m['sections'] as List?) ?? const [])
      SectionJson(title: '${s['title']}', bullets: _strings(s['bullets'])),
  ],
  keyFacts: [
    for (final f in (m['key_facts'] as List?) ?? const [])
      KeyFactJson(text: '${f['text']}', seconds: (f['t'] as num).toInt()),
  ],
  decisions: _strings(m['decisions']),
  actionItems: [
    for (final a in (m['action_items'] as List?) ?? const [])
      ActionItemJson(
        title: '${a['title']}',
        owner: '${a['owner'] ?? ''}',
        due: '${a['due'] ?? ''}',
      ),
  ],
  openQuestions: _strings(m['open_questions']),
  userNotes: '${m['user_notes'] ?? ''}',
  transcript: _lines(m['transcript']),
);

({String system, String user}) _prompt(String capability, Map input) {
  switch (capability) {
    case 'notes':
      final f = input['format'];
      final req = NotesRequest(
        title: '${input['title']}',
        date: '${input['date']}',
        language: '${input['language'] ?? ''}',
        length: '${input['length'] ?? ''}',
        format: f is Map
            ? FormatSpec(
                name: '${f['name']}',
                sections: _strings(f['sections']),
                guidance: '${f['guidance'] ?? ''}',
              )
            : null,
        userNotes: '${input['user_notes'] ?? ''}',
        prepNotes: '${input['prep_notes'] ?? ''}',
        transcript: _lines(input['transcript']),
        outputs: [
          for (final o in (input['outputs'] as List?) ?? const [])
            OutputRefJson(
              id: '${o['id']}',
              name: '${o['name']}',
              description: '${o['description']}',
            ),
        ],
        subjects: [
          for (final s in (input['subjects'] as List?) ?? const [])
            _subject(s)!,
        ],
      );
      return AiCapabilities.notesPrompt(
        req,
        AiCapabilities.singlePassEvidence(req)!,
      );
    case 'output':
      return AiCapabilities.outputPrompt(
        OutputRequest(
          id: '${input['id']}',
          instructions: '${input['instructions'] ?? ''}',
          language: '${input['language'] ?? ''}',
          subject: _subject(input['subject']),
          meetings: [
            for (final m in input['meetings'] as List) _meeting(m as Map),
          ],
        ),
      );
    case 'subject_state':
      return AiCapabilities.subjectStatePrompt(
        SubjectStateRequest(
          subject: _subject(input['subject'])!,
          language: '${input['language'] ?? ''}',
          previous: '${input['previous'] ?? ''}',
          meetings: [
            for (final m in input['meetings'] as List) _meeting(m as Map),
          ],
        ),
      );
    case 'prep_brief':
      return AiCapabilities.prepBriefPrompt(
        PrepBriefRequest(
          title: '${input['title']}',
          startsAt: '${input['starts_at'] ?? ''}',
          attendees: _strings(input['attendees']),
          language: '${input['language'] ?? ''}',
          subject: _subject(input['subject']),
          state: '${input['state'] ?? ''}',
          openItems: _strings(input['open_items']),
          meetings: [
            for (final m in (input['meetings'] as List?) ?? const [])
              _meeting(m as Map),
          ],
        ),
      );
  }
  throw ArgumentError(capability);
}

void main() {
  test('the app copy of the prompts is the server file', () {
    final server = File(_serverPrompts);
    if (!server.existsSync()) return; // app built outside the monorepo
    expect(
      aiPromptsJson.trim(),
      // Windows checkouts may turn line ends into CRLF.
      server.readAsStringSync().replaceAll('\r\n', '\n').trim(),
      reason: 'run: python3 tool/sync_ai_prompts.py',
    );
  });

  test('prompts match the server golden file', () {
    final file = File(_golden);
    if (!file.existsSync()) return;
    final cases = jsonDecode(file.readAsStringSync()) as List;
    expect(cases, isNotEmpty);
    for (final c in cases) {
      final got = _prompt('${c['capability']}', c['input'] as Map);
      expect(got.system, c['system'], reason: '${c['name']} (system)');
      expect(got.user, c['user'], reason: '${c['name']} (user)');
    }
  });

  test('replies are read like the server reads them', () {
    final notes = NotesResult.read(
      AiCapabilities.extractJson('''Sure:
{"overview": " ACME pilots. ",
 "sections": [{"title": "Scope", "bullets": ["20 seats"]}, {"title": "Empty", "bullets": []}],
 "key_facts": [{"text": "Budget 12k", "t": "05:30"}, "Kickoff March 3"],
 "action_items": [{"title": "Send contract", "owner": "Maya", "due": "2026-12-18T00:00"}, {"title": "Book", "due": "Friday"}],
 "open_questions": [{"question": "Who signs?"}],
 "suggested_outputs": [{"id": "out_crm_update", "reason": "deal"}, {"id": "bogus"}, "skill_followup_email"],
 "subject": {"name": "acme", "kind": "Customer"}}''')!,
      offered: {'out_crm_update', 'skill_followup_email'},
      subjects: const [SubjectRefJson(name: 'ACME', kind: 'customer')],
    );
    expect(notes.overview, 'ACME pilots.');
    expect(notes.sections.map((s) => s.title), ['Scope']);
    expect(notes.keyFacts.map((f) => f.seconds), [330, 0]);
    expect(notes.actionItems.map((a) => a.due), ['2026-12-18', '']);
    expect(notes.openQuestions, ['Who signs?']);
    expect(notes.suggestedOutputs.map((s) => s.id), [
      'out_crm_update',
      'skill_followup_email',
    ]);
    expect(notes.subject?.name, 'ACME');
    expect(notes.subject?.kind, 'customer');
    expect(AiCapabilities.stripFence('```markdown\n# Doc\n```'), '# Doc');
    expect(AiCapabilities.clock(3725), '[1:02:05]');
  });

  test('long transcripts are split into parts', () {
    final req = NotesRequest(
      title: 'Long',
      date: '2026-12-14',
      transcript: [
        for (var i = 0; i < 3000; i++)
          TranscriptLine(seconds: i * 5, speaker: 'A', text: 'point ' * 10),
      ],
    );
    expect(AiCapabilities.singlePassEvidence(req), isNull);
    final parts = AiCapabilities.transcriptParts(req);
    expect(parts.length, greaterThanOrEqualTo(3));
    expect(
      AiCapabilities.condensedEvidence(['a', 'b']),
      contains('Part 2:\nb'),
    );
  });
}
