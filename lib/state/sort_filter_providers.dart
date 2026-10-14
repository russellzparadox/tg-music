import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/library_query.dart';
import '../data/search_history_dao.dart';
import 'providers.dart';

/// Sort and filter choices of one list. In memory in wave 1; F adds
/// persistence.
class TrackListPrefs {
  const TrackListPrefs({
    this.sort = TrackSort.title,
    this.descending = false,
    this.favoritesOnly = false,
    this.downloadedOnly = false,
  });

  final TrackSort sort;
  final bool descending, favoritesOnly, downloadedOnly;

  TrackListPrefs copyWith({
    TrackSort? sort,
    bool? descending,
    bool? favoritesOnly,
    bool? downloadedOnly,
  }) =>
      TrackListPrefs(
        sort: sort ?? this.sort,
        descending: descending ?? this.descending,
        favoritesOnly: favoritesOnly ?? this.favoritesOnly,
        downloadedOnly: downloadedOnly ?? this.downloadedOnly,
      );

  /// [base] with these sort and filter choices applied.
  LibraryQuery applyTo(LibraryQuery base) => base.copyWith(
        sort: sort,
        descending: descending,
        favoritesOnly: favoritesOnly,
        downloadedOnly: downloadedOnly,
      );

  @override
  bool operator ==(Object other) =>
      other is TrackListPrefs &&
      other.sort == sort &&
      other.descending == descending &&
      other.favoritesOnly == favoritesOnly &&
      other.downloadedOnly == downloadedOnly;

  @override
  int get hashCode =>
      Object.hash(sort, descending, favoritesOnly, downloadedOnly);
}

/// Family key = scope: `songs` or `group:<GroupField.name>`.
final trackListPrefsProvider =
    NotifierProvider.family<TrackListPrefsNotifier, TrackListPrefs, String>(
        (scope) => TrackListPrefsNotifier(scope));

class TrackListPrefsNotifier extends Notifier<TrackListPrefs> {
  TrackListPrefsNotifier(this.scope);

  /// The family key this instance serves.
  final String scope;

  @override
  TrackListPrefs build() => const TrackListPrefs();

  void set(TrackListPrefs prefs) => state = prefs;
}

/// The sort keys offered in the UI (genre is not offered).
const uiSortKeys = <TrackSort>[
  TrackSort.title,
  TrackSort.artist,
  TrackSort.album,
  TrackSort.dateAdded,
  TrackSort.playCount,
  TrackSort.duration,
  TrackSort.year,
];

final searchHistoryDaoProvider = Provider<SearchHistoryDao>(
    (ref) => SearchHistoryDao(ref.watch(repositoryProvider)));

final recentSearchesProvider = FutureProvider.autoDispose<List<String>>(
    (ref) => ref.watch(searchHistoryDaoProvider).recent());
