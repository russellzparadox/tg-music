import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import 'providers.dart';

/// The virtual "Liked songs" playlist. It has no playlist row: it is every
/// visible track with favorite set, one row per song, most recently liked
/// first (see [LibraryRepository.likedTracks]).
final likedTracksProvider = FutureProvider<List<Track>>((ref) {
  ref.watch(libraryVersionProvider);
  ref.watch(favoriteVersionProvider);
  return ref.watch(repositoryProvider).likedTracks();
});
