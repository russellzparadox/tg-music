import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../data/playlist_dao.dart';
import 'providers.dart';

final playlistDaoProvider = Provider<PlaylistDao>(
  (ref) => PlaylistDao(ref.watch(repositoryProvider)),
);

final playlistsProvider = FutureProvider<List<Playlist>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(playlistDaoProvider).playlists();
});

final playlistTracksProvider = FutureProvider.family<List<Track>, int>((
  ref,
  playlistId,
) {
  ref.watch(libraryVersionProvider);
  ref.watch(favoriteVersionProvider);
  return ref.watch(playlistDaoProvider).tracks(playlistId);
});
