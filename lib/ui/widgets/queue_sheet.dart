import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../player/player_service.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../util/format.dart';
import '../widgets/message_view.dart';
import 'cover_art.dart';
import 'player/apple_player.dart';
import 'track_tile.dart';

/// Opens the queue as a bottom sheet. Drag it down from the handle, the header
/// or the top of the list to close it.
///
/// The sheet is a [DraggableScrollableSheet] and the list shares its scroll
/// controller, so a downward pull at the top of the list moves the sheet
/// (and closes it at its minimum size) instead of stalling on the overscroll.
///
/// In the Apple Music style the sheet is a blurred, dark translucent surface
/// over the art-tinted player and lists "Playing Next".
Future<void> showQueueSheet(BuildContext context) {
  if (context.isApple) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      useSafeArea: true,
      enableDrag: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        minChildSize: 0.3,
        maxChildSize: 0.95,
        builder: (_, scrollController) => AppleSheetSurface(
          child: QueueSheet(scrollController: scrollController),
        ),
      ),
    );
  }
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

/// The queue: history, the current song, "Playing Next" and "Continue
/// Playing". Tap to jump, close button to remove, drag to reorder inside a
/// section.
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
    if (context.isApple) {
      return _AppleQueue(
        state: state,
        player: player,
        scrollController: scrollController,
      );
    }
    final queue = state.queue;

    Widget header(String title, {VoidCallback? onClear}) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
      child: Row(
        children: [
          Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
          if (onClear != null)
            TextButton(onPressed: onClear, child: const Text('Clear')),
        ],
      ),
    );

    Widget row(int q, int? reorderIndex) {
      final track = queue[q];
      return TrackTile(
        key: ValueKey('q$q'),
        track: track,
        isCurrent: q == state.index,
        onTap: () => player.skipTo(q),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.autoMixPicks.contains(track.id)) const _AutoMixTag(),
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close),
              onPressed: () => player.removeFromQueue(q),
            ),
            if (reorderIndex != null)
              ReorderableDragStartListener(
                index: reorderIndex,
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Icon(Icons.drag_handle),
                ),
              )
            else
              const SizedBox(width: 48),
          ],
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(
            children: [
              Text('Up next', style: theme.textTheme.headlineSmall),
              const Spacer(),
              Text(
                songCountLabel(queue.length),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: tabularFigures,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: queue.isEmpty
              ? const MessageView(
                  icon: Icons.queue_music,
                  title: 'The queue is empty',
                )
              : CustomScrollView(
                  controller: scrollController,
                  slivers: _queueSlivers(
                    state: state,
                    player: player,
                    row: row,
                    header: header,
                  ),
                ),
        ),
      ],
    );
  }
}

