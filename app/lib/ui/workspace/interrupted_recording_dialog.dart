import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/integration_models.dart';
import '../../services/wav_waveform_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

/// TalkBar's "Recording interrupted" prompt for a note that a crash or
/// force-quit stopped. The recording's waveform runs up to the moment it
/// stopped; continuing is the obvious next step, finishing (with AI notes)
/// or keeping it for later are the alternatives.
class InterruptedRecordingDialog extends StatefulWidget {
  const InterruptedRecordingDialog({
    super.key,
    required this.state,
    required this.checkpoint,
  });

  final AppState state;
  final RecoverableSessionCheckpoint checkpoint;

  static Future<void> show(
    BuildContext context,
    AppState state,
    RecoverableSessionCheckpoint checkpoint,
  ) => VbModal.show<void>(
    context,
    maxWidth: 460,
    barrierDismissible: false,
    builder: (_) =>
        InterruptedRecordingDialog(state: state, checkpoint: checkpoint),
  );

  @override
  State<InterruptedRecordingDialog> createState() =>
      _InterruptedRecordingDialogState();
}

class _InterruptedRecordingDialogState
    extends State<InterruptedRecordingDialog> {
  static const _recordedBars = 56;
  static const _ghostBars = 16;

  List<double>? _peaks;
  String? _busy;

  String get _sessionId => widget.checkpoint.sessionId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final meetings = widget.state.meetings;
    await meetings.ensureTurnsLoaded([_sessionId]);
    final session = meetings.getSessionById(_sessionId);
    final audio = session?.audioFilePath ?? widget.checkpoint.audioPath;
    final real = audio == null || audio.isEmpty
        ? null
        : await WavWaveformService.extractEnvelope(
            audio,
            bucketCount: _recordedBars,
          );
    final peaks =
        real?.peaks ??
        _speechShape(
          WavWaveformService.syntheticEnvelopeForTurns(
            meetings.turnsForSession(_sessionId),
            session?.durationSeconds ?? widget.checkpoint.durationSeconds,
            bucketCount: _recordedBars,
          ).peaks,
        );
    if (!mounted) return;
    setState(() {
      // A quiet continuation after the cut: where the recording would be.
      _peaks = [
        ...peaks,
        for (var i = 0; i < _ghostBars; i++)
          0.18 + 0.12 * math.sin(i * 1.7).abs(),
      ];
    });
  }

  /// Without audio on disk, the transcript only tells where speech was:
  /// give it a speech-like texture (deterministic) so it reads as a
  /// recording rather than flat blocks.
  static List<double> _speechShape(List<double> coverage) => [
    for (var i = 0; i < coverage.length; i++)
      (0.25 + 0.75 * coverage[i]) *
          (0.35 +
              0.65 * (0.5 + 0.5 * math.sin(i * 2.3) * math.cos(i * 0.7)).abs()),
  ];

  Future<void> _decide(String action, Future<void> Function() run) async {
    if (_busy != null) return;
    setState(() => _busy = action);
    try {
      await run();
    } finally {
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final recording = widget.state.recording;
    final zh = widget.state.settings.uiLocale.startsWith('zh');
    final session = widget.state.meetings.getSessionById(_sessionId);
    final turns = widget.state.meetings.turnsForSession(_sessionId);
    final seconds =
        session?.durationSeconds ?? widget.checkpoint.durationSeconds;
    final stoppedAt =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final title = session?.title ?? widget.checkpoint.title;
    final lastLine = turns.isEmpty ? '' : turns.last.text.trim();
    final warning = vbTonePalette(c, VbTone.warning);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Hero: the recording, cut where it stopped.
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: warning.border.withAlpha(90)),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [warning.bg, c.canvas],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    VbStatusBadge(
                      label: tx('Interrupted'),
                      tone: VbTone.warning,
                      showDot: true,
                      compact: true,
                    ),
                    const Spacer(),
                    Text(
                      DateFormat(zh ? 'M月d日 HH:mm' : 'MMM d · h:mm a')
                          .format(widget.checkpoint.savedAt),
                      style: TextStyle(
                        fontSize: VbFont.caption,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 74,
                  child: _peaks == null
                      ? const SizedBox.shrink()
                      : VbWaveform(
                          peaks: _peaks!,
                          height: 52,
                          cutAt: _recordedBars / (_recordedBars + _ghostBars),
                          cutLabel: txf('Stopped at {0}', [stoppedAt]),
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            tx('Recording interrupted'),
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: c.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text.rich(
            TextSpan(
              style: TextStyle(
                fontSize: VbFont.bodyStrong,
                height: 1.45,
                color: c.inkSecondary,
              ),
              children: [
                TextSpan(text: tx('VoxBar closed while recording')),
                TextSpan(
                  text: ' $title',
                  style: TextStyle(fontWeight: FontWeight.w600, color: c.ink),
                ),
                TextSpan(text: tx('. Everything up to then is saved.')),
              ],
            ),
          ),
          if (lastLine.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: c.accent, width: 2.5)),
              ),
              child: Text(
                '“$lastLine”',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: VbFont.label,
                  height: 1.45,
                  color: c.inkMuted,
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          VbButton(
            label: tx('Continue recording'),
            icon: Icons.mic_rounded,
            variant: VbButtonVariant.accent,
            size: VbButtonSize.lg,
            fullWidth: true,
            loading: _busy == 'continue',
            onPressed: _busy != null
                ? null
                : () => _decide('continue', () async {
                    await recording.continueInterruptedSession(_sessionId);
                    widget.state.openSessionDetail(_sessionId);
                  }),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) {
              final finish = VbChoiceCard(
                icon: Icons.auto_awesome_rounded,
                title: tx('Finish & write notes'),
                caption: tx('Close it and summarize'),
                tone: VbTone.accent,
                busy: _busy == 'finish',
                onPressed: _busy != null
                    ? null
                    : () => _decide(
                        'finish',
                        () => recording.finishInterruptedSession(
                          _sessionId,
                          summarize: true,
                        ),
                      ),
              );
              final keep = VbChoiceCard(
                icon: Icons.bookmark_rounded,
                title: tx('Keep for later'),
                caption: tx('Continue it any time'),
                busy: _busy == 'keep',
                onPressed: _busy != null
                    ? null
                    : () => _decide(
                        'keep',
                        () => recording.finishInterruptedSession(
                          _sessionId,
                          summarize: false,
                        ),
                      ),
              );
              if (box.maxWidth < 360) {
                return Column(
                  children: [finish, const SizedBox(height: 8), keep],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: finish),
                    const SizedBox(width: 10),
                    Expanded(child: keep),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 6),
          Center(
            child: VbButton(
              label: tx('Decide later'),
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              onPressed: _busy != null
                  ? null
                  : () => _decide('later', () async {
                      recording.deferInterruptedSession(_sessionId);
                    }),
            ),
          ),
        ],
      ),
    );
  }
}
