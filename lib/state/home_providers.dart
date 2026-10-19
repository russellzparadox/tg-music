import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../data/home_dao.dart';
import 'downloaded_only_providers.dart';
import 'providers.dart';
import 'telegram_connection_providers.dart';

// Package B owns the bodies; P0a provides the final names.

/// Rebuilt when the Downloaded only filter changes (on, or offline), so every
/// Home list re-runs with the filter.
final homeDaoProvider = Provider<HomeDao>((ref) {
  final chosen = ref.watch(homeDownloadedOnlyProvider);
  final downloadedOnly = chosen || ref.watch(isOfflineProvider);
  return HomeDao(
    ref.watch(repositoryProvider),
    downloadedOnly: downloadedOnly,
    cachedYoutubeIds: downloadedOnly
        ? (ref.watch(cachedYoutubeIdsProvider).value ?? const <String>{})
        : const <String>{},
  );
});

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
