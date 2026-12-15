import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../shell/destinations.dart';

/// One row of the palette: a place to go or something to do.
class _Hit {
  const _Hit({
    required this.group,
    required this.icon,
    required this.title,
    required this.run,
    this.subtitle = '',
  });

  final String group;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback run;
}

/// Search everything (Ctrl/⌘+K): meeting notes (titles, notes, summaries
/// and transcripts), docs, tasks, memory and people, plus quick actions.
/// Arrow keys move, Enter opens.
class CommandPalette extends StatefulWidget {
  const CommandPalette({
    super.key,
    required this.state,
    required this.onNewNote,
    this.onReportProblem,
  });

  final AppState state;
  final VoidCallback onNewNote;

  /// Opens "Report a problem" (from the page that opened the palette).
  final VoidCallback? onReportProblem;

  static Future<void> show(
    BuildContext context,
    AppState state, {
    required VoidCallback onNewNote,
    VoidCallback? onReportProblem,
  }) => VbModal.show<void>(
    context,
    maxWidth: 620,
    maxHeightFraction: 0.72,
    builder: (_) => CommandPalette(
      state: state,
      onNewNote: onNewNote,
      onReportProblem: onReportProblem,
    ),
  );

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  String _q = '';
  int _selected = 0;

  /// Notes whose transcript matches [_q]. Kept here rather than in the
  /// notes list's search state, which has its own query.
  Set<String> _transcriptHits = const {};

