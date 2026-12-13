import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

/// The advanced features that run on the user's own cloud model. They stay
/// visible where they belong (the live note, the transcript); using one
/// before a cloud model is connected opens [CloudAiSheet] to set it up and
/// then carries on.
enum CloudAiFeature {
  catchUp(
    Icons.fast_rewind_rounded,
    'Catch me up',
    'Missed something? Get the last few minutes in seconds.',
    'While recording',
  ),
  translate(
    Icons.translate_rounded,
    'Translate',
    'Read any transcript in your language, line by line.',
    'In the transcript',
  ),
  polish(
    Icons.auto_fix_high_rounded,
    'Polish transcript',
    'Fixes misheard words and punctuation. You review every change.',
    'In the transcript',
  );

  const CloudAiFeature(this.icon, this.title, this.caption, this.where);

  final IconData icon;
  final String title;
  final String caption;
  final String where;
}

class CloudAi {
  const CloudAi._();

  /// The cloud model for [session]'s Cloud AI features. When they are not
  /// available yet, explains [feature] and sets them up first; `null` when
  /// the user leaves it for now.
  static Future<AiProviderProfile?> ensure(
    BuildContext context,
    AppState state, {
    required CloudAiFeature feature,
    String? sessionId,
  }) async {
    AiProviderProfile? ready() => state.settingsController.cloudAiFor(
      state.meetings.getSessionById(sessionId),
    );
    if (ready() != null) return ready();
    final ok = await VbModal.show<bool>(
      context,
      maxWidth: 480,
      builder: (_) =>
          CloudAiSheet(state: state, feature: feature, sessionId: sessionId),
    );
    return ok == true ? ready() : null;
  }

  /// A user-facing message for a failed Cloud AI request.
  static String errorText(Object error) => error is CloudAiException
      ? txf("{0} didn't answer. Check its API key and model in Settings.", [
          error.providerName,
        ])
      : '$error';
}

/// The Cloud AI mark: a sparkle on an accent-to-blue orb.
class CloudAiGlyph extends StatelessWidget {
  const CloudAiGlyph({super.key, this.size = 40, this.icon});

  final double size;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c.accent, c.questionBlue],
        ),
        boxShadow: [
          BoxShadow(
            color: c.questionBlue.withAlpha(c.isDark ? 60 : 45),
            blurRadius: size * 0.4,
            offset: Offset(0, size * 0.12),
          ),
        ],
      ),
      child: Icon(
        icon ?? Icons.auto_awesome_rounded,
        size: size * 0.48,
        color: Colors.white,
      ),
    );
  }
}

/// A Cloud AI action: a pill in the Cloud AI gradient. [active] fills it
/// (a feature that is on); [busy] shows a spinner.
class CloudAiPill extends StatelessWidget {
  const CloudAiPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.active = false,
    this.trailingIcon,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool busy;
  final bool active;
  final IconData? trailingIcon;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final enabled = onTap != null && !busy;
    final fg = active ? Colors.white : c.ink;
    final iconColor = active ? Colors.white : c.accent;
    Widget pill = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(
          colors: active
              ? [c.accent, c.questionBlue]
              : [c.accentSoft, c.questionBlue.withAlpha(c.isDark ? 46 : 30)],
        ),
        border: Border.all(
          color: active ? Colors.transparent : c.questionBlue.withAlpha(60),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(999),
          child: Opacity(
            opacity: onTap == null && !busy ? 0.55 : 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  busy
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: iconColor,
                          ),
                        )
                      : Icon(icon, size: 16, color: iconColor),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                  if (trailingIcon != null) ...[
                    const SizedBox(width: 3),
                    Icon(trailingIcon, size: 16, color: fg),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip != null) pill = Tooltip(message: tooltip!, child: pill);
    return pill;
  }
}

/// Explains the Cloud AI features and removes what keeps them off: connects
/// a cloud model, turns Private AI mode off, or allows a private note.
/// Pops `true` once they are available.
class CloudAiSheet extends StatefulWidget {
  const CloudAiSheet({
    super.key,
    required this.state,
    this.feature,
    this.sessionId,
  });

  final AppState state;

  /// The feature the user tried, highlighted.
  final CloudAiFeature? feature;
  final String? sessionId;

  @override
  State<CloudAiSheet> createState() => _CloudAiSheetState();
}

class _CloudAiSheetState extends State<CloudAiSheet> {
  final _key = TextEditingController();
  final _endpoint = TextEditingController();
  final _model = TextEditingController();
  late CloudLlmPreset _preset = AppCatalogs.cloudLlmPresets.first;
  bool _busy = false;
  String? _error;

