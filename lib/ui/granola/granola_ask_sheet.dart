import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

enum _AskScope { thisNote, folder, allNotes }

/// Folded Ask AI sheet grounded in the current note, folder, or all notes.
class GranolaAskSheet extends StatefulWidget {
  const GranolaAskSheet({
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
    final colors = context.voxColors;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: colors.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: FractionallySizedBox(
          heightFactor: 0.78,
          child: GranolaAskSheet(
            state: state,
            sessionId: sessionId,
            folderId: folderId,
          ),
        ),
      ),
    );
  }

  @override
  State<GranolaAskSheet> createState() => _GranolaAskSheetState();
}

class _GranolaAskSheetState extends State<GranolaAskSheet> {
  final TextEditingController _promptController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late _AskScope _scope;
  String? _threadId;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    if (widget.sessionId != null) {
      _scope = _AskScope.thisNote;
    } else if (widget.folderId != null && widget.folderId!.isNotEmpty) {
      _scope = _AskScope.folder;
    } else {
      _scope = _AskScope.allNotes;
    }
  }

  @override
  void dispose() {
    _promptController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _submit([String? preset]) async {
    final q = (preset ?? _promptController.text).trim();
    if (q.isEmpty || _sending) return;
    _promptController.clear();
    setState(() => _sending = true);
    try {
      final thread = await widget.state.askMeetingChat(
        question: q,
        sessionId: _scope == _AskScope.thisNote ? widget.sessionId : null,
        folderId: _scope == _AskScope.folder ? widget.folderId : null,
        existingThreadId: _threadId,
      );
      if (mounted) {
        setState(() => _threadId = thread.id);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              _scrollController.position.maxScrollExtent,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            );
          }
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final state = widget.state;
        final strings = VoxStrings.of(state.settings.uiLocale);
        final isZh = state.settings.uiLocale.startsWith('zh');
        final messages = _threadId == null
            ? const <ChatMessage>[]
            : (state.messagesByThread[_threadId] ?? const <ChatMessage>[]);

        final suggestions = isZh
            ? const [
                '总结核心结论和下一步行动',
                '有哪些未决问题或风险？',
                '起草一封会后跟进邮件',
              ]
            : const [
                'Summarize key takeaways & next steps',
                'What open questions or risks came up?',
                'Draft a concise follow-up email',
              ];

        final readiness = state.modelReadiness;
        final engineLabel = state.settings.privateAiMode
            ? (isZh ? '隐私离线' : 'Private local')
            : (readiness.llmReady
                ? (!readiness.llmIsCloud
                    ? (isZh ? '本地 AI' : 'Local AI')
                    : (isZh ? '云端 AI' : 'Cloud AI'))
                : (isZh ? '基础提取' : 'Offline fallback'));

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 18,
                          color: colors.olive,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          isZh ? 'AI 提问' : 'Ask VoxBar',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: colors.ink,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: colors.elevated,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: colors.border),
                            ),
                            child: Text(
                              engineLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: colors.inkSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: colors.inkSecondary,
                    ),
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
                  children: [
                    if (widget.sessionId != null)
                      _ScopeChip(
                        label: strings.gScopeThisNote,
                        selected: _scope == _AskScope.thisNote,
                        onTap: () => setState(() {
                          _scope = _AskScope.thisNote;
                          _threadId = null;
                        }),
                      ),
                    if (widget.folderId != null && widget.folderId!.isNotEmpty)
                      _ScopeChip(
                        label: strings.gScopeFolder,
                        selected: _scope == _AskScope.folder,
                        onTap: () => setState(() {
                          _scope = _AskScope.folder;
                          _threadId = null;
                        }),
                      ),
                    _ScopeChip(
                      label: strings.gScopeAllNotes,
                      selected: _scope == _AskScope.allNotes,
                      onTap: () => setState(() {
                        _scope = _AskScope.allNotes;
                        _threadId = null;
                      }),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: colors.border),
            Expanded(
              child: messages.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
                      children: [
                        Text(
                          isZh
                              ? '基于你的会议笔记和逐字稿直接提问'
                              : 'Ask anything grounded in your notes and transcripts.',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: colors.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final prompt in suggestions)
                              ActionChip(
                                label: Text(
                                  prompt,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: colors.ink,
                                  ),
                                ),
                                backgroundColor: colors.elevated,
                                side: BorderSide(color: colors.border),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                onPressed: () => _submit(prompt),
                              ),
                          ],
                        ),
                      ],
                    )
                  : ListView.separated(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                      itemCount: messages.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 14),
                      itemBuilder: (context, index) {
                        final msg = messages[index];
                        final isUser = msg.role == 'user';
                        return Align(
                          alignment: isUser
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 520),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  isUser ? colors.oliveSoft : colors.elevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color:
                                    isUser ? colors.oliveBorder : colors.border,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SelectableText(
                                  msg.content,
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.5,
                                    color: colors.ink,
                                  ),
                                ),
                                if (msg.citations.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      for (final c in msg.citations.take(3))
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colors.paper,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            border: Border.all(
                                              color: colors.border,
                                            ),
                                          ),
                                          child: Text(
                                            c.sourceTitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: colors.inkSecondary,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                                if (!isUser) ...[
                                  const SizedBox(height: 6),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(text: msg.content),
                                        );
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(strings.gCopied),
                                            duration:
                                                const Duration(seconds: 2),
                                          ),
                                        );
                                      },
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        minimumSize: const Size(0, 26),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        foregroundColor: colors.inkSecondary,
                                      ),
                                      icon: const Icon(
                                        Icons.content_copy_rounded,
                                        size: 13,
                                      ),
                                      label: Text(
                                        isZh ? '复制回答' : 'Copy',
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              decoration: BoxDecoration(
                color: colors.paper,
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _promptController,
                      onSubmitted: (_) => _submit(),
                      textInputAction: TextInputAction.send,
                      style: TextStyle(fontSize: 14, color: colors.ink),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: widget.sessionId != null
                            ? strings.gAskThisNote
                            : strings.gAskAnything,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : () => _submit(),
                    style: IconButton.styleFrom(
                      backgroundColor: colors.olive,
                      foregroundColor: Colors.white,
                    ),
                    icon: _sending
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.arrow_upward_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.voxColors;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? colors.olive : colors.inkSecondary,
        ),
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      showCheckmark: false,
      backgroundColor: colors.elevated,
      selectedColor: colors.oliveSoft,
      side: BorderSide(color: selected ? colors.oliveBorder : colors.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      visualDensity: VisualDensity.compact,
    );
  }
}
