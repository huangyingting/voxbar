import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/live_transcription_service.dart';
import '../../l10n/ui_text.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_primitives.dart';

/// Floating Compact Session Bar HUD that stays accessible
/// while navigating other sections during a live recording.
class CompactSessionBar extends StatelessWidget {
  const CompactSessionBar({
    super.key,
    required this.state,
    required this.session,
    this.onExpand,
  });

  final AppState state;
  final SessionRecord session;
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final isRecording = session.status == SessionStatus.recording;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isNarrow = screenWidth < 460;
    final maxWidth = math.min(540.0, math.max(200.0, screenWidth - 24));
    final statusLabel = isRecording
        ? strings.compactRecording
        : strings.compactPaused;
    final expandCallback = onExpand ?? state.openLiveSessionView;
    final btnConstraints = isNarrow
        ? const BoxConstraints(minWidth: 32, minHeight: 32)
        : null;
    final btnPadding = isNarrow ? const EdgeInsets.all(6) : null;

    return Semantics(
      container: true,
      liveRegion: true,
      label: '${session.title}, $statusLabel',
      child: Material(
        elevation: 10,
        borderRadius: BorderRadius.circular(20),
        color: c.ink,
        child: Container(
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: EdgeInsets.symmetric(
            horizontal: isNarrow ? 10 : 14,
            vertical: isNarrow ? 8 : 10,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: c.accent.withAlpha(110)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: isRecording ? c.liveRed : c.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: InkWell(
                      onTap: expandCallback,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            session.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.surface,
                              fontWeight: FontWeight.w700,
                              fontSize: VbFont.body,
                            ),
                          ),
                          // Elapsed time and meters tick several times a
                          // second: rebuild and redraw only this line.
                          Builder(
                            builder: (context) {
                              final style = TextStyle(
                                color: c.surface.withAlpha(185),
                                fontSize: 11,
                              );
                              String line(String elapsed, int mic, int sys) =>
                                  isNarrow
                                  ? '$statusLabel · $elapsed'
                                  : '$statusLabel · $elapsed · ${txf('Mic {0}% / Sys {1}%', [mic, sys])}';
                              final widest = VbTicker.textSize(
                                context,
                                line('00m 00s', 100, 100),
                                style,
                              );
                              // Never wider than the bar: a sized box keeps
                              // within what its parent allows.
                              return VbTicker(
                                size: widest,
                                child: ListenableBuilder(
                                  listenable: Listenable.merge([
                                    state.live.elapsedSeconds,
                                    state.live.levels,
                                  ]),
                                  builder: (context, _) {
                                    final levels = state.live.levels.value;
                                    return Text(
                                      line(
                                        SessionRecord.formatDurationLabel(
                                          state.live.elapsedSeconds.value,
                                        ),
                                        (levels.mic.clamp(0.0, 1.0) * 100)
                                            .round(),
                                        (levels.system.clamp(0.0, 1.0) * 100)
                                            .round(),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: style,
                                    );
                                  },
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(width: isNarrow ? 4 : 10),
                  IconButton(
                    tooltip: state.live.isMicMuted
                        ? (strings.isChinese ? '取消静音' : 'Unmute Mic')
                        : (strings.isChinese ? '静音麦克风' : 'Mute Mic'),
                    visualDensity: VisualDensity.compact,
                    padding: btnPadding,
                    constraints: btnConstraints,
                    onPressed: state.recording.toggleMicMute,
                    icon: Icon(
                      state.live.isMicMuted
                          ? Icons.mic_off_rounded
                          : Icons.mic_rounded,
                      size: 18,
                      color: state.live.isMicMuted ? c.liveRed : c.surface,
                    ),
                  ),
                  IconButton(
                    tooltip: strings.compactMark,
                    visualDensity: VisualDensity.compact,
                    padding: btnPadding,
                    constraints: btnConstraints,
                    onPressed: () {
                      final at = SessionRecord.formatDurationLabel(
                        state.live.elapsedSeconds.value,
                      );
                      state.recording.addSessionMarker(
                        session.id,
                        label: strings.isChinese
                            ? '重点标记 $at'
                            : 'Key moment at $at',
                      );
                    },
                    icon: Icon(Icons.flag_outlined, size: 18, color: c.accent),
                  ),
                  IconButton(
                    tooltip: isRecording
                        ? strings.pocketPause
                        : strings.pocketResume,
                    visualDensity: VisualDensity.compact,
                    padding: btnPadding,
                    constraints: btnConstraints,
                    onPressed: state.recording.pauseOrResumeLiveSession,
                    icon: Icon(
                      isRecording
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 19,
                      color: c.surface,
                    ),
                  ),
                  IconButton(
                    tooltip: strings.compactStop,
                    visualDensity: VisualDensity.compact,
                    padding: btnPadding,
                    constraints: btnConstraints,
                    onPressed: state.recording.stopLiveSession,
                    icon: Icon(
                      Icons.stop_circle_outlined,
                      size: 19,
                      color: c.liveRed,
                    ),
                  ),
                  if (!isNarrow)
                    IconButton(
                      tooltip: strings.compactExpand,
                      visualDensity: VisualDensity.compact,
                      onPressed: expandCallback,
                      icon: Icon(
                        Icons.open_in_full_rounded,
                        size: 16,
                        color: c.surface.withAlpha(200),
                      ),
                    ),
                ],
              ),
              ValueListenableBuilder<LivePartialTranscript?>(
                valueListenable: state.live.partial,
                builder: (context, partial, _) {
                  if (partial == null || partial.text.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface.withAlpha(24),
                        borderRadius: BorderRadius.circular(VbRadius.md),
                      ),
                      child: Text(
                        '${partial.speakerLabel.isNotEmpty ? "${partial.speakerLabel}: " : ""}${partial.text}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.surface.withAlpha(235),
                          fontSize: VbFont.small,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
