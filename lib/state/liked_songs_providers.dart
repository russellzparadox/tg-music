import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/library_query.dart';
import '../core/models/track.dart';
import 'providers.dart';

/// The virtual "Liked songs" playlist. It has no playlist row: it is every
/// visible track with favorite set, through the same query as the Songs list
/// (hidden tracks excluded, one row per song). Ordered by title, because the
/// tracks table has no favorited_at column and schema v3 is not bumped.
final likedTracksProvider = FutureProvider<List<Track>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref
      .watch(repositoryProvider)
      .tracks(const LibraryQuery(favoritesOnly: true));
});
