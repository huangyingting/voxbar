import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../services/export_service.dart';
import '../../services/wav_waveform_service.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../widgets/vox_design_kit.dart';

class SessionDetailScreen extends StatefulWidget {
  const SessionDetailScreen({
    super.key,
    required this.state,
    required this.session,
  });

  final AppState state;
  final SessionRecord session;

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  String _transcriptFilter = '';
  bool _onlyBookmarked = false;
  double _playbackPosition = 0.25;
  late TextEditingController _notesController;
  final _transcriptSearchCtrl = TextEditingController();
  Timer? _notesDebounce;
  String? _pendingNotesSessionId;

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(text: widget.session.liveNotes);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.state.loadWaveformForSession(widget.session.id);
      }
    });
  }

  @override
  void didUpdateWidget(covariant SessionDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.id != widget.session.id) {
      _flushNotesSave();
      _notesController.text = widget.session.liveNotes;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.state.loadWaveformForSession(widget.session.id);
        }
      });
    }
  }

  void _scheduleNotesSave(String sessionId, String value) {
    _pendingNotesSessionId = sessionId;
    _notesDebounce?.cancel();
    _notesDebounce = Timer(const Duration(milliseconds: 400), () {
      _pendingNotesSessionId = null;
      widget.state.updateSessionLiveNotes(sessionId, value);
    });
  }

  void _flushNotesSave() {
    final pendingId = _pendingNotesSessionId;
    _notesDebounce?.cancel();
    _notesDebounce = null;
    _pendingNotesSessionId = null;
    if (pendingId != null) {
      widget.state.updateSessionLiveNotes(pendingId, _notesController.text);
    }
  }

  @override
  void dispose() {
    _flushNotesSave();
    _notesController.dispose();
    _transcriptSearchCtrl.dispose();
    super.dispose();
  }

  void _showExportDialog(BuildContext context) {
    final session = widget.session;
    final turns = widget.state.turnsForSession(session.id);
    final items = widget.state.actionItemsForSession(session.id);
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final isZh = strings.isChinese;
    var selected = ExportFormat.markdown;
    var anonymize = false;

    String formatLabel(ExportFormat fmt) => switch (fmt) {
          ExportFormat.mermaidMindmap => strings.exportMermaid,
          _ => fmt.name.toUpperCase(),
        };

    showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final output = ExportService.exportSession(
              session: session,
              turns: turns,
              actionItems: items,
              format: selected,
              anonymize: anonymize,
            );
            return Dialog(
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: 720, maxHeight: 660),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            isZh ? '导出与分享会话' : 'Export & Share Session',
                            style: Theme.of(ctx).textTheme.titleLarge,
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ...ExportFormat.values.map((fmt) {
                            return ChoiceChip(
                              label: Text(formatLabel(fmt)),
                              selected: selected == fmt,
                              onSelected: (_) =>
                                  setDialogState(() => selected = fmt),
                            );
                          }),
                          FilterChip(
                            avatar: const Icon(Icons.shield_outlined, size: 15),
                            label: Text(isZh ? '脱敏 PII' : 'Anonymize PII'),
                            selected: anonymize,
                            onSelected: (v) =>
                                setDialogState(() => anonymize = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: ctx.vox.elevated,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: ctx.vox.border),
                          ),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              output,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text(
                            '${isZh ? '建议文件名' : 'Filename'}: ${session.id}${anonymize ? '_redacted' : ''}.${ExportService.extensionFor(selected)}',
                            style: Theme.of(ctx).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final saved =
                                      await widget.state.saveSessionExportFile(
                                    sessionId: session.id,
                                    format: selected,
                                    anonymize: anonymize,
                                  );
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                  if (mounted && saved != null) {
                                    ScaffoldMessenger.of(this.context)
                                        .showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          isZh
                                              ? '已保存到本地：$saved'
                                              : 'Saved export to $saved',
                                        ),
                                      ),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.save_alt_rounded,
                                    size: 16),
                                label: Text(strings.saveToFile),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.icon(
                                onPressed: () async {
                                  await Clipboard.setData(
                                      ClipboardData(text: output));
                                  if (ctx.mounted) {
                                    Navigator.of(ctx).pop();
                                  }
                                  if (mounted) {
                                    ScaffoldMessenger.of(this.context)
                                        .showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          isZh
                                              ? '已复制 ${formatLabel(selected)} 导出内容到剪贴板。'
                                              : 'Copied ${anonymize ? 'anonymized ' : ''}${formatLabel(selected)} export to clipboard.',
                                        ),
                                      ),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.copy, size: 16),
                                label: Text(isZh ? '复制内容' : 'Copy Export'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showBrandedShareDialog(BuildContext context, SessionRecord session) {
    var format = 'html';
    var anonymize = widget.state.settings.shareBranding.hideParticipantNames;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final preview = widget.state.previewBrandedShareForSession(
            sessionId: session.id,
            format: format,
            anonymizeOverride: anonymize,
          );
          return Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('Branded Share Bundle',
                            style: Theme.of(ctx).textTheme.titleLarge),
                        const Spacer(),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('HTML Page'),
                          selected: format == 'html',
                          onSelected: (_) =>
                              setDialogState(() => format = 'html'),
                        ),
                        ChoiceChip(
                          label: const Text('Markdown'),
                          selected: format == 'markdown',
                          onSelected: (_) =>
                              setDialogState(() => format = 'markdown'),
                        ),
                        FilterChip(
                          avatar: const Icon(Icons.shield_outlined, size: 15),
                          label: const Text('Anonymize PII'),
                          selected: anonymize,
                          onSelected: (v) =>
                              setDialogState(() => anonymize = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ctx.vox.elevated,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: ctx.vox.border),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            preview?.content ?? 'Preview unavailable.',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Brand: ${widget.state.settings.shareBranding.brandName}',
                            style: Theme.of(ctx).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          onPressed: preview == null
                              ? null
                              : () async {
                                  await Clipboard.setData(
                                      ClipboardData(text: preview.content));
                                  if (mounted) {
                                    ScaffoldMessenger.of(this.context)
                                        .showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'Copied branded share output.'),
                                      ),
                                    );
                                  }
                                },
                          icon: const Icon(Icons.copy, size: 16),
                          label: const Text('Copy'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: () async {
                            final record = await widget.state
                                .publishBrandedShareForSession(
                              sessionId: session.id,
                              format: format,
                              anonymizeOverride: anonymize,
                            );
                            if (ctx.mounted) {
                              Navigator.of(ctx).pop();
                            }
                            if (mounted && record != null) {
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      'Published share link: ${record.filePath}'),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.link_rounded, size: 16),
                          label: const Text('Publish Revocable Link'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showCarryOverDialog(BuildContext context, SessionRecord session) {
    final targets = widget.state.activeSessions
        .where((s) => s.id != session.id)
        .toList();
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Create another session to carry pending tasks into.'),
        ),
      );
      return;
    }
    var targetId = targets.first.id;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Carry Over Pending Tasks'),
          content: SizedBox(
            width: 400,
            child: DropdownButtonFormField<String>(
              initialValue: targetId,
              decoration: const InputDecoration(
                labelText: 'Destination session',
              ),
              items: targets
                  .map((s) => DropdownMenuItem(
                        value: s.id,
                        child: Text(s.title, overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v != null) setDialogState(() => targetId = v);
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await widget.state.carryOverPendingTasks(
                  fromSessionId: session.id,
                  toSessionId: targetId,
                );
              },
              child: const Text('Carry Over'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showRenameSpeakerDialog(
    BuildContext context,
    SessionRecord session,
    SessionSpeaker speaker,
  ) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final nameCtrl = TextEditingController(text: speaker.name);
    final roleCtrl = TextEditingController(text: speaker.role);
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(strings.isChinese
              ? '重命名发言人「${speaker.name}」'
              : 'Rename Speaker "${speaker.name}"'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: strings.isChinese ? '发言人姓名' : 'Speaker name',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: roleCtrl,
                  decoration: InputDecoration(
                    labelText:
                        strings.isChinese ? '角色（可选）' : 'Role (optional)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                final trimmed = nameCtrl.text.trim();
                if (trimmed.isEmpty) return;
                await widget.state.renameSpeakerInSession(
                  sessionId: session.id,
                  speakerId: speaker.id,
                  newName: trimmed,
                  newRole: roleCtrl.text.trim(),
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: Text(strings.isChinese ? '重命名' : 'Rename'),
            ),
          ],
        ),
      );
    } finally {
      nameCtrl.dispose();
      roleCtrl.dispose();
    }
  }

  void _showMergeSpeakerDialog(
    BuildContext context,
    SessionRecord session,
    SessionSpeaker source,
  ) {
    final others =
        session.speakers.where((s) => s.id != source.id).toList();
    if (others.isEmpty) return;
    var targetId = others.first.id;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Merge "${source.name}" into Speaker'),
          content: DropdownButtonFormField<String>(
            initialValue: targetId,
            decoration: const InputDecoration(labelText: 'Target speaker'),
            items: others
                .map((s) => DropdownMenuItem(
                      value: s.id,
                      child: Text(s.name),
                    ))
                .toList(),
            onChanged: (v) {
              if (v != null) setDialogState(() => targetId = v);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await widget.state.mergeSpeakersInSession(
                  sessionId: session.id,
                  sourceSpeakerId: source.id,
                  targetSpeakerId: targetId,
                );
              },
              child: const Text('Merge'),
            ),
          ],
        ),
      ),
    );
  }

  void _showRevisionsDialog(BuildContext context, SessionRecord session) {
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final revisions = widget.state.revisionsForSession(session.id);
          return AlertDialog(
            title: Text('Transcript Revisions (${revisions.length})'),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await widget.state.saveTranscriptRevision(
                          session.id,
                          label:
                              'Manual snapshot (${DateFormat('HH:mm:ss').format(DateTime.now())})',
                        );
                        setDialogState(() {});
                      },
                      icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                      label: const Text('Save Snapshot'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (revisions.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'No revisions yet. Edits, splits, merges, and speaker renames automatically snapshot here.',
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 300),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: revisions.length,
                        itemBuilder: (_, i) {
                          final rev = revisions[i];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(rev.label),
                            subtitle: Text(
                              '${DateFormat('MMM d, HH:mm:ss').format(rev.createdAt)} · ${rev.turnCount} turns',
                            ),
                            trailing: TextButton(
                              onPressed: () async {
                                await widget.state.restoreTranscriptRevision(
                                  session.id,
                                  rev.id,
                                );
                                if (ctx.mounted) Navigator.of(ctx).pop();
                              },
                              child: const Text('Restore'),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showEditTurnDialog(
    BuildContext context,
    SessionRecord session,
    TranscriptTurn turn,
  ) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final speakerCtrl = TextEditingController(text: turn.speakerName);
    final textCtrl = TextEditingController(text: turn.text);
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(strings.isChinese
              ? '编辑转写 (${turn.timestampLabel})'
              : 'Edit Turn (${turn.timestampLabel})'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: speakerCtrl,
                  decoration: InputDecoration(
                    labelText: strings.isChinese ? '发言人姓名' : 'Speaker name',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: textCtrl,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText:
                        strings.isChinese ? '转写内容' : 'Transcript text',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                await widget.state.editTranscriptTurn(
                  session.id,
                  turn.id,
                  speakerName: speakerCtrl.text,
                  text: textCtrl.text,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: Text(strings.isChinese ? '保存' : 'Save Turn'),
            ),
          ],
        ),
      );
    } finally {
      speakerCtrl.dispose();
      textCtrl.dispose();
    }
  }

  Future<void> _showEditSummarySectionDialog(
    BuildContext context,
    SessionRecord session,
    String section,
  ) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final summary = session.summary;
    final initialText = switch (section) {
      'overview' => summary?.overview ?? '',
      'takeaways' => (summary?.takeaways ?? const []).join('\n'),
      'decisions' => (summary?.decisions ?? const []).join('\n'),
      _ => '',
    };
    final title = switch (section) {
      'overview' =>
        strings.isChinese ? '编辑执行摘要' : 'Edit Executive Summary',
      'takeaways' => strings.isChinese
          ? '编辑核心要点（每行一条）'
          : 'Edit Key Takeaways (one per line)',
      'decisions' => strings.isChinese
          ? '编辑关键决策（每行一条）'
          : 'Edit Decisions Made (one per line)',
      _ => strings.isChinese ? '编辑摘要分段' : 'Edit Summary Section',
    };
    final ctrl = TextEditingController(text: initialText);
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: TextField(
              controller: ctrl,
              autofocus: true,
              minLines: 4,
              maxLines: 10,
              decoration: InputDecoration(
                hintText: strings.isChinese
                    ? '输入更新后的内容...'
                    : 'Enter updated content...',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                final raw = ctrl.text.trim();
                final lines = raw
                    .split('\n')
                    .map((l) => l.replaceFirst(RegExp(r'^[-*•]\s*'), '').trim())
                    .where((l) => l.isNotEmpty)
                    .toList();
                await widget.state.updateSessionSummarySection(
                  session.id,
                  overview: section == 'overview' ? raw : null,
                  takeaways: section == 'takeaways' ? lines : null,
                  decisions: section == 'decisions' ? lines : null,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: Text(strings.save),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  void _showDeleteAudioConfirmDialog(
    BuildContext context,
    SessionRecord session,
  ) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Audio File?'),
        content: const Text(
          'This removes the local WAV recording from disk to save storage while keeping the transcript, notes, action items, and summary intact.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await widget.state.deleteSessionAudio(session.id);
            },
            child: const Text('Delete Audio'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final session = widget.session;
    final turns = state.turnsForSession(session.id);
    final items = state.actionItemsForSession(session.id);
    final docs = state.documentsForSession(session.id);
    final seriesNav = state.seriesNavigationFor(session.id);
    final hasAudioFile =
        session.audioFilePath != null && session.audioFilePath!.isNotEmpty;
    final mentionedCards = state.knowledgeCards.where((card) {
      final combined =
          '${session.title} ${session.summary?.overview ?? ''} ${turns.map((t) => t.text).join(' ')}';
      return card.matchesText(combined) || card.sourceSessionId == session.id;
    }).toList();

    final strings = VoxStrings.of(state.settings.uiLocale);
    final isZh = strings.isChinese;

    Future<void> showDetailActionsSheet() async {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Text(
                      isZh ? '会话操作' : 'Session Actions',
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                  ),
                  if (session.status == SessionStatus.completed)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.mic_rounded, size: 20),
                      title: Text(strings.continueRecording),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        state.continueSessionRecording(session.id);
                      },
                    ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.auto_fix_high_outlined, size: 20),
                    title: Text(strings.enhanceTranscript),
                    onTap: state.isBusy
                        ? null
                        : () {
                            Navigator.of(ctx).pop();
                            state.enhanceSessionTranscript(session.id);
                          },
                  ),
                  if (state.settings.glossaryReplacements.isNotEmpty)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.spellcheck_rounded, size: 20),
                      title: Text(strings.applyGlossary),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        state.applyGlossaryToSession(session.id);
                      },
                    ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.auto_awesome, size: 20),
                    title: Text(strings.knowledgeScan),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      state.runKnowledgeScan(session.id);
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.forward_to_inbox_outlined, size: 20),
                    title: Text(strings.carryOver),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showCarryOverDialog(context, session);
                    },
                  ),
                  const Divider(height: 16),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.ios_share_outlined, size: 20),
                    title: Text(strings.exportLabel),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showExportDialog(context);
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.share_outlined, size: 20),
                    title: Text(strings.osShare),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      state.shareSessionMarkdown(session.id);
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.link_rounded, size: 20),
                    title: Text(strings.brandedShare),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showBrandedShareDialog(context, session);
                    },
                  ),
                  if (hasAudioFile) ...[
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.audiotrack_outlined, size: 20),
                      title: Text(strings.exportWav),
                      onTap: () async {
                        Navigator.of(ctx).pop();
                        final exported =
                            await state.exportSessionAudioWav(session.id);
                        if (context.mounted && exported != null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Exported WAV to $exported')),
                          );
                        }
                      },
                    ),
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.music_off_outlined, size: 20),
                      title: Text(strings.deleteAudio),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _showDeleteAudioConfirmDialog(context, session);
                      },
                    ),
                  ],
                  if (state.skills.isNotEmpty) ...[
                    const Divider(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(strings.runSkill,
                          style: Theme.of(ctx).textTheme.bodySmall),
                    ),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: state.skills
                            .map((sk) => ActionChip(
                                  avatar: const Icon(Icons.bolt_outlined,
                                      size: 14),
                                  label: Text(sk.name,
                                      style: const TextStyle(fontSize: 12)),
                                  onPressed: () async {
                                    Navigator.of(ctx).pop();
                                    final out = await state.runSkillOnSession(
                                        sk.id, session.id);
                                    if (context.mounted) {
                                      final skillTitle = state.lastSkillName;
                                      showDialog<void>(
                                        context: context,
                                        builder: (dCtx) => AlertDialog(
                                          title: Text((skillTitle != null &&
                                                  skillTitle.isNotEmpty)
                                              ? skillTitle
                                              : 'Skill Output'),
                                          content: SizedBox(
                                            width: 560,
                                            child: SingleChildScrollView(
                                              child: SelectableText(out),
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.of(dCtx).pop(),
                                              child: Text(strings.close),
                                            ),
                                          ],
                                        ),
                                      );
                                    }
                                  },
                                ))
                            .toList(),
                      ),
                    ),
                  ],
                  if (state.exportRules.isNotEmpty) ...[
                    const Divider(height: 16),
                    ...state.exportRules.map((r) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.send_to_mobile_outlined,
                              size: 20),
                          title: Text('${r.name} (${r.format})'),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            state.runExportRuleForSession(
                              rule: r,
                              sessionId: session.id,
                            );
                          },
                        )),
                  ],
                  if (state.externalConnectorsList.isNotEmpty) ...[
                    const Divider(height: 16),
                    ...state.externalConnectorsList.map((conn) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.publish_outlined, size: 20),
                          title: Text(
                              '${strings.publishLabel} → ${conn.name} (${conn.kind.label})'),
                          onTap: () async {
                            Navigator.of(ctx).pop();
                            try {
                              final res = await state.publishSessionToConnector(
                                connector: conn,
                                session: session,
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  SnackBar(content: Text(res.message)),
                                );
                              }
                            } catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  SnackBar(content: Text('Export failed: $e')),
                                );
                              }
                            }
                          },
                        )),
                  ],
                  const Divider(height: 16),
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.delete_outline,
                        size: 20, color: c.liveRed),
                    title: Text(
                      isZh ? '移至回收站' : 'Move to Trash',
                      style: TextStyle(color: c.liveRed),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      _flushNotesSave();
                      await state.trashSession(session.id);
                      state.closeSessionSubView();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return DefaultTabController(
      length: 6,
      child: Column(
        children: [
          // Clean minimalist single-row session header
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            decoration: BoxDecoration(
              color: c.surface,
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          tooltip: isZh ? '返回' : 'Back',
                          onPressed: () {
                            _flushNotesSave();
                            state.closeSessionSubView();
                          },
                          icon: const Icon(Icons.arrow_back),
                          visualDensity: VisualDensity.compact,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                session.title,
                                style: Theme.of(context).textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '${DateFormat('MM/dd HH:mm').format(session.createdAt)} · ${session.durationLabel} · ${session.audioMode.label}',
                                style: Theme.of(context).textTheme.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonalIcon(
                          onPressed: () => state.createChatThread(
                            title: 'Ask: ${session.title}',
                            attachedSessionIds: [session.id],
                            includeAllKnowledge: true,
                          ),
                          icon: const Icon(Icons.chat_bubble_outline, size: 15),
                          label: Text(strings.askAi),
                        ),
                        const SizedBox(width: 2),
                        IconButton(
                          tooltip: strings.moreTools,
                          onPressed: showDetailActionsSheet,
                          icon: const Icon(Icons.more_horiz_rounded),
                        ),
                      ],
                    ),
                if (seriesNav != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: c.elevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: c.border),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.repeat_rounded, size: 15, color: c.accent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Series: ${session.seriesName.isNotEmpty ? session.seriesName : (session.seriesId ?? "Recurring")} · Session ${seriesNav.index + 1} of ${seriesNav.total}',
                            style: const TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: seriesNav.previous == null
                              ? null
                              : () => state
                                  .openSessionDetail(seriesNav.previous!.id),
                          icon: const Icon(Icons.chevron_left, size: 16),
                          label: const Text('Previous'),
                        ),
                        TextButton.icon(
                          onPressed: seriesNav.next == null
                              ? null
                              : () =>
                                  state.openSessionDetail(seriesNav.next!.id),
                          icon: const Icon(Icons.chevron_right, size: 16),
                          label: const Text('Next'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                // Real synced waveform, playback & A/B highlight clip strip
                Builder(
                  builder: (context) {
                    final pb = state.playbackState;
                    final sameSession =
                        (session.audioFilePath != null &&
                            session.audioFilePath!.isNotEmpty &&
                            pb.audioPath == session.audioFilePath) ||
                        (session.audioFilePath == null && pb.durationMs > 0);
                    final progress =
                        sameSession ? pb.progress : _playbackPosition;
                    final playing = sameSession && pb.isPlaying;
                    final totalMs = sameSession && pb.durationMs > 0
                        ? pb.durationMs
                        : (session.durationSeconds > 0
                            ? session.durationSeconds * 1000
                            : 1000);
                    final totalSec = totalMs / 1000.0;
                    final posSec = sameSession
                        ? pb.positionMs / 1000.0
                        : progress * totalSec;
                    final wavData = state.cachedWaveformForSession(session.id);
                    return _WaveformStrip(
                      waveform: session.waveform,
                      wavWaveform: wavData,
                      positionSeconds: posSec,
                      totalSeconds: totalSec,
                      isZh: strings.isChinese,
                      canExportClip: session.audioFilePath != null &&
                          session.audioFilePath!.isNotEmpty,
                      onExportClip: (startSec, endSec) async {
                        final res = await state.exportSessionAudioClip(
                          sessionId: session.id,
                          startSeconds: startSec,
                          endSeconds: endSec,
                        );
                        if (mounted && res != null) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(
                              content: Text(
                                strings.isChinese
                                    ? '已导出高亮音频片段：${res.outputPath}'
                                    : 'Exported highlight clip: ${res.outputPath}',
                              ),
                            ),
                          );
                        }
                      },
                      durationLabel: sameSession && pb.positionMs > 0
                          ? '${_fmtPlaybackMs(pb.positionMs)} / ${session.durationLabel}'
                          : session.durationLabel,
                      position: progress,
                      isPlaying: playing,
                      speed: pb.speed,
                      onTogglePlay: () => state.toggleAudioPlayback(session),
                      onSeek: (v) {
                        setState(() => _playbackPosition = v);
                        final targetSec = ((v * totalMs) / 1000).round();
                        state.seekAudioPlaybackSeconds(targetSec);
                      },
                      onCycleSpeed: () {
                        const speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
                        final idx = speeds
                            .indexWhere((s) => (s - pb.speed).abs() < 0.05);
                        final next = speeds[(idx + 1) % speeds.length];
                        state.setAudioPlaybackSpeed(next);
                      },
                    );
                  },
                ),
                const SizedBox(height: 8),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [
                    Tab(text: strings.isChinese ? '概览' : 'Overview'),
                    Tab(
                      text: strings.isChinese
                          ? '行动项 (${items.length})'
                          : 'Action Items (${items.length})',
                    ),
                    Tab(
                      text: strings.isChinese
                          ? '转写 (${turns.length})'
                          : 'Transcript (${turns.length})',
                    ),
                    Tab(text: strings.isChinese ? '笔记' : 'Notes'),
                    Tab(
                      text: strings.isChinese
                          ? '文档 (${docs.length})'
                          : 'Documents (${docs.length})',
                    ),
                    Tab(
                      text: strings.isChinese
                          ? '记忆卡 (${mentionedCards.length})'
                          : 'Knowledge (${mentionedCards.length})',
                    ),
                  ],
                ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: TabBarView(
                  children: [
                    _buildOverviewTab(context, session, turns),
                    _buildKanbanTab(context, session, items),
                    _buildTranscriptTab(context, session, turns),
                    _buildNotesTab(context, session),
                    _buildDocumentsTab(context, session, docs),
                    _buildKnowledgeTab(context, session, mentionedCards),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewTab(
    BuildContext context,
    SessionRecord session,
    List<TranscriptTurn> turns,
  ) {
    final c = context.vox;
    final summary = session.summary;
    final totalTalk = session.speakers.fold<int>(
        0, (sum, sp) => sum + sp.talkSeconds);
    final customSessionTemplates = widget.state.customTemplates
        .where((t) => t.kind == 'session')
        .toList();
    final templateOptions = <(String, String)>[
      ...AppCatalogs.sessionTemplates.map((t) => (t.id, t.name)),
      ...customSessionTemplates.map((t) => (t.id, '${t.name} (Custom)')),
    ];
    final activeTemplateId = templateOptions.any((t) => t.$1 == session.templateId)
        ? session.templateId
        : templateOptions.first.$1;
    final variants = widget.state.summaryVariantsForSession(session.id);
    final keywords = widget.state.keywordsForSession(session.id);
    const lengthOptions = ['concise', 'balanced', 'detailed'];
    const languageOptions = [
      ('auto', 'Auto'),
      ('en', 'English'),
      ('es', 'Español'),
      ('fr', 'Français'),
      ('de', 'Deutsch'),
      ('ja', '日本語'),
      ('ko', '한국어'),
      ('zh-CN', '简体中文'),
      ('zh-TW', '繁體中文'),
      ('pt-BR', 'Português'),
    ];
    final activeLength = lengthOptions.contains(session.summaryLength)
        ? session.summaryLength
        : 'balanced';
    final activeLanguage =
        languageOptions.any((l) => l.$1 == session.summaryLanguage)
            ? session.summaryLanguage
            : 'auto';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Template switcher + Summary length / language + Regenerate Summary
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Template:',
                      style: Theme.of(context).textTheme.bodySmall),
                  DropdownButton<String>(
                    value: activeTemplateId,
                    items: templateOptions
                        .map((t) => DropdownMenuItem(
                              value: t.$1,
                              child: Text(t.$2),
                            ))
                        .toList(),
                    onChanged: (tplId) {
                      if (tplId != null) {
                        widget.state.selectOrGenerateSummaryVariant(
                          session.id,
                          templateId: tplId,
                        );
                      }
                    },
                  ),
                  Text('Length:',
                      style: Theme.of(context).textTheme.bodySmall),
                  DropdownButton<String>(
                    value: activeLength,
                    items: lengthOptions
                        .map((len) => DropdownMenuItem(
                              value: len,
                              child: Text(
                                '${len[0].toUpperCase()}${len.substring(1)}',
                              ),
                            ))
                        .toList(),
                    onChanged: (len) {
                      if (len != null) {
                        widget.state.selectOrGenerateSummaryVariant(
                          session.id,
                          summaryLength: len,
                        );
                      }
                    },
                  ),
                  Text('Language:',
                      style: Theme.of(context).textTheme.bodySmall),
                  DropdownButton<String>(
                    value: activeLanguage,
                    items: languageOptions
                        .map((lang) => DropdownMenuItem(
                              value: lang.$1,
                              child: Text(lang.$2),
                            ))
                        .toList(),
                    onChanged: (lang) {
                      if (lang != null) {
                        widget.state.selectOrGenerateSummaryVariant(
                          session.id,
                          summaryLanguage: lang,
                        );
                      }
                    },
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.state.isBusy
                        ? null
                        : () => widget.state.selectOrGenerateSummaryVariant(
                              session.id,
                              forceRegenerate: true,
                            ),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Regenerate Summary'),
                  ),
                  if (summary != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        summary.generatedBy,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              if (variants.length > 1) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Cached Variants:',
                        style: Theme.of(context).textTheme.bodySmall),
                    ...variants.map((v) {
                      final isActive = v.templateId == session.templateId &&
                          v.summaryLength == session.summaryLength &&
                          v.summaryLanguage == session.summaryLanguage;
                      final tplName = templateOptions
                              .where((t) => t.$1 == v.templateId)
                              .firstOrNull
                              ?.$2 ??
                          v.templateId;
                      return ChoiceChip(
                        label: Text(
                          '$tplName · ${v.summaryLength} · ${v.summaryLanguage}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: isActive,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) =>
                            widget.state.selectOrGenerateSummaryVariant(
                          session.id,
                          templateId: v.templateId,
                          summaryLength: v.summaryLength,
                          summaryLanguage: v.summaryLanguage,
                        ),
                      );
                    }),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              if (session.enhancementCandidate != null) ...[
                Card(
                  color: c.accentSoft,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.auto_fix_high,
                                size: 18, color: c.accent),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Transcript Enhancement Ready (${session.enhancementCandidate!.turns.length} turns · ${session.enhancementCandidate!.engineLabel})',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                            FilledButton(
                              onPressed: () => widget.state
                                  .acceptEnhancementCandidate(session.id),
                              child: const Text('Accept'),
                            ),
                            const SizedBox(width: 6),
                            TextButton(
                              onPressed: () => widget.state
                                  .dismissEnhancementCandidate(session.id),
                              child: const Text('Dismiss'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Preview: ${session.enhancementCandidate!.turns.take(2).map((t) => '${t.speakerName}: ${t.text}').join('  |  ')}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (session.markers.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: session.markers
                      .map((m) => Chip(
                            avatar: Icon(Icons.flag_rounded,
                                size: 14, color: c.accent),
                            label: Text('${m.timestampLabel} · ${m.label}',
                                style: const TextStyle(fontSize: 12)),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 14),
              ],
              if (summary == null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'No summary yet. Click "Regenerate Summary" to generate one locally.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                )
              else ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Executive Summary',
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Edit executive summary',
                              iconSize: 17,
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _showEditSummarySectionDialog(
                                context,
                                session,
                                'overview',
                              ),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: 'AI regenerate executive summary',
                              iconSize: 17,
                              visualDensity: VisualDensity.compact,
                              onPressed: widget.state.isBusy
                                  ? null
                                  : () => widget.state
                                      .regenerateSessionSummarySection(
                                        session.id,
                                        'overview',
                                      ),
                              icon: const Icon(Icons.auto_awesome_outlined),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(summary.overview),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Key Takeaways',
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Edit key takeaways',
                              iconSize: 17,
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _showEditSummarySectionDialog(
                                context,
                                session,
                                'takeaways',
                              ),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: 'AI regenerate key takeaways',
                              iconSize: 17,
                              visualDensity: VisualDensity.compact,
                              onPressed: widget.state.isBusy
                                  ? null
                                  : () => widget.state
                                      .regenerateSessionSummarySection(
                                        session.id,
                                        'takeaways',
                                      ),
                              icon: const Icon(Icons.auto_awesome_outlined),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (summary.takeaways.isEmpty)
                          Text('None recorded yet.',
                              style: Theme.of(context).textTheme.bodySmall)
                        else
                          ...summary.takeaways.map(
                            (t) => Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('•  ',
                                      style: TextStyle(
                                          color: c.accent,
                                          fontWeight: FontWeight.w700)),
                                  Expanded(child: Text(t)),
                                ],
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Decisions Made',
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Edit decisions',
                              iconSize: 17,
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _showEditSummarySectionDialog(
                                context,
                                session,
                                'decisions',
                              ),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: 'AI regenerate decisions',
                              iconSize: 17,
                              visualDensity: VisualDensity.compact,
                              onPressed: widget.state.isBusy
                                  ? null
                                  : () => widget.state
                                      .regenerateSessionSummarySection(
                                        session.id,
                                        'decisions',
                                      ),
                              icon: const Icon(Icons.auto_awesome_outlined),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (summary.decisions.isEmpty)
                          Text('None recorded yet.',
                              style: Theme.of(context).textTheme.bodySmall)
                        else
                          ...summary.decisions.map(
                            (d) => Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: c.decisionGreen.withAlpha(20),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color: c.decisionGreen.withAlpha(80)),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.check_circle_outline,
                                      size: 16, color: c.decisionGreen),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(d)),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              // Extracted Keywords (Promote to Topic / Dismiss / Extract)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('Extracted Keywords',
                              style: Theme.of(context).textTheme.titleMedium),
                          TextButton.icon(
                            onPressed: () => widget.state
                                .extractSessionKeywords(session.id),
                            icon: const Icon(Icons.tag_rounded, size: 16),
                            label: Text(
                              keywords.isEmpty ? 'Extract Keywords' : 'Refresh',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (keywords.isEmpty)
                        Text(
                          'Click "Extract Keywords" to identify key themes and promote them to workspace topics.',
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: keywords.map((kw) {
                            final promoted = kw.topicId != null;
                            return InputChip(
                              avatar: Icon(
                                promoted
                                    ? Icons.check_circle_rounded
                                    : Icons.add_circle_outline,
                                size: 15,
                                color: promoted ? c.decisionGreen : c.accent,
                              ),
                              label: Text(
                                promoted
                                    ? '${kw.keyword} (Topic)'
                                    : kw.keyword,
                              ),
                              tooltip: promoted
                                  ? 'Linked to workspace topic'
                                  : 'Click to promote to workspace topic',
                              onPressed: promoted
                                  ? null
                                  : () => widget.state
                                      .convertSessionKeywordToTopic(
                                        session.id,
                                        kw.id,
                                      ),
                              onDeleted: () => widget.state
                                  .dismissSessionKeyword(session.id, kw.id),
                              deleteButtonTooltipMessage: 'Dismiss keyword',
                            );
                          }).toList(),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // Attached Context (Notes & Memory Cards)
              if (widget.state.notes.isNotEmpty ||
                  widget.state.knowledgeCards.isNotEmpty) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Attached Context (Notes & Memories)',
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ...widget.state.notes.take(6).map((note) {
                              final attached =
                                  session.attachedNoteIds.contains(note.id);
                              return FilterChip(
                                avatar:
                                    const Icon(Icons.note_outlined, size: 14),
                                label: Text(note.title,
                                    overflow: TextOverflow.ellipsis),
                                selected: attached,
                                onSelected: (_) => widget.state
                                    .toggleSessionAttachedNote(
                                        session.id, note.id),
                              );
                            }),
                            ...widget.state.knowledgeCards
                                .where((k) =>
                                    k.lifecycleStatus ==
                                    MemoryLifecycleStatus.active)
                                .take(6)
                                .map((card) {
                              final attached =
                                  session.attachedMemoryIds.contains(card.id);
                              return FilterChip(
                                avatar: const Icon(Icons.auto_awesome_outlined,
                                    size: 14),
                                label: Text(card.title,
                                    overflow: TextOverflow.ellipsis),
                                selected: attached,
                                onSelected: (_) => widget.state
                                    .toggleSessionAttachedMemory(
                                        session.id, card.id),
                              );
                            }),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              // Studio Speaker Balance & Speaking Pace Analytics
              VoxSpeakerBalanceCard(
                analytics: widget.state.analyticsForSession(session.id),
                s: VoxStrings.of(widget.state.settings.uiLocale),
              ),
              const SizedBox(height: 16),
              // Speaker talk-time breakdown
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Speaker Talk Time',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 12),
                      ...session.speakers.map((sp) {
                        final ratio = totalTalk > 0
                            ? (sp.talkSeconds / totalTalk).clamp(0.0, 1.0)
                            : 0.0;
                        final pct = (ratio * 100).round();
                        final spColor = parseHexColor(sp.colorHex);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      CircleAvatar(
                                        radius: 6,
                                        backgroundColor: spColor,
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          sp.role.isNotEmpty
                                              ? '${sp.name} (${sp.role})'
                                              : sp.name,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('$pct% (${sp.talkSeconds}s)',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall),
                                      const SizedBox(width: 6),
                                      Tooltip(
                                        message: sp.isExcluded
                                            ? 'Speaker excluded from AI summaries & chat'
                                            : 'Exclude speaker from AI summaries & chat',
                                        child: FilterChip(
                                          label: Text(
                                            sp.isExcluded
                                                ? 'AI Excluded'
                                                : 'AI On',
                                            style:
                                                const TextStyle(fontSize: 11),
                                          ),
                                          selected: sp.isExcluded,
                                          visualDensity: VisualDensity.compact,
                                          onSelected: (excl) => widget.state
                                              .setSpeakerExcludedFromAi(
                                            session.id,
                                            sp.id,
                                            excl,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        tooltip: 'Rename speaker',
                                        iconSize: 16,
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () =>
                                            _showRenameSpeakerDialog(
                                          context,
                                          session,
                                          sp,
                                        ),
                                        icon: const Icon(Icons.edit_outlined),
                                      ),
                                      if (session.speakers.length > 1)
                                        IconButton(
                                          tooltip: 'Merge speaker into…',
                                          iconSize: 16,
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () =>
                                              _showMergeSpeakerDialog(
                                            context,
                                            session,
                                            sp,
                                          ),
                                          icon: const Icon(Icons.merge_type),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: LinearProgressIndicator(
                                  value: ratio,
                                  minHeight: 7,
                                  backgroundColor: c.elevated,
                                  valueColor: AlwaysStoppedAnimation(spColor),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKanbanTab(
    BuildContext context,
    SessionRecord session,
    List<ActionItem> items,
  ) {
    final c = context.vox;
    final columns = [
      (ActionItemKind.task, 'Tasks', c.taskRose),
      (ActionItemKind.followUp, 'Follow-ups', c.followUpAmber),
      (ActionItemKind.question, 'Questions', c.questionBlue),
      (ActionItemKind.decision, 'Decisions', c.decisionGreen),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Action Items Board',
                  style: Theme.of(context).textTheme.titleLarge),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => _showAddActionItemDialog(context, session),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Item'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final colWidth = constraints.maxWidth >= 960
                  ? (constraints.maxWidth - 36) / 4
                  : constraints.maxWidth >= 600
                      ? (constraints.maxWidth - 12) / 2
                      : constraints.maxWidth;

              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: columns.map((col) {
                  final colItems =
                      items.where((i) => i.kind == col.$1).toList();
                  return SizedBox(
                    width: colWidth,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.elevated,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: col.$3,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                col.$2,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${colItems.length}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (colItems.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Text(
                                'None yet',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            )
                          else
                            ...colItems.map(
                              (item) => _KanbanItemCard(
                                item: item,
                                accent: col.$3,
                                state: widget.state,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showAddActionItemDialog(
      BuildContext context, SessionRecord session) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final titleCtrl = TextEditingController();
    final ownerCtrl = TextEditingController();
    var kind = ActionItemKind.task;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(strings.isChinese ? '添加行动项' : 'Add Action Item'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<ActionItemKind>(
                    initialValue: kind,
                    items: ActionItemKind.values
                        .map((k) =>
                            DropdownMenuItem(value: k, child: Text(k.label)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDialogState(() => kind = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: titleCtrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: strings.isChinese ? '标题' : 'Title',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: ownerCtrl,
                    decoration: InputDecoration(
                      labelText:
                          strings.isChinese ? '负责人（可选）' : 'Owner (optional)',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(strings.cancel),
              ),
              FilledButton(
                onPressed: () {
                  if (titleCtrl.text.trim().isEmpty) return;
                  widget.state.addActionItem(
                    sessionId: session.id,
                    projectId: session.projectId,
                    kind: kind,
                    title: titleCtrl.text.trim(),
                    owner: ownerCtrl.text.trim(),
                  );
                  Navigator.of(ctx).pop();
                },
                child: Text(strings.isChinese ? '添加' : 'Add'),
              ),
            ],
          ),
        ),
      );
    } finally {
      titleCtrl.dispose();
      ownerCtrl.dispose();
    }
  }

  Widget _buildTranscriptTab(
    BuildContext context,
    SessionRecord session,
    List<TranscriptTurn> turns,
  ) {
    final c = context.vox;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final speakerColors = {
      for (final sp in session.speakers) sp.id: parseHexColor(sp.colorHex),
    };
    final isFiltered = _onlyBookmarked || _transcriptFilter.trim().isNotEmpty;
    final filtered = turns.where((t) {
      if (_onlyBookmarked && !t.isBookmarked) return false;
      if (_transcriptFilter.trim().isEmpty) return true;
      final q = _transcriptFilter.toLowerCase();
      return t.text.toLowerCase().contains(q) ||
          t.speakerName.toLowerCase().contains(q);
    }).toList();

    final hasTranslations = session.translationTarget.isNotEmpty ||
        turns.any((t) => t.translatedText.isNotEmpty);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _transcriptSearchCtrl,
                  onChanged: (v) => setState(() => _transcriptFilter = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 18),
                    hintText: strings.isChinese
                        ? '搜索转写内容或发言人...'
                        : 'Search transcript turns or speakers...',
                    isDense: true,
                  ),
                ),
              ),
              FilterChip(
                label: Text(strings.isChinese ? '已加书签' : 'Bookmarked'),
                selected: _onlyBookmarked,
                onSelected: (v) => setState(() => _onlyBookmarked = v),
              ),
              PopupMenuButton<String>(
                tooltip: 'Translate Transcript',
                enabled: !widget.state.isBusy && turns.isNotEmpty,
                onSelected: (lang) =>
                    widget.state.translateSessionTranscript(session.id, lang),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'Spanish', child: Text('Spanish')),
                  PopupMenuItem(value: 'French', child: Text('French')),
                  PopupMenuItem(value: 'German', child: Text('German')),
                  PopupMenuItem(value: 'Japanese', child: Text('Japanese')),
                  PopupMenuItem(value: 'Korean', child: Text('Korean')),
                  PopupMenuItem(
                      value: 'Chinese (Simplified)',
                      child: Text('Chinese (Simplified)')),
                  PopupMenuItem(value: 'Portuguese', child: Text('Portuguese')),
                  PopupMenuItem(value: 'English', child: Text('English')),
                ],
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: c.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.translate_rounded, size: 15),
                      const SizedBox(width: 6),
                      Text(
                        session.translationTarget.isNotEmpty
                            ? 'Translated: ${session.translationTarget}'
                            : 'Translate',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ),
              if (hasTranslations)
                TextButton.icon(
                  onPressed: () =>
                      widget.state.clearSessionTranslations(session.id),
                  icon: const Icon(Icons.clear_rounded, size: 15),
                  label: const Text('Clear Translation'),
                ),
              OutlinedButton.icon(
                onPressed: () => _showRevisionsDialog(context, session),
                icon: const Icon(Icons.history_rounded, size: 16),
                label: Text(
                  'Revisions (${widget.state.revisionsForSession(session.id).length})',
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.subtitles_off_outlined,
                          size: 36, color: c.inkMuted),
                      const SizedBox(height: 10),
                      Text(
                        turns.isEmpty
                            ? (strings.isChinese
                                ? '暂无转写记录。'
                                : 'No transcript turns recorded yet.')
                            : (strings.isChinese
                                ? '没有匹配的转写条目。'
                                : 'No transcript turns match your filter.'),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (isFiltered) ...[
                        const SizedBox(height: 10),
                        OutlinedButton(
                          onPressed: () {
                            _transcriptSearchCtrl.clear();
                            setState(() {
                              _transcriptFilter = '';
                              _onlyBookmarked = false;
                            });
                          },
                          child: Text(
                              strings.isChinese ? '清除筛选' : 'Clear Filter'),
                        ),
                      ],
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
                  itemCount: filtered.length,
            itemBuilder: (_, idx) {
              final turn = filtered[idx];
              final color = speakerColors[turn.speakerId] ?? c.accent;
              final activeTurn =
                  widget.state.activePlaybackTurnForSession(session.id);
              final isPlaybackActive = activeTurn?.id == turn.id;
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                color: isPlaybackActive ? c.accentSoft : null,
                shape: isPlaybackActive
                    ? RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: c.accent, width: 1.5),
                      )
                    : null,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 4,
                        height: 44,
                        margin: const EdgeInsets.only(right: 12),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  turn.speakerName,
                                  style: TextStyle(
                                    color: color,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () => widget.state
                                      .seekAudioPlaybackSeconds(
                                          turn.startSeconds),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 4, vertical: 1),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isPlaybackActive
                                              ? Icons.volume_up_rounded
                                              : Icons.play_circle_outline,
                                          size: 13,
                                          color: isPlaybackActive
                                              ? c.accent
                                              : c.inkMuted,
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          turn.timestampLabel,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: isPlaybackActive
                                                    ? c.accent
                                                    : null,
                                                fontWeight: isPlaybackActive
                                                    ? FontWeight.w700
                                                    : null,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                if (turn.isExcluded)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: Text(
                                      'Excluded from summary',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.liveRed,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                IconButton(
                                  tooltip: turn.isExcluded
                                      ? 'Include in summary'
                                      : 'Exclude from summary',
                                  iconSize: 17,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () =>
                                      widget.state.editTranscriptTurn(
                                    session.id,
                                    turn.id,
                                    isExcluded: !turn.isExcluded,
                                  ),
                                  icon: Icon(
                                    turn.isExcluded
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                    color: turn.isExcluded
                                        ? c.liveRed
                                        : c.inkMuted,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Edit turn',
                                  iconSize: 17,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _showEditTurnDialog(
                                      context, session, turn),
                                  icon: Icon(Icons.edit_outlined,
                                      color: c.inkMuted),
                                ),
                                IconButton(
                                  tooltip: 'Split turn',
                                  iconSize: 17,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => widget.state
                                      .splitTranscriptTurn(
                                          sessionId: session.id,
                                          turnId: turn.id),
                                  icon: Icon(Icons.call_split_rounded,
                                      color: c.inkMuted),
                                ),
                                if (!isFiltered && idx + 1 < filtered.length)
                                  IconButton(
                                    tooltip: strings.isChinese
                                        ? '与下一条合并'
                                        : 'Merge with next turn',
                                    iconSize: 17,
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => widget.state
                                        .mergeTranscriptTurnWithNext(
                                            sessionId: session.id,
                                            turnId: turn.id),
                                    icon: Icon(Icons.merge_rounded,
                                        color: c.inkMuted),
                                  ),
                                IconButton(
                                  tooltip: strings.isChinese
                                      ? '删除该条转写'
                                      : 'Delete turn',
                                  iconSize: 17,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => widget.state
                                      .deleteTranscriptTurn(
                                          sessionId: session.id,
                                          turnId: turn.id),
                                  icon: Icon(Icons.delete_outline,
                                      color: c.liveRed),
                                ),
                                IconButton(
                                  tooltip: turn.isBookmarked
                                      ? (strings.isChinese
                                          ? '取消书签'
                                          : 'Remove bookmark')
                                      : (strings.isChinese
                                          ? '添加书签'
                                          : 'Bookmark turn'),
                                  iconSize: 18,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => widget.state
                                      .toggleTurnStarred(session.id, turn.id),
                                  icon: Icon(
                                    turn.isBookmarked
                                        ? Icons.bookmark
                                        : Icons.bookmark_border,
                                    color: turn.isBookmarked
                                        ? c.accent
                                        : c.inkMuted,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            SelectableText(
                              turn.text,
                              style: TextStyle(
                                decoration: turn.isExcluded
                                    ? TextDecoration.lineThrough
                                    : null,
                                color: turn.isExcluded ? c.inkMuted : null,
                              ),
                            ),
                            if (turn.translatedText.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                turn.translatedText,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(fontStyle: FontStyle.italic),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildNotesTab(BuildContext context, SessionRecord session) {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(strings.isChinese ? '会话笔记' : 'Session Notes',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              Expanded(
                child: TextField(
                  controller: _notesController,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  onChanged: (v) => _scheduleNotesSave(session.id, v),
                  decoration: InputDecoration(
                    hintText: strings.isChinese
                        ? '撰写或整理会话笔记...'
                        : 'Write or refine session notes...',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDocumentsTab(
    BuildContext context,
    SessionRecord session,
    List<DocumentRecord> docs,
  ) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Attached Documents',
                  style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: () => _showAttachDocDialog(context, session),
                icon: const Icon(Icons.attach_file, size: 16),
                label: const Text('Attach Document'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (docs.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'No documents attached to this session yet.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                itemCount: docs.length,
                itemBuilder: (_, i) {
                  final d = docs[i];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(d.title),
                      subtitle: Text(
                        d.content,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(d.fileType.toUpperCase()),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showAttachDocDialog(
      BuildContext context, SessionRecord session) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final titleCtrl = TextEditingController();
    final contentCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(strings.isChinese ? '附加文档' : 'Attach Document'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: strings.isChinese ? '标题' : 'Title',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: contentCtrl,
                  maxLines: 5,
                  decoration: InputDecoration(
                    labelText: strings.isChinese
                        ? '文档正文 / 摘录'
                        : 'Document content / excerpt',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (titleCtrl.text.trim().isNotEmpty) {
                  widget.state.addDocument(
                    title: titleCtrl.text.trim(),
                    content: contentCtrl.text,
                    projectId: session.projectId,
                    sessionId: session.id,
                  );
                }
                Navigator.of(ctx).pop();
              },
              child: Text(strings.isChinese ? '附加' : 'Attach'),
            ),
          ],
        ),
      );
    } finally {
      titleCtrl.dispose();
      contentCtrl.dispose();
    }
  }

  Widget _buildKnowledgeTab(
    BuildContext context,
    SessionRecord session,
    List<KnowledgeCard> cards,
  ) {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(strings.isChinese ? '关联记忆卡' : 'Referenced Knowledge',
                  style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              FilledButton.icon(
                onPressed: widget.state.isBusy
                    ? null
                    : () => widget.state.runKnowledgeScan(session.id),
                icon: const Icon(Icons.auto_awesome, size: 16),
                label: Text(
                    strings.isChinese ? '运行记忆扫描' : 'Run Knowledge Scan'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: cards.isEmpty
                ? Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          strings.isChinese
                              ? '本会话暂未关联记忆卡。点击「运行记忆扫描」以自动提炼关键事实。'
                              : 'No knowledge cards linked to this session yet. Click "Run Knowledge Scan" to extract key facts.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: cards.length,
                    itemBuilder: (_, idx) {
                      final card = cards[idx];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                card.category.label.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: context.vox.accent,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(card.title,
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: 4),
                              Text(card.body),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _KanbanItemCard extends StatefulWidget {
  const _KanbanItemCard({
    required this.item,
    required this.accent,
    required this.state,
  });

  final ActionItem item;
  final Color accent;
  final AppState state;

  @override
  State<_KanbanItemCard> createState() => _KanbanItemCardState();
}

class _KanbanItemCardState extends State<_KanbanItemCard> {
  bool _answering = false;
  late TextEditingController _answerCtrl;

  @override
  void initState() {
    super.initState();
    _answerCtrl = TextEditingController(text: widget.item.answer);
  }

  @override
  void didUpdateWidget(covariant _KanbanItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        (!_answering && oldWidget.item.answer != widget.item.answer)) {
      _answerCtrl.text = widget.item.answer;
    }
  }

  @override
  void dispose() {
    _answerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final item = widget.item;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Checkbox(
                    value: item.isDone,
                    onChanged: (_) => widget.state.toggleActionItemDone(item),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      decoration:
                          item.isDone ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
              ],
            ),
            if (item.owner.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Owner: ${item.owner}',
                style: TextStyle(fontSize: 11.5, color: c.inkSecondary),
              ),
            ],
            if (item.answer.isNotEmpty && !_answering) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Answer: ${item.answer}',
                  style: TextStyle(fontSize: 12, color: c.ink),
                ),
              ),
            ],
            if (item.kind == ActionItemKind.question) ...[
              const SizedBox(height: 6),
              if (_answering)
                Column(
                  children: [
                    TextField(
                      controller: _answerCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        hintText: 'Record answer...',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => setState(() => _answering = false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () async {
                            await widget.state
                                .answerQuestionItem(item, _answerCtrl.text);
                            if (mounted) setState(() => _answering = false);
                          },
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                )
              else
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 28),
                  ),
                  onPressed: () => setState(() => _answering = true),
                  icon: Icon(Icons.reply, size: 14, color: widget.accent),
                  label: Text(
                    item.answer.isEmpty ? 'Add answer' : 'Edit answer',
                    style: TextStyle(fontSize: 12, color: widget.accent),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WaveformStrip extends StatelessWidget {
  const _WaveformStrip({
    required this.waveform,
    required this.durationLabel,
    required this.position,
    required this.isPlaying,
    required this.onTogglePlay,
    required this.onSeek,
    this.speed = 1.0,
    this.onCycleSpeed,
    this.wavWaveform,
    this.positionSeconds = 0,
    this.totalSeconds = 1,
    this.canExportClip = false,
    this.onExportClip,
    this.isZh = false,
  });

  final List<double> waveform;
  final WavWaveformData? wavWaveform;
  final double positionSeconds;
  final double totalSeconds;
  final bool canExportClip;
  final Future<void> Function(double startSeconds, double endSeconds)?
      onExportClip;
  final bool isZh;
  final String durationLabel;
  final double position;
  final bool isPlaying;
  final VoidCallback onTogglePlay;
  final ValueChanged<double> onSeek;
  final double speed;
  final VoidCallback? onCycleSpeed;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final effectiveWaveform = wavWaveform ??
        WavWaveformData(
          peaks: waveform.isEmpty
              ? const [
                  0.3,
                  0.5,
                  0.7,
                  0.4,
                  0.8,
                  0.6,
                  0.5,
                  0.7,
                  0.3,
                  0.6,
                  0.4,
                  0.5,
                ]
              : waveform,
          durationSeconds: totalSeconds > 0 ? totalSeconds : 1.0,
          sampleRate: 16000,
          channels: 1,
          bitsPerSample: 16,
          isRealAudio: false,
        );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton.filled(
                tooltip: isPlaying
                    ? (isZh ? '暂停' : 'Pause')
                    : (isZh ? '播放' : 'Play'),
                style: IconButton.styleFrom(
                  backgroundColor: c.ink,
                  foregroundColor: c.surface,
                ),
                onPressed: onTogglePlay,
                icon: Icon(
                  isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Text(durationLabel, style: Theme.of(context).textTheme.bodySmall),
              const Spacer(),
              if (onCycleSpeed != null)
                Tooltip(
                  message: isZh ? '切换倍速' : 'Cycle playback speed',
                  child: TextButton(
                    onPressed: onCycleSpeed,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(
                      '${speed.toStringAsFixed(speed == speed.roundToDouble() ? 1 : 2)}x',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          VoxWaveformScrubber(
            waveform: effectiveWaveform,
            positionSeconds: positionSeconds,
            totalSeconds: totalSeconds > 0 ? totalSeconds : 1.0,
            onSeek: (sec) {
              final ratio = totalSeconds > 0
                  ? (sec / totalSeconds).clamp(0.0, 1.0)
                  : 0.0;
              onSeek(ratio);
            },
            canExportClip: canExportClip,
            onExportClip: onExportClip,
            isZh: isZh,
          ),
        ],
      ),
    );
  }
}

String _fmtPlaybackMs(int ms) {
  final totalSec = ms ~/ 1000;
  final m = (totalSec ~/ 60).toString().padLeft(2, '0');
  final s = (totalSec % 60).toString().padLeft(2, '0');
  return '$m:$s';
}
