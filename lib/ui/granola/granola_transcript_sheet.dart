import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/audio_capture_service.dart';
import '../../services/live_transcription_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../widgets/model_setup_sheet.dart';

/// Folded live & historical transcript sheet for a single meeting note.
///
/// Uses [ValueListenableBuilder] on [AppState.livePartialNotifier] and
/// [AppState.liveAudioLevelsNotifier] so interim captions and audio bars update
/// smoothly while speaking without triggering root-tree rebuilds.
class GranolaTranscriptSheet extends StatefulWidget {
  const GranolaTranscriptSheet({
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
    final colors = context.voxColors;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: colors.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => FractionallySizedBox(
        heightFactor: 0.84,
        child: GranolaTranscriptSheet(state: state, sessionId: sessionId),
      ),
    );
  }

  @override
  State<GranolaTranscriptSheet> createState() => _GranolaTranscriptSheetState();
}

class _GranolaTranscriptSheetState extends State<GranolaTranscriptSheet> {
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
        final allTurns = state.turnsForSession(widget.sessionId);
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
        final isLiveHere = state.activeLiveSessionId == widget.sessionId;
        final isRecording = isLiveHere &&
            state.activeLiveSession?.status == SessionStatus.recording;

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 16, 12),
              child: Row(
                children: [
                  Text(
                    strings.gTranscript,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (allTurns.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colors.elevated,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${allTurns.length}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: colors.inkSecondary,
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (allTurns.isNotEmpty)
                    IconButton(
                      tooltip: strings.gCopyMarkdown,
                      onPressed: () {
                        final text = allTurns
                            .map((t) =>
                                '[${_formatOffset(t.startSeconds)}] ${t.speakerName}: ${t.text}')
                            .join('\n');
                        Clipboard.setData(ClipboardData(text: text));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(strings.gCopied),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      },
                      icon: Icon(
                        Icons.copy_rounded,
                        size: 18,
                        color: colors.inkSecondary,
                      ),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: colors.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (isLiveHere && state.liveAsrNeedsSetup)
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
                  child: Row(
                    children: [
                      Icon(
                        Icons.graphic_eq_rounded,
                        size: 16,
                        color: colors.olive,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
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
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () {
                          ModelSetupSheet.show(
                            context,
                            state,
                            focus: ModelSetupFocus.stt,
                          );
                        },
                        child: Text(
                          isZh ? '去配置' : 'Setup',
                          style: TextStyle(
                            color: colors.olive,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (allTurns.length > 3)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: TextField(
                  controller: _filterController,
                  onChanged: (v) => setState(() => _filter = v),
                  style: TextStyle(fontSize: 13.5, color: colors.ink),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: isZh ? '筛选逐字稿…' : 'Filter transcript…',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 17,
                      color: colors.inkMuted,
                    ),
                    suffixIcon: _filter.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              _filterController.clear();
                              setState(() => _filter = '');
                            },
                            icon: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: colors.inkMuted,
                            ),
                          ),
                  ),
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
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              q.isNotEmpty
                                  ? (isZh
                                      ? '未找到匹配的逐字稿'
                                      : 'No matching transcript lines')
                                  : strings.gNoTranscriptYet,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.5,
                                color: colors.inkMuted,
                              ),
                            ),
                            if (q.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              TextButton.icon(
                                onPressed: () {
                                  _filterController.clear();
                                  setState(() => _filter = '');
                                },
                                icon: const Icon(
                                  Icons.filter_alt_off_rounded,
                                  size: 16,
                                ),
                                label: Text(isZh ? '清除筛选' : 'Clear filter'),
                              ),
                            ],
                          ],
                        ),
                      ),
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
      valueListenable: state.livePartialNotifier,
      builder: (context, partial, _) {
        return ValueListenableBuilder<AudioLevelsSnapshot>(
          valueListenable: state.liveAudioLevelsNotifier,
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
  const _TranscriptTurnRow({
    required this.turn,
    required this.timestamp,
  });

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
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: colors.olive,
            ),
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
