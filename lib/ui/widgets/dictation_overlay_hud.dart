import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class DictationOverlayHud extends StatelessWidget {
  const DictationOverlayHud({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final recording = state.isDictating;
    final latest = state.dictations.isNotEmpty ? state.dictations.first : null;

    return Material(
      elevation: 10,
      borderRadius: BorderRadius.circular(24),
      color: c.surface,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: recording ? c.liveRed : c.border,
            width: recording ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: recording ? c.liveRed : c.accent,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () {
                if (recording) {
                  state.stopAndSaveDictation();
                } else {
                  state.startDictation();
                }
              },
              icon: Icon(
                recording ? Icons.stop_rounded : Icons.mic_rounded,
                size: 16,
              ),
              label: Text(
                recording ? 'Stop' : 'Dictate',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: c.elevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.border),
              ),
              child: Text(
                state.settings.dictationLanguageLock.toUpperCase(),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: c.inkSecondary,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                recording
                    ? (state.activeDictationRaw.isEmpty
                        ? 'Listening… (${state.activeDictationStyle.name} polish)'
                        : state.activeDictationRaw)
                    : (latest?.polishedText ??
                        'Press Dictate or open Dictation for custom polish.'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: c.ink),
              ),
            ),
            if (latest != null && !recording)
              IconButton(
                tooltip: 'Copy last dictation',
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: latest.polishedText));
                },
                icon: const Icon(Icons.copy_rounded),
              ),
            IconButton(
              tooltip: 'Close Dictation HUD',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: () => state.toggleDictationOverlay(false),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}
