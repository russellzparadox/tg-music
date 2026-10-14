import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/state/sort_filter_providers.dart';
import 'package:tg_music/state/storage_providers.dart';

Future<ProviderContainer> _container([
  Map<String, Object> values = const {},
]) async {
  SharedPreferences.setMockInitialValues(values);
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('defaults: title ascending, no filters', () async {
    final c = await _container();
    final p = c.read(trackListPrefsProvider('songs'));
    expect(p, const TrackListPrefs());
    expect(p.hasActiveFilters, isFalse);
  });

  test('defaults without preferences at all (tests without prefs)', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(trackListPrefsProvider('songs')), const TrackListPrefs());
    c
        .read(trackListPrefsProvider('songs').notifier)
        .set(const TrackListPrefs(favoritesOnly: true));
    expect(c.read(trackListPrefsProvider('songs')).favoritesOnly, isTrue);
  });

  test('set persists and a new container reads it back', () async {
    final c = await _container();
    await c
        .read(trackListPrefsProvider('songs').notifier)
        .set(
          const TrackListPrefs(
            sort: TrackSort.playCount,
            descending: true,
            favoritesOnly: true,
            downloadedOnly: true,
          ),
        );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('sort_songs'), 'playCount:desc');
    expect(prefs.getBool('filter_liked_songs'), isTrue);
    expect(prefs.getBool('filter_downloaded_songs'), isTrue);

    final c2 = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(c2.dispose);
    final p = c2.read(trackListPrefsProvider('songs'));
    expect(p.sort, TrackSort.playCount);
    expect(p.descending, isTrue);
    expect(p.favoritesOnly, isTrue);
    expect(p.downloadedOnly, isTrue);
    expect(p.hasActiveFilters, isTrue);
  });

  test('scopes are isolated', () async {
    final c = await _container({'sort_group:album': 'year:desc'});
    expect(c.read(trackListPrefsProvider('group:album')).sort, TrackSort.year);
    expect(c.read(trackListPrefsProvider('songs')).sort, TrackSort.title);
    await c
        .read(trackListPrefsProvider('group:artist').notifier)
        .set(const TrackListPrefs(sort: TrackSort.duration));
    expect(c.read(trackListPrefsProvider('group:album')).sort, TrackSort.year);
    expect(c.read(trackListPrefsProvider('songs')).sort, TrackSort.title);
  });

  test('unknown, malformed or non-UI sort values fall back to title', () async {
    for (final raw in ['genre:desc', 'bogus:asc', 'nonsense', '']) {
      final c = await _container({'sort_songs': raw});
      final p = c.read(trackListPrefsProvider('songs'));
      expect(p.sort, TrackSort.title, reason: raw);
      expect(p.descending, isFalse, reason: raw);
    }
    final c = await _container({'sort_songs': 42});
    expect(c.read(trackListPrefsProvider('songs')), const TrackListPrefs());
  });

  test(
    'picking a key uses its default direction; picking it again flips',
    () async {
      final c = await _container();
      final n = c.read(trackListPrefsProvider('songs').notifier);
      TrackListPrefs read() => c.read(trackListPrefsProvider('songs'));

      for (final key in uiSortKeys.where((k) => k != TrackSort.title)) {
        await n.pickSort(key);
        expect(read().sort, key);
        expect(
          read().descending,
          key == TrackSort.dateAdded ||
              key == TrackSort.playCount ||
              key == TrackSort.year,
          reason: key.name,
        );
      }
      await n.pickSort(TrackSort.year);
      expect(read().descending, isFalse);
      await n.pickSort(TrackSort.title);
      expect(read().descending, isFalse);
      await n.pickSort(TrackSort.title);
      expect(read().descending, isTrue);
    },
  );

  test('applyTo keeps chat filters and other fields of the base query', () {
    const prefs = TrackListPrefs(
      sort: TrackSort.playCount,
      descending: true,
      favoritesOnly: true,
    );
    final q = prefs.applyTo(
      const LibraryQuery(chatIds: {1, 2}, chatId: 7, search: 'x'),
    );
    expect(q.chatIds, {1, 2});
    expect(q.chatId, 7);
    expect(q.search, 'x');
    expect(q.sort, TrackSort.playCount);
    expect(q.descending, isTrue);
    expect(q.favoritesOnly, isTrue);
    expect(q.downloadedOnly, isFalse);
  });
}