  AppState get state => widget.state;
  SettingsController get settings => state.settingsController;

  @override
  void dispose() {
    _key.dispose();
    _endpoint.dispose();
    _model.dispose();
    super.dispose();
  }

  bool get _isAzure => _preset.providerType == AiProviderType.azureOpenAi;

  Future<void> _run(Future<bool> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    final block = settings.cloudAiBlock(
      state.meetings.getSessionById(widget.sessionId),
    );
    if (ok && block == null) Navigator.of(context).pop(true);
  }

  Future<bool> _connect() async {
    if (_key.text.trim().isEmpty) {
      setState(() => _error = tx('Paste your API key.'));
      return false;
    }
    if (_isAzure && _endpoint.text.trim().isEmpty) {
      setState(() => _error = tx('Add your Azure OpenAI endpoint.'));
      return false;
    }
    final connected = await settings.connectCloudAi(
      preset: _preset,
      apiKey: _key.text,
      baseUrl: _endpoint.text,
      modelId: _model.text,
    );
    if (connected == null && mounted) {
      setState(
        () => _error = txf(
          "{0} didn't answer with this key. Check the key and model.",
          [_preset.name],
        ),
      );
    }
    return connected != null;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final session = state.meetings.getSessionById(widget.sessionId);
        final block = settings.cloudAiBlock(session);
        final provider = settings.cloudAiProvider;
        // The action stays in view below the scrolling explanation.
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Hero(highlight: widget.feature),
                    const SizedBox(height: 18),
                    switch (block) {
                      CloudAiBlock.noModel || null => _connectForm(c),
                      CloudAiBlock.privateMode => _Unlock(
                        icon: Icons.shield_outlined,
                        title: tx('Private AI mode is on'),
                        body: txf(
                          'It keeps every AI request on this device. Turn it off to let {0} run these features. Your other AI settings stay as they are.',
                          [provider?.name ?? ''],
                        ),
                      ),
                      CloudAiBlock.privateNote => _Unlock(
                        icon: Icons.lock_outline_rounded,
                        title: tx('This note is private'),
                        body: txf(
                          'It is limited to on-device AI. Allow cloud AI for this note to use {0} on it.',
                          [provider?.name ?? ''],
                        ),
                      ),
                    },
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 15,
                            color: c.liveRed,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _error!,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: c.liveRed,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  VbButton(
                    label: switch (block) {
                      CloudAiBlock.privateMode => tx(
                        'Turn off Private AI mode',
                      ),
                      CloudAiBlock.privateNote => tx(
                        'Allow cloud AI for this note',
                      ),
                      _ => txf('Connect {0}', [_preset.name]),
                    },
                    icon: block == CloudAiBlock.noModel
                        ? Icons.link_rounded
                        : Icons.lock_open_rounded,
                    variant: VbButtonVariant.accent,
                    size: VbButtonSize.lg,
                    fullWidth: true,
                    loading: _busy,
                    onPressed: _busy
                        ? null
                        : () => _run(switch (block) {
                            CloudAiBlock.privateMode => () async {
                              await settings.setPrivateAiMode(false);
                              return true;
                            },
                            CloudAiBlock.privateNote => () async {
                              await state.meetings.toggleSessionPrivateOnly(
                                session!.id,
                              );
                              return true;
                            },
                            _ => _connect,
                          }),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: VbButton(
                      label: tx('Not now'),
                      variant: VbButtonVariant.ghost,
                      size: VbButtonSize.sm,
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _connectForm(VoxbarColors c) {
    final privateOn = settings.settings.privateAiMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tx('Connect your cloud model'),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: c.ink,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in AppCatalogs.cloudLlmPresets)
              VbChip(
                label: preset.name,
                compact: true,
                selected: preset.id == _preset.id,
                onTap: _busy
                    ? null
                    : () => setState(() {
                        _preset = preset;
                        _error = null;
                      }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        VbInput(
          controller: _key,
          label: tx('API key'),
          hint: _preset.providerType == AiProviderType.anthropic
              ? 'sk-ant-…'
              : 'sk-…',
          prefixIcon: Icons.key_rounded,
          obscureText: true,
        ),
        if (_isAzure) ...[
          const SizedBox(height: 10),
          VbInput(
            controller: _endpoint,
            label: tx('Endpoint'),
            hint: _preset.endpointHint ?? _preset.defaultBaseUrl,
            prefixIcon: Icons.dns_outlined,
          ),
        ],
        const SizedBox(height: 10),
        VbInput(
          controller: _model,
          label: tx(_preset.modelLabel),
          hint: _preset.defaultModelId,
          prefixIcon: Icons.psychology_outlined,
          compact: true,
        ),
        const SizedBox(height: 12),
        _PrivacyNote(
          text:
              txf(
                'Only the transcript you use these features on is sent to {0}. Recording, speech recognition and your other AI stay on this device.',
                [_preset.name],
              ) +
              (privateOn
                  ? ' ${tx('Private AI mode will be turned off.')}'
                  : ''),
        ),
      ],
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({this.highlight});

  final CloudAiFeature? highlight;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.questionBlue.withAlpha(50)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            c.accentSoft,
            c.questionBlue.withAlpha(c.isDark ? 30 : 18),
            c.surface,
          ],
          stops: const [0, 0.55, 1],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const CloudAiGlyph(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            tx('Cloud AI'),
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: c.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        VbStatusBadge(
                          label: tx('Advanced'),
                          tone: VbTone.info,
                          compact: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tx('Bigger-brain features on your own cloud model.'),
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        color: c.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final f in CloudAiFeature.values)
            _FeatureRow(feature: f, highlighted: f == highlight),
        ],
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({required this.feature, required this.highlighted});

  final CloudAiFeature feature;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
      decoration: BoxDecoration(
        color: highlighted ? c.surface : c.surface.withAlpha(150),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlighted ? c.accent.withAlpha(140) : c.border,
          width: highlighted ? 1.4 : 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: highlighted ? c.accent : c.accentSoft,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              feature.icon,
              size: 16,
              color: highlighted ? Colors.white : c.accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        tx(feature.title),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      tx(feature.where),
                      style: TextStyle(fontSize: 11, color: c.inkMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  tx(feature.caption),
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.3,
                    color: c.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Unlock extends StatelessWidget {
  const _Unlock({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final tone = vbTonePalette(c, VbTone.warning);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tone.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tone.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: tone.fg),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: c.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PrivacyNote extends StatelessWidget {
  const _PrivacyNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(Icons.lock_outline_rounded, size: 13, color: c.inkMuted),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 11.5, height: 1.4, color: c.inkMuted),
          ),
        ),
      ],
    );
  }
}

/// Settings card for the Cloud AI features: what they are, the cloud model
/// they use, and what to do when they are off.
class CloudAiSettingsCard extends StatelessWidget {
  const CloudAiSettingsCard({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final settings = state.settingsController;
    final block = settings.cloudAiBlock();
    final providers = settings.cloudAiProviders;
    final provider = settings.cloudAiProvider;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c.accentSoft.withAlpha(150), c.surface, c.surface],
          stops: const [0, 0.45, 1],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const CloudAiGlyph(size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx('Cloud AI'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    Text(
                      tx('Advanced features on your own cloud model'),
                      style: TextStyle(fontSize: 12, color: c.inkSecondary),
                    ),
                  ],
                ),
              ),
              VbStatusBadge(
                label: block == null ? tx('On') : tx('Off'),
                tone: block == null ? VbTone.success : VbTone.neutral,
                showDot: true,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in CloudAiFeature.values)
                VbStatusBadge(
                  label: tx(f.title),
                  icon: f.icon,
                  tone: block == null ? VbTone.accent : VbTone.neutral,
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (block == null && provider != null)
            VbSelect<String>(
              value: provider.id,
              fullWidth: true,
              compact: true,
              title: tx('Cloud model'),
              options: [
                for (final p in providers)
                  VbSelectOption(
                    value: p.id,
                    label: '${p.name} · ${p.modelId}',
                  ),
              ],
              onChanged: settings.setCloudAiProvider,
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  block == CloudAiBlock.privateMode
                      ? tx('Private AI mode keeps them off.')
                      : tx('Connect a cloud model to turn them on.'),
                  style: TextStyle(fontSize: 12.5, color: c.inkSecondary),
                ),
                VbButton(
                  label: block == CloudAiBlock.privateMode
                      ? tx('Turn on')
                      : tx('Connect a cloud model'),
                  icon: Icons.auto_awesome_rounded,
                  variant: VbButtonVariant.accent,
                  size: VbButtonSize.sm,
                  onPressed: () => VbModal.show<bool>(
                    context,
                    maxWidth: 480,
                    builder: (_) => CloudAiSheet(state: state),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
