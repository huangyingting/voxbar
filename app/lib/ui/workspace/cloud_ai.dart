import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../data/third_party_notices.dart';
import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/voxbar_cloud_api.dart';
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

  /// The feature's name in the VoxBar Cloud API.
  String get apiName => switch (this) {
    catchUp => 'catch_up',
    translate => 'translate',
    polish => 'polish',
  };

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
      feature.apiName,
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

  /// Makes AI notes and Ask AI available: VoxBar Cloud sign-in, or the
  /// user's own key. Returns whether to go on: AI is ready, or the user
  /// chose the basic on-device notes ([allowBasic]).
  static Future<bool> ensureAi(
    BuildContext context,
    AppState state, {
    bool allowBasic = true,
  }) async {
    if (state.models.modelReadiness.llmReady || state.settings.privateAiMode) {
      return true;
    }
    final go = await VbModal.show<bool>(
      context,
      maxWidth: 480,
      builder: (_) =>
          CloudAiSheet(state: state, general: true, allowBasic: allowBasic),
    );
    return go ?? false;
  }

  /// Opens VoxBar Cloud sign-in (or own-key) setup.
  static Future<void> setUpAi(BuildContext context, AppState state) =>
      VbModal.show<bool>(
        context,
        maxWidth: 480,
        builder: (_) => CloudAiSheet(state: state, general: true),
      );

  /// A user-facing message for a failed Cloud AI request.
  static String errorText(Object error) =>
      error is CloudAiException ? error.userMessage : '$error';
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
        color: c.onAccent,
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
    final fg = active ? c.onAccent : c.ink;
    final iconColor = active ? c.onAccent : c.accent;
    Widget pill = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(VbRadius.pill),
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
          borderRadius: BorderRadius.circular(VbRadius.pill),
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
                      fontSize: VbFont.body,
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
    this.general = false,
    this.allowBasic = false,
  });

  final AppState state;

  /// Sets up AI in general (notes, Ask AI) rather than one Pro feature.
  final bool general;

  /// Offers to continue with the basic on-device notes instead.
  final bool allowBasic;

  /// The feature the user tried, highlighted.
  final CloudAiFeature? feature;
  final String? sessionId;

  @override
  State<CloudAiSheet> createState() => _CloudAiSheetState();
}

class _CloudAiSheetState extends State<CloudAiSheet> {
  // VoxBar Cloud sign-in.
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _create = false;

  // Bring your own key.
  bool _ownKey = false;
  final _key = TextEditingController();
  final _endpoint = TextEditingController();
  final _model = TextEditingController();
  late CloudLlmPreset _preset = AppCatalogs.cloudLlmPresets.first;

  bool _busy = false;
  String? _error;

