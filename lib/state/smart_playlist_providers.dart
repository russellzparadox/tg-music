import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../data/smart_playlist.dart';
import '../data/smart_playlist_dao.dart';
import 'providers.dart';

final smartPlaylistDaoProvider = Provider<SmartPlaylistDao>(
  (ref) => SmartPlaylistDao(ref.watch(repositoryProvider)),
);

/// The playlists to list: the built-ins first, then the saved ones (oldest
/// first). Refreshes with the library, since saving a playlist notifies it.
final smartPlaylistsProvider = FutureProvider<List<SmartPlaylist>>((ref) async {
  ref.watch(libraryVersionProvider);
  final saved = await ref.watch(smartPlaylistDaoProvider).all();
  return [...SmartPlaylist.builtIns, ...saved];
});

/// The songs a smart playlist matches now. Keyed by the playlist value (see
/// its == operator), so a rule edit gets a fresh result.
final smartPlaylistTracksProvider =
    FutureProvider.family<List<Track>, SmartPlaylist>((ref, playlist) {
      ref.watch(libraryVersionProvider);
      ref.watch(favoriteVersionProvider);
      return ref.watch(smartPlaylistDaoProvider).tracksFor(playlist);
    });
