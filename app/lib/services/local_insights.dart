import '../models/domain_models.dart';
import 'ai_capabilities.dart';

/// What the notes can offer without an AI model (Private AI mode, or a
/// model that doesn't answer): key facts found by pattern and outputs
/// suggested by cue words, in English and Chinese.
class LocalInsights {
  const LocalInsights._();

  static final List<RegExp> _factPatterns = [
    // Money: $12,000 · 12k · USD 3.5m · ¥8000 · 1.2万元 · 五千元
    RegExp(
      r'([$€£¥]\s?\d[\d,.]*\s?(k|m|bn|million|thousand)?\b|\b\d[\d,.]*\s?(k|m|million|thousand)?\s?(dollars|usd|eur|euros|rmb|yuan)\b|\d[\d,.]*\s?(万|千|百)?\s?(元|块|美元|欧元)|[一二三四五六七八九十百千万两]+\s?(万|千)?(元|块))',
      caseSensitive: false,
    ),
    // Percentages.
    RegExp(r'\b\d+(\.\d+)?\s?%|百分之[一二三四五六七八九十百\d]+'),
    // Dates and deadlines.
    RegExp(
      r'\b(by|before|on|until|due)\s+(monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|next week|end of (the )?(week|month|quarter)|(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2})\b|\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2}(st|nd|rd|th)?\b|\d{1,2}月\d{1,2}[日号]|(下|本|这)?(周|星期)[一二三四五六日天]|(截止|之前|以前|前)',
      caseSensitive: false,
    ),
  ];

  /// Lines of [turns] holding an amount, a percentage or a date, up to
  /// [limit], in order.
  static List<KeyFact> keyFacts(List<TranscriptTurn> turns, {int limit = 8}) {
    final facts = <KeyFact>[];
    final seen = <String>{};
    for (final t in turns) {
      final text = t.text.trim();
      if (text.isEmpty) continue;
      // The same thing said again is one fact.
      final key = text.toLowerCase().replaceAll(
        RegExp(r'[\s\p{P}]+', unicode: true),
        '',
      );
      if (_factPatterns.any((p) => p.hasMatch(text)) && seen.add(key)) {
        facts.add(KeyFact(text: _shorten(text, 160), seconds: t.startSeconds));
        if (facts.length >= limit) break;
      }
    }
    return facts;
  }

  static String _shorten(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max - 1)}…';

  static const _cues = <String, List<String>>{
    'lecture': [
      'lecture',
      'class',
      'course',
      'chapter',
      'exam',
      'midterm',
      'homework',
      'assignment',
      'syllabus',
      'professor',
      'students',
      'theorem',
      'equation',
      'definition',
      'textbook',
      'semester',
      "today we'll cover",
      'in this lecture',
      '课堂',
      '讲座',
      '课程',
      '考试',
      '作业',
      '同学们',
      '定义',
      '公式',
      '定理',
      '教材',
      '期中',
      '期末',
      '这节课',
      '本节课',
    ],
    'sales': [
      'pricing',
      'budget',
      'contract',
      'demo',
      'proposal',
      'quote',
      'procurement',
      'decision maker',
      'competitor',
      'discount',
      'renewal',
      'license',
      'seats',
      'pilot',
      'proof of concept',
      'purchase',
      'vendor',
      '报价',
      '预算',
      '合同',
      '采购',
      '演示',
      '竞品',
      '折扣',
      '签约',
      '续约',
      '试用',
      '成交',
    ],
    'interview': [
      'tell me about yourself',
      'your experience',
      'resume',
      'candidate',
      'why do you want',
      'salary',
      'notice period',
      'previous role',
      'hiring',
      '自我介绍',
      '简历',
      '候选人',
      '期望薪资',
      '工作经历',
      '面试',
      '离职原因',
      '到岗',
    ],
    'research': [
      'walk me through',
      'how do you currently',
      'workflow',
      'frustrating',
      'ideally',
      'user interview',
      'usability',
      'participant',
      'pain point',
      'how often do you',
      '用户访谈',
      '你平时怎么',
      '痛点',
      '使用场景',
      '受访',
    ],
    'formal': [
      'agenda',
      'minutes',
      'motion',
      'resolution',
      'resolved',
      'quorum',
      'item one',
      'next item',
      '议题',
      '议程',
      '决议',
      '会议纪要',
      '审议',
      '表决',
      '通过了',
    ],
  };

  /// The kind of conversation the cue words point to, or null.
  static String? guessKind(String title, String text) {
    final t = title.toLowerCase();
    final body = text.toLowerCase();
    String? best;
    var bestScore = 0;
    _cues.forEach((kind, cues) {
      var score = 0;
      var distinct = 0;
      var inTitle = false;
      for (final cue in cues) {
        var hits = 0;
        if (t.contains(cue)) {
          inTitle = true;
          hits += 3;
        }
        hits += _count(body, cue).clamp(0, 4);
        if (hits > 0) distinct++;
        score += hits;
      }
      // One word in passing ("budget", "class") isn't enough; the title
      // naming it is.
      if ((distinct >= 2 || inTitle) && score > bestScore) {
        bestScore = score;
        best = kind;
      }
    });
    return bestScore >= 3 ? best : null;
  }

  static int _count(String haystack, String needle) {
    var n = 0;
    var i = haystack.indexOf(needle);
    while (i >= 0) {
      n++;
      i = haystack.indexOf(needle, i + needle.length);
    }
    return n;
  }

  /// Outputs worth suggesting for a conversation, most useful first, from
  /// [offered].
  static List<String> suggestOutputs({
    required String title,
    required String text,
    required int durationSeconds,
    required Set<String> offered,
  }) {
    final ids = switch (guessKind(title, text)) {
      'lecture' => ['out_study_notes', 'out_flashcards', 'out_quiz'],
      'sales' => ['out_crm_update', 'skill_followup_email'],
      'interview' => ['out_scorecard'],
      'research' => ['out_quotes'],
      'formal' => ['out_formal_minutes'],
      _ => ['skill_followup_email', 'skill_exec_summary'],
    };
    return [
      for (final id in [...ids, if (durationSeconds >= 45 * 60) 'out_chapters'])
        if (offered.contains(id)) id,
    ].take(3).toList();
  }

  /// The existing subject a conversation names: in its title, or twice in
  /// what was said. The longest name wins ("Acme Europe" over "Acme").
  static SubjectRefJson? subjectIn({
    required String title,
    required String text,
    required List<SubjectRefJson> subjects,
  }) {
    final t = title.toLowerCase();
    final body = text.toLowerCase();
    SubjectRefJson? best;
    for (final s in subjects) {
      final name = s.name.trim().toLowerCase();
      // Short names ("AI", "QA") match too much.
      if (name.runes.length <
          (RegExp(r'[\u4E00-\u9FFF]').hasMatch(name) ? 2 : 3)) {
        continue;
      }
      if (!t.contains(name) && _count(body, name) < 2) continue;
      if (best == null || name.length > best.name.trim().length) best = s;
    }
    return best;
  }
}
