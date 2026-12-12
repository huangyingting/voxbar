import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/audio_capture_service.dart';
import '../../services/live_transcription_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_setup_sheet.dart';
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

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final state = widget.state;
        final strings = VoxStrings.of(state.settings.uiLocale);
        final isZh = state.settings.uiLocale.startsWith('zh');
        final allTurns = state.meetings.turnsForSession(widget.sessionId);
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
                    borderRadius: BorderRadius.circular(12),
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
                              isZh
                                  ? '尚未配置语音转写模型，正在仅记录音频。请下载本地 Whisper 或配置云端 STT。'
                                  : 'Speech model not configured yet. Set up on-device Whisper or Cloud STT to see live words.',
                              style: TextStyle(
                                fontSize: 12.5,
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
                          ModelSetupSheet.show(
                            context,
                            state,
                            focus: ModelSetupFocus.stt,
                          );
                        },
                      ),
                    ],
                  ),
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
              child: turns.isEmpty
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
                      itemCount: turns.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 14),
                      itemBuilder: (context, index) {
                        final turn = turns[index];
                        return _TranscriptTurnRow(
                          turn: turn,
                          timestamp: _formatOffset(turn.startSeconds),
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
    final colors = context.voxColors;
    return ValueListenableBuilder<LivePartialTranscript?>(
      valueListenable: state.live.partial,
      builder: (context, partial, _) {
        return ValueListenableBuilder<AudioLevelsSnapshot>(
          valueListenable: state.live.levels,
          builder: (context, levels, _) {
            final text = partial?.text.trim() ?? '';
            final speaker = (partial?.speakerLabel ?? '').trim();
            final level = levels.combined.clamp(0.0, 1.0);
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
                    child: _MiniLevelDots(
                      level: isRecording ? level : 0.05,
                      color: isRecording ? colors.olive : colors.inkMuted,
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
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: colors.olive,
                          ),
                        ),
                        if (text.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            text,
                            style: TextStyle(
                              fontSize: 14,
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
      },
    );
  }
}

class _TranscriptTurnRow extends StatelessWidget {
  const _TranscriptTurnRow({required this.turn, required this.timestamp});

  final TranscriptTurn turn;
  final String timestamp;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              turn.speakerName,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.ink,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              timestamp,
              style: VoxbarTypography.mono(
                fontSize: 11.5,
                fontWeight: FontWeight.w400,
                color: colors.inkMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        SelectableText(
          turn.text,
          style: TextStyle(
            fontSize: 14,
            height: 1.55,
            color: colors.inkSecondary,
          ),
        ),
        if (turn.translatedText.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            turn.translatedText,
            style: TextStyle(fontSize: 13, height: 1.45, color: colors.olive),
          ),
        ],
      ],
    );
  }
}

class _MiniLevelDots extends StatelessWidget {
  const _MiniLevelDots({required this.level, required this.color});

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
        for (final h in bars)
          AnimatedContainer(
            duration: const Duration(milliseconds: 120),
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
