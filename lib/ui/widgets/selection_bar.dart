import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/diagnostics.dart';
import '../../core/models/track.dart';
import '../../metadata/fix_song_info.dart';
import '../../state/providers.dart';
import '../../state/recycle_bin_providers.dart';
import '../../state/selection_providers.dart';
import '../theme/apple_style.dart';
import '../util/errors.dart';
import '../util/format.dart';
import 'add_to_playlist_sheet.dart';
import 'export_actions.dart';
import 'recycle_bin_actions.dart';

/// Contextual top bar shown while songs are selected: cancel, the count,
/// select all, the two most common bulk actions, and an overflow with the rest.
///
/// On Home it replaces the title row; in group detail it is the app bar, whose
/// call site reports the status bar inset in its PreferredSize. Neither adds
/// the inset itself: the inner SafeArea supplies it in both cases.
class SelectionTopBar extends ConsumerWidget implements PreferredSizeWidget {
  const SelectionTopBar({super.key, this.onRemove});

  /// When set (playlist pages), the overflow offers "Remove from playlist"
  /// and calls this with the selected tracks in display order.
  final Future<void> Function(List<Track> tracks)? onRemove;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(selectionProvider);
    final allowChatDelete = ref.watch(allowChatDeleteProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Apple style: page-coloured bar with accent actions and a hairline.
    final apple = context.apple;
    final fg = apple?.accent ?? scheme.onSecondaryContainer;

    final count = selection.ids.length;
    final hasSelection = selection.selectedTracks.isNotEmpty;
    final allSelected =
        selection.visible.isNotEmpty &&
        selection.visible.every((t) => selection.ids.contains(t.id));
    final notifier = ref.read(selectionProvider.notifier);

    return Material(
      color: apple?.background ?? scheme.secondaryContainer,
      shape: apple == null
          ? null
          : Border(bottom: BorderSide(color: apple.separator, width: 0.5)),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 64,
          child: Theme(
            // Every icon button and the overflow use the container's on-role.
            data: theme.copyWith(
              iconButtonTheme: IconButtonThemeData(
                style: IconButton.styleFrom(foregroundColor: fg),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Cancel selection',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: notifier.clear,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        '$count selected',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: apple?.label ?? fg,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: allSelected ? 'Deselect all' : 'Select all',
                    icon: Icon(
                      allSelected
                          ? Icons.deselect_rounded
                          : Icons.select_all_rounded,
                    ),
                    onPressed: allSelected
                        ? notifier.deselectAll
                        : notifier.selectAll,
                  ),
                  IconButton(
                    tooltip: 'Play',
                    icon: const Icon(Icons.play_arrow_rounded),
                    onPressed: hasSelection ? () => _play(context, ref) : null,
                  ),
                  IconButton(
                    tooltip: 'Add to playlist',
                    icon: const Icon(Icons.library_add_outlined),
                    onPressed: hasSelection
                        ? () => _addToPlaylist(context, ref)
                        : null,
                  ),
                  PopupMenuButton<_BulkAction>(
                    tooltip: 'More',
                    icon: const Icon(Icons.more_vert),
                    enabled: hasSelection,
                    onSelected: (action) =>
                        _run(context, ref, action, onRemove),
                    itemBuilder: (_) => [
                      if (onRemove != null)
                        const PopupMenuItem(
                          value: _BulkAction.removeFromPlaylist,
                          child: Text('Remove from playlist'),
                        ),
                      const PopupMenuItem(
                        value: _BulkAction.playNext,
                        child: Text('Play next'),
                      ),
                      const PopupMenuItem(
                        value: _BulkAction.addToQueue,
                        child: Text('Add to queue'),
                      ),
                      const PopupMenuItem(
                        value: _BulkAction.saveToPhone,
                        child: Text('Save to phone'),
                      ),
                      const PopupMenuItem(
                        value: _BulkAction.fixInfo,
                        child: Text('Fix song info'),
                      ),
                      const PopupMenuItem(
                        value: _BulkAction.recycle,
                        child: Text('Move to recycle bin'),
                      ),
                      if (allowChatDelete)
                        const PopupMenuItem(
                          value: _BulkAction.deleteFromChat,
                          child: Text('Delete from Telegram chat'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _BulkAction {
  removeFromPlaylist,
  playNext,
  addToQueue,
  saveToPhone,
  fixInfo,
  recycle,
  deleteFromChat,
}

void _notify(ScaffoldMessengerState? messenger, String text) {
  messenger?.showSnackBar(
    SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)),
  );
}

/// Plays the selection from its first song, in display order (not tap order).
Future<void> _play(BuildContext context, WidgetRef ref) async {
  final tracks = ref.read(selectionProvider).selectedTracks;
  if (tracks.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final player = ref.read(playerServiceProvider);
  ref.read(selectionProvider.notifier).clear();
  Diagnostics.log('selection', 'play ${tracks.length}');
  try {
    await player.playQueue(tracks, startIndex: 0);
  } catch (e) {
    _notify(messenger, friendlyError(e));
  }
}

Future<void> _addToPlaylist(BuildContext context, WidgetRef ref) async {
  final tracks = ref.read(selectionProvider).selectedTracks;
  if (tracks.isEmpty) return;
  final notifier = ref.read(selectionProvider.notifier);
  await showAddToPlaylistSheet(context, ref, tracks);
  notifier.clear();
}

Future<void> _run(
  BuildContext context,
  WidgetRef ref,
  _BulkAction action,
  Future<void> Function(List<Track> tracks)? onRemove,
) async {
  final tracks = ref.read(selectionProvider).selectedTracks;
  if (tracks.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final notifier = ref.read(selectionProvider.notifier);
  final n = tracks.length;
  Diagnostics.log('selection', '${action.name} $n');
  switch (action) {
    case _BulkAction.removeFromPlaylist:
      notifier.clear();
      await onRemove?.call(List<Track>.of(tracks));
    case _BulkAction.playNext:
      ref.read(playerServiceProvider).playNextAll(tracks);
      notifier.clear();
      _notify(
        messenger,
        n == 1 ? 'Will play next' : 'Will play ${songCountLabel(n)} next',
      );
    case _BulkAction.addToQueue:
      ref.read(playerServiceProvider).addAllToQueue(tracks);
      notifier.clear();
      _notify(messenger, 'Added ${songCountLabel(n)} to the queue');
    case _BulkAction.saveToPhone:
      // The helper captures what it needs from the context synchronously, so
      // the bar may leave the tree right after.
      final export = exportTracksWithUi(
        context,
        ref,
        tracks,
        label: songCountLabel(n),
      );
      notifier.clear();
      await export;
    case _BulkAction.fixInfo:
      // The dialogs need this context, so the selection clears afterwards.
      await fixSongInfoWithUi(context, ref, List<Track>.of(tracks));
      notifier.clear();
    case _BulkAction.recycle:
      await moveToRecycleBin(context, ref, tracks);
      notifier.clear();
    case _BulkAction.deleteFromChat:
      // Dialogs need this context, so the selection clears afterwards.
      await deleteFromChatWithUi(context, ref, List<Track>.of(tracks));
      notifier.clear();
  }
}
