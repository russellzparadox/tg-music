import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../util/format.dart';
import '../widgets/message_view.dart';
import 'track_tile.dart';

Future<void> showQueueSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => const QueueSheet(),
  );
}

/// Reorderable "Up next" list. Tap to jump, close button to remove.
class QueueSheet extends ConsumerWidget {
  const QueueSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerStateProvider);
    final player = ref.read(playerServiceProvider);
    final theme = Theme.of(context);
    final height = MediaQuery.sizeOf(context).height * 0.75;
    // Keys survive reordering: an id may repeat, so number its occurrences.
    final seen = <String, int>{};
    final keys = [
      for (final t in state.queue)
        ValueKey(
          '${t.id}#${seen.update(t.id, (n) => n + 1, ifAbsent: () => 0)}',
        ),
    ];

    return SizedBox(
      height: height,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                Text('Up next', style: theme.textTheme.headlineSmall),
                const Spacer(),
                Text(
                  songCountLabel(state.queue.length),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: tabularFigures,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: state.queue.isEmpty
                ? const MessageView(
                    icon: Icons.queue_music,
                    title: 'The queue is empty',
                  )
                : ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: state.queue.length,
                    onReorderItem: (oldIndex, newIndex) =>
                        player.moveInQueue(oldIndex, newIndex),
                    itemBuilder: (context, i) {
                      final track = state.queue[i];
                      return TrackTile(
                        key: keys[i],
                        track: track,
                        isCurrent: i == state.index,
                        onTap: () => player.skipTo(i),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Remove',
                              icon: const Icon(Icons.close),
                              onPressed: () => player.removeFromQueue(i),
                            ),
                            ReorderableDragStartListener(
                              index: i,
                              child: const Padding(
                                padding: EdgeInsets.all(12),
                                child: Icon(Icons.drag_handle),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
