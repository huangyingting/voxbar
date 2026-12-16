import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/ui_text.dart';
import '../../services/model_download_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import 'model_download_progress_view.dart';

/// Plain words for each [ModelPreset]: what it's good for, not what's in it.
extension ModelPresetText on ModelPreset {
  IconData get icon => switch (id) {
    'light' => Icons.bolt_rounded,
    'best' => Icons.workspace_premium_outlined,
    _ => Icons.tune_rounded,
  };

  String get title => switch (id) {
    'light' => tx('Light'),
    'best' => tx('Best quality'),
    _ => tx('Balanced'),
  };

  String get tagline => switch (id) {
    'light' => tx(
      'The most accurate for Chinese meetings, the fastest and the smallest download. For phones and older computers too.',
    ),
    'best' => tx(
      'The most accurate on clear speech in 14 languages. Needs a powerful computer.',
    ),
    _ => tx('More accurate for English and 13 other languages.'),
  };
}

/// Choose how VoxBar listens on this device in one tap: a preset bundles the
/// speech recognition and speaker separation models, downloads them in the
/// background and switches to them. Individual models stay available under
/// Advanced; AI notes come from VoxBar Cloud.
class ModelPresetPicker extends StatefulWidget {
  const ModelPresetPicker({super.key, required this.state, this.onUseCloud});

  final AppState state;

  /// Shows the cloud option, opening cloud setup.
  final VoidCallback? onUseCloud;

  @override
  State<ModelPresetPicker> createState() => _ModelPresetPickerState();
}

class _ModelPresetPickerState extends State<ModelPresetPicker> {
  String? _picked;

  AppState get state => widget.state;

  static String _size(int bytes) =>
      ModelDownloadProgressView.formatBytes(bytes);

