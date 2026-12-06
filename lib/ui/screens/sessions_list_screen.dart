import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import 'live_session_screen.dart';
import 'new_session_dialog.dart';
import 'session_detail_screen.dart';
import 'session_prep_screen.dart';

class SessionsScreen extends StatelessWidget {
  const SessionsScreen({super.key, required this.state});

  final AppState state;

  Uint8List _buildSyntheticDemoWav() {
    const sampleRate = 16000;
    const seconds = 2;
    const numSamples = sampleRate * seconds;
    const dataSize = numSamples * 2;
    final bytes = ByteData(44 + dataSize);
    // RIFF header
    bytes.setUint32(0, 0x52494646, Endian.big); // RIFF
    bytes.setUint32(4, 36 + dataSize, Endian.little);
    bytes.setUint32(8, 0x57415645, Endian.big); // WAVE
    bytes.setUint32(12, 0x666d7420, Endian.big); // fmt 
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little); // PCM
    bytes.setUint16(22, 1, Endian.little); // mono
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    bytes.setUint32(36, 0x64617461, Endian.big); // data
    bytes.setUint32(40, dataSize, Endian.little);
    for (var i = 0; i < numSamples; i++) {
      final active = i > 1600 && i < numSamples - 1600;
      final sample = active ? (sin(2 * pi * 260 * i / sampleRate) * 7000).round() : 0;
      bytes.setInt16(44 + i * 2, sample, Endian.little);
    }
    return bytes.buffer.asUint8List();
  }

  void _showImportWavDialog(BuildContext context) {
    final pathCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import Audio / Video'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Supports WAV, MP3, M4A, OGG, FLAC, Opus, MP4, MKV, WebM, MOV. Non-WAV files are automatically transcoded to 16 kHz mono PCM via ffmpeg before VAD + STT.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(
                  labelText: 'Session title (optional)',
                  hintText: 'Customer Discovery Recording',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pathCtrl,
                decoration: const InputDecoration(
                  labelText: 'Local audio/video file path',
                  hintText: '/path/to/meeting.m4a (or .wav / .mp3 / .mp4)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await state.importAudioWavBytes(
                wavBytes: _buildSyntheticDemoWav(),
                fileName: 'demo_meeting_clip.wav',
                title: titleCtrl.text.trim().isNotEmpty
                    ? titleCtrl.text.trim()
                    : 'Imported Audio Clip',
              );
            },
            child: const Text('Import Demo WAV'),
          ),
          FilledButton(
            onPressed: () async {
              final p = pathCtrl.text.trim();
              if (p.isEmpty) return;
              final f = File(p);
              if (!f.existsSync()) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('File not found: $p')),
                  );
                }
                return;
              }
              if (ctx.mounted) Navigator.of(ctx).pop();
              await state.importMultiFormatAudioFile(
                inputPath: p,
                title: titleCtrl.text.trim().isNotEmpty
                    ? titleCtrl.text.trim()
                    : null,
              );
            },
            child: const Text('Import File'),
          ),
        ],
      ),
    );
  }

  void _showNewTopicDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Topic'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Topic name',
                  hintText: 'e.g. Q3 Pricing, Enterprise Security',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              await state.createTopic(
                name: nameCtrl.text,
                description: descCtrl.text,
              );
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Create Topic'),
          ),
        ],
      ),
    );
  }

  void _showProjectsManagerDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final active = state.activeProjects;
          final trashed = state.trashedProjects;
          return AlertDialog(
            title: const Text('Manage Projects & Trash'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: nameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'New project name',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            if (nameCtrl.text.trim().isEmpty) return;
                            await state.createProject(name: nameCtrl.text);
                            nameCtrl.clear();
                            setDialogState(() {});
                          },
                          child: const Text('Add'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text('Active Projects (${active.length})',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    ...active.map((p) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(p.name),
                          trailing: IconButton(
                            tooltip: 'Move project to Trash',
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () async {
                              await state.trashProject(p.id);
                              setDialogState(() {});
                            },
                          ),
                        )),
                    if (trashed.isNotEmpty) ...[
                      const Divider(),
                      Row(
                        children: [
                          Text('Trashed Projects (${trashed.length})',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          const Spacer(),
                          TextButton(
                            onPressed: () async {
                              await state.emptyProjectTrash();
                              setDialogState(() {});
                            },
                            child: const Text('Empty Trash'),
                          ),
                        ],
                      ),
                      ...trashed.map((p) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(p.name),
                            trailing: TextButton(
                              onPressed: () async {
                                await state.restoreProject(p.id);
                                setDialogState(() {});
                              },
                              child: const Text('Restore'),
                            ),
                          )),
                    ],
                  ],
                ),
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

  @override
  Widget build(BuildContext context) {
    final selected = state.getSessionById(state.selectedSessionId);
    if (selected != null) {
      return SessionDetailScreen(state: state, session: selected);
    }

    final prep = state.getSessionById(state.activePrepSessionId);
    if (prep != null) {
      return SessionPrepScreen(state: state, session: prep);
    }

    final live = state.activeLiveSession;
    if (live != null && state.selectedSessionId == null) {
      return LiveSessionScreen(state: state, session: live);
    }

    final c = context.vox;
    final inTrash = state.showSessionTrash;
    var list = inTrash ? state.trashedSessions : state.activeSessions;
    if (!inTrash && state.selectedProjectFilter != null) {
      list = list
          .where((s) => s.projectId == state.selectedProjectFilter)
          .toList();
    }

    final strings = VoxStrings.of(state.settings.uiLocale);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(inTrash ? strings.sessionTrash : strings.navSessions,
                          style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(width: 10),
                      FilterChip(
                        avatar: const Icon(Icons.delete_outline, size: 15),
                        label: Text(
                            '${strings.trashLabel} (${state.trashedSessions.length})'),
                        selected: inTrash,
                        onSelected: state.toggleSessionTrashView,
                      ),
                      if (inTrash && state.trashedSessions.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: state.emptySessionTrash,
                          icon: const Icon(Icons.delete_forever_outlined,
                              size: 16),
                          label: Text(strings.emptyTrash),
                        ),
                      ],
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _showProjectsManagerDialog(context),
                        icon: const Icon(Icons.folder_outlined, size: 17),
                        label: Text(
                            '${strings.projectsLabel} (${state.activeProjects.length})'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => state.pickAndImportAudioFile(),
                        icon: const Icon(Icons.folder_open_outlined, size: 17),
                        label: Text(strings.pickAudioFile),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _showImportWavDialog(context),
                        icon: const Icon(Icons.audio_file_outlined, size: 17),
                        label: Text(strings.importAudio),
                      ),
                      FilledButton.icon(
                        onPressed: () => NewSessionDialog.show(context, state),
                        icon: const Icon(Icons.mic_rounded, size: 18),
                        label: Text(strings.newSession),
                      ),
                    ],
                  ),
                ],
              ),
              if (!inTrash) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: Text(strings.allTopics),
                      selected: state.selectedTopicFilter == null,
                      onSelected: (_) => state.setTopicFilter(null),
                    ),
                    ...state.topics.map((t) => InputChip(
                          label: Text(t.name),
                          selected: state.selectedTopicFilter == t.id,
                          onSelected: (_) => state.setTopicFilter(
                            state.selectedTopicFilter == t.id ? null : t.id,
                          ),
                          onDeleted: () => state.deleteTopic(t.id),
                        )),
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 15),
                      label: Text(strings.newTopic),
                      onPressed: () => _showNewTopicDialog(context),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Text(
                          inTrash
                              ? 'Session Trash is empty.'
                              : 'No sessions match the current workspace/topic filter.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      )
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (_, idx) {
                          final s = list[idx];
                          final proj = state.projectById(s.projectId);
                          final topicNames = state.topics
                              .where((t) => s.topics.contains(t.id))
                              .map((t) => t.name)
                              .toList();
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                              onTap: inTrash
                                  ? null
                                  : () => state.openSessionDetail(s.id),
                              leading: CircleAvatar(
                                backgroundColor: c.accentSoft,
                                foregroundColor: c.accent,
                                child: Icon(
                                  inTrash
                                      ? Icons.delete_outline
                                      : s.status == SessionStatus.scheduled
                                          ? Icons.event_note_outlined
                                          : Icons.graphic_eq_rounded,
                                  size: 20,
                                ),
                              ),
                              title: Text(
                                s.title,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${DateFormat('MMM d, HH:mm').format(s.createdAt)} · ${state.templateById(s.templateId).name}${proj != null ? ' · ${proj.name}' : ''} · ${s.durationLabel}',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                  if (topicNames.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 4,
                                      children: topicNames
                                          .map((tn) => Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: c.accentSoft,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  '#$tn',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    color: c.accent,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ))
                                          .toList(),
                                    ),
                                  ],
                                ],
                              ),
                              trailing: inTrash
                                  ? TextButton.icon(
                                      onPressed: () =>
                                          state.restoreSession(s.id),
                                      icon: const Icon(Icons.restore, size: 16),
                                      label: const Text('Restore'),
                                    )
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (state.topics.isNotEmpty)
                                          PopupMenuButton<String>(
                                            tooltip: 'Assign topics',
                                            icon: const Icon(
                                                Icons.label_outline,
                                                size: 18),
                                            onSelected: (tid) => state
                                                .toggleSessionTopic(s.id, tid),
                                            itemBuilder: (_) => state.topics
                                                .map((t) =>
                                                    CheckedPopupMenuItem<
                                                        String>(
                                                      value: t.id,
                                                      checked: s.topics
                                                          .contains(t.id),
                                                      child: Text(t.name),
                                                    ))
                                                .toList(),
                                          ),
                                        IconButton(
                                          tooltip: 'Move to Trash',
                                          icon: const Icon(Icons.delete_outline,
                                              size: 18),
                                          onPressed: () =>
                                              state.trashSession(s.id),
                                        ),
                                        const Icon(Icons.chevron_right),
                                      ],
                                    ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