  AppState get state => widget.state;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() {
      _q = value.trim();
      _selected = 0;
    });
    _debounce?.cancel();
    // Transcripts are searched in the database; titles and the rest match
    // as you type.
    _debounce = Timer(const Duration(milliseconds: 180), () async {
      final q = _q;
      final hits = q.isEmpty
          ? const <String>{}
          : await state.db.sessionIdsWithTranscriptMatching(q);
      if (mounted && q == _q) setState(() => _transcriptHits = hits);
    });
  }

  void _run(_Hit hit) {
    Navigator.of(context).pop();
    hit.run();
  }

  List<_Hit> _hits() {
    final shell = state.shell;
    final q = _q.toLowerCase();
    bool has(String text) => text.toLowerCase().contains(q);
    final hits = <_Hit>[];

    final actions = [
      _Hit(
        group: tx('Actions'),
        icon: Icons.mic_rounded,
        title: tx('New note and record'),
        run: widget.onNewNote,
      ),
      _Hit(
        group: tx('Actions'),
        icon: Icons.upload_file_outlined,
        title: tx('Import a recording'),
        run: () => state.recording.pickAndImportRecording(),
      ),
      _Hit(
        group: tx('Actions'),
        icon: Icons.note_add_outlined,
        title: tx('New document'),
        run: () async {
          final doc = await state.docs.createNote(title: '');
          shell.openNote(doc.id);
        },
      ),
      _Hit(
        group: tx('Actions'),
        icon: Icons.forum_outlined,
        title: tx('Ask AI about your meetings'),
        run: () => shell.goTo(AppDestination.ask),
      ),
      if (widget.onReportProblem != null)
        _Hit(
          group: tx('Actions'),
          icon: Icons.support_agent_rounded,
          title: tx('Report a problem'),
          run: widget.onReportProblem!,
        ),
      _Hit(
        group: tx('Actions'),
        icon: Icons.keyboard_voice_outlined,
        title: tx('Dictate'),
        run: () => shell.goTo(AppDestination.dictation),
      ),
      _Hit(
        group: tx('Actions'),
        icon: Icons.auto_awesome_rounded,
        title: tx('Cloud AI and models'),
        run: () => shell.openSettings(SettingsCategory.models),
      ),
      for (final info in [
        ...Destinations.rail,
        ...Destinations.railTools,
        Destinations.settings,
      ])
        _Hit(
          group: tx('Go to'),
          icon: info.icon,
          title: info.label(UiText.isChinese),
          subtitle: info.description(UiText.isChinese),
          run: () => shell.goTo(info.destination),
        ),
    ];

    if (q.isEmpty) {
      hits.addAll(actions.where((a) => a.group == tx('Actions')));
      for (final s in state.meetings.workspaceNotes().take(5)) {
        hits.add(_noteHit(s, tx('Recent notes')));
      }
      return hits;
    }

    final notes = state.meetings.workspaceNotes(query: _q);
    final found = {for (final s in notes) s.id};
    notes.addAll(
      state.meetings.sessions.where(
        (s) =>
            !s.isTrashed &&
            _transcriptHits.contains(s.id) &&
            !found.contains(s.id),
      ),
    );
    for (final s in notes.take(6)) {
      hits.add(_noteHit(s, tx('Meeting notes')));
    }
    for (final n
        in state.docs.activeNotes
            .where((n) => has(n.title) || has(n.content))
            .take(4)) {
      hits.add(
        _Hit(
          group: tx('Documents'),
          icon: Icons.description_outlined,
          title: n.title.isEmpty ? tx('Untitled document') : n.title,
          subtitle: _snippet(n.content, q),
          run: () => shell.openNote(n.id),
        ),
      );
    }
    for (final t
        in state.tasks.actionItems
            .where((t) => has(t.title) || has(t.owner))
            .take(5)) {
      hits.add(
        _Hit(
          group: tx('Tasks'),
          icon: t.status == ActionItemStatus.done
              ? Icons.check_circle_outline_rounded
              : Icons.radio_button_unchecked_rounded,
          title: t.title,
          subtitle: t.owner,
          run: () => shell.goTo(AppDestination.tasks),
        ),
      );
    }
    for (final card
        in state.knowledge.knowledgeCards
            .where((k) => has(k.title) || has(k.body))
            .take(4)) {
      hits.add(
        _Hit(
          group: tx('Memory'),
          icon: Icons.lightbulb_outline_rounded,
          title: card.title,
          subtitle: _snippet(card.body, q),
          run: () => shell.goTo(AppDestination.memory),
        ),
      );
    }
    for (final person
        in state.knowledge.contacts
            .where((p) => has(p.name) || has(p.company))
            .take(3)) {
      hits.add(
        _Hit(
          group: tx('People'),
          icon: Icons.person_outline_rounded,
          title: person.name,
          subtitle: [
            person.role,
            person.company,
          ].where((s) => s.isNotEmpty).join(' · '),
          run: () => shell.goTo(AppDestination.memory),
        ),
      );
    }
    hits.addAll(actions.where((a) => has(a.title) || has(a.subtitle)));
    return hits;
  }

  _Hit _noteHit(SessionRecord s, String group) {
    final q = _q.toLowerCase();
    final overview = s.summary?.overview ?? '';
    final inTranscript =
        q.isNotEmpty &&
        !s.title.toLowerCase().contains(q) &&
        !overview.toLowerCase().contains(q) &&
        _transcriptHits.contains(s.id);
    final date = DateFormat(UiText.isChinese ? 'M月d日' : 'MMM d')
        .format(s.createdAt);
    return _Hit(
      group: group,
      icon: s.id == state.recording.activeLiveSessionId
          ? Icons.fiber_manual_record_rounded
          : Icons.sticky_note_2_outlined,
      title: s.title,
      subtitle: inTranscript
          ? '$date · ${tx('Said in the meeting')}'
          : [date, if (overview.isNotEmpty) _snippet(overview, q)].join(' · '),
      run: () => state.shell.openNote(s.id),
    );
  }

  /// A short excerpt of [text] around [q].
  static String _snippet(String text, String q) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final at = q.isEmpty ? -1 : flat.toLowerCase().indexOf(q);
    if (at < 0) return flat.length > 90 ? '${flat.substring(0, 90)}…' : flat;
    final start = (at - 30).clamp(0, flat.length);
    final end = (at + q.length + 60).clamp(0, flat.length);
    return '${start > 0 ? '…' : ''}${flat.substring(start, end)}${end < flat.length ? '…' : ''}';
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event, List<_Hit> hits) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown && hits.isNotEmpty) {
      setState(() => _selected = (_selected + 1) % hits.length);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && hits.isNotEmpty) {
      setState(() => _selected = (_selected - 1 + hits.length) % hits.length);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        hits.isNotEmpty) {
      _run(hits[_selected.clamp(0, hits.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final hits = _hits();
    final selected = hits.isEmpty ? -1 : _selected.clamp(0, hits.length - 1);
    final rows = <Widget>[];
    String? group;
    for (var i = 0; i < hits.length; i++) {
      final hit = hits[i];
      if (hit.group != group) {
        group = hit.group;
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: Text(
              group.toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.inkMuted,
              ),
            ),
          ),
        );
      }
      rows.add(
        _HitRow(
          hit: hit,
          query: _q,
          selected: i == selected,
          onTap: () => _run(hit),
          onHover: () {
            if (_selected != i) setState(() => _selected = i);
          },
        ),
      );
    }

    return Focus(
      onKeyEvent: (node, event) => _onKey(node, event, hits),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 14, 10),
            child: Row(
              children: [
                Icon(Icons.search_rounded, size: 22, color: c.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _query,
                    autofocus: true,
                    onChanged: _onChanged,
                    style: TextStyle(fontSize: 17, color: c.ink),
                    decoration: InputDecoration(
                      hintText: tx('Search notes, transcripts, docs, tasks…'),
                      hintStyle: TextStyle(fontSize: 17, color: c.inkMuted),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                    ),
                  ),
                ),
                _Kbd('Esc'),
              ],
            ),
          ),
          Divider(height: 1, color: c.border),
          Flexible(
            child: hits.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: VbEmptyState(
                      icon: Icons.search_off_rounded,
                      title: txf('Nothing matches "{0}"', [_q]),
                    ),
                  )
                : ListView(
                    controller: _scroll,
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 10),
                    children: rows,
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.border)),
            ),
            child: Row(
              children: [
                _Kbd('↑↓'),
                const SizedBox(width: 6),
                Text(
                  tx('Move'),
                  style: TextStyle(fontSize: VbFont.caption, color: c.inkMuted),
                ),
                const SizedBox(width: 14),
                const _Kbd.icon(Icons.keyboard_return_rounded),
                const SizedBox(width: 6),
                Text(
                  tx('Open'),
                  style: TextStyle(fontSize: VbFont.caption, color: c.inkMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HitRow extends StatelessWidget {
  const _HitRow({
    required this.hit,
    required this.query,
    required this.selected,
    required this.onTap,
    required this.onHover,
  });

  final _Hit hit;
  final String query;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onHover;

  /// [text] with the matched part of [query] emphasized.
  TextSpan _highlight(String text, TextStyle base, Color accent) {
    final at = query.isEmpty
        ? -1
        : text.toLowerCase().indexOf(query.toLowerCase());
    if (at < 0) return TextSpan(text: text, style: base);
    return TextSpan(
      style: base,
      children: [
        TextSpan(text: text.substring(0, at)),
        TextSpan(
          text: text.substring(at, at + query.length),
          style: TextStyle(color: accent, fontWeight: FontWeight.w700),
        ),
        TextSpan(text: text.substring(at + query.length)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return MouseRegion(
      onHover: (_) => onHover(),
      child: InkWell(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          margin: const EdgeInsets.symmetric(horizontal: 8),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: selected ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(VbRadius.md),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: selected ? c.surface : c.elevated,
                  borderRadius: BorderRadius.circular(VbRadius.sm),
                  border: Border.all(color: c.border),
                ),
                child: Icon(
                  hit.icon,
                  size: 16,
                  color: selected ? c.accent : c.inkSecondary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      _highlight(
                        hit.title,
                        TextStyle(
                          fontSize: VbFont.bodyStrong,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                        c.accent,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (hit.subtitle.isNotEmpty)
                      Text.rich(
                        _highlight(
                          hit.subtitle,
                          TextStyle(fontSize: VbFont.small, color: c.inkMuted),
                          c.accent,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 8),
                const _Kbd.icon(Icons.keyboard_return_rounded),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A keyboard key cap.
class _Kbd extends StatelessWidget {
  const _Kbd(this.label) : icon = null;

  const _Kbd.icon(IconData this.icon) : label = '';

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: c.border),
      ),
      child: icon != null
          ? Icon(icon, size: 13, color: c.inkSecondary)
          : Text(
              label,
              style: VoxbarTypography.mono(fontSize: 11, color: c.inkSecondary),
            ),
    );
  }
}
