import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../components/vb_components.dart';
import '../widgets/model_setup_sheet.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  final _inputController = TextEditingController();
  Citation? _previewCitation;
  bool _showChatOptions = false;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _send(ChatThread thread) async {
    if (widget.state.isBusy) return;
    final text = _inputController.text.trim();
    if (text.isEmpty) return;

    // Prompt user to download on-device default or configure a cloud model when LLM is missing.
    if (!widget.state.models.modelReadiness.llmReady) {
      final proceed = await ModelSetupSheet.show(
        context,
        widget.state,
        focus: ModelSetupFocus.llm,
        allowContinueAnyway: true,
      );
      if (!mounted || !proceed) return;
    }

    _inputController.clear();
    await widget.state.chat.sendChatMessage(thread.id, text);
  }

  Future<void> _confirmEmptyChatTrash(BuildContext context) async {
    final isZh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    final confirmed = await VbConfirmModal.show(
      context,
      title: isZh ? '清空对话回收站？' : 'Empty Chat Trash?',
      message: isZh
          ? '这将永久删除回收站中的 ${widget.state.chat.trashedChatThreads.length} 个对话，无法恢复。'
          : 'This permanently deletes ${widget.state.chat.trashedChatThreads.length} trashed chat thread(s) and cannot be undone.',
      confirmLabel: isZh ? '永久清空' : 'Empty Trash',
      cancelLabel: isZh ? '取消' : 'Cancel',
      destructive: true,
      icon: Icons.delete_forever_outlined,
    );
    if (confirmed == true) {
      await widget.state.chat.emptyChatTrash();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final threads = state.chat.showChatTrash
        ? state.chat.trashedChatThreads
        : state.chat.activeChatThreads;
    final activeThread = threads.isEmpty
        ? null
        : threads.firstWhere(
            (t) => t.id == state.chat.selectedChatThreadId,
            orElse: () => threads.first,
          );
    final messages = activeThread == null
        ? const <ChatMessage>[]
        : (state.chat.messagesByThread[activeThread.id] ?? const []);

    return LayoutBuilder(
      builder: (context, constraints) {
        final strings = VoxStrings.of(state.settings.uiLocale);
        final wide = constraints.maxWidth >= 820;
        final threadList = _buildThreadList(context, threads, activeThread);
        final chatPane = activeThread == null
            ? Center(
                child: VbEmptyState(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: strings.startGroundedChat,
                  action: VbButton(
                    label: strings.newChat,
                    icon: Icons.add_rounded,
                    variant: VbButtonVariant.primary,
                    size: VbButtonSize.sm,
                    onPressed: () => state.chat.createChatThread(),
                  ),
                ),
              )
            : _buildChatPane(context, activeThread, messages);

        if (wide) {
          return Row(
            children: [
              SizedBox(
                width: 260,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: c.border)),
                  ),
                  child: Material(color: c.surface, child: threadList),
                ),
              ),
              Expanded(child: chatPane),
              if (_previewCitation != null)
                SizedBox(
                  width: 300,
                  child: _CitationInspector(
                    citation: _previewCitation!,
                    onClose: () => setState(() => _previewCitation = null),
                  ),
                ),
            ],
          );
        }

        return Column(
          children: [
            Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: c.surface,
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: threads.isEmpty
                        ? Text(
                            strings.isChinese ? '暂无对话' : 'No chats',
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        : VbSelect<String>(
                            value: activeThread?.id ?? threads.first.id,
                            compact: true,
                            fullWidth: true,
                            title: strings.isChinese ? '选择对话' : 'Select Chat',
                            options: threads
                                .map(
                                  (t) => VbSelectOption<String>(
                                    value: t.id,
                                    label: t.title,
                                  ),
                                )
                                .toList(),
                            onChanged: (id) => state.chat.selectChatThread(id),
                          ),
                  ),
                  const SizedBox(width: 8),
                  VbIconButton(
                    tooltip: strings.newChat,
                    icon: Icons.add_comment_outlined,
                    outlined: true,
                    onPressed: () => state.chat.createChatThread(),
                  ),
                ],
              ),
            ),
            Expanded(child: chatPane),
          ],
        );
      },
    );
  }

  Widget _buildThreadList(
    BuildContext context,
    List<ChatThread> threads,
    ChatThread? active,
  ) {
    final c = context.vox;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final isZh = strings.isChinese;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: VbButton(
                      label: strings.newChat,
                      icon: Icons.add_rounded,
                      variant: VbButtonVariant.primary,
                      size: VbButtonSize.sm,
                      fullWidth: true,
                      onPressed: () => widget.state.chat.createChatThread(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  VbIconButton(
                    tooltip: isZh ? '打开全局 AI 对话抽屉' : 'Open Global Chat Drawer',
                    icon: Icons.dock_rounded,
                    outlined: true,
                    onPressed: () =>
                        widget.state.shell.toggleGlobalChatDrawer(true),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              VbSegmentedControl<bool>(
                expand: true,
                compact: true,
                value: widget.state.chat.showChatTrash,
                options: [
                  VbSegmentOption(
                    value: false,
                    label: isZh ? '活跃' : 'Active',
                    badge: '${widget.state.chat.activeChatThreads.length}',
                  ),
                  VbSegmentOption(
                    value: true,
                    label: strings.trashLabel,
                    badge: '${widget.state.chat.trashedChatThreads.length}',
                  ),
                ],
                onChanged: widget.state.chat.toggleChatTrashView,
              ),
              if (widget.state.chat.showChatTrash &&
                  widget.state.chat.trashedChatThreads.isNotEmpty) ...[
                const SizedBox(height: 6),
                VbButton(
                  label: VoxStrings.of(widget.state.settings.uiLocale)
                      .emptyTrash,
                  icon: Icons.delete_forever_outlined,
                  variant: VbButtonVariant.danger,
                  size: VbButtonSize.sm,
                  fullWidth: true,
                  onPressed: widget.state.isBusy
                      ? null
                      : () => _confirmEmptyChatTrash(context),
                ),
              ],
            ],
          ),
        ),
        Divider(height: 1, color: c.border),
        Expanded(
          child: threads.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      widget.state.chat.showChatTrash
                          ? (VoxStrings.of(widget.state.settings.uiLocale)
                                    .isChinese
                                ? '回收站为空'
                                : 'Trash is empty.')
                          : (VoxStrings.of(widget.state.settings.uiLocale)
                                    .isChinese
                                ? '暂无对话，点击上方新建。'
                                : 'No chats yet. Start one above.'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: threads.length,
                  itemBuilder: (_, idx) {
                    final t = threads[idx];
                    final selected = active?.id == t.id;
                    return ListTile(
                      dense: true,
                      selected: selected,
                      selectedTileColor: c.accentSoft,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      title: Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: c.ink,
                        ),
                      ),
                      subtitle: Text(
                        t.attachedSessionIds.isNotEmpty
                            ? (isZh
                                  ? '已关联 ${t.attachedSessionIds.length} 场会话'
                                  : '${t.attachedSessionIds.length} session(s) attached')
                            : (isZh ? '全部本地知识库' : 'All local knowledge'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      trailing: widget.state.chat.showChatTrash
                          ? VbIconButton(
                              tooltip: isZh ? '恢复对话' : 'Restore chat',
                              icon: Icons.restore_from_trash_outlined,
                              size: 28,
                              iconSize: 16,
                              onPressed: widget.state.isBusy
                                  ? null
                                  : () => widget.state.chat.restoreChatThread(
                                      t.id,
                                    ),
                            )
                          : VbIconButton(
                              tooltip: isZh ? '移至回收站' : 'Move to trash',
                              icon: Icons.delete_outline,
                              size: 28,
                              iconSize: 16,
                              onPressed: widget.state.isBusy
                                  ? null
                                  : () =>
                                        widget.state.chat.trashChatThread(t.id),
                            ),
                      onTap: () => widget.state.chat.selectChatThread(t.id),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildChatPane(
    BuildContext context,
    ChatThread thread,
    List<ChatMessage> messages,
  ) {
    final c = context.vox;
    final strings = VoxStrings.of(widget.state.settings.uiLocale);
    final isZh = strings.isChinese;
    final readiness = widget.state.models.modelReadiness;
    final attachedCount =
        thread.attachedSessionIds.length +
        thread.attachedNoteIds.length +
        thread.attachedDocumentIds.length +
        (thread.includeAllKnowledge && thread.groundingMode != 'assistant'
            ? 1
            : 0);

    return Column(
      children: [
        // Minimalist single-row chat bar: Model Pill + Collapsible Context/Options drawer
        Container(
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
                      InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => ModelSetupSheet.show(
                          context,
                          widget.state,
                          focus: ModelSetupFocus.llm,
                        ),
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
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 200,
                                ),
                                child: Text(
                                  readiness.llmReady
                                      ? readiness.llmModeLabel
                                      : strings.modelNeedsSetup,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.expand_more_rounded,
                                size: 16,
                                color: c.inkSecondary,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (messages.isNotEmpty)
                        VbIconButton(
                          tooltip: strings.retryLast,
                          icon: Icons.refresh_rounded,
                          size: 30,
                          iconSize: 16,
                          onPressed: widget.state.isBusy
                              ? null
                              : () => widget.state.chat.retryLastChatMessage(
                                  thread.id,
                                ),
                        ),
                      const SizedBox(width: 4),
                      VbButton(
                        label: isZh
                            ? '上下文 ($attachedCount)'
                            : 'Context ($attachedCount)',
                        icon: _showChatOptions
                            ? Icons.expand_less_rounded
                            : Icons.tune_rounded,
                        variant: VbButtonVariant.ghost,
                        size: VbButtonSize.xs,
                        onPressed: () => setState(
                          () => _showChatOptions = !_showChatOptions,
                        ),
                      ),
                    ],
                  ),
                  if (_showChatOptions) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        VbSegmentedControl<String>(
                          compact: true,
                          value: thread.groundingMode,
                          options: [
                            VbSegmentOption(
                              value: 'workspace',
                              label: isZh ? '工作区' : 'Workspace',
                            ),
                            VbSegmentOption(
                              value: 'sources',
                              label: isZh ? '仅选定源' : 'Sources',
                            ),
                            VbSegmentOption(
                              value: 'assistant',
                              label: isZh ? '通用助手' : 'Assistant',
                            ),
                          ],
                          onChanged: (v) => widget.state.chat
                              .setChatGroundingMode(thread.id, v),
                        ),
                        if (thread.groundingMode != 'assistant') ...[
                          VbChip(
                            compact: true,
                            label: isZh ? '全部本地知识' : 'All Local Knowledge',
                            selected: thread.includeAllKnowledge,
                            onTap: () =>
                                widget.state.chat.updateChatAttachments(
                                  thread.copyWith(
                                    includeAllKnowledge:
                                        !thread.includeAllKnowledge,
                                  ),
                                ),
                          ),
                          ...widget.state.meetings.completedSessions
                              .take(4)
                              .map((s) {
                                final attached = thread.attachedSessionIds
                                    .contains(s.id);
                                return VbChip(
                                  compact: true,
                                  label: s.title,
                                  selected: attached,
                                  onTap: () {
                                    final next = List<String>.from(
                                      thread.attachedSessionIds,
                                    );
                                    if (!attached) {
                                      next.add(s.id);
                                    } else {
                                      next.remove(s.id);
                                    }
                                    widget.state.chat.updateChatAttachments(
                                      thread.copyWith(attachedSessionIds: next),
                                    );
                                  },
                                );
                              }),
                          ...widget.state.docs.notes.take(3).map((n) {
                            final attached = thread.attachedNoteIds.contains(
                              n.id,
                            );
                            return VbChip(
                              compact: true,
                              icon: Icons.note_outlined,
                              label: n.title,
                              selected: attached,
                              onTap: () {
                                final next = List<String>.from(
                                  thread.attachedNoteIds,
                                );
                                if (!attached) {
                                  next.add(n.id);
                                } else {
                                  next.remove(n.id);
                                }
                                widget.state.chat.updateChatAttachments(
                                  thread.copyWith(attachedNoteIds: next),
                                );
                              },
                            );
                          }),
                          ...widget.state.knowledge.documents.take(3).map((d) {
                            final attached = thread.attachedDocumentIds
                                .contains(d.id);
                            return VbChip(
                              compact: true,
                              icon: Icons.description_outlined,
                              label: d.title,
                              selected: attached,
                              onTap: () {
                                final next = List<String>.from(
                                  thread.attachedDocumentIds,
                                );
                                if (!attached) {
                                  next.add(d.id);
                                } else {
                                  next.remove(d.id);
                                }
                                widget.state.chat.updateChatAttachments(
                                  thread.copyWith(attachedDocumentIds: next),
                                );
                              },
                            );
                          }),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              isZh ? '模型:' : 'Model:',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(width: 6),
                            VbSelect<String>(
                              compact: true,
                              title: isZh ? '选择模型' : 'Select Model',
                              value:
                                  widget.state.providers.any(
                                    (p) =>
                                        p.id == thread.modelOverrideProviderId,
                                  )
                                  ? thread.modelOverrideProviderId!
                                  : '__default__',
                              options: [
                                VbSelectOption<String>(
                                  value: '__default__',
                                  label: isZh ? '工作区默认' : 'Workspace Default',
                                ),
                                ...widget.state.providers.map(
                                  (p) => VbSelectOption<String>(
                                    value: p.id,
                                    label: p.name,
                                  ),
                                ),
                              ],
                              onChanged: (v) {
                                final isDefault = v == '__default__';
                                widget.state.chat.setChatThreadOverrides(
                                  thread.id,
                                  modelOverrideId: isDefault ? null : v,
                                  clearModelOverride: isDefault,
                                );
                              },
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              isZh ? '技能:' : 'Skill:',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(width: 6),
                            VbSelect<String>(
                              compact: true,
                              title: isZh ? '选择技能' : 'Select Skill',
                              value:
                                  widget.state.automation.skills.any(
                                    (sk) => sk.id == thread.skillId,
                                  )
                                  ? thread.skillId!
                                  : '__none__',
                              options: [
                                VbSelectOption<String>(
                                  value: '__none__',
                                  label: isZh ? '无' : 'None',
                                ),
                                ...widget.state.automation.skills.map(
                                  (sk) => VbSelectOption<String>(
                                    value: sk.id,
                                    label: sk.name,
                                  ),
                                ),
                              ],
                              onChanged: (v) {
                                final isNone = v == '__none__';
                                widget.state.chat.setChatThreadOverrides(
                                  thread.id,
                                  activeSkillId: isNone ? null : v,
                                  clearActiveSkill: isNone,
                                );
                              },
                            ),
                          ],
                        ),
                        Builder(
                          builder: (_) {
                            final budget = widget.state.chat
                                .estimateThreadTokenBudget(thread.id);
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${isZh ? "上下文" : "Context"}: ${budget.usedTokens}/${budget.maxTokens} tok',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(width: 6),
                                SizedBox(
                                  width: 72,
                                  child: LinearProgressIndicator(
                                    value: budget.ratio,
                                    minHeight: 5,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ],
                            );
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

        // Messages
        Expanded(
          child: messages.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.auto_awesome_outlined,
                          size: 32,
                          color: c.accent,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          isZh ? '跨转写、笔记与文档随时提问' : 'Ask anything across your transcripts, notes & documents',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          isZh ? '每条回答均附带精确本地引用 [#1]，支持流式逐字生成与一键中断。' : 'Every answer cites exact local sources with clickable [#1] references and live streaming.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(20),
                  itemCount: messages.length,
                  itemBuilder: (_, idx) {
                    final m = messages[idx];
                    final isUser = m.role == 'user';
                    final isStreamingThis =
                        widget.state.chat.isStreamingChat &&
                        m.id == widget.state.chat.streamingChatMessageId;
                    return Align(
                      alignment: isUser
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 720),
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isUser ? c.accentSoft : c.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isStreamingThis
                                ? c.accent
                                : isUser
                                ? c.accent.withAlpha(110)
                                : c.border,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  isUser
                                      ? widget.state.settings.userName
                                      : 'VoxBar AI',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                    color: isUser ? c.accent : c.inkSecondary,
                                  ),
                                ),
                                if (!isUser && m.modelLabel.isNotEmpty)
                                  Text(
                                    '· ${m.modelLabel}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                if (isStreamingThis)
                                  VbStatusBadge(
                                    label: strings.streamingReply,
                                    tone: VbTone.accent,
                                    showDot: true,
                                  ),
                                if (!isUser && !isStreamingThis)
                                  InkWell(
                                    onTap: () =>
                                        widget.state.chat.saveChatMessageAsNote(
                                          content: m.content,
                                          title: txf('{0} — Answer', [
                                            thread.title,
                                          ]),
                                        ),
                                    child: Text(
                                      isZh ? '存为笔记' : 'Save as Note',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.accent,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            m.content.isEmpty && isStreamingThis
                                ? Text(
                                    isZh ? '正在思考并生成…' : 'Thinking & streaming…',
                                  )
                                : m.role == 'user'
                                ? SelectableText(m.content)
                                : VbMarkdownText(m.content),
                            if (m.citations.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: m.citations.map((cit) {
                                  return VbChip(
                                    compact: true,
                                    icon: Icons.format_quote_rounded,
                                    label: '[${cit.index}] ${cit.sourceTitle}',
                                    onTap: () =>
                                        setState(() => _previewCitation = cit),
                                  );
                                }).toList(),
                              ),
                            ],
                            if (m.proposals.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              ...m.proposals.map((prop) {
                                final isPending =
                                    prop.status == ProposalStatus.pending;
                                return Container(
                                  margin: const EdgeInsets.only(top: 6),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: c.elevated,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: c.border),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.bolt_rounded,
                                        size: 16,
                                        color: c.accent,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              prop.title,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 12.5,
                                              ),
                                            ),
                                            if (prop.detail.isNotEmpty)
                                              Text(
                                                prop.detail,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall,
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (isPending) ...[
                                        VbButton(
                                          label: tx('Approve'),
                                          variant: VbButtonVariant.secondary,
                                          size: VbButtonSize.xs,
                                          onPressed: widget.state.isBusy
                                              ? null
                                              : () => widget.state.chat
                                                    .approveChatProposal(
                                                      thread.id,
                                                      m.id,
                                                      prop.id,
                                                    ),
                                        ),
                                        const SizedBox(width: 4),
                                        VbButton(
                                          label: tx('Dismiss'),
                                          variant: VbButtonVariant.ghost,
                                          size: VbButtonSize.xs,
                                          onPressed: widget.state.isBusy
                                              ? null
                                              : () => widget.state.chat
                                                    .dismissChatProposal(
                                                      thread.id,
                                                      m.id,
                                                      prop.id,
                                                    ),
                                        ),
                                      ] else
                                        VbStatusBadge(
                                          label: prop.status.name,
                                          tone: VbTone.neutral,
                                          compact: true,
                                        ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),

        // Follow-up suggestions bar
        Builder(
          builder: (_) {
            final suggestions = widget.state.chat.followUpSuggestionsForThread(
              thread.id,
            );
            if (suggestions.isEmpty) return const SizedBox.shrink();
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
              color: c.surface,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: suggestions
                      .map(
                        (s) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: VbChip(
                            compact: true,
                            icon: Icons.auto_awesome,
                            label: tx(s),
                            onTap: widget.state.isBusy
                                ? null
                                : () => widget.state.chat.sendChatMessage(
                                    thread.id,
                                    tx(s),
                                  ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            );
          },
        ),

        // Input box
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(top: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: VbInput(
                  controller: _inputController,
                  onSubmitted: (_) => _send(thread),
                  hint: isZh ? '询问会议决策、行动承诺或本地模型要点…' : 'Ask about decisions, speaker commitments, or local models...',
                ),
              ),
              const SizedBox(width: 10),
              if (widget.state.chat.isStreamingChat)
                VbButton(
                  label: strings.stopGeneration,
                  icon: Icons.stop_circle_outlined,
                  variant: VbButtonVariant.danger,
                  size: VbButtonSize.md,
                  onPressed: widget.state.chat.stopChatGeneration,
                )
              else
                VbButton(
                  label: isZh ? '发送' : 'Ask',
                  icon: Icons.send_rounded,
                  variant: VbButtonVariant.primary,
                  size: VbButtonSize.md,
                  onPressed: widget.state.isBusy ? null : () => _send(thread),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CitationInspector extends StatelessWidget {
  const _CitationInspector({required this.citation, required this.onClose});

  final Citation citation;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(left: BorderSide(color: c.border)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                txf('Source [#{0}]', [citation.index]),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              VbIconButton(
                tooltip: tx('Close'),
                icon: Icons.close_rounded,
                size: 28,
                iconSize: 16,
                onPressed: onClose,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            citation.sourceTitle,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '${tx('Type:')} ${tx(_citationType(citation.sourceType))}${citation.speaker.isNotEmpty ? ' · ${tx('Speaker:')} ${citation.speaker}' : ''}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Expanded(
            child: SingleChildScrollView(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border),
                ),
                child: SelectableText(citation.excerpt),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Citation source kinds (`session`, `knowledge_card`, …) as display labels.
String _citationType(String type) => switch (type) {
  'session' => 'Session',
  'knowledge_card' => 'Memory card',
  'document' => 'Document',
  'note' => 'Note',
  'contact' => 'Person',
  'organization' => 'Company',
  _ => type,
};