/// The queue as slivers: played songs and the current one, then "Playing Next"
/// (when it has songs, with Clear), then "Continue Playing". Each of the two
/// lower sections reorders on its own. [row] gets a queue index and, for a
/// draggable row, its position in its section.
List<Widget> _queueSlivers({
  required PlayerSnapshot state,
  required PlayerService player,
  required Widget Function(int queueIndex, int? reorderIndex) row,
  required Widget Function(String title, {VoidCallback? onClear}) header,
  Widget Function(Widget child, int index, Animation<double> animation)?
  proxyDecorator,
}) {
  final sec = state.sections;
  final top = [...sec.history, if (state.index != null) state.index!];
  return [
    SliverList.builder(
      itemCount: top.length,
      itemBuilder: (context, i) => row(top[i], null),
    ),
    if (sec.playingNext.isNotEmpty) ...[
      SliverToBoxAdapter(
        child: header('Playing Next', onClear: player.clearPlayingNext),
      ),
      SliverReorderableList(
        itemCount: sec.playingNext.length,
        proxyDecorator: proxyDecorator,
        onReorderItem: player.moveNextUp,
        itemBuilder: (context, i) => row(sec.playingNext[i], i),
      ),
    ],
    if (sec.continuing.isNotEmpty) ...[
      SliverToBoxAdapter(child: header('Continue Playing')),
      SliverReorderableList(
        itemCount: sec.continuing.length,
        proxyDecorator: proxyDecorator,
        onReorderItem: player.moveUpcoming,
        itemBuilder: (context, i) => row(sec.continuing[i], i),
      ),
    ],
  ];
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

/// Apple Music's queue: grabber, "Playing Next" title, shuffle and repeat as
/// rounded translucent buttons, then the list on the blurred background.
class _AppleQueue extends StatelessWidget {
  const _AppleQueue({
    required this.state,
    required this.player,
    required this.scrollController,
  });

  final PlayerSnapshot state;
  final PlayerService player;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final repeat = state.repeat;
    return Column(
      children: [
        const SizedBox(height: 8),
        const Center(child: _SheetGrabber()),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Queue',
                  style: tt.headlineSmall?.copyWith(color: OnArt.primary),
                ),
              ),
              Text(
                songCountLabel(state.queue.length),
                style: tt.labelMedium?.copyWith(
                  color: OnArt.secondary,
                  fontFeatures: tabularFigures,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: _ModeToggle(
                  tooltip: 'Shuffle',
                  icon: Icons.shuffle_rounded,
                  active: state.shuffle,
                  onPressed: () => player.setShuffle(!state.shuffle),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _ModeToggle(
                  tooltip: switch (repeat) {
                    RepeatMode.off => 'Repeat off',
                    RepeatMode.all => 'Repeat all',
                    RepeatMode.one => 'Repeat one',
                  },
                  icon: repeat == RepeatMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  active: repeat != RepeatMode.off,
                  onPressed: () => player.cycleRepeat(),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: state.queue.isEmpty
              ? Center(
                  child: Text(
                    'The queue is empty',
                    style: tt.titleMedium?.copyWith(color: OnArt.secondary),
                  ),
                )
              : CustomScrollView(
                  controller: scrollController,
                  slivers: _queueSlivers(
                    state: state,
                    player: player,
                    proxyDecorator: _liftedRow,
                    header: (title, {onClear}) => Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: tt.titleMedium?.copyWith(
                                color: OnArt.primary,
                              ),
                            ),
                          ),
                          if (onClear != null)
                            TextButton(
                              onPressed: onClear,
                              child: Text(
                                'Clear',
                                style: tt.labelLarge?.copyWith(
                                  color: OnArt.secondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    row: (q, reorderIndex) {
                      final track = state.queue[q];
                      return _AppleQueueRow(
                        key: ValueKey('q$q'),
                        track: track,
                        index: reorderIndex,
                        isCurrent: q == state.index,
                        autoMixPick: state.autoMixPicks.contains(track.id),
                        onTap: () => player.skipTo(q),
                        onRemove: () => player.removeFromQueue(q),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _SheetGrabber extends StatelessWidget {
  const _SheetGrabber();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      color: OnArt.tertiary,
      borderRadius: BorderRadius.all(Radius.circular(3)),
    ),
    child: SizedBox(width: 36, height: 5),
  );
}

/// Shuffle / repeat toggle: a Liquid Glass pill, brighter glass when on.
class _ModeToggle extends StatelessWidget {
  const _ModeToggle({
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return AppleGlassPill(
      tooltip: tooltip,
      selected: active,
      width: double.infinity,
      height: 40,
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      child: Icon(icon, size: 22, color: OnArt.primary),
    );
  }
}

/// Reorder drag: the lifted row scales up with a glass sheen and a shadow,
/// easing in as the drag begins.
Widget _liftedRow(Widget child, int index, Animation<double> animation) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final t = Curves.easeOutCubic.transform(animation.value);
      return Transform.scale(
        scale: 1 + 0.035 * t,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: Colors.white.withValues(alpha: 0.10 * t),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35 * t),
                blurRadius: 24 * t,
                offset: Offset(0, 8 * t),
              ),
            ],
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );
    },
    child: child,
  );
}

/// One "Playing Next" row: 48 cover, title and artist in white, the playing
/// song marked with a small glyph; remove and drag handle at the end.
class _AppleQueueRow extends StatelessWidget {
  const _AppleQueueRow({
    super.key,
    required this.track,
    required this.index,
    required this.isCurrent,
    required this.autoMixPick,
    required this.onTap,
    required this.onRemove,
  });

  final Track track;

  /// Position in a reorderable section; null for a row that cannot be dragged.
  final int? index;
  final bool isCurrent;
  final bool autoMixPick;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Semantics(
      selected: isCurrent,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: AppleTokens.rowHeight + 8,
          child: Padding(
            padding: const EdgeInsets.only(left: 20),
            child: Row(
              children: [
                SizedBox(
                  width: 48,
                  height: 48,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppleTokens.artRadius),
                    child: CoverArt(
                      path: track.coverPath,
                      size: 48,
                      radius: 0,
                      icon: Icons.music_note,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (isCurrent) ...[
                            const Icon(
                              Icons.graphic_eq_rounded,
                              size: 16,
                              color: OnArt.primary,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.bodyLarge?.copyWith(
                                color: OnArt.primary,
                                fontWeight: isCurrent
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        autoMixPick
                            ? '${track.artist} · AutoMix pick'
                            : track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodyMedium?.copyWith(color: OnArt.secondary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  color: OnArt.secondary,
                  onPressed: onRemove,
                ),
                if (index != null)
                  ReorderableDragStartListener(
                    index: index!,
                    child: const Padding(
                      padding: EdgeInsets.fromLTRB(8, 12, 20, 12),
                      child: Icon(
                        Icons.drag_handle_rounded,
                        color: OnArt.secondary,
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
