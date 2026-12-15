import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../chat/chat_conversation.dart';
import '../components/vb_components.dart';
import '../../l10n/ui_text.dart';

enum _AskScope { thisNote, folder, allNotes }

/// Ask AI about the open note, its folder, or all notes. The conversation is
/// the same one the Ask page lists, so it continues there (and here, the
/// next time you ask about this note).
class WorkspaceAskSheet extends StatefulWidget {
  const WorkspaceAskSheet({
    super.key,
    required this.state,
    this.sessionId,
    this.folderId,
  });

  final AppState state;
  final String? sessionId;
  final String? folderId;

  static Future<void> show(
    BuildContext context,
    AppState state, {
    String? sessionId,
    String? folderId,
  }) {
    return VbModal.show<void>(
      context,
      maxWidth: 660,
      maxHeightFraction: 0.86,
      builder: (_) => WorkspaceAskSheet(
        state: state,
        sessionId: sessionId,
        folderId: folderId,
      ),
    );
  }

  @override
  State<WorkspaceAskSheet> createState() => _WorkspaceAskSheetState();
}

class _WorkspaceAskSheetState extends State<WorkspaceAskSheet> {
  late _AskScope _scope = widget.sessionId != null
      ? _AskScope.thisNote
      : (widget.folderId?.isNotEmpty ?? false)
      ? _AskScope.folder
      : _AskScope.allNotes;
  String? _threadId;

  AppState get state => widget.state;

  List<String> get _scopeSessionIds => switch (_scope) {
    _AskScope.thisNote => [widget.sessionId!],
    _AskScope.folder => [
      for (final s in state.meetings.sessions)
        if (!s.isTrashed && s.projectId == widget.folderId) s.id,
    ],
    _AskScope.allNotes => const [],
  };

  /// The conversation for this scope: the one just started here, else the
  /// latest earlier one about exactly these meetings.
  ChatThread? get _thread {
    final threads = state.chat.activeChatThreads;
    if (_threadId != null) {
      return threads.where((t) => t.id == _threadId).firstOrNull;
    }
    if (_scope == _AskScope.allNotes) return null;
    final ids = _scopeSessionIds.toSet();
    return threads
        .where(
          (t) =>
              t.attachedSessionIds.length == ids.length &&
              t.attachedSessionIds.every(ids.contains),
        )
        .firstOrNull;
  }

  Future<ChatThread> _create() async {
    final zh = state.settings.uiLocale.startsWith('zh');
    final title = switch (_scope) {
      _AskScope.thisNote =>
        state.meetings.getSessionById(widget.sessionId)?.title ??
            (zh ? '会议提问' : 'Meeting question'),
      _AskScope.folder =>
        state.meetings.projects
                .where((p) => p.id == widget.folderId)
                .firstOrNull
                ?.name ??
            (zh ? '文件夹提问' : 'Folder question'),
      _AskScope.allNotes => zh ? '全部笔记提问' : 'All notes',
    };
    final thread = await state.chat.createChatThread(
      title: title,
      attachedSessionIds: _scopeSessionIds,
      includeAllKnowledge: _scope == _AskScope.allNotes,
    );
    if (mounted) setState(() => _threadId = thread.id);
    return thread;
  }

  /// Who answers: VoxBar Cloud, your own key, or the device.
  String get _engineLabel {
    final zh = state.settings.uiLocale.startsWith('zh');
    final readiness = state.models.modelReadiness;
    if (state.settings.privateAiMode) return zh ? '隐私离线' : 'Private local';
    if (!readiness.llmReady) return zh ? '基础提取' : 'Offline fallback';
    return readiness.llmIsVoxbarCloud
        ? 'VoxBar Cloud'
        : (zh ? '自有密钥' : 'Own key');
  }

  void _setScope(_AskScope scope) => setState(() {
    _scope = scope;
    _threadId = null;
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final zh = strings.isChinese;
    return ListenableBuilder(
      listenable: state.chat,
      builder: (context, _) {
        final thread = _thread;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: colors.oliveSoft,
                      borderRadius: BorderRadius.circular(VbRadius.sm),
                      border: Border.all(color: colors.oliveBorder),
                    ),
                    child: Icon(
                      Icons.auto_awesome_rounded,
                      size: 15,
                      color: colors.olive,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    zh ? '问 AI' : 'Ask AI',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: VbStatusBadge(label: _engineLabel, compact: true),
                  ),
                  const Spacer(),
                  if (thread != null)
                    VbIconButton(
                      icon: Icons.open_in_new_rounded,
                      tooltip: zh ? '在问答中打开' : 'Open in Ask AI',
                      onPressed: () {
                        state.chat.selectChatThread(thread.id);
                        Navigator.of(context).maybePop();
                        state.shell.goTo(AppDestination.ask);
                      },
                    ),
                  VbIconButton(
                    icon: Icons.close_rounded,
                    tooltip: zh ? '关闭' : 'Close',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (widget.sessionId != null)
                      VbChip(
                        label: strings.gScopeThisNote,
                        selected: _scope == _AskScope.thisNote,
                        onTap: () => _setScope(_AskScope.thisNote),
                      ),
                    if (widget.folderId?.isNotEmpty ?? false)
                      VbChip(
                        label: strings.gScopeFolder,
                        selected: _scope == _AskScope.folder,
                        onTap: () => _setScope(_AskScope.folder),
                      ),
                    VbChip(
                      label: strings.gScopeAllNotes,
                      selected: _scope == _AskScope.allNotes,
                      onTap: () => _setScope(_AskScope.allNotes),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: colors.border),
            Expanded(
              child: ChatConversation(
                key: ValueKey('${_scope.name}:${thread?.id}'),
                state: state,
                thread: thread,
                createThread: _create,
                compact: true,
                hint: widget.sessionId != null && _scope == _AskScope.thisNote
                    ? strings.gAskThisNote
                    : strings.gAskAnything,
                starters: zh
                    ? const ['总结核心结论和下一步行动', '有哪些未决问题或风险？', '起草一封会后跟进邮件']
                    : [
                        tx('Summarize key takeaways & next steps'),
                        tx('What open questions or risks came up?'),
                        tx('Draft a concise follow-up email'),
                      ],
              ),
            ),
          ],
        );
      },
    );
  }
}
