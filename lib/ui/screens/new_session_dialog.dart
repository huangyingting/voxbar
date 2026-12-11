import 'package:material_ui/material_ui.dart';

import '../../data/app_catalogs.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';

class NewSessionDialog extends StatefulWidget {
  const NewSessionDialog({super.key, required this.state});

  final AppState state;

  static Future<SessionRecord?> show(BuildContext context, AppState state) {
    return VbModal.show<SessionRecord>(
      context,
      maxWidth: 660,
      maxHeightFraction: 0.90,
      builder: (_) => NewSessionDialog(state: state),
    );
  }

  @override
  State<NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<NewSessionDialog> {
  final _titleController = TextEditingController();
  final _seriesController = TextEditingController();
  final _prepController = TextEditingController();
  final _speakerController = TextEditingController();

  String _templateId = AppCatalogs.sessionTemplates.first.id;
  AudioSourceMode _audioMode = AudioSourceMode.micAndSystem;
  bool _initializedViewportDefault = false;
  String? _projectId;
  bool _privateAiOnly = true;
  bool _submitting = false;
  int _nextSpeakerSeq = 3;
  late List<SessionSpeaker> _speakers;

  static const _speakerPalette = [
    '#D98A1C',
    '#2563EB',
    '#16A34A',
    '#E11D48',
    '#7C3AED',
    '#0891B2',
  ];

  @override
  void initState() {
    super.initState();
    _privateAiOnly = widget.state.settings.privateAiMode;
    if (widget.state.settings.pocketMode) {
      _audioMode = AudioSourceMode.microphone;
    }
    _projectId = widget.state.selectedProjectFilter ??
        (widget.state.projects.isNotEmpty
            ? widget.state.projects.first.id
            : null);
    _speakers = [
      SessionSpeaker(
        id: 'sp_me',
        name: widget.state.settings.userName,
        colorHex: _speakerPalette[0],
        role: 'Host',
      ),
      const SessionSpeaker(
        id: 'sp_guest',
        name: 'Maya Chen',
        colorHex: '#2563EB',
        role: 'Participant',
      ),
    ];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initializedViewportDefault) {
      _initializedViewportDefault = true;
      if (MediaQuery.sizeOf(context).width < 600) {
        _audioMode = AudioSourceMode.microphone;
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _seriesController.dispose();
    _prepController.dispose();
    _speakerController.dispose();
    super.dispose();
  }

  void _addSpeaker() {
    final name = _speakerController.text.trim();
    if (name.isEmpty) return;
    final duplicate =
        _speakers.any((s) => s.name.toLowerCase() == name.toLowerCase());
    if (duplicate) {
      _speakerController.clear();
      return;
    }
    final seq = _nextSpeakerSeq++;
    setState(() {
      _speakers = [
        ..._speakers,
        SessionSpeaker(
          id: 'sp_$seq',
          name: name,
          colorHex: _speakerPalette[(seq - 1) % _speakerPalette.length],
          role: 'Participant',
        ),
      ];
      _speakerController.clear();
    });
  }

  Future<void> _submit({required bool startImmediately}) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final tpl = widget.state.templateById(_templateId);
      final title = _titleController.text.trim().isEmpty
          ? '${tpl.name} — ${_formattedToday()}'
          : _titleController.text.trim();

      final session = await widget.state.createSession(
        title: title,
        templateId: _templateId,
        audioMode: _audioMode,
        speakers: _speakers,
        projectId: _projectId,
        seriesName: _seriesController.text.trim(),
        privateAiOnly: _privateAiOnly,
        startImmediately: startImmediately,
        prepNotes: _prepController.text.trim(),
      );
      if (mounted) Navigator.of(context).pop(session);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String _formattedToday() {
    final now = DateTime.now();
    return '${now.month}/${now.day} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  String _audioModeLabel(AudioSourceMode mode, VoxStrings strings) =>
      switch (mode) {
        AudioSourceMode.microphone => strings.sourceMicOnly,
        AudioSourceMode.micAndSystem => strings.sourceMicSystem,
        AudioSourceMode.systemAudio => strings.sourceSystemOnly,
        AudioSourceMode.uploadedFile =>
          strings.isChinese ? '音频文件' : 'Audio file',
      };

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final cap = widget.state.audioCapture.capability;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final isCompact = MediaQuery.sizeOf(context).width < 520;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                isCompact ? 16 : 24,
                isCompact ? 16 : 20,
                12,
                12,
              ),
              child: Row(
                children: [
                  Icon(Icons.mic_none_rounded, color: c.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(strings.newSessionTitle,
                            style: Theme.of(context).textTheme.titleLarge),
                        Text(
                          strings.homeLocalFirst,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: strings.close,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: c.border),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(isCompact ? 16 : 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _titleController,
                      decoration: InputDecoration(
                        labelText: strings.sessionTitleLabel,
                        hintText: strings.sessionTitleHint,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(strings.meetingTemplate,
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final tplWidth = constraints.maxWidth < 420
                            ? (constraints.maxWidth - 8) / 2
                            : 192.0;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: AppCatalogs.sessionTemplates.map((tpl) {
                            final selected = tpl.id == _templateId;
                            return InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => setState(() => _templateId = tpl.id),
                              child: Container(
                                width: tplWidth,
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(
                                  color: selected ? c.accentSoft : c.elevated,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: selected ? c.accent : c.border,
                                    width: selected ? 1.5 : 1,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tpl.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: c.ink,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      tpl.description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: c.inkSecondary,
                                        fontSize: 11.5,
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
                    const SizedBox(height: 18),
                    Text(strings.captureSource,
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        AudioSourceMode.microphone,
                        AudioSourceMode.micAndSystem,
                        AudioSourceMode.systemAudio,
                      ].map((mode) {
                        final selected = _audioMode == mode;
                        return ChoiceChip(
                          label: Text(_audioModeLabel(mode, strings)),
                          selected: selected,
                          onSelected: (_) => setState(() => _audioMode = mode),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.elevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: c.border),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, size: 16, color: c.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${cap.platformName} (${cap.engineLabel}): ${cap.disclosure}',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.inkSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final projectDropdown = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              strings.isChinese ? '项目 / 空间' : 'Project / Space',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.inkSecondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            VbSelect<String>(
                              value: _projectId ?? '',
                              fullWidth: true,
                              title: strings.isChinese
                                  ? '选择项目 / 空间'
                                  : 'Select Project / Space',
                              options: [
                                VbSelectOption(
                                  value: '',
                                  label: strings.isChinese ? '无项目' : 'No project',
                                ),
                                ...widget.state.projects.map(
                                  (p) => VbSelectOption(
                                    value: p.id,
                                    label: p.name,
                                  ),
                                ),
                              ],
                              onChanged: (v) => setState(
                                () => _projectId = v.isEmpty ? null : v,
                              ),
                            ),
                          ],
                        );
                        final seriesField = VbInput(
                          controller: _seriesController,
                          label: strings.isChinese
                              ? '系列（可选）'
                              : 'Series (optional)',
                          hint: strings.isChinese
                              ? '例如：产品周会'
                              : 'e.g. Weekly Sync',
                        );
                        if (constraints.maxWidth < 460) {
                          return Column(
                            children: [
                              projectDropdown,
                              const SizedBox(height: 12),
                              seriesField,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(child: projectDropdown),
                            const SizedBox(width: 12),
                            Expanded(child: seriesField),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    Text(strings.isChinese ? '发言人' : 'Speakers',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _speakers.map((sp) {
                        return Chip(
                          avatar: CircleAvatar(
                            backgroundColor: parseHexColor(sp.colorHex),
                            radius: 8,
                          ),
                          label: Text(sp.name),
                          onDeleted: _speakers.length > 1
                              ? () => setState(() {
                                    _speakers = _speakers
                                        .where((e) => e.id != sp.id)
                                        .toList();
                                  })
                              : null,
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _speakerController,
                            onSubmitted: (_) => _addSpeaker(),
                            decoration: InputDecoration(
                              hintText: strings.isChinese
                                  ? '添加发言人姓名...'
                                  : 'Add speaker name...',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _addSpeaker,
                          child: Text(strings.isChinese ? '添加' : 'Add'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _prepController,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: strings.isChinese
                            ? '会前议程 / 备注（可选）'
                            : 'Prep notes / agenda (optional)',
                        hintText: strings.isChinese
                            ? '记录本次要讨论的目标或问题...'
                            : 'Key goals or questions to cover...',
                      ),
                    ),
                    const SizedBox(height: 10),
                    VbSwitchTile(
                      value: _privateAiOnly,
                      onChanged: (v) => setState(() => _privateAiOnly = v),
                      leadingIcon: Icons.shield_outlined,
                      title: strings.privateSessionOnly,
                      subtitle: strings.isChinese
                          ? '强制使用本机大模型 / Ollama，拦截一切云端请求。'
                          : 'Force local on-device LLM / Ollama and block cloud providers.',
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: c.border),
            Padding(
              padding: EdgeInsets.fromLTRB(
                isCompact ? 14 : 20,
                12,
                isCompact ? 14 : 20,
                14,
              ),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _submitting
                        ? null
                        : () => _submit(startImmediately: false),
                    icon: const Icon(Icons.event_note_outlined, size: 18),
                    label: Text(strings.createWithoutRecording),
                  ),
                  FilledButton.icon(
                    onPressed: _submitting
                        ? null
                        : () => _submit(startImmediately: true),
                    icon: const Icon(Icons.fiber_manual_record, size: 14),
                    label: Text(strings.startLiveCapture),
                  ),
                ],
              ),
            ),
          ],
    );
  }
}
