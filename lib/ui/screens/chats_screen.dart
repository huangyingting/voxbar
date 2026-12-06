import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  final _inputController = TextEditingController();
  Citation? _previewCitation;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _send(ChatThread thread) async {
    if (widget.state.isBusy) return;
    final text = _inputController.text.trim();
    if (text.isEmpty) return;
    _inputController.clear();
    await widget.state.sendChatMessage(thread.id, text);
  }

  Future<void> _confirmEmptyChatTrash(BuildContext context) async {
    final isZh = VoxStrings.of(widget.state.settings.uiLocale).isChinese;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isZh ? '清空对话回收站？' : 'Empty Chat Trash?'),
        content: Text(
          isZh
              ? '这将永久删除回收站中的 ${widget.state.trashedChatThreads.length} 个对话，无法恢复。'
              : 'This permanently deletes ${widget.state.trashedChatThreads.length} trashed chat thread(s) and cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isZh ? '永久清空' : 'Empty Trash'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.state.emptyChatTrash();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final state = widget.state;
    final threads = state.showChatTrash
        ? state.trashedChatThreads
        : state.activeChatThreads;
    final activeThread = threads.isEmpty
        ? null
        : threads.firstWhere(
            (t) => t.id == state.selectedChatThreadId,
            orElse: () => threads.first,
          );
    final messages = activeThread == null
        ? const <ChatMessage>[]
        : (state.messagesByThread[activeThread.id] ?? const []);

    return LayoutBuilder(
      builder: (context, constraints) {
        final strings = VoxStrings.of(state.settings.uiLocale);
        final wide = constraints.maxWidth >= 820;
        final threadList = _buildThreadList(context, threads, activeThread);
        final chatPane = activeThread == null
            ? Center(
                child: FilledButton.icon(
                  onPressed: () => state.createChatThread(),
                  icon: const Icon(Icons.add),
                  label: Text(strings.startGroundedChat),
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
                  child: Material(
                    color: c.surface,
                    child: threadList,
                  ),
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
                    child: DropdownButton<String>(
                      isExpanded: true,
                      underline: const SizedBox.shrink(),
                      value: activeThread?.id,
                      items: threads
                          .map((t) => DropdownMenuItem(
                                value: t.id,
                                child: Text(t.title,
                                    overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: (id) {
                        if (id != null) state.selectChatThread(id);
                      },
                    ),
                  ),
                  IconButton(
                    onPressed: () => state.createChatThread(),
                    icon: const Icon(Icons.add_comment_outlined),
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => widget.state.createChatThread(),
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('New Chat'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Open Global Chat Drawer',
                    onPressed: () => widget.state.toggleGlobalChatDrawer(true),
                    icon: const Icon(Icons.dock_rounded, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<bool>(
                      segments: [
                        ButtonSegment(
                          value: false,
                          label: Text(
                            'Active (${widget.state.activeChatThreads.length})',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        ButtonSegment(
                          value: true,
                          label: Text(
                            'Trash (${widget.state.trashedChatThreads.length})',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                      selected: {widget.state.showChatTrash},
                      onSelectionChanged: (s) =>
                          widget.state.toggleChatTrashView(s.first),
                    ),
                  ),
                ],
              ),
              if (widget.state.showChatTrash &&
                  widget.state.trashedChatThreads.isNotEmpty) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: widget.state.isBusy
                        ? null
                        : () => _confirmEmptyChatTrash(context),
                    icon: const Icon(Icons.delete_forever_outlined, size: 16),
                    label: Text(
                      VoxStrings.of(widget.state.settings.uiLocale).emptyTrash,
                    ),
                  ),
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
                      widget.state.showChatTrash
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
                    borderRadius: BorderRadius.circular(10)),
                title: Text(
                  t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: c.ink,
                  ),
                ),
                subtitle: Text(
                  t.attachedSessionIds.isNotEmpty
                      ? '${t.attachedSessionIds.length} session(s) attached'
                      : 'All local knowledge',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                trailing: widget.state.showChatTrash
                    ? IconButton(
                        tooltip: 'Restore chat',
                        icon: const Icon(Icons.restore_from_trash_outlined,
                            size: 17),
                        onPressed: widget.state.isBusy
                            ? null
                            : () => widget.state.restoreChatThread(t.id),
                      )
                    : IconButton(
                        tooltip: 'Move to trash',
                        icon: const Icon(Icons.delete_outline, size: 17),
                        onPressed: widget.state.isBusy
                            ? null
                            : () => widget.state.trashChatThread(t.id),
                      ),
                onTap: () => widget.state.selectChatThread(t.id),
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
    return Column(
      children: [
        // Source attachment + per-chat model/skill overrides bar
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'workspace',
                        label: Text('Workspace',
                            style: TextStyle(fontSize: 11.5)),
                      ),
                      ButtonSegment(
                        value: 'sources',
                        label:
                            Text('Sources', style: TextStyle(fontSize: 11.5)),
                      ),
                      ButtonSegment(
                        value: 'assistant',
                        label: Text('Assistant',
                            style: TextStyle(fontSize: 11.5)),
                      ),
                    ],
                    selected: {thread.groundingMode},
                    onSelectionChanged: (s) => widget.state
                        .setChatGroundingMode(thread.id, s.first),
                  ),
                  if (thread.groundingMode != 'assistant') ...[
                    FilterChip(
                      label: const Text('All Local Knowledge'),
                      selected: thread.includeAllKnowledge,
                      onSelected: (v) => widget.state.updateChatAttachments(
                        thread.copyWith(includeAllKnowledge: v),
                      ),
                    ),
                    ...widget.state.completedSessions.take(4).map((s) {
                      final attached = thread.attachedSessionIds.contains(s.id);
                      return FilterChip(
                        label: Text(s.title, overflow: TextOverflow.ellipsis),
                        selected: attached,
                        onSelected: (v) {
                          final next =
                              List<String>.from(thread.attachedSessionIds);
                          if (v) {
                            next.add(s.id);
                          } else {
                            next.remove(s.id);
                          }
                          widget.state.updateChatAttachments(
                            thread.copyWith(attachedSessionIds: next),
                          );
                        },
                      );
                    }),
                    ...widget.state.notes.take(3).map((n) {
                      final attached = thread.attachedNoteIds.contains(n.id);
                      return FilterChip(
                        avatar: const Icon(Icons.note_outlined, size: 14),
                        label: Text(n.title, overflow: TextOverflow.ellipsis),
                        selected: attached,
                        onSelected: (v) {
                          final next =
                              List<String>.from(thread.attachedNoteIds);
                          if (v) {
                            next.add(n.id);
                          } else {
                            next.remove(n.id);
                          }
                          widget.state.updateChatAttachments(
                            thread.copyWith(attachedNoteIds: next),
                          );
                        },
                      );
                    }),
                    ...widget.state.documents.take(3).map((d) {
                      final attached = thread.attachedDocumentIds.contains(d.id);
                      return FilterChip(
                        avatar:
                            const Icon(Icons.description_outlined, size: 14),
                        label: Text(d.title, overflow: TextOverflow.ellipsis),
                        selected: attached,
                        onSelected: (v) {
                          final next =
                              List<String>.from(thread.attachedDocumentIds);
                          if (v) {
                            next.add(d.id);
                          } else {
                            next.remove(d.id);
                          }
                          widget.state.updateChatAttachments(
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
                      Text('Model:',
                          style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(width: 6),
                      DropdownButton<String?>(
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        value: widget.state.providers
                                .any((p) => p.id == thread.modelOverrideId)
                            ? thread.modelOverrideId
                            : null,
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Workspace Default',
                                style: TextStyle(fontSize: 12.5)),
                          ),
                          ...widget.state.providers.map(
                            (p) => DropdownMenuItem<String?>(
                              value: p.id,
                              child: Text(p.name,
                                  style: const TextStyle(fontSize: 12.5)),
                            ),
                          ),
                        ],
                        onChanged: (v) => widget.state.setChatThreadOverrides(
                          thread.id,
                          modelOverrideId: v,
                          clearModelOverride: v == null,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Skill:',
                          style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(width: 6),
                      DropdownButton<String?>(
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        value: widget.state.skills
                                .any((sk) => sk.id == thread.activeSkillId)
                            ? thread.activeSkillId
                            : null,
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('None',
                                style: TextStyle(fontSize: 12.5)),
                          ),
                          ...widget.state.skills.map(
                            (sk) => DropdownMenuItem<String?>(
                              value: sk.id,
                              child: Text(sk.name,
                                  style: const TextStyle(fontSize: 12.5)),
                            ),
                          ),
                        ],
                        onChanged: (v) => widget.state.setChatThreadOverrides(
                          thread.id,
                          activeSkillId: v,
                          clearActiveSkill: v == null,
                        ),
                      ),
                    ],
                  ),
                  Builder(
                    builder: (_) {
                      final budget =
                          widget.state.estimateThreadTokenBudget(thread.id);
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Context: ${budget.usedTokens}/${budget.maxTokens} tok',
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
                          const SizedBox(width: 8),
                          TextButton.icon(
                            onPressed: widget.state.isBusy || messages.isEmpty
                                ? null
                                : () => widget.state
                                    .retryLastChatMessage(thread.id),
                            icon: const Icon(Icons.refresh_rounded, size: 15),
                            label: const Text('Retry Last'),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ],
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
                        Icon(Icons.auto_awesome_outlined,
                            size: 32, color: c.accent),
                        const SizedBox(height: 10),
                        Text(
                          'Ask anything across your transcripts, notes & documents',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Every answer cites exact local sources with clickable [#1] references.',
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
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isUser
                                ? c.accent.withAlpha(110)
                                : c.border,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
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
                                if (!isUser && m.modelLabel.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    '· ${m.modelLabel}',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                                if (!isUser) ...[
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: () =>
                                        widget.state.saveChatMessageAsNote(
                                      content: m.content,
                                      title: '${thread.title} — Answer',
                                    ),
                                    child: Text(
                                      'Save as Note',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.accent,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 6),
                            SelectableText(m.content),
                            if (m.citations.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: m.citations.map((cit) {
                                  return ActionChip(
                                    avatar: CircleAvatar(
                                      radius: 9,
                                      backgroundColor: c.accent,
                                      foregroundColor: Colors.white,
                                      child: Text(
                                        '${cit.index}',
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                    ),
                                    label: Text(
                                      cit.sourceTitle,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    onPressed: () =>
                                        setState(() => _previewCitation = cit),
                                  );
                                }).toList(),
                              ),
                            ],
                            if (m.actionProposals.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              ...m.actionProposals.map((prop) {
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
                                      Icon(Icons.bolt_rounded,
                                          size: 16, color: c.accent),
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
                                        FilledButton.tonal(
                                          onPressed: widget.state.isBusy
                                              ? null
                                              : () => widget.state
                                                  .approveChatProposal(
                                                    thread.id,
                                                    m.id,
                                                    prop.id,
                                                  ),
                                          child: const Text('Approve'),
                                        ),
                                        const SizedBox(width: 4),
                                        TextButton(
                                          onPressed: widget.state.isBusy
                                              ? null
                                              : () => widget.state
                                                  .dismissChatProposal(
                                                    thread.id,
                                                    m.id,
                                                    prop.id,
                                                  ),
                                          child: const Text('Dismiss'),
                                        ),
                                      ] else
                                        Chip(
                                          label: Text(
                                            prop.status.name,
                                            style:
                                                const TextStyle(fontSize: 11),
                                          ),
                                          visualDensity: VisualDensity.compact,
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
            final suggestions =
                widget.state.followUpSuggestionsForThread(thread.id);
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
                          child: ActionChip(
                            avatar: Icon(Icons.auto_awesome,
                                size: 13, color: c.accent),
                            label: Text(s, style: const TextStyle(fontSize: 12)),
                            onPressed: widget.state.isBusy
                                ? null
                                : () => widget.state
                                    .sendChatMessage(thread.id, s),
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
                child: TextField(
                  controller: _inputController,
                  onSubmitted: (_) => _send(thread),
                  decoration: const InputDecoration(
                    hintText:
                        'Ask about decisions, speaker commitments, or local models...',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: widget.state.isBusy ? null : () => _send(thread),
                icon: const Icon(Icons.send_rounded, size: 16),
                label: const Text('Ask'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CitationInspector extends StatelessWidget {
  const _CitationInspector({
    required this.citation,
    required this.onClose,
  });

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
              Text('Source [#${citation.index}]',
                  style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              IconButton(onPressed: onClose, icon: const Icon(Icons.close)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            citation.sourceTitle,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            'Type: ${citation.sourceType}${citation.speaker.isNotEmpty ? ' · Speaker: ${citation.speaker}' : ''}',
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
