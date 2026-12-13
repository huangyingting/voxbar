import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/device_kind.dart';
import '../../services/export_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import 'skill_editor.dart';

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
        : widget.state.dictation.activeDictationRaw;
    if (raw.isEmpty) return;
    final saved = await widget.state.dictation.stopAndSaveDictation(
      rawOverride: raw,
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
    final languageLockOptions = <VbSelectOption<String>>[
      VbSelectOption(value: 'auto', label: tx('Auto')),
      VbSelectOption(value: 'en', label: tx('English')),
      VbSelectOption(value: 'zh', label: tx('Chinese')),
      VbSelectOption(value: 'ja', label: tx('Japanese')),
      VbSelectOption(value: 'ko', label: tx('Korean')),
      VbSelectOption(value: 'es', label: tx('Spanish')),
      VbSelectOption(value: 'fr', label: tx('French')),
      VbSelectOption(value: 'de', label: tx('German')),
    ];
    final validLangValues = languageLockOptions.map((o) => o.value).toSet();
    final selectedLanguageLock =
        validLangValues.contains(state.settings.dictationLanguageLock)
        ? state.settings.dictationLanguageLock
        : 'auto';
    final list = _onlyStarred
        ? state.dictation.dictations.where((d) => d.isStarred).toList()
        : state.dictation.dictations;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          children: [
            VbPageHeader(
              // The page already pads the header.
              padding: const EdgeInsets.only(bottom: 12),
              title: strings.dictationTitle,
              subtitle: tx(
                'Speak or type, then polish it with a skill and paste it anywhere.',
              ),
              icon: Icons.keyboard_voice_outlined,
              actions: [
                // A floating HUD over other apps is a computer thing.
                if (DeviceKind.isComputer)
                  VbChip(
                    label: state.shell.dictationOverlayVisible
                        ? tx('Hide Floating HUD')
                        : tx('Floating Dictation HUD'),
                    icon: Icons.picture_in_picture_alt_outlined,
                    selected: state.shell.dictationOverlayVisible,
                    onTap: () => state.shell.toggleDictationOverlay(
                      !state.shell.dictationOverlayVisible,
                    ),
                  ),
                VbChip(
                  label: tx('Starred'),
                  icon: _onlyStarred
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  selected: _onlyStarred,
                  onTap: () => setState(() => _onlyStarred = !_onlyStarred),
                ),
                VbButton(
                  label: tx('Copy Markdown'),
                  icon: Icons.copy_all_outlined,
                  variant: VbButtonVariant.outline,
                  size: VbButtonSize.sm,
                  onPressed: state.dictation.dictations.isEmpty
                      ? null
                      : () async {
                          final md = ExportService.exportDictationsMarkdown(
                            list,
                          );
                          await Clipboard.setData(ClipboardData(text: md));
                          if (context.mounted) {
                            VbToast.show(
                              context,
                              tx('Copied dictation history (Markdown).'),
                            );
                          }
                        },
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Live Dictation Composer Card
            VbCard(
              title: state.dictation.isDictating
                  ? tx('Dictation Active (Local Mic Stream)')
                  : tx('Quick Voice Dictation & AI Polish'),
              leadingIcon: state.dictation.isDictating
                  ? Icons.graphic_eq_rounded
                  : Icons.keyboard_voice_outlined,
              tone: state.dictation.isDictating ? VbTone.danger : null,
              // Developer aid: injects a canned utterance (debug builds only).
              trailing: state.dictation.isDictating && kDebugMode
                  ? VbButton(
                      label: tx('Simulate Voice'),
                      icon: Icons.record_voice_over_outlined,
                      variant: VbButtonVariant.ghost,
                      size: VbButtonSize.sm,
                      onPressed: () {
                        const sample =
                            'um hey team let us ship the dual channel live transcript and private ai firewall before friday';
                        state.dictation.appendDictationText(sample);
                        _draftController.text =
                            state.dictation.activeDictationRaw;
                      },
                    )
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The text skills: built-in rewrites and your own.
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final id in [
                        '',
                        for (final s in state.automation.skillsFor(
                          SkillScope.text,
                        ))
                          s.id,
                      ])
                        VbChip(
                          label: state.dictation.skillLabel(id),
                          selected: state.dictation.dictationSkillId == id,
                          onTap: () => state.dictation.setDictationSkill(id),
                        ),
                      if (DeviceKind.isComputer)
                        VbChip(
                          label: tx('New skill'),
                          icon: Icons.add_rounded,
                          onTap: () async {
                            final skill = await SkillEditor.show(
                              context,
                              state,
                              scope: SkillScope.text,
                            );
                            if (skill != null) {
                              await state.dictation.setDictationSkill(skill.id);
                            }
                          },
                        ),
                    ],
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
                          title: tx('Language Lock'),
                          onChanged: state.dictation.setDictationLanguage,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  VbInput(
                    controller: _draftController,
                    minLines: 3,
                    maxLines: 6,
                    hint: tx(
                      'Speak into your microphone, or type or paste text to polish',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (!state.dictation.isDictating)
                        VbButton(
                          label: tx('Start Mic Dictation'),
                          icon: Icons.mic_rounded,
                          variant: VbButtonVariant.outline,
                          onPressed: state.isBusy
                              ? null
                              : state.dictation.startDictation,
                        )
                      else
                        VbButton(
                          label: tx('Stop & Polish'),
                          icon: Icons.stop_rounded,
                          variant: VbButtonVariant.danger,
                          onPressed: state.isBusy ? null : _saveAndPolish,
                        ),
                      VbButton(
                        label:
                            '${tx('Polish as')} ${state.dictation.skillLabel(state.dictation.dictationSkillId)}',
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
              '${tx('Recent Dictations')} (${list.length})',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700, color: c.ink),
            ),
            const SizedBox(height: 10),
            if (list.isEmpty)
              VbEmptyState(
                icon: Icons.mic_none_rounded,
                title: tx('No dictations yet'),
                subtitle: tx(
                  'Start speaking or type a rough thought above to polish it locally.',
                ),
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
                                  label: state.dictation.skillLabel(
                                    entry.skillId,
                                  ),
                                  tone: VbTone.accent,
                                  compact: true,
                                ),
                                Text(
                                  '${entry.durationSeconds}s · ${entry.targetApp}',
                                  style: Theme.of(context).textTheme.bodySmall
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
                                  tooltip: tx('Copy Polished Text'),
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
                                        tx('Copied to clipboard.'),
                                      );
                                    }
                                  },
                                ),
                                VbIconButton(
                                  tooltip: tx('Save as Note'),
                                  icon: Icons.note_add_outlined,
                                  size: 30,
                                  iconSize: 16,
                                  onPressed: state.isBusy
                                      ? null
                                      : () async {
                                          await state.dictation
                                              .sendDictationToNote(entry.id);
                                          if (context.mounted) {
                                            VbToast.show(
                                              context,
                                              tx('Saved dictation as a Note.'),
                                            );
                                          }
                                        },
                                ),
                                VbIconButton(
                                  tooltip: tx('Star'),
                                  icon: entry.isStarred
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  color: entry.isStarred ? c.accent : null,
                                  size: 30,
                                  iconSize: 17,
                                  onPressed: () => state.dictation
                                      .toggleDictationStar(entry.id),
                                ),
                                VbMenuButton<String>(
                                  tooltip: tx('Re-polish'),
                                  icon: Icons.auto_fix_normal,
                                  items: [
                                    for (final s in state.automation.skillsFor(
                                      SkillScope.text,
                                    ))
                                      VbMenuItem<String>(
                                        value: s.id,
                                        label: tx(s.name),
                                        icon: Icons.auto_fix_high_rounded,
                                      ),
                                  ],
                                  onSelected: (s) {
                                    if (!state.isBusy) {
                                      state.dictation.repolishDictation(
                                        entry.id,
                                        s,
                                      );
                                    }
                                  },
                                ),
                                VbIconButton(
                                  tooltip: tx('Delete'),
                                  icon: Icons.delete_outline,
                                  size: 30,
                                  iconSize: 16,
                                  onPressed: state.isBusy
                                      ? null
                                      : () => state.dictation.deleteDictation(
                                          entry.id,
                                        ),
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
                            '${tx('Raw:')} ${entry.rawText}',
                            style: Theme.of(context).textTheme.bodySmall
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
}
