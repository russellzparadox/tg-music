import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/diagnostics.dart';
import '../../core/models/track.dart';
import '../../state/recycle_bin_providers.dart';
import '../../state/storage_providers.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/list_skeleton.dart';
import '../widgets/message_view.dart';
import '../widgets/recycle_bin_actions.dart';
import '../widgets/track_tile.dart';
import '../widgets/oneui_dialog.dart';

/// Recycle bin: songs moved out of the library, newest first, with restore,
/// "Empty recycle bin" (local only) and, when allowed, delete from chat.
class RecycleBinScreen extends ConsumerStatefulWidget {
  const RecycleBinScreen({super.key});

  @override
  ConsumerState<RecycleBinScreen> createState() => _RecycleBinScreenState();
}

class _RecycleBinScreenState extends ConsumerState<RecycleBinScreen> {
  /// Selected track ids; non-empty means multi-select mode.
  final _selected = <String>{};

  bool get _selecting => _selected.isNotEmpty;

  void _toggle(Track t) => setState(() {
    if (!_selected.remove(t.id)) _selected.add(t.id);
  });

  void _clearSelection() => setState(_selected.clear);

  List<Track> _selectedTracks(List<Track> all) => [
    for (final t in all)
      if (_selected.contains(t.id)) t,
  ];

  Future<void> _restore(List<Track> tracks) async {
    if (tracks.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(recycleBinDaoProvider).restore([
        for (final t in tracks) t.id,
      ]);
    } catch (e, st) {
      Diagnostics.recordError('recycle', e, st);
      messenger?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(friendlyError(e)),
        ),
      );
      return;
    }
    Diagnostics.log('recycle', 'restored ${tracks.length}');
    if (mounted) _clearSelection();
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          tracks.length == 1
              ? 'Restored'
              : '${songCountLabel(tracks.length)} restored',
        ),
      ),
    );
  }

  Future<void> _deleteFromChat(List<Track> tracks) async {
    await deleteFromChatWithUi(context, ref, tracks);
    if (mounted) _clearSelection();
  }

  Future<void> _empty(List<Track> tracks) async {
    if (tracks.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final scheme = Theme.of(context).colorScheme;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Empty recycle bin?'),
        content: Text(
          'TG Music forgets ${tracks.length == 1 ? 'this song' : 'these '
                    '${songCountLabel(tracks.length)}'}. They come back only if you '
          'fully re-sync their chat. Nothing is deleted from Telegram.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Empty'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // Local files go first; purge tombstones the rows so a re-sync does not
    // re-import them.
    for (final t in tracks) {
      if (!t.isDownloaded) continue;
      try {
        await ref.read(cacheManagerProvider).clearTrack(t);
      } catch (e) {
        Diagnostics.log('recycle', '${t.id}: local file not removed: $e');
      }
    }
    try {
      await ref.read(recycleBinDaoProvider).purge([
        for (final t in tracks) t.id,
      ]);
    } catch (e, st) {
      Diagnostics.recordError('recycle', e, st);
      messenger?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(friendlyError(e)),
        ),
      );
      return;
    }
    Diagnostics.log('recycle', 'emptied ${tracks.length}');
    if (mounted) _clearSelection();
    messenger?.showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Recycle bin emptied'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hidden = ref.watch(hiddenTracksProvider);
    final allowChatDelete = ref.watch(allowChatDeleteProvider);
    final tracks = hidden.value ?? const <Track>[];
    // Drop ids that left the bin (restored elsewhere, deleted).
    _selected.retainWhere((id) => tracks.any((t) => t.id == id));
    final scheme = Theme.of(context).colorScheme;

    final appBar = _selecting
        ? AppBar(
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Cancel selection',
              onPressed: _clearSelection,
            ),
            title: Text('${_selected.length} selected'),
            actions: [
              IconButton(
                icon: const Icon(Icons.restore_rounded),
                tooltip: 'Restore',
                onPressed: () => _restore(_selectedTracks(tracks)),
              ),
              if (allowChatDelete)
                IconButton(
                  icon: Icon(Icons.delete_forever_rounded, color: scheme.error),
                  tooltip: 'Delete from chat',
                  onPressed: () => _deleteFromChat(_selectedTracks(tracks)),
                ),
            ],
          )
        : AppBar(
            title: const Text('Recycle bin'),
            actions: [
              PopupMenuButton<String>(
                tooltip: 'More options',
                enabled: tracks.isNotEmpty,
                onSelected: (_) => _empty(tracks),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'empty',
                    child: Text('Empty recycle bin'),
                  ),
                ],
              ),
            ],
          );

    final Widget body = hidden.when(
      loading: () => const ListSkeleton(),
      error: (e, _) => MessageView(
        icon: Icons.error_outline_rounded,
        title: "Couldn't load the recycle bin",
        message: friendlyError(e),
        action: FilledButton.tonal(
          onPressed: () => ref.invalidate(hiddenTracksProvider),
          child: const Text('Retry'),
        ),
      ),
      data: (list) => list.isEmpty
          ? const MessageView(
              icon: Icons.delete_outline_rounded,
              title: 'Nothing here',
              message:
                  'Songs you remove from your library show up here and '
                  'can be restored.',
            )
          : Column(
              children: [
                // Multi-select starts with a long-press; say so on screen.
                if (!_selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      'Long-press a song to select several',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final t = list[i];
                      return TrackTile(
                        key: ValueKey(t.id),
                        track: t,
                        selectionMode: _selecting,
                        selected: _selected.contains(t.id),
                        onTap: _selecting ? () => _toggle(t) : null,
                        onLongPress: () => _toggle(t),
                        trailing: _selecting
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.restore_rounded),
                                tooltip: 'Restore',
                                onPressed: () => _restore([t]),
                              ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );

    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _clearSelection();
      },
      child: Scaffold(appBar: appBar, body: body),
    );
  }
}
