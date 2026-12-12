import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/export_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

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
    const languageLockOptions = <VbSelectOption<String>>[
      VbSelectOption(value: 'auto', label: 'Auto'),
      VbSelectOption(value: 'en', label: 'English'),
      VbSelectOption(value: 'zh', label: 'Chinese'),
      VbSelectOption(value: 'ja', label: 'Japanese'),
      VbSelectOption(value: 'ko', label: 'Korean'),
      VbSelectOption(value: 'es', label: 'Spanish'),
      VbSelectOption(value: 'fr', label: 'French'),
      VbSelectOption(value: 'de', label: 'German'),
    ];
    final validLangValues = languageLockOptions.map((o) => o.value).toSet();
    final selectedLanguageLock =
        validLangValues.contains(state.settings.dictationLanguageLock)
            ? state.settings.dictationLanguageLock
            : 'auto';
    final list = _onlyStarred
        ? state.dictations.where((d) => d.isStarred).toList()
        : state.dictations;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          children: [
            VbPageHeader(
              title: strings.dictationTitle,
              subtitle:
                  'Speak or draft raw thoughts and polish locally with Private AI styles.',
              icon: Icons.keyboard_voice_outlined,
              actions: [
                VbChip(
                  label: state.dictationOverlayVisible
                      ? 'Hide Floating HUD'
                      : 'Floating Dictation HUD',
                  icon: Icons.picture_in_picture_alt_outlined,
                  selected: state.dictationOverlayVisible,
                  onTap: () => state
                      .toggleDictationOverlay(!state.dictationOverlayVisible),
                ),
                VbChip(
                  label: 'Starred',
                  icon: _onlyStarred
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  selected: _onlyStarred,
                  onTap: () => setState(() => _onlyStarred = !_onlyStarred),
                ),
                VbButton(
                  label: 'Copy Markdown',
                  icon: Icons.copy_all_outlined,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: state.dictations.isEmpty
                      ? null
                      : () async {
                          final md =
                              ExportService.exportDictationsMarkdown(list);
                          await Clipboard.setData(ClipboardData(text: md));
                          if (context.mounted) {
                            VbToast.show(
                              context,
                              'Copied dictation history (Markdown).',
                            );
                          }
                        },
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Live Dictation Composer Card
            VbCard(
              title: state.isDictating
                  ? 'Dictation Active (Local Mic Stream)'
                  : 'Quick Voice Dictation & AI Polish',
              leadingIcon: state.isDictating
                  ? Icons.graphic_eq_rounded
                  : Icons.keyboard_voice_outlined,
              tone: state.isDictating ? VbTone.danger : null,
              trailing: state.isDictating
                  ? VbButton(
                      label: 'Simulate Voice',
                      icon: Icons.record_voice_over_outlined,
                      variant: VbButtonVariant.ghost,
                      size: VbButtonSize.sm,
                      onPressed: () {
                        const sample =
                            'um hey team let us ship the dual channel live transcript and private ai firewall before friday';
                        state.appendDictationText(sample);
                        _draftController.text = state.activeDictationRaw;
                      },
                    )
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: DictationStyle.values.map((style) {
                      final selected = state.activeDictationStyle == style;
                      return VbChip(
                        label: style.label,
                        selected: selected,
                        onTap: () => state.setActiveDictationStyle(style),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: VbSelect<String>(
                          value: selectedLanguageLock,
                          options: languageLockOptions,
                          prefixIcon: Icons.translate_rounded,
                          title: 'Language Lock',
                          onChanged: (v) {
                            state.updateDictationPreferences(languageLock: v);
                          },
                        ),
                      ),
                      VbButton(
                        label: state.settings.dictationCustomPolishPrompt.isEmpty
                            ? 'Custom Polish Prompt'
                            : 'Edit Polish Prompt',
                        icon: Icons.tune_rounded,
                        variant: VbButtonVariant.outline,
                        size: VbButtonSize.sm,
                        onPressed: () => _showCustomPolishPromptDialog(context),
                      ),
                      VbChip(
                        label: strings.isChinese
                            ? '插入时自动润色'
                            : 'Polish on Insert',
                        icon: Icons.auto_fix_high_rounded,
                        selected: state.settings.dictationPolishOnInsert,
                        onTap: () => state.updateDictationPreferences(
                          polishOnInsert:
                              !state.settings.dictationPolishOnInsert,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  VbInput(
                    controller: _draftController,
                    minLines: 3,
                    maxLines: 6,
                    hint:
                        'Speak into your microphone or type/paste raw dictation (e.g., "um so we should follow up with Maya on the Qwen model...")',
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (!state.isDictating)
                        VbButton(
                          label: 'Start Mic Dictation',
                          icon: Icons.mic_rounded,
                          variant: VbButtonVariant.outline,
                          onPressed:
                              state.isBusy ? null : state.startDictation,
                        )
                      else
                        VbButton(
                          label: 'Stop & Polish',
                          icon: Icons.stop_rounded,
                          variant: VbButtonVariant.danger,
                          onPressed: state.isBusy ? null : _saveAndPolish,
                        ),
                      VbButton(
                        label: 'Polish as ${state.activeDictationStyle.label}',
                        icon: Icons.auto_fix_high_rounded,
                        variant: VbButtonVariant.primary,
                        onPressed: state.isBusy ? null : _saveAndPolish,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),

            Text(
              'Recent Dictations (${list.length})',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
            ),
            const SizedBox(height: 10),
            if (list.isEmpty)
              const VbEmptyState(
                icon: Icons.mic_none_rounded,
                title: 'No dictations yet',
                subtitle:
                    'Start speaking or type a rough thought above to polish it locally.',
              )
            else
              ...list.map(
                (entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: VbCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                VbStatusBadge(
                                  label: entry.style.label,
                                  tone: VbTone.accent,
                                  compact: true,
                                ),
                                Text(
                                  '${entry.durationSeconds}s · ${entry.targetApp}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: c.inkMuted),
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                VbIconButton(
                                  tooltip: 'Copy Polished Text',
                                  icon: Icons.copy_outlined,
                                  size: 30,
                                  iconSize: 16,
                                  onPressed: () async {
                                    await Clipboard.setData(
                                      ClipboardData(text: entry.displayText),
                                    );
                                    if (context.mounted) {
                                      VbToast.show(
                                        context,
                                        'Copied to clipboard.',
                                      );
                                    }
                                  },
                                ),
                                VbIconButton(
                                  tooltip: 'Save as Note',
                                  icon: Icons.note_add_outlined,
                                  size: 30,
                                  iconSize: 16,
                                  onPressed: state.isBusy
                                      ? null
                                      : () async {
                                          await state
                                              .sendDictationToNote(entry.id);
                                          if (context.mounted) {
                                            VbToast.show(
                                              context,
                                              'Saved dictation as a Note.',
                                            );
                                          }
                                        },
                                ),
                                VbIconButton(
                                  tooltip: 'Star',
                                  icon: entry.isStarred
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  color: entry.isStarred ? c.accent : null,
                                  size: 30,
                                  iconSize: 17,
                                  onPressed: () =>
                                      state.toggleDictationStar(entry.id),
                                ),
                                VbMenuButton<DictationStyle>(
                                  tooltip: 'Re-polish in style',
                                  icon: Icons.auto_fix_normal,
                                  items: DictationStyle.values
                                      .map(
                                        (s) => VbMenuItem<DictationStyle>(
                                          value: s,
                                          label: 'Re-polish: ${s.label}',
                                          icon: Icons.auto_fix_high_rounded,
                                        ),
                                      )
                                      .toList(),
                                  onSelected: (s) {
                                    if (!state.isBusy) {
                                      state.repolishDictation(entry.id, s);
                                    }
                                  },
                                ),
                                VbIconButton(
                                  tooltip: 'Delete',
                                  icon: Icons.delete_outline,
                                  size: 30,
                                  iconSize: 16,
                                  onPressed: state.isBusy
                                      ? null
                                      : () => state.deleteDictation(entry.id),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SelectableText(
                          entry.displayText,
                          style: const TextStyle(fontSize: 14.5, height: 1.48),
                        ),
                        if (entry.polishedText.isNotEmpty &&
                            entry.polishedText != entry.rawText) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Raw: ${entry.rawText}',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  fontStyle: FontStyle.italic,
                                  color: c.inkMuted,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCustomPolishPromptDialog(BuildContext context) async {
    final ctrl = TextEditingController(
      text: widget.state.settings.dictationCustomPolishPrompt,
    );
    try {
      await VbModal.show<void>(
        context,
        maxWidth: 480,
        builder: (ctx) => VbModalFrame(
          title: 'Custom Dictation Polish Prompt',
          subtitle:
              'Guide how Private AI formats and cleans your spoken thoughts.',
          icon: Icons.tune_rounded,
          body: VbInput(
            controller: ctrl,
            minLines: 3,
            maxLines: 6,
            hint:
                'e.g. Keep technical terms verbatim, remove filler words, format bullet points cleanly.',
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              VbButton(
                label: 'Cancel',
                variant: VbButtonVariant.ghost,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(width: 8),
              VbButton(
                label: 'Save',
                variant: VbButtonVariant.primary,
                onPressed: () async {
                  await widget.state.updateDictationPreferences(
                    customPolishPrompt: ctrl.text,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }
}
