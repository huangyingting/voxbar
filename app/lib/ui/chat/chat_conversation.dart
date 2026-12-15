import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../workspace/cloud_ai.dart';

/// One Ask AI conversation: messages with sources, suggested follow-ups and
/// the input. The Ask page, a note's Ask sheet and the quick-ask drawer all
/// show this, so a conversation looks and works the same everywhere and
/// every one of them is kept on the Ask page.
class ChatConversation extends StatefulWidget {
  const ChatConversation({
    super.key,
    required this.state,
    required this.thread,
    this.createThread,
    this.compact = false,
    this.starters = const [],
    this.hint,
    this.onCitation,
  });

  final AppState state;

  /// The conversation, or null until the first question creates it with
  /// [createThread].
  final ChatThread? thread;
  final Future<ChatThread> Function()? createThread;

  /// Narrow places (sheet, drawer): no context options row.
  final bool compact;

  /// Questions offered before the first one.
  final List<String> starters;
  final String? hint;
  final ValueChanged<Citation>? onCitation;

  @override
  State<ChatConversation> createState() => _ChatConversationState();
}

class _ChatConversationState extends State<ChatConversation> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _showOptions = false;
  int _lastCount = 0;

  AppState get state => widget.state;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || state.isBusy) return;
    // Offer VoxBar Cloud sign-in when AI isn't set up.
    if (!await CloudAi.ensureAi(context, state) || !mounted) return;
    _input.clear();
    var thread = widget.thread;
    thread ??= await widget.createThread?.call();
    if (thread == null) return;
    await state.chat.sendChatMessage(thread.id, text);
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state.chat, state.busy, state.models]),
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final zh = strings.isChinese;
    final thread = widget.thread;
    final messages = thread == null
        ? const <ChatMessage>[]
        : (state.chat.messagesByThread[thread.id] ?? const <ChatMessage>[]);
    if (messages.length != _lastCount) {
      _lastCount = messages.length;
      if (messages.isNotEmpty) _scrollToEnd();
    }
    final followUps = thread == null
        ? const <String>[]
        : state.chat.followUpSuggestionsForThread(thread.id);
    return Column(
      children: [
        if (!widget.compact && thread != null) _optionsBar(context, thread),
        Expanded(
          child: messages.isEmpty
              ? _empty(context, zh)
              : ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.all(widget.compact ? 14 : 20),
                  itemCount: messages.length,
                  itemBuilder: (_, i) =>
                      _message(context, thread!, messages[i]),
                ),
        ),
        if (followUps.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
            color: c.surface,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final s in followUps)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: VbChip(
                        compact: true,
                        icon: Icons.auto_awesome,
                        label: tx(s),
                        onTap: state.isBusy ? null : () => _send(tx(s)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        Container(
          padding: EdgeInsets.all(widget.compact ? 12 : 14),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: VbInput(
                  controller: _input,
                  onSubmitted: (_) => _send(),
                  textInputAction: TextInputAction.send,
                  hint:
                      widget.hint ??
                      (zh
                          ? '问会议里的决定、承诺或任何细节…'
                          : 'Ask about decisions, commitments or any detail…'),
                ),
              ),
              const SizedBox(width: 8),
              if (state.chat.isStreamingChat)
                VbButton(
                  label: strings.stopGeneration,
                  icon: Icons.stop_circle_outlined,
                  variant: VbButtonVariant.danger,
                  onPressed: state.chat.stopChatGeneration,
                )
              else
                VbButton(
                  label: zh ? '发送' : 'Ask',
                  icon: Icons.arrow_upward_rounded,
                  variant: VbButtonVariant.primary,
                  onPressed: state.isBusy ? null : () => _send(),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _empty(BuildContext context, bool zh) {
    final c = context.vox;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Icon(Icons.auto_awesome_outlined, size: 28, color: c.olive),
        const SizedBox(height: 10),
        Text(
          zh ? '基于你的会议、笔记和文档提问，回答附带出处' : 'Ask anything about your meetings, notes and documents; answers cite their sources',
          style: TextStyle(fontSize: VbFont.reading, color: c.inkSecondary),
        ),
        if (widget.starters.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in widget.starters)
                VbChip(
                  label: s,
                  icon: Icons.subdirectory_arrow_right_rounded,
                  onTap: () => _send(s),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _message(BuildContext context, ChatThread thread, ChatMessage m) {
    final c = context.vox;
    final zh = state.settings.uiLocale.startsWith('zh');
    final strings = VoxStrings.of(state.settings.uiLocale);
    final isUser = m.role == 'user';
    final streaming =
        state.chat.isStreamingChat && m.id == state.chat.streamingChatMessageId;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: widget.compact ? 520 : 720),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isUser ? c.oliveSoft : c.surface,
          borderRadius: BorderRadius.circular(VbRadius.xl),
          border: Border.all(
            color: streaming
                ? c.olive
                : isUser
                ? c.oliveBorder
                : c.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isUser)
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'VoxBar AI',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: VbFont.small,
                      color: c.inkSecondary,
                    ),
                  ),
                  if (m.modelLabel.isNotEmpty)
                    Text(
                      '· ${tx(m.modelLabel)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (streaming)
                    VbStatusBadge(
                      label: strings.streamingReply,
                      tone: VbTone.accent,
                      showDot: true,
                    ),
                ],
              ),
            if (!isUser) const SizedBox(height: 6),
            m.content.isEmpty && streaming
                ? Text(zh ? '正在思考…' : 'Thinking…')
                : isUser
                ? SelectableText(m.content)
                : VbMarkdownText(m.content),
            if (m.citations.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final cit in m.citations)
                    VbChip(
                      compact: true,
                      icon: Icons.format_quote_rounded,
                      label: '[${cit.index}] ${cit.sourceTitle}',
                      onTap: widget.onCitation == null
                          ? null
                          : () => widget.onCitation!(cit),
                    ),
                ],
              ),
            ],
            for (final prop in m.proposals) _proposal(context, thread, m, prop),
            if (!isUser && !streaming) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 4,
                children: [
                  VbButton(
                    label: zh ? '复制' : 'Copy',
                    icon: Icons.content_copy_rounded,
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.xs,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: m.content));
                      VbToast.show(context, strings.gCopied);
                    },
                  ),
                  VbButton(
                    label: zh ? '存为文档' : 'Save as document',
                    icon: Icons.note_add_outlined,
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.xs,
                    onPressed: () => state.chat.saveChatMessageAsNote(
                      content: m.content,
                      title: txf('{0} — Answer', [thread.title]),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _proposal(
    BuildContext context,
    ChatThread thread,
    ChatMessage m,
    ChatActionProposal prop,
  ) {
    final c = context.vox;
    final pending = prop.status == ProposalStatus.pending;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BorderRadius.circular(VbRadius.md),
        border: Border.all(color: c.border),
      ),
      // The buttons go under the text, which keeps the width (a phone,
      // large text).
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.bolt_rounded, size: 16, color: c.olive),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      prop.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: VbFont.label,
                      ),
                    ),
                    if (prop.detail.isNotEmpty)
                      Text(
                        prop.detail,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              if (!pending)
                VbStatusBadge(
                  label: tx(prop.status.name),
                  tone: VbTone.neutral,
                  compact: true,
                ),
            ],
          ),
          if (pending)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                runSpacing: 4,
                children: [
                  VbButton(
                    label: tx('Approve'),
                    variant: VbButtonVariant.secondary,
                    size: VbButtonSize.xs,
                    onPressed: state.isBusy
                        ? null
                        : () => state.chat.approveChatProposal(
                            thread.id,
                            m.id,
                            prop.id,
                          ),
                  ),
                  VbButton(
                    label: tx('Dismiss'),
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.xs,
                    onPressed: state.isBusy
                        ? null
                        : () => state.chat.dismissChatProposal(
                            thread.id,
                            m.id,
                            prop.id,
                          ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// What the AI looks at, the model and skill, and how full the context is.
  Widget _optionsBar(BuildContext context, ChatThread thread) {
    final c = context.vox;
    final zh = state.settings.uiLocale.startsWith('zh');
    final strings = VoxStrings.of(state.settings.uiLocale);
    final readiness = state.models.modelReadiness;
    final attached =
        thread.attachedSessionIds.length +
        thread.attachedNoteIds.length +
        thread.attachedDocumentIds.length;
    final scopeLabel = thread.groundingMode == 'assistant'
        ? (zh ? '通用助手' : 'General assistant')
        : attached > 0
        ? (zh ? '$attached 个来源' : '$attached source(s)')
        : (zh ? '全部笔记' : 'All notes');

    void toggle(
      List<String> ids,
      String id,
      ChatThread Function(List<String>) apply,
    ) {
      final next = List<String>.from(ids);
      if (!next.remove(id)) next.add(id);
      state.chat.updateChatAttachments(apply(next));
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // Shortens (large text, a narrow phone) before the
                  // options button is pushed off screen.
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => CloudAi.setUpAi(context, state),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: readiness.llmReady
                                ? c.elevated
                                : c.followUpAmber.withAlpha(24),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: readiness.llmReady
                                  ? c.border
                                  : c.followUpAmber.withAlpha(120),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: readiness.llmReady
                                      ? c.decisionGreen
                                      : c.followUpAmber,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  readiness.llmReady
                                      ? readiness.llmModeLabel
                                      : strings.modelNeedsSetup,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: VbFont.small,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  VbButton(
                    label: scopeLabel,
                    icon: _showOptions
                        ? Icons.expand_less_rounded
                        : Icons.tune_rounded,
                    variant: VbButtonVariant.ghost,
                    size: VbButtonSize.xs,
                    onPressed: () =>
                        setState(() => _showOptions = !_showOptions),
                  ),
                ],
              ),
              if (_showOptions) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    VbSegmentedControl<String>(
                      compact: true,
                      value: thread.groundingMode == 'assistant'
                          ? 'assistant'
                          : 'workspace',
                      options: [
                        VbSegmentOption(
                          value: 'workspace',
                          label: zh ? '基于我的笔记' : 'My notes',
                        ),
                        VbSegmentOption(
                          value: 'assistant',
                          label: zh ? '通用助手' : 'General assistant',
                        ),
                      ],
                      onChanged: (v) =>
                          state.chat.setChatGroundingMode(thread.id, v),
                    ),
                    if (thread.groundingMode != 'assistant') ...[
                      for (final s in state.meetings.completedSessions.take(4))
                        VbChip(
                          compact: true,
                          icon: Icons.mic_none_rounded,
                          label: s.title,
                          selected: thread.attachedSessionIds.contains(s.id),
                          onTap: () => toggle(
                            thread.attachedSessionIds,
                            s.id,
                            (ids) => thread.copyWith(attachedSessionIds: ids),
                          ),
                        ),
                      for (final n in state.docs.activeNotes.take(3))
                        VbChip(
                          compact: true,
                          icon: Icons.description_outlined,
                          label: n.title,
                          selected: thread.attachedNoteIds.contains(n.id),
                          onTap: () => toggle(
                            thread.attachedNoteIds,
                            n.id,
                            (ids) => thread.copyWith(attachedNoteIds: ids),
                          ),
                        ),
                      for (final d in state.knowledge.documents.take(3))
                        VbChip(
                          compact: true,
                          icon: Icons.attach_file_rounded,
                          label: d.title,
                          selected: thread.attachedDocumentIds.contains(d.id),
                          onTap: () => toggle(
                            thread.attachedDocumentIds,
                            d.id,
                            (ids) => thread.copyWith(attachedDocumentIds: ids),
                          ),
                        ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  zh ? '不选具体来源时，AI 会在全部笔记里找相关内容。' : 'With nothing selected, AI looks through all your notes.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
