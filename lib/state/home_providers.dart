import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../data/home_dao.dart';
import 'providers.dart';

// Package B owns the bodies; P0a provides the final names.

final homeDaoProvider = Provider<HomeDao>(
  (ref) => HomeDao(ref.watch(repositoryProvider)),
);

final quickPicksProvider = FutureProvider.autoDispose<List<Track>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(homeDaoProvider).quickPicks();
});

final recentlyPlayedProvider = FutureProvider.autoDispose<List<Track>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(homeDaoProvider).recentlyPlayed();
});

final mostPlayedProvider = FutureProvider.autoDispose<List<Track>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(homeDaoProvider).mostPlayed();
});

final forgottenFavoritesProvider = FutureProvider.autoDispose<List<Track>>((
  ref,
) {
  ref.watch(libraryVersionProvider);
  return ref.watch(homeDaoProvider).forgottenFavorites();
});

final recentlyAddedProvider = FutureProvider.autoDispose<List<Track>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(homeDaoProvider).recentlyAdded();
});
