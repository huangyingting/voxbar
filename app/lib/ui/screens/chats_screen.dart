import 'package:material_ui/material_ui.dart';

import '../../l10n/ui_text.dart';
import '../../l10n/vox_strings.dart';
import '../../models/domain_models.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../chat/chat_conversation.dart';
import '../components/vb_components.dart';

/// Ask AI: every conversation (including those started from a note or the
/// quick-ask drawer) and the open one. Deleted conversations go to the
/// notes trash.
class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  Citation? _previewCitation;

  AppState get state => widget.state;

  Future<ChatThread> _newThread() => state.chat.createChatThread();

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final threads = state.chat.activeChatThreads;
    final active = threads
        .where((t) => t.id == state.chat.selectedChatThreadId)
        .firstOrNull;
    final thread = active ?? threads.firstOrNull;
    final conversation = ChatConversation(
      key: ValueKey(thread?.id),
      state: state,
      thread: thread,
      createThread: _newThread,
      starters: [
        tx('What did we decide last week?'),
        tx('What is still open or at risk?'),
        tx('Draft a status update from my recent meetings'),
      ],
      onCitation: (cit) => setState(() => _previewCitation = cit),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 820) {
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
                    child: _threadList(context, threads, thread),
                  ),
                ),
              ),
              Expanded(child: conversation),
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
                            strings.isChinese ? '新对话' : 'New conversation',
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        : VbSelect<String>(
                            value: thread?.id ?? threads.first.id,
                            compact: true,
                            fullWidth: true,
                            title: strings.isChinese ? '选择对话' : 'Select chat',
                            options: [
                              for (final t in threads)
                                VbSelectOption<String>(
                                  value: t.id,
                                  label: t.title,
                                ),
                            ],
                            onChanged: state.chat.selectChatThread,
                          ),
                  ),
                  const SizedBox(width: 8),
                  VbIconButton(
                    tooltip: strings.newChat,
                    icon: Icons.add_comment_outlined,
                    outlined: true,
                    onPressed: _newThread,
                  ),
                ],
              ),
            ),
            Expanded(child: conversation),
          ],
        );
      },
    );
  }

  Widget _threadList(
    BuildContext context,
    List<ChatThread> threads,
    ChatThread? active,
  ) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final zh = strings.isChinese;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: VbButton(
            label: strings.newChat,
            icon: Icons.add_rounded,
            variant: VbButtonVariant.primary,
            size: VbButtonSize.sm,
            fullWidth: true,
            onPressed: _newThread,
          ),
        ),
        Divider(height: 1, color: c.border),
        Expanded(
          child: threads.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      zh ? '还没有对话' : 'No conversations yet',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: threads.length,
                  itemBuilder: (_, i) {
                    final t = threads[i];
                    final selected = active?.id == t.id;
                    final scope = t.attachedSessionIds.length == 1
                        ? (zh ? '一场会议' : 'One meeting')
                        : t.attachedSessionIds.isNotEmpty
                        ? (zh
                              ? '${t.attachedSessionIds.length} 场会议'
                              : '${t.attachedSessionIds.length} meetings')
                        : (zh ? '全部笔记' : 'All notes');
                    return ListTile(
                      dense: true,
                      selected: selected,
                      selectedTileColor: c.oliveSoft,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(VbRadius.md),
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
                        scope,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      trailing: VbIconButton(
                        tooltip: zh ? '移至回收站' : 'Move to trash',
                        icon: Icons.delete_outline,
                        size: 28,
                        iconSize: 16,
                        onPressed: () => state.chat.trashChatThread(t.id),
                      ),
                      onTap: () => state.chat.selectChatThread(t.id),
                    );
                  },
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
                  borderRadius: BorderRadius.circular(VbRadius.md),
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
