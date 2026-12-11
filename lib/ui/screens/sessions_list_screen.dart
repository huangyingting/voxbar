import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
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
      await VbModal.show<void>(
        context,
        maxWidth: 500,
        builder: (ctx) => VbModalFrame(
          title: strings.isChinese ? '导入音频 / 视频' : 'Import Audio / Video',
          icon: Icons.upload_file_rounded,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                strings.isChinese
                    ? '支持 WAV、MP3、M4A、OGG、FLAC、Opus、MP4、MKV、WebM、MOV。非 WAV 文件会自动通过 ffmpeg 转码为 16 kHz 单声道 PCM 进行 VAD 与转写。'
                    : 'Supports WAV, MP3, M4A, OGG, FLAC, Opus, MP4, MKV, WebM, MOV. Non-WAV files are automatically transcoded to 16 kHz mono PCM via ffmpeg before VAD + STT.',
                style: TextStyle(fontSize: 13, color: ctx.vox.inkSecondary),
              ),
              const SizedBox(height: 14),
              VbInput(
                controller: titleCtrl,
                label: strings.isChinese
                    ? '会话标题（可选）'
                    : 'Session title (optional)',
                hint: strings.isChinese
                    ? '客户访谈录音'
                    : 'Customer Discovery Recording',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: pathCtrl,
                label: strings.isChinese
                    ? '本地音频/视频文件路径'
                    : 'Local audio/video file path',
                hint: '/path/to/meeting.m4a (or .wav / .mp3 / .mp4)',
              ),
            ],
          ),
          actions: [
            VbButton(
              label: strings.cancel,
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            VbButton(
              label: strings.isChinese ? '导入示例 WAV' : 'Import Demo WAV',
              variant: VbButtonVariant.secondary,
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
            ),
            VbButton(
              label: strings.isChinese ? '导入文件' : 'Import File',
              variant: VbButtonVariant.primary,
              onPressed: () async {
                final p = pathCtrl.text.trim();
                if (p.isEmpty) return;
                final f = File(p);
                final exists = await f.exists();
                if (!exists) {
                  if (context.mounted) {
                    VbToast.show(
                      context,
                      strings.isChinese
                          ? '文件不存在：$p'
                          : 'File not found: $p',
                      tone: VbTone.danger,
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
      await VbModal.show<void>(
        context,
        maxWidth: 440,
        builder: (ctx) => VbModalFrame(
          title: strings.newTopic,
          icon: Icons.tag_rounded,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VbInput(
                controller: nameCtrl,
                autofocus: true,
                label: strings.isChinese ? '话题名称' : 'Topic name',
                hint: strings.isChinese
                    ? '例如：Q3 定价、企业安全'
                    : 'e.g. Q3 Pricing, Enterprise Security',
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: descCtrl,
                label:
                    strings.isChinese ? '描述（可选）' : 'Description (optional)',
              ),
            ],
          ),
          actions: [
            VbButton(
              label: strings.cancel,
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            VbButton(
              label: strings.isChinese ? '创建话题' : 'Create Topic',
              variant: VbButtonVariant.primary,
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await state.createTopic(
                  name: nameCtrl.text,
                  description: descCtrl.text,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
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
      await VbModal.show<void>(
        context,
        maxWidth: 560,
        builder: (ctx) => VbModalFrame(
          title: strings.batchImportAudio,
          icon: Icons.playlist_add_rounded,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isZh
                    ? '每行输入一个本地音频文件路径（WAV / MP3 / M4A / FLAC / OGG），队列将自动串行转写并建档。'
                    : 'Enter one local audio path per line (WAV / MP3 / M4A / FLAC / OGG). Files are transcribed sequentially in the background queue.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              VbInput(
                controller: pathsCtrl,
                minLines: 4,
                maxLines: 8,
                hint: '/path/to/meeting_1.wav\n/path/to/meeting_2.m4a',
              ),
              const SizedBox(height: 12),
              VbButton(
                label: isZh ? '生成 2 个测试 WAV' : 'Generate 2 Demo WAVs',
                icon: Icons.auto_fix_high_outlined,
                variant: VbButtonVariant.secondary,
                size: VbButtonSize.sm,
                onPressed: () async {
                  final dir = Directory.systemTemp;
                  final stamp = DateTime.now().millisecondsSinceEpoch;
                  final f1 =
                      File('${dir.path}/voxbar_batch_demo_${stamp}_1.wav');
                  final f2 =
                      File('${dir.path}/voxbar_batch_demo_${stamp}_2.wav');
                  final wav = _buildSyntheticDemoWav();
                  await f1.writeAsBytes(wav, flush: true);
                  await f2.writeAsBytes(wav, flush: true);
                  pathsCtrl.text = '${f1.path}\n${f2.path}';
                },
              ),
            ],
          ),
          actions: [
            VbButton(
              label: strings.cancel,
              variant: VbButtonVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            VbButton(
              label: isZh ? '加入队列' : 'Enqueue Batch',
              icon: Icons.playlist_add_rounded,
              variant: VbButtonVariant.primary,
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
      await VbModal.show<void>(
        context,
        maxWidth: 520,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final active = state.activeProjects;
            final trashed = state.trashedProjects;
            return VbModalFrame(
              title: strings.isChinese
                  ? '管理项目与回收站'
                  : 'Manage Projects & Trash',
              icon: Icons.folder_outlined,
              body: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: VbInput(
                          controller: nameCtrl,
                          hint: strings.isChinese
                              ? '新项目名称'
                              : 'New project name',
                        ),
                      ),
                      const SizedBox(width: 8),
                      VbButton(
                        label: strings.isChinese ? '添加' : 'Add',
                        variant: VbButtonVariant.primary,
                        onPressed: () async {
                          if (nameCtrl.text.trim().isEmpty) return;
                          await state.createProject(name: nameCtrl.text);
                          nameCtrl.clear();
                          setDialogState(() {});
                        },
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
                        trailing: VbIconButton(
                          tooltip: strings.isChinese
                              ? '移至回收站'
                              : 'Move project to Trash',
                          icon: Icons.delete_outline,
                          size: 28,
                          iconSize: 16,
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
                            style:
                                const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        VbButton(
                          label: strings.emptyTrash,
                          variant: VbButtonVariant.ghost,
                          size: VbButtonSize.sm,
                          onPressed: () async {
                            await state.emptyProjectTrash();
                            setDialogState(() {});
                          },
                        ),
                      ],
                    ),
                    ...trashed.map((p) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(p.name),
                          trailing: VbButton(
                            label: strings.isChinese ? '恢复' : 'Restore',
                            variant: VbButtonVariant.ghost,
                            size: VbButtonSize.sm,
                            onPressed: () async {
                              await state.restoreProject(p.id);
                              setDialogState(() {});
                            },
                          ),
                        )),
                  ],
                ],
              ),
              actions: [
                VbButton(
                  label: strings.close,
                  variant: VbButtonVariant.secondary,
                  onPressed: () => Navigator.of(ctx).pop(),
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
    final confirmed = await VbConfirmModal.show(
      context,
      title: strings.emptyTrash,
      message: strings.isChinese
          ? '确定永久删除回收站中的 ${state.trashedSessions.length} 条会话吗？此操作无法撤销。'
          : 'Permanently delete ${state.trashedSessions.length} trashed sessions? This action cannot be undone.',
      confirmLabel: strings.emptyTrash,
      cancelLabel: strings.cancel,
      destructive: true,
      icon: Icons.delete_forever_outlined,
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
    await VbModal.show<void>(
      context,
      maxWidth: 480,
      maxHeightFraction: 0.84,
      builder: (ctx) => VbModalFrame(
        title: isZh ? '会话工具与筛选' : 'Session Tools & Filters',
        icon: Icons.tune_rounded,
        onClose: () => Navigator.of(ctx).pop(),
        bodyPadding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
                        VbChip(
                          label: strings.allTopics,
                          selected: state.selectedTopicFilter == null,
                          compact: true,
                          onTap: () {
                            state.setTopicFilter(null);
                            Navigator.of(ctx).pop();
                          },
                        ),
                        ...state.topics.map((t) => VbChip(
                              label: t.name,
                              selected: state.selectedTopicFilter == t.id,
                              compact: true,
                              onTap: () {
                                state.setTopicFilter(
                                  state.selectedTopicFilter == t.id
                                      ? null
                                      : t.id,
                                );
                                Navigator.of(ctx).pop();
                              },
                              onDelete: () {
                                state.deleteTopic(t.id);
                                Navigator.of(ctx).pop();
                              },
                            )),
                        VbButton(
                          label: strings.newTopic,
                          icon: Icons.add,
                          variant: VbButtonVariant.outline,
                          size: VbButtonSize.xs,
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
