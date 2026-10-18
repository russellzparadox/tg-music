import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../data/playlist_dao.dart';
import '../../state/playlist_providers.dart';
import '../theme/apple_style.dart';
import '../util/errors.dart';
import '../util/format.dart';
import 'async_body.dart';
import 'glass/glass_sheet.dart';
import 'player/apple_player.dart';
import 'playlist_name_dialog.dart';
import 'sheet_dismiss.dart';

/// Opens the playlist picker for [tracks]. Adding skips songs already in the
/// playlist and reports the outcome in a snackbar. [onArt] (Apple style,
/// opened from Now Playing) draws the sheet as the dark glass the other
/// player sheets use, instead of the theme-adaptive library glass, so a light
/// sheet never lands on the dark art.
Future<void> showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks, {
  bool onArt = false,
}) async {
  if (tracks.isEmpty) return;
  // Captured before the sheet closes, so the snackbar outlives this context.
  final messenger = ScaffoldMessenger.of(context);
  final dao = ref.read(playlistDaoProvider);
  await showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: !context.isApple,
    backgroundColor: GlassSheetSurface.backgroundFor(context),
    builder: (_) {
      final body = _AddToPlaylistSheet(
        tracks: tracks,
        dao: dao,
        messenger: messenger,
      );
      return onArt && context.isApple
          ? AppleGlassSheet(child: body)
          : GlassSheetSurface(child: body);
    },
  );
}

class _AddToPlaylistSheet extends ConsumerStatefulWidget {
  const _AddToPlaylistSheet({
    required this.tracks,
    required this.dao,
    required this.messenger,
  });

  final List<Track> tracks;
  final PlaylistDao dao;
  final ScaffoldMessengerState messenger;

  @override
  ConsumerState<_AddToPlaylistSheet> createState() =>
      _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends ConsumerState<_AddToPlaylistSheet> {
  /// Playlists that already hold every given track (check marks).
  late final Future<Set<int>> _containingAll = _loadContainingAll();

  List<String> get _ids => [for (final t in widget.tracks) t.id];

  Future<Set<int>> _loadContainingAll() async {
    final perTrack = await Future.wait(
      widget.tracks.map((t) => widget.dao.playlistsContaining(t.id)),
    );
    if (perTrack.isEmpty) return {};
    return perTrack.reduce((a, b) => a.intersection(b));
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(playlistsProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final apple = context.isApple;
    // Apple style: 6-radius art squares.
    final tileRadius = apple ? AppleTokens.artRadius : 12.0;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Add to playlist',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.7,
              ),
              child: FutureBuilder<Set<int>>(
                future: _containingAll,
                builder: (context, snap) {
                  final containing = snap.data ?? const <int>{};
                  return AsyncBody<List<Playlist>>(
                    value: playlists,
                    builder: (items) => ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [
                        ListTile(
                          minVerticalPadding: 8,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 24,
                          ),
                          leading: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer,
                              borderRadius: BorderRadius.circular(tileRadius),
                            ),
                            child: Icon(
                              Icons.add_rounded,
                              color: scheme.onPrimaryContainer,
                            ),
                          ),
                          title: const Text('New playlist'),
                          onTap: () => _createNew(items),
                        ),
                        for (final p in items)
                          ListTile(
                            minVerticalPadding: 8,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 24,
                            ),
                            leading: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: containing.contains(p.id)
                                    ? scheme.secondaryContainer
                                    : scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(tileRadius),
                              ),
                              child: Icon(
                                containing.contains(p.id)
                                    ? Icons.check_rounded
                                    : Icons.queue_music_rounded,
                                color: containing.contains(p.id)
                                    ? scheme.onSecondaryContainer
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                            title: Text(
                              p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(songCountLabel(p.trackCount)),
                            onTap: () => _addTo(p),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _createNew(List<Playlist> existing) async {
    final navigator = Navigator.of(context);
    final name = await showPlaylistNameDialog(
      context,
      takenNames: existing.map((p) => p.name),
    );
    if (name == null) return;
    try {
      final created = await widget.dao.create(name);
      final added = await widget.dao.addTracks(created.id, _ids);
      navigator.pop();
      _report(created.name, added);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _addTo(Playlist playlist) async {
    final navigator = Navigator.of(context);
    try {
      final added = await widget.dao.addTracks(playlist.id, _ids);
      navigator.pop();
      _report(playlist.name, added);
    } catch (e) {
      _fail(e);
    }
  }

  void _report(String playlistName, int added) {
    final text = added == 0
        ? 'Already in $playlistName'
        : widget.tracks.length == 1
        ? 'Added to $playlistName'
        : 'Added ${songCountLabel(added)} to $playlistName';
    widget.messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _fail(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(friendlyError(e))));
  }
}
