import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../widgets/model_setup_sheet.dart';
import 'new_session_dialog.dart';

/// Minimalist mobile-first Home screen.
///
/// Focuses strictly on the three things users actually reach for:
///   1. Model readiness status (1-tap download/setup when missing)
///   2. Primary Record button (with missing-model check before starting)
///   3. Recent Sessions (max 5 clean rows + "See all")
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.state});

  final AppState state;

  Future<void> _handleRecordTap(BuildContext context) async {
    if (state.isRecording) {
      state.openLiveSessionView();
      return;
    }
    final readiness = state.modelReadiness;
    if (!readiness.sttReady) {
      final proceed = await ModelSetupSheet.show(
        context,
        state,
        focus: ModelSetupFocus.stt,
        allowContinueAnyway: true,
      );
      if (proceed != true || !context.mounted) return;
    }
    await state.quickStartPocketRecording();
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final readiness = state.modelReadiness;
    final isCompact = MediaQuery.sizeOf(context).width < 600;

    final recent = state.sessions
        .where((s) => s.status != SessionStatus.scheduled)
        .take(5)
        .toList();

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        isCompact ? 16 : 24,
        isCompact ? 12 : 20,
        isCompact ? 16 : 24,
        32,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Compact Model Readiness Banner / Status Pill
              _ModelStatusStrip(
                state: state,
                readiness: readiness,
                strings: strings,
              ),
              const SizedBox(height: 16),

              // 2. Primary Hero Record Card
              _RecordHeroCard(
                state: state,
                readiness: readiness,
                strings: strings,
                durationText: _formatDuration(state.recordingDuration),
                onRecordTap: () => _handleRecordTap(context),
                onNewSession: () => NewSessionDialog.show(context, state),
                onAskAi: () => state.navigateTo(AppSection.chats),
              ),
              const SizedBox(height: 24),

              // 3. Recent Sessions Header
              Row(
                children: [
                  Text(
                    strings.homeRecentSessions,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => state.navigateTo(AppSection.sessions),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: c.accent,
                    ),
                    child: Text(
                      strings.homeSeeAll,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // 4. Recent Sessions List (max 5 clean rows)
              if (recent.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 28,
                  ),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: c.border),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.mic_none_rounded,
                        size: 28,
                        color: c.textMuted,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        strings.homeNoSessions,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: c.textSecondary,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: c.border),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < recent.length; i++) ...[
                        _RecentSessionRow(
                          session: recent[i],
                          firstTurnText: state
                                  .turnsForSession(recent[i].id)
                                  .isNotEmpty
                              ? state.turnsForSession(recent[i].id).first.text
                              : '',
                          onTap: () => state.openSession(recent[i].id),
                        ),
                        if (i < recent.length - 1)
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: c.border,
                          ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModelStatusStrip extends StatelessWidget {
  const _ModelStatusStrip({
    required this.state,
    required this.readiness,
    required this.strings,
  });

  final AppState state;
  final ModelReadinessReport readiness;
  final VoxStrings strings;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final allReady = readiness.allReady;
    final focus = !readiness.sttReady
        ? ModelSetupFocus.stt
        : (!readiness.llmReady ? ModelSetupFocus.llm : ModelSetupFocus.both);

    final accentColor = allReady ? c.success : c.warning;
    final summaryText = allReady
        ? '${readiness.sttSourceLabel} · ${readiness.llmSourceLabel}'
        : (strings.isChinese
            ? '缺省本地模型尚未就绪 — 点击下载或配置云端模型'
            : 'Default on-device model not ready — tap to download or configure cloud');

    return Material(
      color: accentColor.withValues(alpha: allReady ? 0.08 : 0.12),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => ModelSetupSheet.show(context, state, focus: focus),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: accentColor.withValues(alpha: allReady ? 0.22 : 0.35),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: accentColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  summaryText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: allReady ? c.textPrimary : c.warning,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                allReady
                    ? (strings.isChinese ? '切换' : 'Models')
                    : strings.configureModel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: accentColor,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right_rounded,
                size: 16,
                color: accentColor,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecordHeroCard extends StatelessWidget {
  const _RecordHeroCard({
    required this.state,
    required this.readiness,
    required this.strings,
    required this.durationText,
    required this.onRecordTap,
    required this.onNewSession,
    required this.onAskAi,
  });

  final AppState state;
  final ModelReadinessReport readiness;
  final VoxStrings strings;
  final String durationText;
  final VoidCallback onRecordTap;
  final VoidCallback onNewSession;
  final VoidCallback onAskAi;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final recording = state.isRecording;
    final buttonColor = recording ? c.danger : c.accent;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: recording
              ? c.danger.withValues(alpha: 0.45)
              : c.border,
        ),
        boxShadow: [
          BoxShadow(
            color: buttonColor.withValues(alpha: 0.08),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          // Circular Hero Record Button
          Semantics(
            button: true,
            label: recording ? strings.pocketOpenLive : strings.tapToRecord,
            child: InkWell(
              onTap: onRecordTap,
              customBorder: const CircleBorder(),
              child: Container(
                width: 82,
                height: 82,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: recording
                        ? [c.danger, c.danger.withValues(alpha: 0.8)]
                        : [c.accent, c.accentHover],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: buttonColor.withValues(alpha: 0.32),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Icon(
                  recording ? Icons.graphic_eq_rounded : Icons.mic_rounded,
                  size: 34,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Primary CTA Title
          Text(
            recording
                ? '${state.isPaused ? strings.pocketPausedNow : strings.pocketRecordingNow} · $durationText'
                : strings.tapToRecord,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: recording ? c.danger : c.textPrimary,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 4),

          // Active Speech Engine Caption
          Text(
            recording
                ? (strings.isChinese ? '点击进入实时录音界面' : 'Tap to open live recorder')
                : '${strings.speechModelLabel}: ${readiness.sttSourceLabel}',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: c.textSecondary,
            ),
          ),
          const SizedBox(height: 20),

          // 2 Quiet Secondary Action Pills
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _QuietPillButton(
                icon: Icons.tune_rounded,
                label: strings.newSession,
                onTap: onNewSession,
              ),
              _QuietPillButton(
                icon: Icons.auto_awesome_outlined,
                label: strings.askAi,
                onTap: onAskAi,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuietPillButton extends StatelessWidget {
  const _QuietPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Material(
      color: c.surfaceMuted,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: c.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: c.textSecondary),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentSessionRow extends StatelessWidget {
  const _RecentSessionRow({
    required this.session,
    required this.firstTurnText,
    required this.onTap,
  });

  final SessionRecord session;
  final String firstTurnText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final dateText = DateFormat('MMM d · HH:mm').format(session.createdAt);
    final dur = Duration(seconds: session.durationSeconds);
    final mins = dur.inMinutes;
    final durText = mins > 0 ? '${mins}m' : '${dur.inSeconds}s';
    final overview = session.summary?.overview.trim() ?? '';
    final snippet = overview.isNotEmpty ? overview : firstTurnText;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: c.accentSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                session.status == SessionStatus.recording
                    ? Icons.graphic_eq_rounded
                    : Icons.notes_rounded,
                size: 18,
                color: session.status == SessionStatus.recording
                    ? c.danger
                    : c.accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    snippet.isNotEmpty
                        ? '$dateText · $durText — $snippet'
                        : '$dateText · $durText',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: c.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}
