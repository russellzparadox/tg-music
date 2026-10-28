import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../player/player_service.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/app_theme.dart';
import '../theme/apple_style.dart';
import '../theme/oneui_style.dart';
import '../util/format.dart';
import 'cover_art.dart';
import 'player/apple_player.dart';
import 'sheet_dismiss.dart' show oneUiSheetShape;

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
      // The glass veil is built for the art background; over a light page the
      // page behind needs dimming too.
      barrierColor: Theme.of(context).brightness == Brightness.light
          ? Colors.black54
          : null,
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
        builder: (_, scrollController) {
          final queue = QueueSheet(scrollController: scrollController);
          // Over a light page the glass would show a muddy grey slab: use the
          // opaque dark Apple surface instead.
          return Theme.of(context).brightness == Brightness.light
              ? _opaqueAppleSheet(queue)
              : AppleSheetSurface(child: queue);
        },
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    enableDrag: true,
    // One UI: the elevated sheet colour with a 28 px top radius.
    // The One UI player is a dark surface (white ink) whatever the app
    // brightness, so its queue is dark too.
    backgroundColor: context.isOneUi
        ? OneUiTokens.dark.elevated
        : Theme.of(context).colorScheme.surfaceContainerLow,
    shape: context.isOneUi ? oneUiSheetShape : null,
    builder: (_) {
      final sheet = DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        minChildSize: 0.3,
        maxChildSize: 0.95,
        builder: (_, scrollController) =>
            QueueSheet(scrollController: scrollController),
      );
      return context.isOneUi ? Theme(data: _darkOneUi, child: sheet) : sheet;
    },
  );
}

final ThemeData _darkOneUi = AppTheme.buildOneUi(Brightness.dark);
final ThemeData _darkApple = AppTheme.buildApple(Brightness.dark);

/// Opaque dark Apple sheet with the glass sheet's top corners, themed dark
/// so its ink stays light.
Widget _opaqueAppleSheet(Widget child) => Theme(
  data: _darkApple,
  child: Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: AppleTokens.dark.groupedBackground,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppleSheetSurface.radius),
      ),
    ),
    child: child,
  ),
);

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
    return _QueueBody(
      state: state,
      player: player,
      scrollController: scrollController,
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
  required Widget Function(
    int queueIndex,
    int? reorderIndex,
    void Function(int from, int to)? onReorder,
    int sectionLength,
  )
  row,
  required Widget Function(String title, {VoidCallback? onClear}) header,
  Widget Function(Widget child, int index, Animation<double> animation)?
  proxyDecorator,
  Key? currentKey,
}) {
  final sec = state.sections;
  return [
    if (sec.history.isNotEmpty) ...[
      SliverToBoxAdapter(child: header('History')),
      SliverList.builder(
        itemCount: sec.history.length,
        itemBuilder: (context, i) => row(sec.history[i], null, null, 0),
      ),
    ],
    if (state.index != null) ...[
      SliverToBoxAdapter(child: header('Now playing')),
      SliverToBoxAdapter(
        child: KeyedSubtree(
          key: currentKey,
          child: row(state.index!, null, null, 0),
        ),
      ),
    ],
    if (sec.playingNext.isNotEmpty) ...[
      SliverToBoxAdapter(
        child: header('Playing Next', onClear: player.clearPlayingNext),
      ),
      SliverReorderableList(
        itemCount: sec.playingNext.length,
        proxyDecorator: proxyDecorator,
        onReorderItem: player.moveNextUp,
        itemBuilder: (context, i) => row(
          sec.playingNext[i],
          i,
          player.moveNextUp,
          sec.playingNext.length,
        ),
      ),
    ],
    if (sec.continuing.isNotEmpty) ...[
      SliverToBoxAdapter(child: header('Then play')),
      SliverReorderableList(
        itemCount: sec.continuing.length,
        proxyDecorator: proxyDecorator,
        onReorderItem: player.moveUpcoming,
        itemBuilder: (context, i) => row(
          sec.continuing[i],
          i,
          player.moveUpcoming,
          sec.continuing.length,
        ),
      ),
    ],
  ];
}

