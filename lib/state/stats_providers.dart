import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/plays_dao.dart';
import 'providers.dart';

// Package A owns the bodies; P0a provides the final names.

final playsDaoProvider =
    Provider<PlaysDao>((ref) => PlaysDao(ref.watch(repositoryProvider)));

class StatsPeriodNotifier extends Notifier<StatsPeriod> {
  @override
  StatsPeriod build() => StatsPeriod.month;

  void set(StatsPeriod p) => state = p;
}

final statsPeriodProvider =
    NotifierProvider<StatsPeriodNotifier, StatsPeriod>(StatsPeriodNotifier.new);

final statsSummaryProvider = FutureProvider.autoDispose<StatsSummary>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(playsDaoProvider).summary(ref.watch(statsPeriodProvider));
});

final topSongsProvider = FutureProvider.autoDispose<List<TopSong>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(playsDaoProvider).topSongs(ref.watch(statsPeriodProvider));
});

final topArtistsProvider = FutureProvider.autoDispose<List<TopArtist>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(playsDaoProvider).topArtists(ref.watch(statsPeriodProvider));
});

final topChatsProvider = FutureProvider.autoDispose<List<TopChat>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(playsDaoProvider).topChats(ref.watch(statsPeriodProvider));
});

/// First page of the play history.
final historyProvider = FutureProvider.autoDispose<List<HistoryEntry>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(playsDaoProvider).history();
});
