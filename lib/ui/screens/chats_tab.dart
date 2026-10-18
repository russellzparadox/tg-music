import 'package:flutter/material.dart';

import '../../core/text.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/async_body.dart';
import '../widgets/message_view.dart';
import 'chat_picker_screen.dart';

/// Source chats with their track counts and sync controls.
class ChatsTab extends ConsumerWidget {
  const ChatsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.watch(sourceChatsProvider);
    final syncing = ref.watch(activeSyncProvider) != null;
    final hasSources = (sources.value ?? const []).isNotEmpty;

    Future<void> run(Future<void> Function() action) async {
      try {
        await action();
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(friendlyError(e))));
        }
      }
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: syncing || !hasSources
                    ? null
                    : () => run(() => ref.read(syncServiceProvider).syncAll()),
                icon: const Icon(Icons.sync),
                label: const Text('Sync all'),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ChatPickerScreen(),
                  ),
                ),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit sources'),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncBody(
            value: sources,
            onRetry: () => ref.invalidate(sourceChatsProvider),
            builder: (list) {
              if (list.isEmpty) {
                return MessageView(
                  icon: Icons.forum_outlined,
                  title: 'No source chats',
                  message: 'Choose the chats that contain your music.',
                  action: FilledButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ChatPickerScreen(),
                      ),
                    ),
                    child: const Text('Choose chats'),
                  ),
                );
              }
              return ListView.builder(
                padding: EdgeInsets.only(bottom: context.appleBottomInset),
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final s = list[i];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    leading: CircleAvatar(child: Text(initialOf(s.title))),
                    title: Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${songCountLabel(s.trackCount)} · synced ${timeAgo(s.lastSynced)}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Re-sync',
                      icon: const Icon(Icons.refresh),
                      onPressed: syncing
                          ? null
                          : () => run(
                              () => ref
                                  .read(syncServiceProvider)
                                  .syncChat(s.chatId),
                            ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
