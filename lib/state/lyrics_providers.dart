import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/diagnostics.dart';
import '../data/lyrics_dao.dart';
import '../lyrics/lyrics_service.dart';
import '../lyrics/lyrics_settings.dart';
import 'providers.dart';
import 'storage_providers.dart';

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
  Future<void> setEnabled(String id, bool on) => _apply(state.copyWith(
        disabled: on ? ({...state.disabled}..remove(id)) : {...state.disabled, id},
      ));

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
      final repo = ref.watch(repositoryProvider);
      final service = ref.watch(lyricsServiceProvider);
      final track = await repo.trackById(request.trackId);
      if (track == null) return null;
      return service.lyricsFor(track, forceRefresh: request.forceRefresh);
    }, retry: (_, _) => null);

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
