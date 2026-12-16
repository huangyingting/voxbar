import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/audio_capture_service.dart';
import '../../services/live_transcription_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_setup_sheet.dart';
import 'cloud_ai.dart';
import 'workspace_diagnostics_sheet.dart';

/// Centered live & historical transcript modal for a single meeting note.
///
/// Uses [ValueListenableBuilder] on [AppState.live.partial] and
/// [AppState.live.levels] so interim captions and audio bars update
/// smoothly while speaking without triggering root-tree rebuilds.
class WorkspaceTranscriptSheet extends StatefulWidget {
  const WorkspaceTranscriptSheet({
    super.key,
    required this.state,
    required this.sessionId,
  });

  final AppState state;
  final String sessionId;

  static Future<void> show(
    BuildContext context,
    AppState state,
    String sessionId,
  ) {
    return VbModal.show<void>(
      context,
      maxWidth: 700,
      maxHeightFraction: 0.88,
      builder: (_) =>
          WorkspaceTranscriptSheet(state: state, sessionId: sessionId),
    );
  }

  @override
  State<WorkspaceTranscriptSheet> createState() =>
      _WorkspaceTranscriptSheetState();
}

class _WorkspaceTranscriptSheetState extends State<WorkspaceTranscriptSheet> {
  final TextEditingController _filterController = TextEditingController();
  String _filter = '';

