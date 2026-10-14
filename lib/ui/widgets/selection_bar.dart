import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/recycle_bin_providers.dart';
import '../../state/selection_providers.dart';
import 'recycle_bin_actions.dart';

/// Contextual top bar shown while songs are selected. Stub: 64 dp tall, with
/// only the overflow menu holding the recycle bin actions. The selection
/// package replaces the body (count, select all, bulk actions).
class SelectionTopBar extends ConsumerWidget implements PreferredSizeWidget {
  const SelectionTopBar({super.key});

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowChatDelete = ref.watch(allowChatDeleteProvider);
    return SizedBox(
      height: 64,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          PopupMenuButton<String>(
            tooltip: 'More',
            icon: const Icon(Icons.more_vert),
            onSelected: (action) {
              final tracks = ref.read(selectionProvider).selectedTracks;
              if (tracks.isEmpty) return;
              if (action == 'recycle') {
                moveToRecycleBin(context, ref, tracks);
              } else {
                deleteFromChatWithUi(context, ref, tracks);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem<String>(
                value: 'recycle',
                child: Text('Move to recycle bin'),
              ),
              if (allowChatDelete)
                const PopupMenuItem<String>(
                  value: 'chat',
                  child: Text('Delete from Telegram chat'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
