import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../l10n/vox_strings.dart';
import '../../state/app_state.dart';
import '../../theme/voxbar_theme.dart';
import '../chat/chat_conversation.dart';
import '../components/vb_components.dart';

/// Quick Ask AI from anywhere (Ctrl+J): the Ask page's conversations in a
/// floating panel.
class GlobalChatDrawerOverlay extends StatelessWidget {
  const GlobalChatDrawerOverlay({
    super.key,
    required this.state,
    this.onOpenFullChats,
  });

  final AppState state;
  final VoidCallback? onOpenFullChats;

  @override
  Widget build(BuildContext context) {
    final c = context.vox;
    final strings = VoxStrings.of(state.settings.uiLocale);
    final width = math.min(
      400.0,
      math.max(240.0, MediaQuery.sizeOf(context).width - 24),
    );
    return ListenableBuilder(
      listenable: state.chat,
      builder: (context, _) {
        final threads = state.chat.activeChatThreads;
        final thread =
            threads
                .where((t) => t.id == state.chat.selectedChatThreadId)
                .firstOrNull ??
            threads.firstOrNull;
        return Material(
          elevation: 12,
          borderRadius: BorderRadius.circular(16),
          color: c.surface,
          child: Container(
            width: width,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: c.border),
            ),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: c.border)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 18,
                        color: c.olive,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: threads.isEmpty
                            ? Text(
                                strings.assistantDrawer,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14.5,
                                ),
                              )
                            : VbSelect<String>(
                                value: thread!.id,
                                compact: true,
                                fullWidth: true,
                                title: strings.isChinese
                                    ? '切换对话'
                                    : 'Switch conversation',
                                options: [
                                  for (final t in threads)
                                    VbSelectOption(value: t.id, label: t.title),
                                ],
                                onChanged: state.chat.selectChatThread,
                              ),
                      ),
                      VbIconButton(
                        icon: Icons.add_comment_outlined,
                        tooltip: strings.newChat,
                        size: 30,
                        iconSize: 16,
                        onPressed: () => state.chat.createChatThread(),
                      ),
                      VbIconButton(
                        icon: Icons.open_in_full_rounded,
                        tooltip: strings.isChinese ? '打开问答页' : 'Open Ask AI',
                        size: 30,
                        iconSize: 16,
                        onPressed: () {
                          state.shell.toggleGlobalChatDrawer(false);
                          if (onOpenFullChats != null) {
                            onOpenFullChats!();
                          } else {
                            state.shell.goTo(AppDestination.ask);
                          }
                        },
                      ),
                      VbIconButton(
                        icon: Icons.close_rounded,
                        tooltip: strings.close,
                        size: 30,
                        iconSize: 16,
                        onPressed: () =>
                            state.shell.toggleGlobalChatDrawer(false),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ChatConversation(
                    key: ValueKey(thread?.id),
                    state: state,
                    thread: thread,
                    createThread: () => state.chat.createChatThread(),
                    compact: true,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
