import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../components/vb_components.dart';
import '../workspace/workspace_session_modals.dart';

/// What each destination kind is for, shown in pickers.
String destinationKindLabel(DestinationKind kind) => tx(kind.label);

String destinationKindHint(DestinationKind kind) => switch (kind) {
  DestinationKind.folder => tx(
    'Save an export file to a folder on this computer.',
  ),
  DestinationKind.obsidian => tx(
    'Save a Markdown note into an Obsidian vault.',
  ),
  DestinationKind.notion => tx('Create a page in Notion.'),
  DestinationKind.slack => tx('Post the summary to a Slack channel.'),
  DestinationKind.teams => tx('Post the summary to a Teams channel.'),
  DestinationKind.telegram => tx('Send the summary to a Telegram chat.'),
  DestinationKind.webhook => tx('POST the notes as JSON to your own service.'),
  DestinationKind.desktop => tx('Show a notification on this computer.'),
};

/// Adds or edits a place meeting notes are sent to.
class DestinationEditor extends StatefulWidget {
  const DestinationEditor({super.key, required this.state, this.destination});

  final AppState state;
  final Destination? destination;

  /// Returns the saved destination, or null when cancelled.
  static Future<Destination?> show(
    BuildContext context,
    AppState state, {
    Destination? destination,
  }) => VbModal.show<Destination>(
    context,
    maxWidth: 540,
    builder: (_) => DestinationEditor(state: state, destination: destination),
  );

  @override
  State<DestinationEditor> createState() => _DestinationEditorState();
}

class _DestinationEditorState extends State<DestinationEditor> {
  late DestinationKind _kind =
      widget.destination?.kind ?? DestinationKind.folder;
  late final _name = TextEditingController(
    text: widget.destination?.name ?? '',
  );
  late final _endpoint = TextEditingController(
    text: widget.destination?.endpointOrPath ?? '',
  );
  late final _token = TextEditingController(
    text: widget.destination?.apiToken ?? '',
  );
  late final _parent = TextEditingController(
    text: widget.destination?.databaseOrParentId ?? '',
  );
  late final _channel = TextEditingController(
    text: widget.destination?.channelOrFolder ?? '',
  );
  late String _format = widget.destination?.format ?? 'markdown';
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _endpoint, _token, _parent, _channel]) {
      c.dispose();
    }
    super.dispose();
  }

  Destination _draft() {
    final name = _name.text.trim().isEmpty
        ? destinationKindLabel(_kind)
        : _name.text.trim();
    final existing = widget.destination;
    return Destination(
      id: existing?.id ?? 'dest_${widget.state.uuid.v4().substring(0, 8)}',
      kind: _kind,
      name: name,
      enabled: existing?.enabled ?? true,
      endpointOrPath: _endpoint.text.trim(),
      apiToken: _token.text.trim(),
      databaseOrParentId: _parent.text.trim(),
      channelOrFolder: _channel.text.trim(),
      format: _format,
      lastExportAt: existing?.lastExportAt,
      lastStatus: existing?.lastStatus ?? '',
      createdAt: existing?.createdAt ?? DateTime.now(),
    );
  }

  Future<void> _save() async {
    final saved = await widget.state.automation.saveDestination(_draft());
    if (mounted) Navigator.of(context).pop(saved);
  }

  Future<void> _findTelegramChats() async {
    setState(() => _busy = true);
    try {
      final chats = await widget.state.automation.detectTelegramChats(
        _token.text,
      );
      if (chats.isNotEmpty) _channel.text = chats.first.chatId;
    } catch (e) {
      if (mounted) VbToast.show(context, '$e', tone: VbTone.danger);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Widget> _fields() {
    Widget gap() => const SizedBox(height: 12);
    return switch (_kind) {
      DestinationKind.folder => [
        VbInput(
          controller: _endpoint,
          label: tx('Folder'),
          hint: tx('e.g. /home/me/Meeting notes'),
        ),
        gap(),
        VbSelect<String>(
          value: _format,
          fullWidth: true,
          label: tx('File format'),
          options: [
            VbSelectOption(value: 'markdown', label: tx('Markdown (.md)')),
            VbSelectOption(value: 'html', label: tx('HTML (.html)')),
            VbSelectOption(value: 'json', label: tx('JSON (.json)')),
            VbSelectOption(value: 'srt', label: tx('Subtitles (.srt)')),
            VbSelectOption(value: 'plainText', label: tx('Plain text (.txt)')),
          ],
          onChanged: (v) => setState(() => _format = v),
        ),
      ],
      DestinationKind.obsidian => [
        VbInput(
          controller: _endpoint,
          label: tx('Vault folder'),
          hint: tx('e.g. /home/me/Obsidian/Work'),
        ),
        gap(),
        VbInput(
          controller: _channel,
          label: tx('Subfolder'),
          hint: 'VoxBar Meetings',
        ),
      ],
      DestinationKind.notion => [
        VbInput(
          controller: _token,
          label: tx('Notion integration token'),
          obscureText: true,
        ),
        gap(),
        VbInput(controller: _parent, label: tx('Parent page or database ID')),
      ],
      DestinationKind.slack || DestinationKind.teams => [
        VbInput(
          controller: _endpoint,
          label: tx('Incoming webhook URL'),
          hint: 'https://…',
        ),
      ],
      DestinationKind.webhook => [
        VbInput(controller: _endpoint, label: tx('URL'), hint: 'https://…'),
        gap(),
        VbInput(
          controller: _token,
          label: tx('Authorization header (optional)'),
          obscureText: true,
        ),
      ],
      DestinationKind.telegram => [
        VbInput(
          controller: _token,
          label: tx('Bot token (from @BotFather)'),
          obscureText: true,
        ),
        gap(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: VbInput(
                controller: _channel,
                label: tx('Chat ID'),
                hint: '-1001234567890',
              ),
            ),
            const SizedBox(width: 8),
            VbButton(
              label: tx('Find chat'),
              variant: VbButtonVariant.secondary,
              size: VbButtonSize.sm,
              onPressed: _busy ? null : _findTelegramChats,
            ),
          ],
        ),
      ],
      DestinationKind.desktop => const [],
    };
  }

  @override
  Widget build(BuildContext context) {
    return VbModalFrame(
      title: widget.destination == null
          ? tx('Add destination')
          : tx('Edit destination'),
      icon: destinationIcon(_kind),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.destination == null) ...[
            VbSelect<DestinationKind>(
              value: _kind,
              fullWidth: true,
              label: tx('Send to'),
              options: [
                for (final k in DestinationKind.values)
                  VbSelectOption(
                    value: k,
                    label: destinationKindLabel(k),
                    icon: destinationIcon(k),
                  ),
              ],
              onChanged: (v) => setState(() => _kind = v),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            destinationKindHint(_kind),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          VbInput(
            controller: _name,
            label: tx('Name'),
            hint: destinationKindLabel(_kind),
          ),
          const SizedBox(height: 12),
          ..._fields(),
          if (!_kind.isLocal) ...[
            const SizedBox(height: 10),
            Text(
              tx('Not used while Private AI mode is on.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        VbButton(
          label: tx('Test'),
          variant: VbButtonVariant.ghost,
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  await widget.state.automation.testDestination(_draft());
                  if (mounted) setState(() => _busy = false);
                },
        ),
        VbButton(
          label: tx('Cancel'),
          variant: VbButtonVariant.ghost,
          onPressed: () => Navigator.of(context).pop(),
        ),
        VbButton(
          label: tx('Save'),
          variant: VbButtonVariant.primary,
          onPressed: _save,
        ),
      ],
    );
  }
}