  @override
  Widget build(BuildContext context) {
    final models = state.models;
    final active = models.activeModelPresetId;
    final recommended = models.recommendedModelPresetId;
    // The default settings match a preset before anything is downloaded:
    // only an installed one counts as the user's choice.
    final activePreset = active == null
        ? null
        : AppCatalogs.modelPresetById(active);
    final chosen =
        activePreset != null &&
            models.modelPresetBytes(activePreset).installed > 0
        ? active
        : null;
    final selected = AppCatalogs.modelPresetById(
      _picked ?? chosen ?? recommended,
    )!;
    final ram = models.deviceRamGb;

    final cards = [
      for (final p in AppCatalogs.modelPresets)
        _PresetCard(
          preset: p,
          selected: p.id == selected.id,
          recommended: p.id == recommended,
          inUse:
              p.id == active &&
              models.modelPresetBytes(p).installed ==
                  models.modelPresetBytes(p).total,
          tooHeavy: p.minRamGb > ram,
          size: _size(models.modelPresetBytes(p).total),
          onTap: () => setState(() => _picked = p.id),
        ),
    ];

    final action = _Action(state: state, preset: selected, active: active);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          // Stacked, the action follows the selected card, so it stays in
          // view on short screens; side by side it is under all of them.
          builder: (context, box) => box.maxWidth < 560
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, card) in cards.indexed) ...[
                      card,
                      if (AppCatalogs.modelPresets[i].id == selected.id) ...[
                        const SizedBox(height: 10),
                        action,
                        const SizedBox(height: 4),
                      ],
                      if (card != cards.last) const SizedBox(height: 8),
                    ],
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final card in cards) ...[
                            Expanded(child: card),
                            if (card != cards.last) const SizedBox(width: 10),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    action,
                  ],
                ),
        ),
        if (widget.onUseCloud != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.cloud_outlined, size: 16, color: context.vox.inkMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tx(
                    'Prefer cloud speech-to-text? Use your own API key instead.',
                  ),
                  style: TextStyle(
                    fontSize: VbFont.label,
                    color: context.vox.inkMuted,
                  ),
                ),
              ),
              VbButton(
                label: tx('Use cloud'),
                variant: VbButtonVariant.ghost,
                size: VbButtonSize.sm,
                onPressed: widget.onUseCloud,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.preset,
    required this.selected,
    required this.recommended,
    required this.inUse,
    required this.tooHeavy,
    required this.size,
    required this.onTap,
  });

  final ModelPreset preset;
  final bool selected;
  final bool recommended;
  final bool inUse;
  final bool tooHeavy;
  final String size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Semantics(
      button: true,
      selected: selected,
      label: preset.title,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(VbRadius.xl),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: selected ? c.accentSoft.withAlpha(160) : c.surface,
              borderRadius: BorderRadius.circular(VbRadius.xl),
              border: Border.all(
                color: selected ? c.accent : c.border,
                width: selected ? 1.6 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              // Side by side the cards share a height: badges line up at
              // the bottom.
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: selected ? c.accent : c.elevated,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            preset.icon,
                            size: 17,
                            color: selected ? c.onAccent : c.accent,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            preset.title,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                        ),
                        if (selected)
                          Icon(
                            Icons.radio_button_checked_rounded,
                            size: 18,
                            color: c.accent,
                          )
                        else
                          Icon(
                            Icons.radio_button_unchecked_rounded,
                            size: 18,
                            color: c.inkMuted,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      preset.tagline,
                      style: TextStyle(
                        fontSize: VbFont.label,
                        height: 1.4,
                        color: c.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (inUse)
                      VbStatusBadge(
                        label: tx('In use'),
                        tone: VbTone.success,
                        icon: Icons.check_rounded,
                        compact: true,
                      )
                    else if (recommended)
                      VbStatusBadge(
                        label: tx('Recommended'),
                        tone: VbTone.accent,
                        compact: true,
                      ),
                    if (tooHeavy && !inUse)
                      VbStatusBadge(
                        label: tx('Too heavy for this device'),
                        tone: VbTone.warning,
                        compact: true,
                      ),
                    Text(
                      size,
                      style: TextStyle(
                        fontSize: VbFont.caption,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the picked preset contains and the one button that sets it up, or
/// its download progress.
class _Action extends StatelessWidget {
  const _Action({
    required this.state,
    required this.preset,
    required this.active,
  });

  final AppState state;
  final ModelPreset preset;
  final String? active;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final models = state.models;
    final bytes = models.modelPresetBytes(preset);
    final missing = bytes.total - bytes.installed;
    final downloading = models.downloadingPresetModel(preset);
    String name(String id) => models.liveLocalModelById(id)?.name ?? id;
    final contents = Text(
      [
        '${tx('Speech')}: ${_short(name(preset.asrModelId))}',
        '${tx('Speakers')}: ${_short(name(preset.diarizerModelId))}',
      ].join('  ·  '),
      style: TextStyle(fontSize: VbFont.caption, color: c.inkMuted),
    );

    if (downloading != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ValueListenableBuilder<ModelDownloadProgress?>(
            valueListenable: models.downloadProgressListenable(downloading),
            builder: (context, p, _) {
              final done = bytes.installed + (p?.receivedBytes ?? 0);
              final value = bytes.total == 0
                  ? null
                  : (done / bytes.total).clamp(0.0, 1.0);
              return VbProgressBar(
                value: value,
                label: txf('Setting up {0}…', [preset.title]),
                trailing:
                    '${ModelDownloadProgressView.formatBytes(done)} / ${ModelDownloadProgressView.formatBytes(bytes.total)}',
              );
            },
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  tx(
                    'Downloading in the background. You can keep using VoxBar; recording works as soon as speech recognition is ready.',
                  ),
                  style: TextStyle(fontSize: VbFont.caption, color: c.inkMuted),
                ),
              ),
              VbButton(
                label: tx('Cancel'),
                variant: VbButtonVariant.ghost,
                size: VbButtonSize.xs,
                onPressed: () => models.cancelModelDownload(downloading),
              ),
            ],
          ),
        ],
      );
    }

    if (active == preset.id && missing == 0) {
      return Row(
        children: [
          Icon(Icons.check_circle_rounded, size: 18, color: c.decisionGreen),
          const SizedBox(width: 8),
          Expanded(child: contents),
        ],
      );
    }

    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        VbButton(
          label: missing > 0
              ? txf('Use {0} · download {1}', [
                  preset.title,
                  ModelDownloadProgressView.formatBytes(missing),
                ])
              : txf('Use {0}', [preset.title]),
          icon: missing > 0 ? Icons.download_rounded : Icons.check_rounded,
          variant: VbButtonVariant.accent,
          onPressed: () => models.applyModelPreset(preset),
        ),
        contents,
      ],
    );
  }

  /// A model name without its packaging details in parentheses.
  static String _short(String name) => name.split(' (').first;
}