/// The queue layout, shared by both styles: grabber (Apple; Material uses the
/// sheet's own handle), title, Shuffle / Original order / Repeat, then the
/// list. Apple draws white on glass, Material uses colour roles and tonal
/// buttons.
class _QueueBody extends StatelessWidget {
  const _QueueBody({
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
    final ink = PlayerInk.of(context);
    final repeat = state.repeat;
    return Column(
      children: [
        if (context.isApple) ...[
          const SizedBox(height: 8),
          Center(child: _SheetGrabber(color: ink.tertiary)),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Up next',
                  style: tt.headlineSmall?.copyWith(color: ink.primary),
                ),
              ),
              Text(
                songCountLabel(state.queue.length),
                style: tt.labelMedium?.copyWith(
                  color: ink.secondary,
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
                flex: 3,
                child: _ModeToggle(
                  tooltip: 'Shuffle',
                  icon: Icons.shuffle_rounded,
                  label: 'Shuffle',
                  active: state.shuffle,
                  onPressed: player.shuffleUpcoming,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 4,
                child: _ModeToggle(
                  tooltip: state.canRestoreOrder
                      ? 'Original order'
                      : 'Original order (nothing to restore)',
                  icon: Icons.format_list_numbered_rounded,
                  label: 'Original order',
                  active: false,
                  onPressed: state.canRestoreOrder
                      ? player.restoreOriginalOrder
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: _ModeToggle(
                  tooltip: switch (repeat) {
                    RepeatMode.off => 'Repeat off',
                    RepeatMode.all => 'Repeat all',
                    RepeatMode.one => 'Repeat one',
                  },
                  icon: repeat == RepeatMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  label: switch (repeat) {
                    RepeatMode.off => 'Repeat off',
                    RepeatMode.all => 'Repeat all',
                    RepeatMode.one => 'Repeat one',
                  },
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
                    style: tt.titleMedium?.copyWith(color: ink.secondary),
                  ),
                )
              : _QueueList(
                  currentId: state.current?.id,
                  historyCount: state.sections.history.length,
                  scrollController: scrollController,
                  slivers: (currentKey) => _queueSlivers(
                    state: state,
                    player: player,
                    currentKey: currentKey,
                    proxyDecorator: _liftedRow,
                    header: (title, {onClear}) => Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: tt.titleMedium?.copyWith(
                                color: ink.primary,
                              ),
                            ),
                          ),
                          if (onClear != null)
                            TextButton(
                              onPressed: onClear,
                              child: Text(
                                'Clear',
                                style: tt.labelLarge?.copyWith(
                                  color: ink.secondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    row: (q, reorderIndex, onReorder, sectionLength) {
                      final track = state.queue[q];
                      return _QueueRow(
                        key: ValueKey('q$q'),
                        track: track,
                        index: reorderIndex,
                        sectionLength: sectionLength,
                        onReorder: onReorder,
                        isCurrent: q == state.index,
                        played: state.index != null && q < state.index!,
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
  const _SheetGrabber({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: const BorderRadius.all(Radius.circular(3)),
    ),
    child: const SizedBox(width: 36, height: 5),
  );
}

/// Shuffle / original order / repeat pill: Liquid Glass, brighter when on,
/// dimmed when disabled.
class _ModeToggle extends StatelessWidget {
  const _ModeToggle({
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.onPressed,
    this.label,
  });

  final String tooltip;
  final IconData icon;
  final String? label;
  final bool active;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ink = PlayerInk.of(context);
    return AppleGlassPill(
      tooltip: tooltip,
      selected: active,
      width: double.infinity,
      height: 48,
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      // The pill already dims itself to 40 % when disabled.
      child: label == null
          ? Icon(icon, size: 22, color: ink.primary)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: ink.primary),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(color: ink.primary),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Reorder drag: the lifted row eases in as the drag begins. Apple scales it
/// up with a glass sheen and a shadow; Material raises a tonal surface.
Widget _liftedRow(Widget child, int index, Animation<double> animation) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final t = Curves.easeOutCubic.transform(animation.value);
      if (!context.isApple) {
        // Material: a raised tonal surface.
        return Material(
          elevation: 6 * t,
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: child,
        );
      }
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
class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.track,
    required this.index,
    required this.sectionLength,
    required this.onReorder,
    required this.isCurrent,
    required this.played,
    required this.autoMixPick,
    required this.onTap,
    required this.onRemove,
  });

  final Track track;

  /// Position in a reorderable section; null for a row that cannot be dragged.
  final int? index;

  /// Rows in this row's reorderable section (0 when it cannot be dragged).
  final int sectionLength;

  /// Moves a row of this section from one position to another.
  final void Function(int from, int to)? onReorder;
  final bool isCurrent;

  /// Already played: drawn dimmed above the current song.
  final bool played;
  final bool autoMixPick;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final ink = PlayerInk.of(context);
    final i = index;
    final reorder = onReorder;
    final row = Semantics(
      selected: isCurrent,
      customSemanticsActions: i != null && reorder != null
          ? {
              if (i > 0)
                const CustomSemanticsAction(label: 'Move up'): () =>
                    reorder(i, i - 1),
              if (i < sectionLength - 1)
                const CustomSemanticsAction(label: 'Move down'): () =>
                    reorder(i, i + 1),
            }
          : null,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: AppleTokens.rowHeight + 8,
          child: Padding(
            padding: EdgeInsets.only(left: isCurrent ? 12 : 20),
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
                            Icon(
                              Icons.graphic_eq_rounded,
                              size: 16,
                              color: ink.primary,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.bodyLarge?.copyWith(
                                color: ink.primary,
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
                        style: tt.bodyMedium?.copyWith(color: ink.secondary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Remove ${track.title}',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  color: ink.secondary,
                  onPressed: onRemove,
                ),
                if (index != null)
                  ExcludeSemantics(
                    child: ReorderableDragStartListener(
                      index: index!,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 12, 20, 12),
                        child: Icon(
                          Icons.drag_handle_rounded,
                          color: ink.secondary,
                        ),
                      ),
                    ),
                  )
                else
                  SizedBox(width: isCurrent ? 12 : 20),
              ],
            ),
          ),
        ),
      ),
    );
    if (isCurrent) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: ink.fill,
            borderRadius: BorderRadius.circular(12),
          ),
          child: row,
        ),
      );
    }
    return played ? Opacity(opacity: 0.6, child: row) : row;
  }
}

