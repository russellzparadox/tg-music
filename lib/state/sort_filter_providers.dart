import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/library_query.dart';
import '../data/search_history_dao.dart';
import 'providers.dart';
import 'storage_providers.dart';

/// Sort and filter choices of one list, remembered per scope across restarts.
class TrackListPrefs {
  const TrackListPrefs({
    this.sort = TrackSort.title,
    this.descending = false,
    this.favoritesOnly = false,
    this.downloadedOnly = false,
  });

  final TrackSort sort;
  final bool descending, favoritesOnly, downloadedOnly;

  /// True when a filter chip narrows the list (sort alone does not count), so
  /// an empty result can offer "Clear filters".
  bool get hasActiveFilters => favoritesOnly || downloadedOnly;

  TrackListPrefs copyWith({
    TrackSort? sort,
    bool? descending,
    bool? favoritesOnly,
    bool? downloadedOnly,
  }) => TrackListPrefs(
    sort: sort ?? this.sort,
    descending: descending ?? this.descending,
    favoritesOnly: favoritesOnly ?? this.favoritesOnly,
    downloadedOnly: downloadedOnly ?? this.downloadedOnly,
  );

  /// [base] with these sort and filter choices applied; every other field of
  /// [base] (chat filters, search, group keys) is kept.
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

/// The direction a key starts in when the user picks it: "most first" keys
/// (newest, most played, latest year) read best descending.
bool defaultDescendingFor(TrackSort sort) => switch (sort) {
  TrackSort.dateAdded || TrackSort.playCount || TrackSort.year => true,
  _ => false,
};

/// Preference keys of one scope. The scope may contain `:` ('group:album'),
/// which is fine in a SharedPreferences key.
String sortPrefKey(String scope) => 'sort_$scope';
String likedFilterPrefKey(String scope) => 'filter_liked_$scope';
String downloadedFilterPrefKey(String scope) => 'filter_downloaded_$scope';

/// Family key = scope: `songs` or `group:<GroupField.name>`.
final trackListPrefsProvider =
    NotifierProvider.family<TrackListPrefsNotifier, TrackListPrefs, String>(
      (scope) => TrackListPrefsNotifier(scope),
    );

class TrackListPrefsNotifier extends Notifier<TrackListPrefs> {
  TrackListPrefsNotifier(this.scope);

  /// The family key this instance serves.
  final String scope;

  @override
  TrackListPrefs build() {
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      final (sort, descending) = _parseSort(
        prefs.getString(sortPrefKey(scope)),
      );
      return TrackListPrefs(
        sort: sort,
        descending: descending,
        favoritesOnly: prefs.getBool(likedFilterPrefKey(scope)) ?? false,
        downloadedOnly: prefs.getBool(downloadedFilterPrefKey(scope)) ?? false,
      );
    } catch (_) {
      // Preferences not available (tests) or a stored value of the wrong
      // type: keep the defaults.
      return const TrackListPrefs();
    }
  }

  /// Replaces the choices and saves them for this scope.
  Future<void> set(TrackListPrefs value) async {
    state = value;
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      await prefs.setString(
        sortPrefKey(scope),
        '${value.sort.name}:${value.descending ? 'desc' : 'asc'}',
      );
      await prefs.setBool(likedFilterPrefKey(scope), value.favoritesOnly);
      await prefs.setBool(downloadedFilterPrefKey(scope), value.downloadedOnly);
    } catch (_) {}
  }

  /// Menu pick: the selected key flips direction; another key starts in its
  /// default direction ([defaultDescendingFor]).
  Future<void> pickSort(TrackSort sort) => set(
    sort == state.sort
        ? state.copyWith(descending: !state.descending)
        : state.copyWith(sort: sort, descending: defaultDescendingFor(sort)),
  );

  /// `'<TrackSort.name>:<asc|desc>'`; anything unknown or outside
  /// [uiSortKeys] (e.g. genre from an older state) falls back to title
  /// ascending.
  static (TrackSort, bool) _parseSort(String? raw) {
    if (raw == null) return (TrackSort.title, false);
    final parts = raw.split(':');
    if (parts.length != 2) return (TrackSort.title, false);
    final sort = uiSortKeys.where((s) => s.name == parts[0]).firstOrNull;
    if (sort == null) return (TrackSort.title, false);
    return (sort, parts[1] == 'desc');
  }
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
  (ref) => SearchHistoryDao(ref.watch(repositoryProvider)),
);

final recentSearchesProvider = FutureProvider.autoDispose<List<String>>(
  (ref) => ref.watch(searchHistoryDaoProvider).recent(),
);
