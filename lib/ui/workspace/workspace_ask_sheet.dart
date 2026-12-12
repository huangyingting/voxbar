import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../../l10n/ui_text.dart';

enum _AskScope { thisNote, folder, allNotes }

/// Centered Ask AI modal grounded in the current note, folder, or all notes.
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
      final thread = await widget.state.chat.askMeetingChat(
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
            : (state.chat.messagesByThread[_threadId] ?? const <ChatMessage>[]);

        final suggestions = isZh
            ? const ['总结核心结论和下一步行动', '有哪些未决问题或风险？', '起草一封会后跟进邮件']
            : [
                tx('Summarize key takeaways & next steps'),
                tx('What open questions or risks came up?'),
                tx('Draft a concise follow-up email'),
              ];

        final readiness = state.models.modelReadiness;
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
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: colors.oliveSoft,
                                borderRadius: BorderRadius.circular(8),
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
                              isZh ? 'AI 提问' : 'Ask VoxBar',
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w700,
                                color: colors.ink,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ],
                        ),
                        VbStatusBadge(label: engineLabel, compact: true),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  VbIconButton(
                    icon: Icons.close_rounded,
                    tooltip: isZh ? '关闭' : 'Close',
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
                        onTap: () => setState(() {
                          _scope = _AskScope.thisNote;
                          _threadId = null;
                        }),
                      ),
                    if (widget.folderId != null && widget.folderId!.isNotEmpty)
                      VbChip(
                        label: strings.gScopeFolder,
                        selected: _scope == _AskScope.folder,
                        onTap: () => setState(() {
                          _scope = _AskScope.folder;
                          _threadId = null;
                        }),
                      ),
                    VbChip(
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
                          isZh ? '基于你的会议笔记和逐字稿直接提问' : 'Ask anything grounded in your notes and transcripts.',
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
                              VbChip(
                                label: prompt,
                                icon: Icons.subdirectory_arrow_right_rounded,
                                onTap: () => _submit(prompt),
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
                              color: isUser
                                  ? colors.oliveSoft
                                  : colors.elevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isUser
                                    ? colors.oliveBorder
                                    : colors.border,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                isUser
                                    ? SelectableText(
                                        msg.content,
                                        style: TextStyle(
                                          fontSize: 14,
                                          height: 1.5,
                                          color: colors.ink,
                                        ),
                                      )
                                    : VbMarkdownText(msg.content),
                                if (msg.citations.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      for (final c in msg.citations.take(3))
                                        VbStatusBadge(
                                          label: c.sourceTitle,
                                          icon: Icons.description_outlined,
                                          compact: true,
                                        ),
                                    ],
                                  ),
                                ],
                                if (!isUser) ...[
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: VbButton(
                                      label: isZh ? '复制回答' : 'Copy',
                                      icon: Icons.content_copy_rounded,
                                      variant: VbButtonVariant.ghost,
                                      size: VbButtonSize.sm,
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(text: msg.content),
                                        );
                                        VbToast.show(context, strings.gCopied);
                                      },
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
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                color: colors.paper,
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: VbInput(
                      controller: _promptController,
                      onSubmitted: (_) => _submit(),
                      textInputAction: TextInputAction.send,
                      hint: widget.sessionId != null
                          ? strings.gAskThisNote
                          : strings.gAskAnything,
                    ),
                  ),
                  const SizedBox(width: 8),
                  VbButton(
                    label: isZh ? '发送' : 'Send',
                    icon: Icons.arrow_upward_rounded,
                    variant: VbButtonVariant.primary,
                    size: VbButtonSize.md,
                    loading: _sending,
                    onPressed: _sending ? null : () => _submit(),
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