  AppState get state => widget.state;
  SettingsController get settings => state.settingsController;
  String get _feature => widget.general
      ? 'summary'
      : (widget.feature ?? CloudAiFeature.catchUp).apiName;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _key.dispose();
    _endpoint.dispose();
    _model.dispose();
    super.dispose();
  }

  bool get _isAzure => _preset.providerType == AiProviderType.azureOpenAi;

  CloudAiBlock? _block() => settings.cloudAiBlock(
    state.meetings.getSessionById(widget.sessionId),
    _feature,
  );

  Future<void> _run(Future<bool> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    final ready = widget.general
        ? state.models.modelReadiness.llmReady
        : _block() == null;
    if (ok && ready) Navigator.of(context).pop(true);
  }

  Future<bool> _signIn() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = tx('Enter your email and password.'));
      return false;
    }
    try {
      await state.cloud.signIn(_email.text, _password.text, create: _create);
      // Signing in is a choice to use the cloud.
      if (settings.settings.privateAiMode) {
        await settings.setPrivateAiMode(false);
      }
      return true;
    } on CloudApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    }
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
      routeAllAi: widget.general,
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

  Future<bool> _upgrade() async {
    try {
      await state.cloud.upgrade();
    } on CloudApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    // Checkout finishes in the browser; the plan updates on return.
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return ListenableBuilder(
      listenable: Listenable.merge([settings, state.cloud]),
      builder: (context, _) {
        final session = state.meetings.getSessionById(widget.sessionId);
        final block = _block();
        final provider = settings.cloudAiProviderFor(_feature);
        final ownKey =
            _ownKey &&
            (block == CloudAiBlock.signIn || block == CloudAiBlock.upgrade);
        final (
          String label,
          IconData icon,
          Future<bool> Function() action,
        ) = switch (block) {
          _ when ownKey => (
            txf('Connect {0}', [_preset.name]),
            Icons.link_rounded,
            _connect,
          ),
          CloudAiBlock.upgrade => (
            tx('Upgrade to Pro'),
            Icons.workspace_premium_outlined,
            _upgrade,
          ),
          CloudAiBlock.privateMode => (
            tx('Turn off Private AI mode'),
            Icons.lock_open_rounded,
            () async {
              await settings.setPrivateAiMode(false);
              return true;
            },
          ),
          CloudAiBlock.privateNote => (
            tx('Allow cloud AI for this note'),
            Icons.lock_open_rounded,
            () async {
              await state.meetings.toggleSessionPrivateOnly(session!.id);
              return true;
            },
          ),
          _ => (
            _create ? tx('Create free account') : tx('Sign in'),
            Icons.login_rounded,
            _signIn,
          ),
        };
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
                    _Hero(highlight: widget.feature, general: widget.general),
                    const SizedBox(height: 18),
                    if (ownKey)
                      _connectForm(c)
                    else
                      switch (block) {
                        CloudAiBlock.upgrade => _Unlock(
                          icon: Icons.workspace_premium_outlined,
                          title: tx('Part of VoxBar Pro'),
                          body: tx(
                            'Catch me up, Translate and Polish come with Pro, along with a larger monthly AI allowance.',
                          ),
                        ),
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
                        _ => _signInForm(c),
                      },
                    if (block == CloudAiBlock.signIn ||
                        block == CloudAiBlock.upgrade) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: VbButton(
                          label: ownKey
                              ? tx('Use VoxBar Cloud instead')
                              : tx('Use your own API key instead'),
                          icon: ownKey
                              ? Icons.cloud_outlined
                              : Icons.key_rounded,
                          variant: VbButtonVariant.ghost,
                          size: VbButtonSize.sm,
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _ownKey = !_ownKey;
                                  _error = null;
                                }),
                        ),
                      ),
                    ],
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
                                fontSize: VbFont.label,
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
                    label: label,
                    icon: icon,
                    variant: VbButtonVariant.accent,
                    size: VbButtonSize.lg,
                    fullWidth: true,
                    loading: _busy || state.cloud.busy,
                    onPressed: _busy ? null : () => _run(action),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: VbButton(
                      label: widget.allowBasic
                          ? tx('Use basic notes on this device')
                          : tx('Not now'),
                      variant: VbButtonVariant.ghost,
                      size: VbButtonSize.sm,
                      onPressed: () =>
                          Navigator.of(context).pop(widget.allowBasic),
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

  Widget _signInForm(VoxbarColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VbSegmentedControl<bool>(
          value: _create,
          expand: true,
          options: [
            VbSegmentOption(value: false, label: tx('Sign in')),
            VbSegmentOption(value: true, label: tx('Create account')),
          ],
          onChanged: (v) => setState(() {
            _create = v;
            _error = null;
          }),
        ),
        const SizedBox(height: 12),
        VbInput(
          controller: _email,
          label: tx('Email'),
          hint: 'you@example.com',
          prefixIcon: Icons.alternate_email_rounded,
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 10),
        VbInput(
          controller: _password,
          label: tx('Password'),
          hint: _create ? tx('At least 8 characters') : null,
          prefixIcon: Icons.lock_outline_rounded,
          obscureText: true,
          onSubmitted: (_) => _run(_signIn),
        ),
        const SizedBox(height: 12),
        _PrivacyNote(
          text: tx(
            'VoxBar Cloud writes your AI notes. Only the text you use AI on is sent; audio and speech recognition stay on this device, and nothing is kept after the answer.',
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _create
                  ? tx('By creating an account you agree to the')
                  : tx('VoxBar Cloud is covered by the'),
              style: TextStyle(fontSize: VbFont.caption, color: c.inkMuted),
            ),
            VbButton(
              label: tx('Terms of service'),
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              onPressed: () =>
                  state.updates.openUrl(LegalLinks.terms(zh: UiText.isChinese)),
            ),
            VbButton(
              label: tx('Privacy policy'),
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              onPressed: () => state.updates.openUrl(
                LegalLinks.privacy(zh: UiText.isChinese),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _connectForm(VoxbarColors c) {
    final privateOn = settings.settings.privateAiMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tx('Connect your own cloud model'),
          style: TextStyle(
            fontSize: VbFont.body,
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
  const _Hero({this.highlight, this.general = false});

  final CloudAiFeature? highlight;

  /// VoxBar Cloud in general (AI notes), not one Pro feature.
  final bool general;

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
                            general ? 'VoxBar Cloud' : tx('Cloud AI'),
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
                          label: general ? tx('Free to start') : 'Pro',
                          tone: VbTone.info,
                          compact: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      general
                          ? tx(
                              'AI for your meetings. Speech stays on this device.',
                            )
                          : tx(
                              'Advanced AI from VoxBar Cloud or your own key.',
                            ),
                      style: TextStyle(
                        fontSize: VbFont.label,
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
          if (general) ...[
            _FeatureRow(
              icon: Icons.auto_awesome_rounded,
              title: tx('AI meeting notes'),
              where: tx('Free'),
              caption: tx(
                'Summaries, decisions and action items after every meeting.',
              ),
            ),
            _FeatureRow(
              icon: Icons.forum_outlined,
              title: tx('Ask about your meetings'),
              where: tx('Free'),
              caption: tx('Answers with sources from your notes.'),
            ),
            _FeatureRow(
              icon: Icons.workspace_premium_outlined,
              title: 'Pro',
              where: '',
              caption: tx(
                'Catch me up, Translate and Polish, and a larger monthly allowance.',
              ),
            ),
          ] else
            for (final f in CloudAiFeature.values)
              _FeatureRow.of(f, highlighted: f == highlight),
        ],
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.where,
    required this.caption,
  }) : highlighted = false;

  _FeatureRow.of(CloudAiFeature f, {this.highlighted = false})
    : icon = f.icon,
      title = tx(f.title),
      where = tx(f.where),
      caption = tx(f.caption);

  final IconData icon;
  final String title;
  final String where;
  final String caption;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
      decoration: BoxDecoration(
        color: highlighted ? c.surface : c.surface.withAlpha(150),
        borderRadius: BorderRadius.circular(VbRadius.lg),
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
              icon,
              size: 16,
              color: highlighted ? c.onAccent : c.accent,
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
                        title,
                        style: TextStyle(
                          fontSize: VbFont.body,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      where,
                      style: TextStyle(fontSize: 11, color: c.inkMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  caption,
                  style: TextStyle(
                    fontSize: VbFont.caption,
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
        borderRadius: BorderRadius.circular(VbRadius.lg),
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
                    fontSize: VbFont.body,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: VbFont.label,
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
            style: TextStyle(
              fontSize: VbFont.caption,
              height: 1.4,
              color: c.inkMuted,
            ),
          ),
        ),
      ],
    );
  }
}

/// Settings card for VoxBar Cloud: the account, plan and this month's AI
/// usage, upgrading, and the model behind the Cloud AI features.
class CloudAiSettingsCard extends StatelessWidget {
  const CloudAiSettingsCard({super.key, required this.state});

  final AppState state;

  void _openSheet(BuildContext context) => VbModal.show<bool>(
    context,
    maxWidth: 480,
    builder: (_) => CloudAiSheet(state: state),
  );

  Future<void> _guard(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } on CloudApiException catch (e) {
      if (context.mounted) {
        VbToast.show(context, e.message, tone: VbTone.danger);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final settings = state.settingsController;
    final cloud = state.cloud;
    final account = cloud.account;
    final own = settings.cloudAiProviders;
    final chosen = own
        .where((p) => p.id == settings.settings.cloudAiProviderId)
        .firstOrNull;
    final private = settings.settings.privateAiMode;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(VbRadius.xl),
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
                      'VoxBar Cloud',
                      style: TextStyle(
                        fontSize: VbFont.reading,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    Text(
                      cloud.signedIn
                          ? (account?.email ?? tx('Signed in'))
                          : tx('AI notes, questions and summaries'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: VbFont.small,
                        color: c.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (cloud.signedIn)
                VbStatusBadge(
                  label: (account?.isPro ?? false) ? 'Pro' : tx('Free'),
                  tone: (account?.isPro ?? false)
                      ? VbTone.accent
                      : VbTone.neutral,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (!cloud.signedIn)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  tx('Sign in to get AI notes. Speech stays on this device.'),
                  style: TextStyle(
                    fontSize: VbFont.label,
                    color: c.inkSecondary,
                  ),
                ),
                VbButton(
                  label: tx('Sign in or create account'),
                  icon: Icons.login_rounded,
                  variant: VbButtonVariant.accent,
                  size: VbButtonSize.sm,
                  onPressed: () => _openSheet(context),
                ),
              ],
            )
          else ...[
            if (account != null && account.tokensLimit > 0) ...[
              VbProgressBar(
                value: account.usage,
                label: tx('AI used this month'),
                trailing: '${(account.usage * 100).round()}%',
                tone: account.usage > 0.9 ? VbTone.warning : VbTone.accent,
              ),
              const SizedBox(height: 10),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (account != null && !account.isPro && account.billing)
                  VbButton(
                    label: tx('Upgrade to Pro'),
                    icon: Icons.workspace_premium_outlined,
                    variant: VbButtonVariant.accent,
                    size: VbButtonSize.sm,
                    onPressed: () => _guard(context, cloud.upgrade),
                  ),
                if (account?.isPro ?? false)
                  VbButton(
                    label: tx('Manage subscription'),
                    icon: Icons.receipt_long_outlined,
                    variant: VbButtonVariant.secondary,
                    size: VbButtonSize.sm,
                    onPressed: () => _guard(context, cloud.manageSubscription),
                  ),
                VbButton(
                  label: tx('Sign out'),
                  icon: Icons.logout_rounded,
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.sm,
                  onPressed: cloud.signOut,
                ),
                VbButton(
                  label: tx('Delete account'),
                  variant: VbButtonVariant.ghost,
                  size: VbButtonSize.sm,
                  onPressed: () async {
                    final ok = await VbConfirmModal.show(
                      context,
                      title: tx('Delete your VoxBar Cloud account?'),
                      message: tx(
                        'Your account, plan and usage are deleted from VoxBar Cloud. Notes on this device stay.',
                      ),
                      confirmLabel: tx('Delete'),
                      destructive: true,
                    );
                    if (ok && context.mounted) {
                      await _guard(context, cloud.deleteAccount);
                    }
                  },
                ),
              ],
            ),
          ],
          if (private) ...[
            const SizedBox(height: 10),
            Text(
              tx('Private AI mode is on: AI runs on this device only.'),
              style: TextStyle(fontSize: VbFont.small, color: c.followUpAmber),
            ),
          ],
          if (own.isNotEmpty) ...[
            const SizedBox(height: 12),
            VbSelect<String>(
              value: chosen?.id ?? '',
              fullWidth: true,
              compact: true,
              title: tx('Catch me up, Translate and Polish use'),
              options: [
                VbSelectOption(value: '', label: 'VoxBar Cloud'),
                for (final p in own)
                  VbSelectOption(
                    value: p.id,
                    label: '${p.name} · ${p.modelId} (${tx('own key')})',
                  ),
              ],
              onChanged: settings.setCloudAiProvider,
            ),
          ],
        ],
      ),
    );
  }
}
