import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../widgets/vox_design_kit.dart';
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

  Future<void> _showImportWavDialog(BuildContext context) async {
    final strings = VoxStrings.of(state.settings.uiLocale);
    final pathCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(strings.isChinese ? '导入音频 / 视频' : 'Import Audio / Video'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  strings.isChinese
                      ? '支持 WAV、MP3、M4A、OGG、FLAC、Opus、MP4、MKV、WebM、MOV。非 WAV 文件会自动通过 ffmpeg 转码为 16 kHz 单声道 PCM 进行 VAD 与转写。'
                      : 'Supports WAV, MP3, M4A, OGG, FLAC, Opus, MP4, MKV, WebM, MOV. Non-WAV files are automatically transcoded to 16 kHz mono PCM via ffmpeg before VAD + STT.',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  decoration: InputDecoration(
                    labelText: strings.isChinese
                        ? '会话标题（可选）'
                        : 'Session title (optional)',
                    hintText: strings.isChinese
                        ? '客户访谈录音'
                        : 'Customer Discovery Recording',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: pathCtrl,
                  decoration: InputDecoration(
                    labelText: strings.isChinese
                        ? '本地音频/视频文件路径'
                        : 'Local audio/video file path',
                    hintText: '/path/to/meeting.m4a (or .wav / .mp3 / .mp4)',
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
            OutlinedButton(
              onPressed: () async {
                final title = titleCtrl.text.trim().isNotEmpty
                    ? titleCtrl.text.trim()
                    : (strings.isChinese ? '导入示例音频' : 'Imported Audio Clip');
                Navigator.of(ctx).pop();
                await state.importAudioWavBytes(
                  wavBytes: _buildSyntheticDemoWav(),
                  fileName: 'demo_meeting_clip.wav',
                  title: title,
                );
              },
              child: Text(strings.isChinese ? '导入示例 WAV' : 'Import Demo WAV'),
            ),
            FilledButton(
              onPressed: () async {
                final p = pathCtrl.text.trim();
                if (p.isEmpty) return;
                final f = File(p);
                final exists = await f.exists();
                if (!exists) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(strings.isChinese
                            ? '文件不存在：$p'
                            : 'File not found: $p'),
                      ),
                    );
                  }
                  return;
                }
                final title = titleCtrl.text.trim().isNotEmpty
                    ? titleCtrl.text.trim()
                    : null;
                if (ctx.mounted) Navigator.of(ctx).pop();
                await state.importMultiFormatAudioFile(
                  inputPath: p,
                  title: title,
                );
              },
              child: Text(strings.isChinese ? '导入文件' : 'Import File'),
            ),
          ],
        ),
      );
    } finally {
      pathCtrl.dispose();
      titleCtrl.dispose();
    }
  }

  Future<void> _showNewTopicDialog(BuildContext context) async {
    final strings = VoxStrings.of(state.settings.uiLocale);
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(strings.newTopic),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: strings.isChinese ? '话题名称' : 'Topic name',
                    hintText: strings.isChinese
                        ? '例如：Q3 定价、企业安全'
                        : 'e.g. Q3 Pricing, Enterprise Security',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  decoration: InputDecoration(
                    labelText:
                        strings.isChinese ? '描述（可选）' : 'Description (optional)',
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
                if (nameCtrl.text.trim().isEmpty) return;
                await state.createTopic(
                  name: nameCtrl.text,
                  description: descCtrl.text,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: Text(strings.isChinese ? '创建话题' : 'Create Topic'),
            ),
          ],
        ),
      );
    } finally {
      nameCtrl.dispose();
      descCtrl.dispose();
    }
  }

  Future<void> _showBatchImportDialog(BuildContext context) async {
    final strings = VoxStrings.of(state.settings.uiLocale);
    final isZh = strings.isChinese;
    final pathsCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(strings.batchImportAudio),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isZh
                      ? '每行输入一个本地音频文件路径（WAV / MP3 / M4A / FLAC / OGG），队列将自动串行转写并建档。'
                      : 'Enter one local audio path per line (WAV / MP3 / M4A / FLAC / OGG). Files are transcribed sequentially in the background queue.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: pathsCtrl,
                  minLines: 4,
                  maxLines: 8,
                  decoration: InputDecoration(
                    hintText: isZh
                        ? '/path/to/meeting_1.wav\n/path/to/meeting_2.m4a'
                        : '/path/to/meeting_1.wav\n/path/to/meeting_2.m4a',
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final dir = Directory.systemTemp;
                    final stamp = DateTime.now().millisecondsSinceEpoch;
                    final f1 = File('${dir.path}/voxbar_batch_demo_${stamp}_1.wav');
                    final f2 = File('${dir.path}/voxbar_batch_demo_${stamp}_2.wav');
                    final wav = _buildSyntheticDemoWav();
                    await f1.writeAsBytes(wav, flush: true);
                    await f2.writeAsBytes(wav, flush: true);
                    pathsCtrl.text = '${f1.path}\n${f2.path}';
                  },
                  icon: const Icon(Icons.auto_fix_high_outlined, size: 15),
                  label: Text(isZh ? '生成 2 个测试 WAV' : 'Generate 2 Demo WAVs'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(strings.cancel),
            ),
            FilledButton.icon(
              onPressed: () async {
                final paths = pathsCtrl.text
                    .split('\n')
                    .map((l) => l.trim())
                    .where((l) => l.isNotEmpty)
                    .toList();
                if (paths.isEmpty) return;
                Navigator.of(ctx).pop();
                await state.enqueueBatchAudioFiles(paths);
              },
              icon: const Icon(Icons.playlist_add_rounded, size: 16),
              label: Text(isZh ? '加入队列' : 'Enqueue Batch'),
            ),
          ],
        ),
      );
    } finally {
      pathsCtrl.dispose();
    }
  }

  Future<void> _showProjectsManagerDialog(BuildContext context) async {
    final strings = VoxStrings.of(state.settings.uiLocale);
    final nameCtrl = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final active = state.activeProjects;
            final trashed = state.trashedProjects;
            return AlertDialog(
              title: Text(strings.isChinese
                  ? '管理项目与回收站'
                  : 'Manage Projects & Trash'),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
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
                              decoration: InputDecoration(
                                labelText: strings.isChinese
                                    ? '新项目名称'
                                    : 'New project name',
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
                            child: Text(strings.isChinese ? '添加' : 'Add'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        strings.isChinese
                            ? '进行中的项目 (${active.length})'
                            : 'Active Projects (${active.length})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      ...active.map((p) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(p.name),
                            trailing: IconButton(
                              tooltip: strings.isChinese
                                  ? '移至回收站'
                                  : 'Move project to Trash',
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
                            Expanded(
                              child: Text(
                                strings.isChinese
                                    ? '回收站中的项目 (${trashed.length})'
                                    : 'Trashed Projects (${trashed.length})',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                            TextButton(
                              onPressed: () async {
                                await state.emptyProjectTrash();
                                setDialogState(() {});
                              },
                              child: Text(strings.emptyTrash),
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
                                child:
                                    Text(strings.isChinese ? '恢复' : 'Restore'),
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
                  child: Text(strings.close),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      nameCtrl.dispose();
    }
  }

  Future<void> _confirmEmptySessionTrash(
    BuildContext context,
    VoxStrings strings,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(strings.emptyTrash),
        content: Text(
          strings.isChinese
              ? '确定永久删除回收站中的 ${state.trashedSessions.length} 条会话吗？此操作无法撤销。'
              : 'Permanently delete ${state.trashedSessions.length} trashed sessions? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(strings.emptyTrash),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await state.emptySessionTrash();
    }
  }

  Future<void> _showSessionsMoreSheet(
    BuildContext context,
    VoxStrings strings,
  ) async {
    final inTrash = state.showSessionTrash;
    final isZh = strings.isChinese;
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
                    isZh ? '会话工具与筛选' : 'Session Tools & Filters',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.folder_open_outlined, size: 20),
                  title: Text(strings.pickAudioFile),
                  onTap: state.isBusy
                      ? null
                      : () {
                          Navigator.of(ctx).pop();
                          state.pickAndImportAudioFile();
                        },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.audio_file_outlined, size: 20),
                  title: Text(strings.importAudio),
                  onTap: state.isBusy
                      ? null
                      : () {
                          Navigator.of(ctx).pop();
                          _showImportWavDialog(context);
                        },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.queue_music_rounded, size: 20),
                  title: Text(strings.batchImportAudio),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _showBatchImportDialog(context);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.folder_outlined, size: 20),
                  title: Text(
                      '${strings.projectsLabel} (${state.activeProjects.length})'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _showProjectsManagerDialog(context);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.delete_outline, size: 20),
                  title: Text(inTrash
                      ? (isZh ? '返回会话列表' : 'Back to Active Sessions')
                      : '${strings.trashLabel} (${state.trashedSessions.length})'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    state.toggleSessionTrashView(!inTrash);
                  },
                ),
                if (inTrash && state.trashedSessions.isNotEmpty)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.delete_forever_outlined, size: 20),
                    title: Text(strings.emptyTrash),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _confirmEmptySessionTrash(context, strings);
                    },
                  ),
                if (!inTrash) ...[
                  const Divider(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      isZh ? '按话题筛选' : 'Filter by Topic',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: Text(strings.allTopics),
                          selected: state.selectedTopicFilter == null,
                          onSelected: (_) {
                            state.setTopicFilter(null);
                            Navigator.of(ctx).pop();
                          },
                        ),
                        ...state.topics.map((t) => InputChip(
                              label: Text(t.name),
                              selected: state.selectedTopicFilter == t.id,
                              onSelected: (_) {
                                state.setTopicFilter(
                                  state.selectedTopicFilter == t.id
                                      ? null
                                      : t.id,
                                );
                                Navigator.of(ctx).pop();
                              },
                              onDeleted: () {
                                state.deleteTopic(t.id);
                                Navigator.of(ctx).pop();
                              },
                            )),
                        ActionChip(
                          avatar: const Icon(Icons.add, size: 15),
                          label: Text(strings.newTopic),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _showNewTopicDialog(context);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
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
    final activeTopic = state.selectedTopicFilter == null
        ? null
        : state.topics
            .where((t) => t.id == state.selectedTopicFilter)
            .firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      inTrash ? strings.sessionTrash : strings.navSessions,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => NewSessionDialog.show(context, state),
                    icon: const Icon(Icons.mic_rounded, size: 17),
                    label: Text(strings.newSession),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: strings.moreTools,
                    onPressed: () => _showSessionsMoreSheet(context, strings),
                    icon: const Icon(Icons.more_horiz_rounded),
                  ),
                ],
              ),
              if (inTrash || activeTopic != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (inTrash)
                      InputChip(
                        avatar: const Icon(Icons.delete_outline, size: 15),
                        label: Text(
                            '${strings.trashLabel} (${state.trashedSessions.length})'),
                        selected: true,
                        onDeleted: () => state.toggleSessionTrashView(false),
                        onSelected: (_) => state.toggleSessionTrashView(false),
                      ),
                    if (inTrash && state.trashedSessions.isNotEmpty)
                      ActionChip(
                        avatar: const Icon(Icons.delete_forever_outlined,
                            size: 15),
                        label: Text(strings.emptyTrash),
                        onPressed: state.isBusy
                            ? null
                            : () =>
                                _confirmEmptySessionTrash(context, strings),
                      ),
                    if (activeTopic != null)
                      InputChip(
                        label: Text(activeTopic.name),
                        selected: true,
                        onDeleted: () => state.setTopicFilter(null),
                        onSelected: (_) => state.setTopicFilter(null),
                      ),
                  ],
                ),
              ],
              if (state.batchImportQueue.isNotEmpty) ...[
                const SizedBox(height: 12),
                VoxBatchImportQueueCard(
                  items: state.batchImportQueue,
                  isRunning: state.isBatchImporting,
                  s: strings,
                  onCancel: state.cancelBatchImport,
                  onClearFinished: state.clearFinishedBatchImports,
                  onOpenSession: state.openSessionDetail,
                ),
              ],
              const SizedBox(height: 12),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Text(
                          inTrash
                              ? (strings.isChinese
                                  ? '会话回收站为空。'
                                  : 'Session Trash is empty.')
                              : (strings.isChinese
                                  ? '当前工作区/话题下暂无匹配会话。'
                                  : 'No sessions match the current workspace/topic filter.'),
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
                                      label: Text(
                                          strings.isChinese ? '恢复' : 'Restore'),
                                    )
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (state.topics.isNotEmpty)
                                          PopupMenuButton<String>(
                                            tooltip: strings.isChinese
                                                ? '分配话题'
                                                : 'Assign topics',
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
                                          tooltip: strings.isChinese
                                              ? '移至回收站'
                                              : 'Move to Trash',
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
