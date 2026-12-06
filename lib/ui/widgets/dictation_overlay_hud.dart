import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class DictationOverlayHud extends StatelessWidget {
  const DictationOverlayHud({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final recording = state.isDictating;
    final latest = state.dictations.isNotEmpty ? state.dictations.first : null;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxWidth = math.min(460.0, math.max(220.0, screenWidth - 24));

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
                onPressed: state.isBusy
                    ? null
                    : () {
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
                  recording
                      ? (strings.isChinese ? '停止' : 'Stop')
                      : (strings.isChinese ? '听写' : 'Dictate'),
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
                          ? (strings.isChinese
                              ? '正在聆听…（${state.activeDictationStyle.name}）'
                              : 'Listening… (${state.activeDictationStyle.name} polish)')
                          : state.activeDictationRaw)
                      : (latest?.polishedText ??
                          (strings.isChinese
                              ? '点击“听写”开始，或打开语音听写页自定义风格。'
                              : 'Press Dictate or open Dictation for custom polish.')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: c.ink),
                ),
              ),
              if (latest != null && !recording)
                IconButton(
                  tooltip: strings.isChinese ? '复制上次听写' : 'Copy last dictation',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: latest.polishedText));
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(
                        duration: const Duration(seconds: 2),
                        content: Text(strings.isChinese
                            ? '已复制听写文本'
                            : 'Copied dictation to clipboard'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded),
                ),
              IconButton(
                tooltip: strings.isChinese ? '关闭听写浮窗' : 'Close Dictation HUD',
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                onPressed: () => state.toggleDictationOverlay(false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
