import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../widgets/model_setup_sheet.dart';
import '../widgets/vox_design_kit.dart';

class LiveSessionScreen extends StatefulWidget {
  const LiveSessionScreen({
    super.key,
    required this.state,
    required this.session,
  });

  final AppState state;
  final SessionRecord session;

  @override
  State<LiveSessionScreen> createState() => _LiveSessionScreenState();
}

class _LiveSessionScreenState extends State<LiveSessionScreen> {
  final _turnController = TextEditingController();
  late TextEditingController _notesController;
  late String _selectedSpeakerId;
  Timer? _notesDebounce;
  String? _pendingNotesSessionId;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(text: widget.session.liveNotes);
    _selectedSpeakerId = widget.session.speakers.isNotEmpty
        ? widget.session.speakers.first.id
        : 'sp1';
  }

  @override
  void didUpdateWidget(covariant LiveSessionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.id != widget.session.id) {
      _flushNotesSave();
      _notesController.text = widget.session.liveNotes;
      _selectedSpeakerId = widget.session.speakers.isNotEmpty
          ? widget.session.speakers.first.id
          : 'sp1';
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
    _turnController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _sendTurn() async {
    final text = _turnController.text.trim();
    if (text.isEmpty) return;
    _turnController.clear();
    await widget.state.appendLiveTurn(
      speakerId: _selectedSpeakerId,
      text: text,
    );
  }

  Future<void> _stopLiveSession() async {
    if (_stopping || widget.state.isBusy) return;
    setState(() => _stopping = true);
    try {
      _flushNotesSave();
      await widget.state.stopLiveSession();
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  Future<void> _promptDropMarker(
      BuildContext context, SessionRecord session) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final ctrl = TextEditingController();
    String? label;
    try {
      label = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(strings.isChinese ? '添加会话标记' : 'Drop Session Marker'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: TextField(
              controller: ctrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: strings.isChinese ? '标记名称' : 'Marker label',
                hintText: strings.isChinese
                    ? '例如：定价决定、架构风险'
                    : 'e.g. Pricing decision, Architecture risk',
              ),
              onSubmitted: (v) => Navigator.of(ctx).pop(v),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctrl.text),
              child: Text(strings.isChinese ? '添加标记' : 'Drop Marker'),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
    if (label != null && label.trim().isNotEmpty) {
      await widget.state.addSessionMarker(session.id, label: label.trim());
    }
  }

  Future<void> _showNewLayoutDialog(BuildContext context) async {
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final nameCtrl = TextEditingController();
    var showTranscript = true;
    var showTimeline = true;
    var showNotes = true;
    var showKnowledgeCues = true;
    var compactHeader = false;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(strings.isChinese
                ? '保存自定义实时布局'
                : 'Save Custom Live Layout'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText:
                            strings.isChinese ? '预设名称' : 'Preset name',
                        hintText: strings.isChinese
                            ? '例如：转写 + 笔记专注模式'
                            : 'e.g. Transcript + Notes Focus',
                      ),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(strings.isChinese
                          ? '显示实时转写面板'
                          : 'Show Transcript pane'),
                      value: showTranscript,
                      onChanged: (v) =>
                          setDialogState(() => showTranscript = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(strings.isChinese
                          ? '显示时间线面板'
                          : 'Show Timeline pane'),
                      value: showTimeline,
                      onChanged: (v) =>
                          setDialogState(() => showTimeline = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(strings.isChinese
                          ? '显示实时笔记面板'
                          : 'Show Live Notes pane'),
                      value: showNotes,
                      onChanged: (v) =>
                          setDialogState(() => showNotes = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(strings.isChinese
                          ? '显示记忆卡提示面板'
                          : 'Show Knowledge Cues pane'),
                      value: showKnowledgeCues,
                      onChanged: (v) =>
                          setDialogState(() => showKnowledgeCues = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title:
                          Text(strings.isChinese ? '紧凑顶部栏' : 'Compact header'),
                      value: compactHeader,
                      onChanged: (v) =>
                          setDialogState(() => compactHeader = v ?? false),
                    ),
                  ],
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
                  final trimmed = nameCtrl.text.trim();
                  if (trimmed.isEmpty) return;
                  await widget.state.saveCustomLiveLayout(
                    name: trimmed,
                    showTranscript: showTranscript,
                    showTimeline: showTimeline,
                    showNotes: showNotes,
                    showKnowledgeCues: showKnowledgeCues,
                    compactHeader: compactHeader,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: Text(strings.isChinese ? '保存预设' : 'Save Preset'),
              ),
            ],
          ),
        ),
      );
    } finally {
      nameCtrl.dispose();
    }
  }

  Future<void> _showLiveToolsSheet(
    BuildContext context,
    SessionRecord session,
  ) async {
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final isZh = strings.isChinese;
    final c = context.vox;
    final layout = state.activeLiveLayout;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isZh ? '录制工具' : 'Recording Tools',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                // Audio levels & channel mute
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.elevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _DualChannelMeters(
                          micLevel: state.liveMicLevel,
                          systemLevel: state.liveSystemLevel,
                          isMicMuted: state.isMicMuted,
                          micEnabled: state.micStreamEnabled,
                          systemEnabled: state.systemStreamEnabled,
                          onToggleMic: () {
                            state.toggleMicMute();
                            Navigator.of(ctx).pop();
                          },
                          onToggleSystem: () {
                            state.setCaptureStreamEnabled(
                              system: !state.systemStreamEnabled,
                            );
                            Navigator.of(ctx).pop();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          state.liveTranscriptionBackend,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: c.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.bolt_rounded, size: 20),
                  title: Text(strings.liveCatchUp),
                  subtitle: Text(strings.liveCatchUpHint,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: state.isGeneratingLiveCatchUp
                      ? null
                      : () {
                          Navigator.of(ctx).pop();
                          state.requestLiveCatchUp();
                        },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.translate_rounded, size: 20),
                  title: Text(isZh ? '实时双语字幕' : 'Live Bilingual Subtitles'),
                  trailing: Switch(
                    value: state.settings.liveTranslationEnabled,
                    onChanged: (v) {
                      state.setLiveTranslation(enabled: v);
                      Navigator.of(ctx).pop();
                    },
                  ),
                ),
                ListTile(
                  dense: true,
                  leading: Icon(
                    state.compactBarVisible
                        ? Icons.picture_in_picture_alt
                        : Icons.picture_in_picture_alt_outlined,
                    size: 20,
                  ),
                  title: Text(state.compactBarVisible
                      ? (isZh ? '隐藏悬浮录制条' : 'Hide Floating HUD')
                      : (isZh ? '显示悬浮录制条' : 'Show Floating HUD')),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    state.setCompactBarVisible(!state.compactBarVisible);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.tune_rounded, size: 20),
                  title: Text(strings.modelSetupTitle),
                  subtitle: Text(state.modelReadiness.sttSourceLabel),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    ModelSetupSheet.show(context, state,
                        focus: ModelSetupFocus.stt);
                  },
                ),
                ListTile(
                  dense: true,
                  leading:
                      const Icon(Icons.record_voice_over_outlined, size: 20),
                  title: Text(isZh ? '模拟语音测试' : 'Simulate Speech Turn'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    state.simulateNextDemoTurn();
                  },
                ),
                if (state.liveLayouts.isNotEmpty) ...[
                  const Divider(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      isZh ? '布局预设' : 'Layout Preset',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ...state.liveLayouts.map((l) => ChoiceChip(
                            label: Text(l.name,
                                style: const TextStyle(fontSize: 12)),
                            selected: l.id == layout?.id,
                            onSelected: (_) {
                              state.selectLiveLayout(l.id);
                              Navigator.of(ctx).pop();
                            },
                          )),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 15),
                        label: Text(isZh ? '新建布局' : 'Save Layout',
                            style: const TextStyle(fontSize: 12)),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _showNewLayoutDialog(context);
                        },
                      ),
                    ],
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
    final c = context.vox;
    final state = widget.state;
    final session = widget.session;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final isZh = strings.isChinese;
    final turns = state.turnsForSession(session.id);
    final isRecording = session.status == SessionStatus.recording;
    final layout = state.activeLiveLayout;
    final showTranscript = layout?.showTranscript ?? true;
    final showTimeline = layout?.showTimeline ?? true;
    final showNotes = layout?.showNotes ?? true;
    final showKnowledge = layout?.showKnowledgeCues ?? true;

    return Column(
      children: [
        // Minimalist single-row live header
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: isRecording ? c.liveRed : c.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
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
                          '${isRecording ? (isZh ? "录制中" : "Recording") : (isZh ? "已暂停" : "Paused")} · ${session.durationLabel} · ${state.liveTranscriptionBackend}',
                          style: Theme.of(context).textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: isZh ? '录制工具' : 'Recording Tools',
                    onPressed: () => _showLiveToolsSheet(context, session),
                    icon: const Icon(Icons.more_horiz_rounded),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (state.lastInactivityAlert != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: c.followUpAmber.withAlpha(32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Row(
                  children: [
                    Icon(Icons.timer_outlined, size: 16, color: c.followUpAmber),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        state.lastInactivityAlert!.message,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                    TextButton(
                      onPressed: state.dismissInactivityAlert,
                      child: Text(isZh ? '忽略' : 'Dismiss'),
                    ),
                  ],
                ),
              ),
            ),
          ),

        // Focused minimalist mobile-first workspace (Transcript first; Notes/Coach/Timeline neatly tabbed)
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Builder(
                builder: (context) {
                  final transcriptPane =
                      _buildTranscriptPane(context, session, turns);
                  final timelinePane = _buildTimelinePane(context, session);
                  final notesPane = _buildLiveNotesPane(context, session);
                  final knowledgePane = _buildKnowledgeCuesPane(context, state);

                  final tabs = <(String, Widget)>[
                    if (showTranscript)
                      (isZh ? '实时转写' : 'Transcript', transcriptPane),
                    if (showNotes) (isZh ? '笔记' : 'Notes', notesPane),
                    if (showKnowledge)
                      (isZh ? 'AI 助手' : 'AI Coach', knowledgePane),
                    if (showTimeline)
                      (isZh ? '时间线' : 'Timeline', timelinePane),
                  ];
                  final effectiveTabs = tabs.isEmpty
                      ? [(isZh ? '实时转写' : 'Transcript', transcriptPane)]
                      : tabs;

                  return DefaultTabController(
                    key: ValueKey(effectiveTabs.map((e) => e.$1).join(',')),
                    length: effectiveTabs.length,
                    child: Column(
                      children: [
                        TabBar(
                          isScrollable: effectiveTabs.length > 3,
                          tabAlignment: effectiveTabs.length > 3
                              ? TabAlignment.start
                              : TabAlignment.fill,
                          tabs: effectiveTabs
                              .map((t) => Tab(text: t.$1))
                              .toList(),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                            child: TabBarView(
                              children:
                                  effectiveTabs.map((t) => t.$2).toList(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),

        // Floating minimalist bottom control bar
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: c.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(20),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: isZh
                          ? '添加标记 (${session.markers.length})'
                          : 'Drop Marker (${session.markers.length})',
                      onPressed: () => _promptDropMarker(context, session),
                      icon: Badge.count(
                        count: session.markers.length,
                        isLabelVisible: session.markers.isNotEmpty,
                        child: const Icon(Icons.flag_outlined, size: 20),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton.filledTonal(
                      tooltip: isRecording
                          ? (isZh ? '暂停' : 'Pause')
                          : (isZh ? '继续' : 'Resume'),
                      onPressed: (_stopping || state.isBusy)
                          ? null
                          : state.pauseOrResumeLiveSession,
                      icon: Icon(
                        isRecording
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: c.liveRed,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                      ),
                      onPressed:
                          (_stopping || state.isBusy) ? null : _stopLiveSession,
                      icon: const Icon(Icons.stop_rounded, size: 18),
                      label: Text(isZh ? '结束' : 'End'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTranscriptPane(
    BuildContext context,
    SessionRecord session,
    List<TranscriptTurn> turns,
  ) {
    final c = context.vox;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final speakerColors = {
      for (final sp in session.speakers) sp.id: parseHexColor(sp.colorHex),
    };
    final bilingualOn = widget.state.settings.liveTranslationEnabled;
    final targetLang = widget.state.settings.liveTranslationTarget;

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.subtitles_outlined, size: 17, color: c.accent),
                    const SizedBox(width: 8),
                    Text(
                      strings.isChinese ? '实时转写' : 'Live Transcript',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(width: 8),
                    VoxStatusPill(
                      label: strings.isChinese
                          ? '${turns.length} 条'
                          : '${turns.length} turns',
                      color: c.inkSecondary,
                    ),
                  ],
                ),
                FilterChip(
                  avatar: Icon(
                    Icons.translate_rounded,
                    size: 14,
                    color: bilingualOn ? c.accent : c.inkMuted,
                  ),
                  label: Text(
                    strings.liveBilingual,
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: bilingualOn,
                  onSelected: (v) =>
                      widget.state.setLiveTranslationEnabled(v),
                  visualDensity: VisualDensity.compact,
                ),
                if (bilingualOn)
                  DropdownButton<String>(
                    value: const ['en', 'zh', 'ja'].contains(targetLang)
                        ? targetLang
                        : 'en',
                    isDense: true,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 'en', child: Text('→ EN', style: TextStyle(fontSize: 12))),
                      DropdownMenuItem(value: 'zh', child: Text('→ 中文', style: TextStyle(fontSize: 12))),
                      DropdownMenuItem(value: 'ja', child: Text('→ 日本語', style: TextStyle(fontSize: 12))),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        widget.state.setLiveTranslationTarget(v);
                      }
                    },
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: c.border),
          if (widget.state.livePartialText.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: c.accentSoft,
              child: Row(
                children: [
                  Icon(Icons.hearing_rounded, size: 15, color: c.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${widget.state.livePartialSpeaker.isNotEmpty ? '${widget.state.livePartialSpeaker}: ' : ''}${widget.state.livePartialText}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontStyle: FontStyle.italic,
                        color: c.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: turns.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Listening locally... Use "Simulate Speech" or type a turn below to test live transcription, timeline beats, and knowledge surfacing.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(14),
                    itemCount: turns.length,
                    itemBuilder: (_, idx) {
                      final turn = turns[idx];
                      final color =
                          speakerColors[turn.speakerId] ?? c.accent;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 3,
                              height: 36,
                              margin: const EdgeInsets.only(top: 3, right: 10),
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
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12.5,
                                          color: color,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        turn.timestampLabel,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                      if (turn.sourceChannel.isNotEmpty) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: c.elevated,
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            turn.sourceChannel,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(fontSize: 10),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(turn.text),
                                  if (turn.translatedText.isNotEmpty) ...[
                                    const SizedBox(height: 5),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: c.accentSoft,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Icon(Icons.translate_rounded,
                                              size: 13, color: c.accent),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              turn.translatedText,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(color: c.ink),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          Divider(height: 1, color: c.border),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                if (session.speakers.isNotEmpty)
                  DropdownButton<String>(
                    value: session.speakers.any((s) => s.id == _selectedSpeakerId)
                        ? _selectedSpeakerId
                        : session.speakers.first.id,
                    underline: const SizedBox.shrink(),
                    items: session.speakers
                        .map((s) => DropdownMenuItem(
                              value: s.id,
                              child: Text(s.name,
                                  style: const TextStyle(fontSize: 13)),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedSpeakerId = v);
                    },
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _turnController,
                    onSubmitted: (_) => _sendTurn(),
                    decoration: InputDecoration(
                      hintText: VoxStrings.of(widget.state.settings.uiLocale)
                              .isChinese
                          ? '手动补充一条转写...'
                          : 'Add live transcript turn...',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: VoxStrings.of(widget.state.settings.uiLocale)
                          .isChinese
                      ? '发送转写'
                      : 'Send turn',
                  onPressed: _sendTurn,
                  icon: const Icon(Icons.send_rounded, size: 18),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimelinePane(BuildContext context, SessionRecord session) {
    final c = context.vox;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Row(
              children: [
                Icon(Icons.timeline_rounded, size: 17, color: c.accent),
                const SizedBox(width: 8),
                Text(
                  strings.isChinese ? '实时时间线' : 'Rolling Timeline',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: c.border),
          Expanded(
            child: session.markers.isEmpty && session.timeline.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        strings.isChinese
                            ? '随着会议进行，时间线节点与标记会实时出现在这里。'
                            : 'Timeline beats and dropped markers will appear here as the session progresses.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      if (session.markers.isNotEmpty) ...[
                        Text(strings.isChinese ? '标记' : 'Markers',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: session.markers
                              .map(
                                (m) => Chip(
                                  avatar: Icon(Icons.flag_rounded,
                                      size: 14, color: c.accent),
                                  label: Text('${m.timestampLabel} · ${m.label}',
                                      style: const TextStyle(fontSize: 12)),
                                  visualDensity: VisualDensity.compact,
                                ),
                              )
                              .toList(),
                        ),
                        const SizedBox(height: 12),
                      ],
                      ...session.timeline.map((beat) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: c.accentSoft,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    beat.timestampLabel,
                                    style: TextStyle(
                                      color: c.accent,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(beat.text,
                                      style: const TextStyle(fontSize: 13)),
                                ),
                              ],
                            ),
                          )),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveNotesPane(BuildContext context, SessionRecord session) {
    final c = context.vox;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Row(
              children: [
                Icon(Icons.edit_note_rounded, size: 18, color: c.accent),
                const SizedBox(width: 8),
                Text(strings.isChinese ? '实时笔记' : 'Live Notes',
                    style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
          ),
          Divider(height: 1, color: c.border),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _notesController,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                onChanged: (v) => _scheduleNotesSave(session.id, v),
                decoration: InputDecoration(
                  hintText: strings.isChinese
                      ? '随时记录私有备注、问题或决策...'
                      : 'Jot down private cues, questions, or decisions...',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKnowledgeCuesPane(BuildContext context, AppState state) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final cards = state.liveMentionedCards.isNotEmpty
        ? state.liveMentionedCards
        : state.knowledgeCards.take(3).toList();
    final isMatched = state.liveMentionedCards.isNotEmpty;

    return Card(
      child: DefaultTabController(
        length: 2,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TabBar(
              labelStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
              tabs: [
                Tab(
                  text: strings.isChinese ? 'AI 教练 · 30秒速览' : 'AI Coach & Catch-Up',
                ),
                Tab(
                  text: isMatched
                      ? (strings.isChinese
                          ? '提及记忆 (${cards.length})'
                          : 'Mentioned (${cards.length})')
                      : (strings.isChinese
                          ? '知识记忆 (${cards.length})'
                          : 'Knowledge (${cards.length})'),
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: VoxLiveCoachPanel(
                      s: strings,
                      catchUp: state.liveCatchUpResult,
                      isGeneratingCatchUp: state.isGeneratingLiveCatchUp,
                      cues: state.liveCoachCues,
                      isGeneratingCoach: state.isGeneratingLiveCoach,
                      onRequestCatchUp: () => state.requestLiveCatchUp(),
                      onRefreshCoach: () => state.refreshLiveCoachCues(),
                    ),
                  ),
                  cards.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              strings.isChinese
                                  ? '暂无本地记忆卡。结束会话后会自动沉淀关键事实。'
                                  : 'No local memory cards yet. Key facts are extracted after sessions.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: cards.length,
                          itemBuilder: (_, idx) {
                            final card = cards[idx];
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: isMatched ? c.accentSoft : c.elevated,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: isMatched
                                        ? c.accent.withAlpha(110)
                                        : c.border),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    card.title,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    card.body,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DualChannelMeters extends StatelessWidget {
  const _DualChannelMeters({
    required this.micLevel,
    required this.systemLevel,
    required this.isMicMuted,
    required this.micEnabled,
    required this.systemEnabled,
    required this.onToggleMic,
    required this.onToggleSystem,
  });

  final double micLevel;
  final double systemLevel;
  final bool isMicMuted;
  final bool micEnabled;
  final bool systemEnabled;
  final VoidCallback onToggleMic;
  final VoidCallback onToggleSystem;

  Widget _channelPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    required double level,
    required bool active,
    required VoidCallback onTap,
  }) {
    final c = context.vox;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: active ? c.elevated : c.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? c.border : c.liveRed.withAlpha(120)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? c.accent : c.liveRed),
            const SizedBox(width: 4),
            Text(label, style: const TextStyle(fontSize: 11)),
            const SizedBox(width: 6),
            SizedBox(
              width: 32,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: active ? level.clamp(0.05, 1.0) : 0.0,
                  minHeight: 5,
                  backgroundColor: c.border,
                  valueColor: AlwaysStoppedAnimation(c.accent),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _channelPill(
          context,
          icon: isMicMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
          label: isMicMuted ? 'Muted' : 'Mic',
          level: micLevel,
          active: micEnabled && !isMicMuted,
          onTap: onToggleMic,
        ),
        const SizedBox(width: 6),
        _channelPill(
          context,
          icon: systemEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
          label: 'Sys',
          level: systemLevel,
          active: systemEnabled,
          onTap: onToggleSystem,
        ),
      ],
    );
  }
}