  /// While reviewing a polished transcript: show only the changed lines.
  bool _changesOnly = false;

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  String _formatOffset(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  AppState get _state => widget.state;

  Future<void> _applyPolish() async {
    final meetings = _state.meetings;
    final sessionId = widget.sessionId;
    final before = await meetings.applyPolish(sessionId);
    if (!mounted) return;
    setState(() => _changesOnly = false);
    VbToast.show(
      context,
      tx('Transcript polished'),
      tone: VbTone.success,
      actionLabel: before == null ? null : tx('Undo'),
      onAction: before == null
          ? null
          : () => meetings.restoreTranscriptRevision(sessionId, before),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final state = widget.state;
        final strings = VoxStrings.of(state.settings.uiLocale);
        final isZh = state.settings.uiLocale.startsWith('zh');
        final allTurns = state.meetings.visibleTurnsForSession(
          widget.sessionId,
        );
        final q = _filter.trim().toLowerCase();
        final turns = q.isEmpty
            ? allTurns
            : allTurns
                  .where(
                    (t) =>
                        t.text.toLowerCase().contains(q) ||
                        t.speakerName.toLowerCase().contains(q),
                  )
                  .toList();
        final isLiveHere =
            state.recording.activeLiveSessionId == widget.sessionId;
        final isRecording =
            isLiveHere &&
            state.recording.activeLiveSession?.status ==
                SessionStatus.recording;
        final session = state.meetings.getSessionById(widget.sessionId);
        final candidate = isLiveHere ? null : session?.enhancementCandidate;
        final polished = {
          for (final t in candidate?.turns ?? const <TranscriptTurn>[])
            t.id: t.text,
        };
        final changed = {
          for (final t in allTurns)
            if (polished[t.id] != null && polished[t.id] != t.text) t.id,
        };
        final shown = candidate != null && _changesOnly
            ? turns.where((t) => changed.contains(t.id)).toList()
            : turns;

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          strings.gTranscript,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                            letterSpacing: -0.3,
                          ),
                        ),
                        if (allTurns.isNotEmpty)
                          VbStatusBadge(
                            label: '${allTurns.length}',
                            compact: true,
                          ),
                      ],
                    ),
                  ),
                  VbIconButton(
                    icon: Icons.bug_report_outlined,
                    tooltip: isZh ? '调试与录音检查' : 'Debug & Audio Inspector',
                    onPressed: () => WorkspaceDiagnosticsSheet.show(
                      context,
                      state,
                      sessionId: widget.sessionId,
                      initialTab: isLiveHere
                          ? DiagnosticsTab.pipeline
                          : DiagnosticsTab.audio,
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (allTurns.isNotEmpty) ...[
                    VbIconButton(
                      icon: Icons.copy_rounded,
                      tooltip: strings.gCopyMarkdown,
                      onPressed: () {
                        final text = allTurns
                            .map(
                              (t) =>
                                  '[${_formatOffset(t.startSeconds)}] ${t.speakerName}: ${t.text}',
                            )
                            .join('\n');
                        Clipboard.setData(ClipboardData(text: text));
                        VbToast.show(context, strings.gCopied);
                      },
                    ),
                    const SizedBox(width: 6),
                  ],
                  VbIconButton(
                    icon: Icons.close_rounded,
                    tooltip: isZh ? '关闭' : 'Close',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            if (!isLiveHere &&
                session != null &&
                (session.audioFilePath?.isNotEmpty ?? false))
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: WorkspaceSessionAudioStrip(
                  state: state,
                  session: session,
                  isZh: isZh,
                  onOpenDiagnostics: () => WorkspaceDiagnosticsSheet.show(
                    context,
                    state,
                    sessionId: widget.sessionId,
                    initialTab: DiagnosticsTab.audio,
                  ),
                ),
              ),
            if (isLiveHere && state.recording.liveAsrNeedsSetup)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.oliveSoft,
                    borderRadius: BorderRadius.circular(VbRadius.lg),
                    border: Border.all(color: colors.oliveBorder),
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 16,
                            color: colors.olive,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              isZh ? '尚未配置语音转写模型，正在仅记录音频。请下载本地语音模型或配置云端 STT。' : 'Speech model not configured yet. Set up an on-device speech model or Cloud STT to see live words.',
                              style: TextStyle(
                                fontSize: VbFont.label,
                                color: colors.ink,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                      VbButton(
                        label: isZh ? '去配置' : 'Setup',
                        variant: VbButtonVariant.secondary,
                        size: VbButtonSize.sm,
                        onPressed: () {
                          ModelSetupSheet.show(context, state);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            if (allTurns.isNotEmpty && session != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: candidate != null
                    ? _PolishReview(
                        providerName: candidate.engineLabel,
                        changed: changed.length,
                        total: allTurns.length,
                        changesOnly: _changesOnly,
                        onChangesOnly: (v) => setState(() => _changesOnly = v),
                        onDiscard: () {
                          setState(() => _changesOnly = false);
                          state.meetings.discardPolish(widget.sessionId);
                        },
                        onApply: _applyPolish,
                      )
                    : TranscriptCloudAiBar(
                        state: state,
                        session: session,
                        isLive: isLiveHere,
                      ),
              ),
            if (allTurns.length > 3)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: VbInput(
                  controller: _filterController,
                  onChanged: (v) => setState(() => _filter = v),
                  hint: isZh ? '筛选逐字稿…' : 'Filter transcript…',
                  prefixIcon: Icons.search_rounded,
                  showClear: true,
                  onClear: () => setState(() => _filter = ''),
                ),
              ),
            Divider(height: 1, color: colors.border),
            if (isLiveHere)
              _LiveInterimCaptionRow(
                state: state,
                isRecording: isRecording,
                isZh: isZh,
              ),
            Expanded(
              child: shown.isEmpty
                  ? VbEmptyState(
                      icon: q.isNotEmpty
                          ? Icons.search_off_rounded
                          : Icons.subtitles_outlined,
                      title: q.isNotEmpty
                          ? (isZh
                                ? '未找到匹配的逐字稿'
                                : 'No matching transcript lines')
                          : strings.gNoTranscriptYet,
                      actionLabel: q.isNotEmpty
                          ? (isZh ? '清除筛选' : 'Clear filter')
                          : null,
                      onAction: q.isNotEmpty
                          ? () {
                              _filterController.clear();
                              setState(() => _filter = '');
                            }
                          : null,
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                      itemCount: shown.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 14),
                      itemBuilder: (context, index) {
                        final turn = shown[index];
                        return _TranscriptTurnRow(
                          turn: turn,
                          timestamp: _formatOffset(turn.startSeconds),
                          polished: changed.contains(turn.id)
                              ? polished[turn.id]
                              : null,
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _LiveInterimCaptionRow extends StatelessWidget {
  const _LiveInterimCaptionRow({
    required this.state,
    required this.isRecording,
    required this.isZh,
  });

  final AppState state;
  final bool isRecording;
  final bool isZh;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return ValueListenableBuilder<LivePartialTranscript?>(
      valueListenable: state.live.partial,
      builder: (context, partial, _) {
        final text = partial?.text.trim() ?? '';
        final speaker = (partial?.speakerLabel ?? '').trim();
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          decoration: BoxDecoration(
            color: colors.oliveSoft.withAlpha(140),
            border: Border(bottom: BorderSide(color: colors.border)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: VbTicker(
                  size: _MiniLevelDots.size,
                  child: ValueListenableBuilder<AudioLevelsSnapshot>(
                    valueListenable: state.live.levels,
                    builder: (context, levels, _) => _MiniLevelDots(
                      level: isRecording
                          ? levels.combined.clamp(0.0, 1.0)
                          : 0.05,
                      color: isRecording ? colors.olive : colors.inkMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      speaker.isNotEmpty
                          ? speaker
                          : (isRecording
                                ? (isZh ? '实时聆听中…' : 'Listening live…')
                                : (isZh ? '已暂停' : 'Paused')),
                      style: TextStyle(
                        fontSize: VbFont.caption,
                        fontWeight: FontWeight.w600,
                        color: colors.olive,
                      ),
                    ),
                    if (text.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        text,
                        style: TextStyle(
                          fontSize: VbFont.reading,
                          height: 1.45,
                          fontStyle: (partial?.isInterimResult ?? false)
                              ? FontStyle.italic
                              : FontStyle.normal,
                          color: colors.ink,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TranscriptTurnRow extends StatelessWidget {
  const _TranscriptTurnRow({
    required this.turn,
    required this.timestamp,
    this.polished,
  });

  final TranscriptTurn turn;
  final String timestamp;

  /// The line's polished text under review, shown as a word diff.
  final String? polished;

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              turn.speakerName,
              style: TextStyle(
                fontSize: VbFont.label,
                fontWeight: FontWeight.w600,
                color: colors.ink,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              timestamp,
              style: VoxbarTypography.mono(
                fontSize: VbFont.caption,
                fontWeight: FontWeight.w400,
                color: colors.inkMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (polished != null)
          Text.rich(
            TextSpan(
              children: [
                for (final (op, text) in _wordDiff(turn.text, polished!))
                  switch (op) {
                    _Diff.same => TextSpan(text: text),
                    _Diff.removed => TextSpan(
                      text: text,
                      style: TextStyle(
                        color: colors.liveRed.withAlpha(190),
                        decoration: TextDecoration.lineThrough,
                        decorationColor: colors.liveRed.withAlpha(190),
                      ),
                    ),
                    _Diff.added => TextSpan(
                      text: text,
                      style: TextStyle(
                        color: colors.ink,
                        fontWeight: FontWeight.w600,
                        backgroundColor: colors.accentSoft,
                      ),
                    ),
                  },
              ],
            ),
            style: TextStyle(
              fontSize: VbFont.reading,
              height: 1.55,
              color: colors.inkSecondary,
            ),
          )
        else
          SelectableText(
            turn.text,
            style: TextStyle(
              fontSize: VbFont.reading,
              height: 1.55,
              color: colors.inkSecondary,
            ),
          ),
        if (turn.translatedText.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: colors.questionBlue.withAlpha(120),
                  width: 2,
                ),
              ),
            ),
            child: SelectableText(
              turn.translatedText,
              style: TextStyle(
                fontSize: VbFont.bodyStrong,
                height: 1.5,
                color: colors.ink,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _MiniLevelDots extends StatelessWidget {
  const _MiniLevelDots({required this.level, required this.color});

  /// Three 3 px bars 2 px apart, up to 14 px tall.
  static const Size size = Size(15, 14);

  final double level;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final bars = [
      (0.35 + level * 0.65).clamp(0.25, 1.0),
      (0.55 + level * 0.95).clamp(0.30, 1.0),
      (0.30 + level * 0.75).clamp(0.25, 1.0),
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Stepped, not tweened: 4 frames a second instead of ~35.
        for (final h in bars)
          Container(
            width: 3,
            height: 4 + (h * 10),
            margin: const EdgeInsets.only(right: 2),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }
}

/// The transcript's Cloud AI actions: translate and polish. Where the
/// polished transcript cannot be reviewed in place, [onReview] opens it.
class TranscriptCloudAiBar extends StatelessWidget {
  const TranscriptCloudAiBar({
    super.key,
    required this.state,
    required this.session,
    required this.isLive,
    this.onReview,
  });

  final AppState state;
  final SessionRecord session;
  final bool isLive;
  final VoidCallback? onReview;

  static const _languages = [
    ('English', 'English'),
    ('Chinese (Simplified)', '简体中文'),
    ('Spanish', 'Español'),
    ('French', 'Français'),
    ('German', 'Deutsch'),
    ('Japanese', '日本語'),
    ('Korean', '한국어'),
    ('Portuguese', 'Português'),
    ('Italian', 'Italiano'),
    ('Russian', 'Русский'),
    ('Arabic', 'العربية'),
    ('Hindi', 'हिन्दी'),
  ];

  static String _nativeName(String language) =>
      _languages.where((l) => l.$1 == language).firstOrNull?.$2 ?? language;

  static String _percent(double progress) => '${(progress * 100).round()}%';

  Future<void> _translate(BuildContext context, String language) async {
    final provider = await CloudAi.ensure(
      context,
      state,
      feature: CloudAiFeature.translate,
      sessionId: session.id,
    );
    if (provider == null) return;
    try {
      await state.meetings.translateTranscript(session.id, language);
    } catch (e) {
      if (context.mounted) {
        VbToast.show(context, CloudAi.errorText(e), tone: VbTone.danger);
      }
    }
  }

  Future<void> _polish(BuildContext context) async {
    final provider = await CloudAi.ensure(
      context,
      state,
      feature: CloudAiFeature.polish,
      sessionId: session.id,
    );
    if (provider == null) return;
    try {
      final changed = await state.meetings.polishTranscript(session.id);
      if (!context.mounted) return;
      if (changed == 0) {
        VbToast.show(
          context,
          tx('Already clean. Nothing to polish.'),
          tone: VbTone.success,
        );
      } else {
        onReview?.call();
      }
    } catch (e) {
      if (context.mounted) {
        VbToast.show(context, CloudAi.errorText(e), tone: VbTone.danger);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = session.translationTarget;
    final lastLanguage = state.settings.translationLanguage;
    final translating = state.meetings.translationProgress(session.id);
    final polishing = state.meetings.polishProgress(session.id);
    final ordered = [
      ..._languages.where((l) => l.$1 == lastLanguage),
      ..._languages.where((l) => l.$1 != lastLanguage),
    ];
    final translate = VbMenuButton<String>(
      tooltip: tx('Translate the transcript'),
      items: [
        for (final (english, native) in ordered)
          VbMenuItem(
            value: english,
            label: native,
            subtitle: english == native ? null : tx(english),
            icon: english == current ? Icons.check_rounded : null,
          ),
        if (current.isNotEmpty)
          VbMenuItem(
            value: '',
            label: tx('Hide translation'),
            icon: Icons.visibility_off_outlined,
            dividerBefore: true,
          ),
      ],
      onSelected: (language) => language.isEmpty
          ? state.meetings.clearSessionTranslations(session.id)
          : _translate(context, language),
      child: IgnorePointer(
        child: CloudAiPill(
          icon: CloudAiFeature.translate.icon,
          label: translating != null
              ? txf('Translating {0}', [_percent(translating)])
              : current.isEmpty
              ? tx('Translate')
              : _nativeName(current),
          busy: translating != null,
          active: current.isNotEmpty,
          trailingIcon: Icons.expand_more_rounded,
          onTap: () {},
        ),
      ),
    );
    final candidate = isLive ? null : session.enhancementCandidate;
    final polish = candidate != null && onReview != null
        ? CloudAiPill(
            icon: CloudAiFeature.polish.icon,
            label: tx('Review polish'),
            active: true,
            onTap: onReview,
          )
        : CloudAiPill(
            icon: CloudAiFeature.polish.icon,
            label: polishing != null
                ? txf('Polishing {0}', [_percent(polishing)])
                : tx('Polish'),
            busy: polishing != null,
            tooltip: isLive
                ? tx('Available when the recording stops')
                : tx(CloudAiFeature.polish.caption),
            onTap: isLive ? null : () => _polish(context),
          );
    return Align(
      alignment: Alignment.centerLeft,
      child: Wrap(spacing: 8, runSpacing: 8, children: [translate, polish]),
    );
  }
}

/// Review bar for a polished transcript: what changed, apply or discard.
class _PolishReview extends StatelessWidget {
  const _PolishReview({
    required this.providerName,
    required this.changed,
    required this.total,
    required this.changesOnly,
    required this.onChangesOnly,
    required this.onDiscard,
    required this.onApply,
  });

  final String providerName;
  final int changed;
  final int total;
  final bool changesOnly;
  final ValueChanged<bool> onChangesOnly;
  final VoidCallback onDiscard;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(VbRadius.xl),
        border: Border.all(color: c.questionBlue.withAlpha(60)),
        gradient: LinearGradient(
          colors: [c.accentSoft, c.questionBlue.withAlpha(c.isDark ? 34 : 20)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CloudAiGlyph(size: 30, icon: CloudAiFeature.polish.icon),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      txf('{0} of {1} lines polished', [changed, total]),
                      style: TextStyle(
                        fontSize: VbFont.bodyStrong,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    Text(
                      txf('By {0} · review the changes below', [providerName]),
                      style: TextStyle(
                        fontSize: VbFont.caption,
                        color: c.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              VbChip(
                label: tx('Changes only'),
                icon: Icons.filter_list_rounded,
                compact: true,
                selected: changesOnly,
                onTap: () => onChangesOnly(!changesOnly),
              ),
              Wrap(
                spacing: 6,
                children: [
                  VbButton(
                    label: tx('Discard'),
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.sm,
                    onPressed: onDiscard,
                  ),
                  VbButton(
                    label: tx('Apply changes'),
                    icon: Icons.check_rounded,
                    variant: VbButtonVariant.accent,
                    size: VbButtonSize.sm,
                    onPressed: onApply,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _Diff { same, removed, added }

/// Word-level diff of [before] and [after] (CJK by character). Each run
/// of changes reads as "old new": the removed words, then the added ones.
List<(_Diff, String)> _wordDiff(String before, String after) {
  final token = RegExp(
    r'\s+|[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]|[\p{L}\p{N}_]+|.',
    unicode: true,
  );
  final a = [for (final m in token.allMatches(before)) m[0]!];
  final b = [for (final m in token.allMatches(after)) m[0]!];
  // Longest common subsequence, filled from the end.
  final lcs = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] > lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final out = <(_Diff, String)>[];
  void add(_Diff op, String text) {
    if (text.isEmpty) return;
    if (out.isNotEmpty && out.last.$1 == op) {
      out.last = (op, out.last.$2 + text);
    } else {
      out.add((op, text));
    }
  }

  var removed = StringBuffer();
  var added = StringBuffer();
  void flush() {
    final old = removed.toString();
    final now = added.toString();
    removed = StringBuffer();
    added = StringBuffer();
    if (old.isEmpty && now.isEmpty) return;
    final edges = now.isEmpty ? old : now;
    if (RegExp(r'^\s').hasMatch(edges) || RegExp(r'^\s').hasMatch(old)) {
      add(_Diff.same, ' ');
    }
    add(_Diff.removed, old.trim());
    if (old.trim().isNotEmpty && now.trim().isNotEmpty) add(_Diff.same, ' ');
    add(_Diff.added, now.trim());
    if (RegExp(r'\s$').hasMatch(edges) || RegExp(r'\s$').hasMatch(old)) {
      add(_Diff.same, ' ');
    }
  }

  var i = 0, j = 0;
  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] == b[j]) {
      flush();
      add(_Diff.same, a[i]);
      i++;
      j++;
    } else if (j >= b.length ||
        (i < a.length && lcs[i + 1][j] >= lcs[i][j + 1])) {
      removed.write(a[i++]);
    } else {
      added.write(b[j++]);
    }
  }
  flush();
  return out;
}
