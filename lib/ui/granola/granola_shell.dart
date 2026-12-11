import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../widgets/model_setup_sheet.dart';
import 'granola_home_view.dart';
import 'granola_notepad_view.dart';

/// Root responsive Granola-inspired shell for iOS, Android, and Windows.
///
/// - Wide viewports (`>= 840px`): calm 300px chronological notes rail alongside
///   a centered warm-paper notepad.
/// - Compact viewports (`< 840px`): clean single-column stack switching between
///   the notes feed and the active paper notepad.
class GranolaShell extends StatefulWidget {
  const GranolaShell({super.key, required this.state});

  final AppState state;

  @override
  State<GranolaShell> createState() => _GranolaShellState();
}

class _GranolaShellState extends State<GranolaShell> {
  String? _openSessionId;

  Future<void> _createNewNote() async {
    final state = widget.state;
    final readiness = state.modelReadiness;
    bool startRecording = true;

    if (!readiness.sttReady) {
      final proceed = await ModelSetupSheet.show(
        context,
        state,
        focus: ModelSetupFocus.stt,
        allowContinueAnyway: true,
        continueLabel: state.settings.uiLocale.startsWith('zh')
            ? '先新建笔记并录音'
            : 'Start note anyway',
      );
      if (proceed != true) {
        startRecording = false;
      }
    }

    if (!mounted) return;
    final created = await state.startNewGranolaNote(
      startRecording: startRecording,
    );
    if (mounted) {
      setState(() => _openSessionId = created.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return Scaffold(
      backgroundColor: colors.canvas,
      body: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          final state = widget.state;
          final notes = state.granolaNotes();

          // Keep _openSessionId valid if a note was deleted.
          if (_openSessionId != null &&
              state.getSessionById(_openSessionId) == null) {
            _openSessionId = null;
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 840;

              if (!isWide) {
                final mobileId = _openSessionId;
                if (mobileId != null) {
                  return GranolaNotepadView(
                    state: state,
                    sessionId: mobileId,
                    showBackButton: true,
                    onBack: () => setState(() => _openSessionId = null),
                    onDeleted: () => setState(() => _openSessionId = null),
                  );
                }
                return GranolaHomeView(
                  state: state,
                  selectedSessionId: null,
                  onSelectSession: (id) {
                    state.selectedSessionId = id;
                    setState(() => _openSessionId = id);
                  },
                  onCreateNewNote: _createNewNote,
                );
              }

              final activeDesktopId = _openSessionId ??
                  state.activeLiveSessionId ??
                  (notes.isNotEmpty ? notes.first.id : null);

              return Row(
                children: [
                  SizedBox(
                    width: 304,
                    child: GranolaHomeView(
                      state: state,
                      compactRail: true,
                      selectedSessionId: activeDesktopId,
                      onSelectSession: (id) {
                        state.selectedSessionId = id;
                        setState(() => _openSessionId = id);
                      },
                      onCreateNewNote: _createNewNote,
                    ),
                  ),
                  VerticalDivider(width: 1, thickness: 1, color: colors.border),
                  Expanded(
                    child: activeDesktopId != null
                        ? GranolaNotepadView(
                            state: state,
                            sessionId: activeDesktopId,
                            onDeleted: () =>
                                setState(() => _openSessionId = null),
                          )
                        : _EmptyDesktopPaper(
                            state: state,
                            onCreateNewNote: _createNewNote,
                          ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _EmptyDesktopPaper extends StatelessWidget {
  const _EmptyDesktopPaper({
    required this.state,
    required this.onCreateNewNote,
  });

  final AppState state;
  final VoidCallback onCreateNewNote;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    final strings = VoxStrings.of(state.settings.uiLocale);
    return Container(
      color: colors.paper,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.edit_note_rounded,
                  size: 44,
                  color: colors.olive.withAlpha(180),
                ),
                const SizedBox(height: 14),
                Text(
                  strings.gNoNotesYet,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: colors.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  strings.gNoNotesHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.55,
                    color: colors.inkSecondary,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onCreateNewNote,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.olive,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                  ),
                  icon: const Icon(Icons.mic_none_rounded, size: 18),
                  label: Text(strings.gNewNote),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
