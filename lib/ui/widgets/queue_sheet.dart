import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../util/format.dart';
import '../widgets/message_view.dart';
import 'track_tile.dart';

/// Opens the queue as a bottom sheet. Drag it down from the handle, the header
/// or the top of the list to close it.
///
/// The sheet is a [DraggableScrollableSheet] and the list shares its scroll
/// controller, so a downward pull at the top of the list moves the sheet
/// (and closes it at its minimum size) instead of stalling on the overscroll.
Future<void> showQueueSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    enableDrag: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.3,
      maxChildSize: 0.95,
      builder: (_, scrollController) =>
          QueueSheet(scrollController: scrollController),
    ),
  );
}

/// Reorderable "Up next" list. Tap to jump, close button to remove.
class QueueSheet extends ConsumerWidget {
  const QueueSheet({super.key, this.scrollController});

  /// Controller from the enclosing [DraggableScrollableSheet], shared with the
  /// list so the sheet and the list scroll as one.
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerStateProvider);
    final player = ref.read(playerServiceProvider);
    final theme = Theme.of(context);
    // Keys survive reordering: an id may repeat, so number its occurrences.
    final seen = <String, int>{};
    final keys = [
      for (final t in state.queue)
        ValueKey(
          '${t.id}#${seen.update(t.id, (n) => n + 1, ifAbsent: () => 0)}',
        ),
    ];

    return Column(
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
                  scrollController: scrollController,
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
                          if (state.autoMixPicks.contains(track.id))
                            const _AutoMixTag(),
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
    );
  }
}

/// "AutoMix pick": marks a song that "Let AutoMix choose" put in the queue.
class _AutoMixTag extends StatelessWidget {
  const _AutoMixTag();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSecondaryContainer;
    return Semantics(
      label: 'Chosen by AutoMix',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_awesome_rounded, size: 11, color: color),
              const SizedBox(width: 4),
              Text(
                'AutoMix pick',
                style: theme.textTheme.labelSmall?.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
