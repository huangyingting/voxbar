import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/export_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class DictationScreen extends StatefulWidget {
  const DictationScreen({super.key, required this.state});

  final AppState state;

  @override
  State<DictationScreen> createState() => _DictationScreenState();
}

class _DictationScreenState extends State<DictationScreen> {
  final _draftController = TextEditingController();
  bool _onlyStarred = false;

  @override
  void dispose() {
    _draftController.dispose();
    super.dispose();
  }

  Future<void> _saveAndPolish() async {
    final raw = _draftController.text.trim().isNotEmpty
        ? _draftController.text.trim()
        : widget.state.activeDictationRaw;
    if (raw.isEmpty) return;
    final saved = await widget.state.stopAndSaveDictation(
      rawOverride: raw,
      style: widget.state.activeDictationStyle,
    );
    if (saved != null) {
      _draftController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    const languageLockOptions = <String>[
      'auto',
      'en',
      'zh',
      'ja',
      'ko',
      'es',
      'fr',
      'de',
    ];
    final selectedLanguageLock =
        languageLockOptions.contains(state.settings.dictationLanguageLock)
            ? state.settings.dictationLanguageLock
            : 'auto';
    final list = _onlyStarred
        ? state.dictations.where((d) => d.isStarred).toList()
        : state.dictations;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(strings.dictationTitle,
                    style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 4),
                Text(
                  'Speak or draft raw thoughts and polish locally with Private AI styles.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  avatar: const Icon(Icons.picture_in_picture_alt_outlined,
                      size: 16),
                  label: Text(state.dictationOverlayVisible
                      ? 'Hide Floating HUD'
                      : 'Floating Dictation HUD'),
                  selected: state.dictationOverlayVisible,
                  onSelected: (v) => state.toggleDictationOverlay(v),
                ),
                FilterChip(
                  label: const Text('Starred'),
                  selected: _onlyStarred,
                  onSelected: (v) => setState(() => _onlyStarred = v),
                ),
                OutlinedButton.icon(
                  onPressed: state.dictations.isEmpty
                      ? null
                      : () async {
                          final md =
                              ExportService.exportDictationsMarkdown(list);
                          await Clipboard.setData(ClipboardData(text: md));
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content:
                                    Text('Copied dictation history (Markdown).'),
                              ),
                            );
                          }
                        },
                  icon: const Icon(Icons.copy_all_outlined, size: 17),
                  label: const Text('Copy Markdown'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Live Dictation Composer Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      state.isDictating
                          ? Icons.graphic_eq_rounded
                          : Icons.keyboard_voice_outlined,
                      color: state.isDictating ? c.liveRed : c.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      state.isDictating
                          ? 'Dictation Active (Local Mic Stream)'
                          : 'Quick Voice Dictation & AI Polish',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Spacer(),
                    if (state.isDictating)
                      TextButton.icon(
                        onPressed: () {
                          const sample =
                              'um hey team let us ship the dual channel live transcript and private ai firewall before friday';
                          state.appendDictationText(sample);
                          _draftController.text = state.activeDictationRaw;
                        },
                        icon: const Icon(Icons.record_voice_over_outlined,
                            size: 16),
                        label: const Text('Simulate Voice'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: DictationStyle.values.map((style) {
                    final selected = state.activeDictationStyle == style;
                    return ChoiceChip(
                      label: Text(style.label),
                      selected: selected,
                      onSelected: (_) => state.setActiveDictationStyle(style),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Language Lock:',
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(width: 6),
                        DropdownButton<String>(
                          isDense: true,
                          underline: const SizedBox.shrink(),
                          value: selectedLanguageLock,
                          items: const [
                            DropdownMenuItem(value: 'auto', child: Text('Auto')),
                            DropdownMenuItem(value: 'en', child: Text('English')),
                            DropdownMenuItem(value: 'zh', child: Text('Chinese')),
                            DropdownMenuItem(value: 'ja', child: Text('Japanese')),
                            DropdownMenuItem(value: 'ko', child: Text('Korean')),
                            DropdownMenuItem(value: 'es', child: Text('Spanish')),
                            DropdownMenuItem(value: 'fr', child: Text('French')),
                            DropdownMenuItem(value: 'de', child: Text('German')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              state.updateDictationPreferences(languageLock: v);
                            }
                          },
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _showCustomPolishPromptDialog(context),
                      icon: const Icon(Icons.tune_rounded, size: 15),
                      label: Text(
                        state.settings.dictationCustomPolishPrompt.isEmpty
                            ? 'Custom Polish Prompt'
                            : 'Edit Polish Prompt',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _draftController,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    hintText:
                        'Speak into your microphone or type/paste raw dictation (e.g., "um so we should follow up with Maya on the Qwen model...")',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (!state.isDictating)
                      OutlinedButton.icon(
                        onPressed: state.isBusy ? null : state.startDictation,
                        icon: const Icon(Icons.mic_rounded, size: 18),
                        label: const Text('Start Mic Dictation'),
                      )
                    else
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.liveRed,
                          side: BorderSide(color: c.liveRed),
                        ),
                        onPressed: state.isBusy ? null : _saveAndPolish,
                        icon: const Icon(Icons.stop_rounded, size: 18),
                        label: const Text('Stop & Polish'),
                      ),
                    FilledButton.icon(
                      onPressed: state.isBusy ? null : _saveAndPolish,
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                      label: Text(
                        'Polish as ${state.activeDictationStyle.label}',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),

        Text('Recent Dictations (${list.length})',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        if (list.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No dictations yet. Start speaking or type a rough thought above to polish it locally.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        else
          ...list.map((entry) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(
                                color: c.accentSoft,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                entry.style.label,
                                style: TextStyle(
                                  color: c.accent,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${entry.durationSeconds}s · ${entry.targetApp}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: 'Copy Polished Text',
                              visualDensity: VisualDensity.compact,
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: entry.displayText),
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text('Copied to clipboard.')),
                                  );
                                }
                              },
                              icon: const Icon(Icons.copy_outlined, size: 18),
                            ),
                            IconButton(
                              tooltip: 'Save as Note',
                              visualDensity: VisualDensity.compact,
                              onPressed: state.isBusy
                                  ? null
                                  : () async {
                                      await state.sendDictationToNote(entry.id);
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text('Saved dictation as a Note.'),
                                          ),
                                        );
                                      }
                                    },
                              icon: const Icon(Icons.note_add_outlined,
                                  size: 18),
                            ),
                            IconButton(
                              tooltip: 'Star',
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  state.toggleDictationStar(entry.id),
                              icon: Icon(
                                entry.isStarred
                                    ? Icons.star_rounded
                                    : Icons.star_border_rounded,
                                color: entry.isStarred ? c.accent : null,
                                size: 19,
                              ),
                            ),
                            PopupMenuButton<DictationStyle>(
                              enabled: !state.isBusy,
                              tooltip: 'Re-polish in style',
                              icon: const Icon(Icons.auto_fix_normal, size: 18),
                              onSelected: (s) =>
                                  state.repolishDictation(entry.id, s),
                              itemBuilder: (_) => DictationStyle.values
                                  .map((s) => PopupMenuItem(
                                        value: s,
                                        child: Text('Re-polish: ${s.label}'),
                                      ))
                                  .toList(),
                            ),
                            IconButton(
                              tooltip: 'Delete',
                              visualDensity: VisualDensity.compact,
                              onPressed: state.isBusy
                                  ? null
                                  : () => state.deleteDictation(entry.id),
                              icon: const Icon(Icons.delete_outline, size: 18),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SelectableText(
                          entry.displayText,
                          style: const TextStyle(fontSize: 14.5, height: 1.45),
                        ),
                        if (entry.polishedText.isNotEmpty &&
                            entry.polishedText != entry.rawText) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Raw: ${entry.rawText}',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(fontStyle: FontStyle.italic),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              )),
      ],
    );
  }

  Future<void> _showCustomPolishPromptDialog(BuildContext context) async {
    final ctrl = TextEditingController(
      text: widget.state.settings.dictationCustomPolishPrompt,
    );
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Custom Dictation Polish Prompt'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: TextField(
              controller: ctrl,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                hintText:
                    'e.g. Keep technical terms verbatim, remove filler words, format bullet points cleanly.',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await widget.state.updateDictationPreferences(
                  customPolishPrompt: ctrl.text,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }
}
