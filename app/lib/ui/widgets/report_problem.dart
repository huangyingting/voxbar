import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../services/voxbar_cloud_api.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

/// "Report a problem": what happened, a way to answer (when signed out),
/// and by default the support report (app, device, settings, recent
/// operations and logs: no notes, transcripts or audio), sent to VoxBar
/// Cloud. The user gets a reference to quote; offline they can copy the
/// report instead.
class ReportProblemSheet extends StatefulWidget {
  const ReportProblemSheet({super.key, required this.state, this.message = ''});

  final AppState state;

  /// What happened, when the problem is already known (a failure's text).
  final String message;

  static Future<void> show(
    BuildContext context,
    AppState state, {
    String message = '',
  }) => VbModal.show<void>(
    context,
    maxWidth: 520,
    builder: (_) => ReportProblemSheet(state: state, message: message),
  );

  @override
  State<ReportProblemSheet> createState() => _ReportProblemSheetState();
}

class _ReportProblemSheetState extends State<ReportProblemSheet> {
  late final TextEditingController _message = TextEditingController(
    text: widget.message,
  );
  final TextEditingController _contact = TextEditingController();
  bool _includeReport = true;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final ref = await widget.state.system.sendProblemReport(
        message: text,
        contact: _contact.text.trim(),
        includeReport: _includeReport,
      );
      await Clipboard.setData(ClipboardData(text: ref));
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.state.system.message(
        txf('Report sent. Your reference is {0} (copied).', [ref]),
      );
    } on CloudApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.code == 'network'
            ? tx(
                "VoxBar Cloud can't be reached. Copy the report and send it another way.",
              )
            : e.message;
      });
    }
  }

  Future<void> _copyReport() async {
    await Clipboard.setData(
      ClipboardData(
        text:
            '${_message.text.trim()}\n\n${widget.state.system.buildSupportReport()}',
      ),
    );
    if (mounted) VbToast.show(context, tx('Report copied.'));
  }

  void _preview() {
    final report = widget.state.system.buildSupportReport();
    VbModal.show<void>(
      context,
      maxWidth: 760,
      builder: (ctx) => VbModalFrame(
        title: tx('What the report contains'),
        icon: Icons.description_outlined,
        onClose: () => Navigator.of(ctx).pop(),
        body: SelectableText(
          report,
          style: VoxbarTypography.mono(
            fontSize: VbFont.caption,
            color: ctx.vox.ink,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = widget.state.cloud.signedIn;
    return VbModalFrame(
      title: tx('Report a problem'),
      subtitle: tx(
        'Tell us what happened. The VoxBar team reads every report.',
      ),
      icon: Icons.support_agent_rounded,
      onClose: () => Navigator.of(context).pop(),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VbInput(
            controller: _message,
            label: tx('What happened?'),
            hint: tx(
              'e.g. The transcript stopped after 10 minutes of a Zoom call.',
            ),
            minLines: 4,
            maxLines: 8,
            autofocus: widget.message.isEmpty,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          if (!signedIn)
            VbInput(
              controller: _contact,
              label: tx('Email for a reply (optional)'),
              keyboardType: TextInputType.emailAddress,
            )
          else
            Text(
              tx('Sent with your VoxBar Cloud account, so we can reply.'),
              style: TextStyle(
                fontSize: VbFont.label,
                color: context.vox.inkMuted,
              ),
            ),
          const SizedBox(height: 12),
          VbSwitchTile(
            value: _includeReport,
            onChanged: (v) => setState(() => _includeReport = v),
            title: tx('Include the diagnostic report'),
            subtitle: tx(
              'App, device and settings, recent errors and logs. No notes, transcripts or audio.',
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: VbButton(
              label: tx('See what it contains'),
              icon: Icons.visibility_outlined,
              variant: VbButtonVariant.ghost,
              size: VbButtonSize.sm,
              onPressed: _preview,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(
                fontSize: VbFont.label,
                color: context.vox.liveRed,
              ),
            ),
          ],
        ],
      ),
      actions: [
        VbButton(
          label: tx('Copy report'),
          icon: Icons.content_copy_rounded,
          variant: VbButtonVariant.ghost,
          onPressed: _copyReport,
        ),
        VbButton(
          label: tx('Send'),
          icon: Icons.send_rounded,
          loading: _sending,
          onPressed: _message.text.trim().isEmpty || _sending ? null : _send,
        ),
      ],
    );
  }
}
