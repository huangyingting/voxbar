import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../../l10n/ui_text.dart';

class GlobalChatDrawerOverlay extends StatefulWidget {
  const GlobalChatDrawerOverlay({
    super.key,
    required this.state,
    this.onOpenFullChats,
  });

  final AppState state;
  final VoidCallback? onOpenFullChats;

  @override
  State<GlobalChatDrawerOverlay> createState() =>
      _GlobalChatDrawerOverlayState();
}

class _GlobalChatDrawerOverlayState extends State<GlobalChatDrawerOverlay> {
  final _promptCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  String? _selectedThreadId;
  bool _sending = false;
  int _lastMessageCount = 0;

  @override
  void dispose() {
    _promptCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      _scrollCtrl.animateTo(
        _scrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final drawerWidth = math.min(
      400.0,
      math.max(240.0, MediaQuery.sizeOf(context).width - 24),
    );
    final threads = state.chat.activeChatThreads;
    final currentThread = threads.isEmpty
        ? null
        : threads.firstWhere(
            (t) => t.id == _selectedThreadId,
            orElse: () => threads.first,
          );
    final messages = currentThread == null
        ? const <ChatMessage>[]
        : (state.chat.messagesByThread[currentThread.id] ??
              const <ChatMessage>[]);
    if (messages.length != _lastMessageCount) {
      _lastMessageCount = messages.length;
      if (messages.isNotEmpty) _scrollToBottom();
    }
    final budget = currentThread == null
        ? null
        : state.chat.estimateThreadTokenBudget(currentThread.id);

    return Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(16),
      color: c.surface,
      child: Container(
        width: drawerWidth,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.border),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 18, color: c.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      strings.assistantDrawer,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                  ),
                  VbIconButton(
                    icon: Icons.add_comment_outlined,
                    tooltip: strings.isChinese ? '新建对话' : 'New thread',
                    size: 30,
                    iconSize: 16,
                    onPressed: () async {
                      final thread = await state.chat.createChatThread(
                        title: strings.isChinese
                            ? '快速提问 ${threads.length + 1}'
                            : 'Quick Chat ${threads.length + 1}',
                      );
                      if (!mounted) return;
                      setState(() => _selectedThreadId = thread.id);
                    },
                  ),
                  const SizedBox(width: 2),
                  VbIconButton(
                    icon: Icons.open_in_full_rounded,
                    tooltip: strings.isChinese
                        ? '打开完整对话页'
                        : 'Open full Chats screen',
                    size: 30,
                    iconSize: 16,
                    onPressed: () {
                      state.shell.toggleGlobalChatDrawer(false);
                      if (widget.onOpenFullChats != null) {
                        widget.onOpenFullChats!();
                      } else {
                        state.navigateTo(AppDestination.ask);
                      }
                    },
                  ),
                  const SizedBox(width: 2),
                  VbIconButton(
                    icon: Icons.close_rounded,
                    tooltip: strings.close,
                    size: 30,
                    iconSize: 16,
                    onPressed: () => state.shell.toggleGlobalChatDrawer(false),
                  ),
                ],
              ),
            ),
            if (threads.isNotEmpty && currentThread != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: VbSelect<String>(
                        value: currentThread.id,
                        compact: true,
                        fullWidth: true,
                        title: strings.isChinese ? '切换对话' : 'Switch thread',
                        options: threads
                            .map(
                              (t) =>
                                  VbSelectOption(value: t.id, label: t.title),
                            )
                            .toList(),
                        onChanged: (id) =>
                            setState(() => _selectedThreadId = id),
                      ),
                    ),
                    if (budget != null) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message:
                            '${tx('Estimated context:')} ${txf('{0} / {1} tokens', [budget.usedTokens, budget.maxTokens])}',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: c.elevated,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: c.border),
                          ),
                          child: Text(
                            txf('{0}% context', [(budget.ratio * 100).round()]),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: budget.ratio > 0.85
                                  ? c.liveRed
                                  : c.inkSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            Expanded(
              child: currentThread == null || messages.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          strings.chatEmptyHint,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.inkMuted, fontSize: 12.5),
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      itemCount: messages.length,
                      itemBuilder: (_, idx) {
                        final m = messages[idx];
                        final isUser = m.role == 'user';
                        return Align(
                          alignment: isUser
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            constraints: BoxConstraints(
                              maxWidth: math.max(180.0, drawerWidth - 64),
                            ),
                            decoration: BoxDecoration(
                              color: isUser ? c.accentSoft : c.elevated,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: c.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                isUser
                                    ? SelectableText(
                                        m.content,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: c.ink,
                                        ),
                                      )
                                    : VbMarkdownText(m.content, fontSize: 12.5),
                                if (!isUser) ...[
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      if (m.citations.isNotEmpty)
                                        Text(
                                          strings.isChinese
                                              ? '${m.citations.length} 条引用'
                                              : '${m.citations.length} citations',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: c.inkMuted,
                                          ),
                                        )
                                      else
                                        const SizedBox.shrink(),
                                      InkWell(
                                        onTap: () =>
                                            state.chat.saveChatMessageAsNote(
                                              content: m.content,
                                              title:
                                                  '${tx('Chat')} · ${currentThread.title}',
                                            ),
                                        child: Text(
                                          strings.isChinese
                                              ? '存为笔记'
                                              : 'Save to Note',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: c.accent,
                                          ),
                                        ),
                                      ),
                                    ],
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
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  if (currentThread != null && messages.isNotEmpty)
                    IconButton(
                      tooltip: strings.isChinese
                          ? '重新生成上一条回复'
                          : 'Retry last response',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      onPressed: _sending
                          ? null
                          : () => state.chat.retryLastChatMessage(
                              currentThread.id,
                            ),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  Expanded(
                    child: TextField(
                      controller: _promptCtrl,
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.send,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: strings.chatAskHint,
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    tooltip: strings.chatSend,
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 17),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _send() async {
    if (_sending) return;
    final text = _promptCtrl.text.trim();
    if (text.isEmpty) return;
    _promptCtrl.clear();
    setState(() => _sending = true);
    try {
      final threads = widget.state.chat.activeChatThreads;
      var threadId = _selectedThreadId;
      if (threadId == null || !threads.any((t) => t.id == threadId)) {
        if (threads.isEmpty) {
          final created = await widget.state.chat.createChatThread(
            title: text.length > 28 ? '${text.substring(0, 28)}…' : text,
          );
          threadId = created.id;
        } else {
          threadId = threads.first.id;
        }
        if (mounted) {
          setState(() => _selectedThreadId = threadId);
        }
      }
      await widget.state.chat.sendChatMessage(threadId, text);
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }
}