/// The queue's scroll view. When it opens, the playing song is scrolled to
/// the middle of the viewport (history stays reachable above it).
class _QueueList extends StatefulWidget {
  const _QueueList({
    required this.currentId,
    required this.historyCount,
    required this.scrollController,
    required this.slivers,
  });

  final String? currentId;
  final int historyCount;
  final ScrollController? scrollController;
  final List<Widget> Function(GlobalKey currentKey) slivers;

  @override
  State<_QueueList> createState() => _QueueListState();
}

class _QueueListState extends State<_QueueList> {
  final GlobalKey _currentKey = GlobalKey();
  ScrollController? _own;

  ScrollController get _controller =>
      widget.scrollController ?? (_own ??= ScrollController());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _center(0));
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  /// Rows far down are not built yet: jump near them by an estimate, then
  /// centre the real row once it exists.
  void _center(int attempt) {
    if (!mounted || widget.currentId == null) return;
    final ctx = _currentKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: 0.5, duration: Duration.zero);
      return;
    }
    final c = _controller;
    if (attempt >= 3 || !c.hasClients) return;
    c.jumpTo(
      (widget.historyCount * 72.0).clamp(0.0, c.position.maxScrollExtent),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _center(attempt + 1));
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: _controller,
    slivers: [
      ...widget.slivers(_currentKey),
      // The app is edge-to-edge: keep the last row clear of the system bar.
      SliverPadding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 16,
        ),
      ),
    ],
  );
}
