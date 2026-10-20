import 'dart:async';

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

/// Library changes for Home, coalesced: a burst of writes (a sync, tag reads,
/// cover saves) refreshes the five Home lists once, 1.5 s after the last
/// write, instead of once per write. Riverpod keeps each list's previous value
/// while the new one loads, so Home never falls back to its skeleton on a
/// refresh (only on the very first load).
final homeVersionProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(repositoryProvider);
  final controller = StreamController<int>();
  var version = 0;
  Timer? timer;
  final sub = repo.changes.listen((_) {
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 1500), () {
      if (!controller.isClosed) controller.add(++version);
    });
  });
  ref.onDispose(() {
    timer?.cancel();
    sub.cancel();
    controller.close();
  });
  return controller.stream;
});

// Not autoDispose: the lists keep their last data across tab switches.
final quickPicksProvider = FutureProvider<List<Track>>((ref) {
  ref.watch(homeVersionProvider);
  return ref.watch(homeDaoProvider).quickPicks();
});

final recentlyPlayedProvider = FutureProvider<List<Track>>((ref) {
  ref.watch(homeVersionProvider);
  return ref.watch(homeDaoProvider).recentlyPlayed();
});

final mostPlayedProvider = FutureProvider<List<Track>>((ref) {
  ref.watch(homeVersionProvider);
  return ref.watch(homeDaoProvider).mostPlayed();
});

final forgottenFavoritesProvider = FutureProvider<List<Track>>((ref) {
  ref.watch(homeVersionProvider);
  return ref.watch(homeDaoProvider).forgottenFavorites();
});

final recentlyAddedProvider = FutureProvider<List<Track>>((ref) {
  ref.watch(homeVersionProvider);
  return ref.watch(homeDaoProvider).recentlyAdded();
});
