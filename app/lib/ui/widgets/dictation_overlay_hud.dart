import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

class DictationOverlayHud extends StatelessWidget {
  const DictationOverlayHud({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final recording = state.dictation.isDictating;
    final latest = state.dictation.dictations.isNotEmpty
        ? state.dictation.dictations.first
        : null;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxWidth = math.min(480.0, math.max(220.0, screenWidth - 24));

    return Semantics(
      container: true,
      liveRegion: recording,
      label: strings.isChinese ? '语音听写浮窗' : 'Dictation overlay',
      child: Material(
        elevation: 10,
        borderRadius: BorderRadius.circular(24),
        color: c.surface,
        child: Container(
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
              VbButton(
                label: recording
                    ? (strings.isChinese ? '停止' : 'Stop')
                    : (strings.isChinese ? '听写' : 'Dictate'),
                icon: recording ? Icons.stop_rounded : Icons.mic_rounded,
                variant: recording
                    ? VbButtonVariant.danger
                    : VbButtonVariant.primary,
                size: VbButtonSize.sm,
                onPressed: state.isBusy
                    ? null
                    : () {
                        if (recording) {
                          state.dictation.stopAndSaveDictation();
                        } else {
                          state.dictation.startDictation();
                        }
                      },
              ),
              const SizedBox(width: 8),
              VbStatusBadge(
                label: state.settings.dictationLanguageLock.toUpperCase(),
                tone: VbTone.neutral,
                compact: true,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  recording
                      ? (state.dictation.activeDictationRaw.isEmpty
                            ? (strings.isChinese
                                  ? '正在聆听…（${state.dictation.skillLabel(state.dictation.dictationSkillId)}）'
                                  : 'Listening… (${state.dictation.skillLabel(state.dictation.dictationSkillId)})')
                            : state.dictation.activeDictationRaw)
                      : (latest?.polishedText ??
                            (strings.isChinese
                                ? '点击“听写”开始，或在听写页选择润色方式。'
                                : 'Press Dictate, or choose how it is polished in Dictation.')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: VbFont.label, color: c.ink),
                ),
              ),
              if (latest != null && !recording) ...[
                const SizedBox(width: 4),
                VbIconButton(
                  icon: Icons.copy_rounded,
                  tooltip: strings.isChinese ? '复制上次听写' : 'Copy last dictation',
                  size: 30,
                  iconSize: 15,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: latest.polishedText));
                    VbToast.show(
                      context,
                      strings.isChinese
                          ? '已复制听写文本'
                          : 'Copied dictation to clipboard',
                      tone: VbTone.success,
                    );
                  },
                ),
              ],
              const SizedBox(width: 2),
              VbIconButton(
                icon: Icons.close_rounded,
                tooltip: strings.isChinese ? '关闭听写浮窗' : 'Close Dictation HUD',
                size: 30,
                iconSize: 15,
                onPressed: () => state.shell.toggleDictationOverlay(false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
