import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../lyrics/lyrics_prefetcher.dart';
import '../player/player_service.dart' show PlayerSnapshot;
import '../data/lyrics_dao.dart';
import '../lyrics/lyrics_service.dart';
import '../lyrics/lyrics_settings.dart';
import 'providers.dart';
import 'storage_providers.dart';
import 'ui_providers.dart' show playerStateProvider;

final lyricsDaoProvider = Provider<LyricsDao>(
  (ref) => LyricsDao(ref.watch(repositoryProvider)),
);

final lyricsServiceProvider = Provider<LyricsService>(
  (ref) => LyricsService(
    ref.watch(lyricsDaoProvider),
    // Read at each lookup, so Settings changes apply without a new service.
    settings: () => ref.read(lyricsSettingsProvider),
  ),
);

/// Which lyrics providers are on, their order and "Prefer synced lyrics",
/// persisted in shared preferences.
final lyricsSettingsProvider =
    NotifierProvider<LyricsSettingsNotifier, LyricsSettings>(
      LyricsSettingsNotifier.new,
    );

class LyricsSettingsNotifier extends Notifier<LyricsSettings> {
  @override
  LyricsSettings build() {
    try {
      return LyricsSettings.load(ref.read(sharedPreferencesProvider));
    } catch (_) {
      // Preferences not available (tests): keep the defaults.
      return LyricsSettings.defaults;
    }
  }

  Future<void> _apply(LyricsSettings next) async {
    state = next;
    try {
      await next.save(ref.read(sharedPreferencesProvider));
    } catch (_) {
      // Still applies for this session.
    }
  }

  /// Switches one provider on or off.
  Future<void> setEnabled(String id, bool on) => _apply(
    state.copyWith(
      disabled: on
          ? ({...state.disabled}..remove(id))
          : {...state.disabled, id},
    ),
  );

  /// Moves the provider at [oldIndex] to [newIndex] (the index in the list
  /// after removal, as `ReorderableListView.onReorder` reports it after the
  /// usual adjustment).
  Future<void> move(int oldIndex, int newIndex) {
    final order = [...state.order];
    if (oldIndex < 0 || oldIndex >= order.length) return Future.value();
    final id = order.removeAt(oldIndex);
    order.insert(newIndex.clamp(0, order.length), id);
    return _apply(state.copyWith(order: order));
  }

  Future<void> setPreferSynced(bool on) =>
      _apply(state.copyWith(preferSynced: on));

  Future<void> reset() => _apply(LyricsSettings.defaults);
}

/// Track id plus whether to bypass the cache. A record, so Riverpod compares
/// it by value; a Track has no value equality and would refetch on every new
/// object for the same track.
typedef LyricsRequest = ({String trackId, bool forceRefresh});

/// The track is read from the repository by id. Throws
/// [LyricsUnavailableException] when offline with nothing cached.
///
/// Not retried: Riverpod would otherwise re-run a failed lookup up to ten
/// times in the background, hitting LRCLIB behind the error panel. The Retry
/// button invalidates the provider instead.
final lyricsProvider = FutureProvider.autoDispose
    .family<Lyrics?, LyricsRequest>((ref, request) async {
      // Kept after the screen closes, so reopening is instant; the answer
      // itself also lives in the database. A failure is not kept, so the next
      // open tries again.
      final link = ref.keepAlive();
      try {
        final repo = ref.watch(repositoryProvider);
        final service = ref.watch(lyricsServiceProvider);
        final track = await repo.trackById(request.trackId);
        if (track == null) return null;
        return await service.lyricsFor(
          track,
          forceRefresh: request.forceRefresh,
        );
      } catch (_) {
        link.close();
        rethrow;
      }
    }, retry: (_, _) => null);

/// What is stored for [trackId], read from the database only. The lyrics
/// screen shows it at once while [lyricsProvider] checks for updates, so the
/// network never holds back local lyrics. Never throws (null when unreadable).
final lyricsLocalProvider = FutureProvider.autoDispose.family<Lyrics?, String>((
  ref,
  trackId,
) async {
  try {
    return await ref.watch(lyricsServiceProvider).cachedLyrics(trackId);
  } catch (_) {
    return null;
  }
});

/// Background lyrics lookups for the playing and next track.
final lyricsPrefetcherProvider = Provider<LyricsPrefetcher>((ref) {
  return LyricsPrefetcher(
    lookup: (track) => ref.read(lyricsServiceProvider).lyricsFor(track),
    enabled: () => ref.read(lyricsSettingsProvider).enabledIds.isNotEmpty,
  );
});

/// Watched once at the app root: when the current track (or the next one)
/// changes, its lyrics are fetched into the database cache.
final lyricsPrefetchProvider = Provider<void>((ref) {
  final prefetcher = ref.watch(lyricsPrefetcherProvider);
  ({Track? current, Track? next}) pick(PlayerSnapshot s) {
    final up = s.upcoming;
    final next = up.isEmpty || up.first >= s.queue.length
        ? null
        : s.queue[up.first];
    return (current: s.current, next: next);
  }

  void run(PlayerSnapshot s) {
    final p = pick(s);
    prefetcher.update(current: p.current, next: p.next);
  }

  ref.listen<({String? current, String? next})>(
    playerStateProvider.select((s) {
      final p = pick(s);
      return (current: p.current?.id, next: p.next?.id);
    }),
    (_, _) => run(ref.read(playerStateProvider)),
    fireImmediately: true,
  );
  // Turning a provider on later picks up the playing song.
  ref.listen(
    lyricsSettingsProvider,
    (_, _) => run(ref.read(playerStateProvider)),
  );
});

/// Per-track lyrics timing shift in milliseconds (feature H), keyed by track
/// id. Positive shows the lines later.
final lyricsOffsetProvider = AsyncNotifierProvider.autoDispose
    .family<LyricsOffsetNotifier, int, String>(LyricsOffsetNotifier.new);

class LyricsOffsetNotifier extends AsyncNotifier<int> {
  LyricsOffsetNotifier(this.trackId);

  /// The family key this instance serves.
  final String trackId;

  @override
  Future<int> build() => ref.read(lyricsDaoProvider).offsetMs(trackId);

  /// Moves the shift by [deltaMs], clamped to +-[LyricsDao.maxOffsetMs], and
  /// saves it.
  Future<void> adjust(int deltaMs) async {
    final current = state.value ?? 0;
    await set(current + deltaMs);
  }

  /// Sets the shift outright (Reset uses 0).
  Future<void> set(int ms) async {
    final value = ms.clamp(-LyricsDao.maxOffsetMs, LyricsDao.maxOffsetMs);
    state = AsyncData(value);
    try {
      await ref.read(lyricsDaoProvider).setOffsetMs(trackId, value);
    } catch (e) {
      Diagnostics.log('lyrics', 'Saving lyrics offset failed: $e');
    }
  }
}

const String lyricsRomanizePrefKey = 'lyrics_romanize';

/// "Romanize Arabic and Persian" lyrics setting (feature H), default off.
final lyricsRomanizeProvider = NotifierProvider<LyricsRomanizeNotifier, bool>(
  LyricsRomanizeNotifier.new,
);

class LyricsRomanizeNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      return ref
              .read(sharedPreferencesProvider)
              .getBool(lyricsRomanizePrefKey) ??
          false;
    } catch (_) {
      // Preferences not available (tests): keep the default.
      return false;
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setBool(lyricsRomanizePrefKey, on);
    } catch (_) {}
  }
}
