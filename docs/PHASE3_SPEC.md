# TG Music Phase 3 spec (features A to I)

Audience: Haiku implementers working in parallel. Make no design decisions; everything here is decided. If something is ambiguous pick the simplest reading and note it in your report.

Prerequisites. Phase 2 (docs/PHASE2_SPEC.md) is merged. Three other workers were editing files this spec touches while it was written: the Songs chat filter (`songs_tab.dart`, `library_repository.dart`, `songs_chat_filter_provider.dart`), the gesture work (`mini_player.dart`, `now_playing_screen.dart`, `queue_sheet.dart`, `track_swipe.dart`) and the cover/thumbnail work (`cover_art.dart` and whatever loads covers). Wave 1 starts only after they finish. **Before editing any file, read its current content in full: line numbers, helper names and widget structure in this spec describe the tree as it was when written and may have moved.** Where this spec and the current code disagree on a name, keep the code's name and note it in your report. Read `DESIGN.md` and `PRODUCT.md`; their "Do's and Don'ts" are acceptance rules (theme roles only, `MediaQuery.disableAnimationsOf`, 48 dp touch targets, `ExpressiveLoader` not `CircularProgressIndicator`, floating snackbars, skeleton rows while loading, empty states with icon + title + sentence + action, text survives font scale 1.3 at 360 dp width).

## Common rules for every package

- `export PATH=/home/claude/.flutter-sdk/bin:$PATH`.
- Edit ONLY files your package owns (tables below). If you need a change in a file you do not own, you are missing a hook that Wave 1 created: use it. If none exists, do not edit, report it.
- No new pub packages, no `pubspec.yaml` edit. Everything needed is already available: `sqflite`, `shared_preferences`, `just_audio`, `dart:io` (`gzip`, `HttpClient`), `dart:convert`, Flutter's `ColorScheme.fromImageProvider`. (Verified in `~/.pub-cache`: no package for palettes, zip or file picking is a dependency; this spec avoids needing one.)
- Native code: Kotlin cannot be compiled locally (CI compiles it). Only package I and P0a touch Kotlin; write it exactly as specified, double-check imports and nullability by reading it twice, and keep it minimal.
- Testing discipline: **run only your own test files** (`flutter test test/path/own_test.dart ...`) and `flutter analyze lib/<your dirs> test/<your files>`. Never run the full suite and never run `flutter analyze` on the whole project while other workers are active (their half-written files will show errors; ignore errors in files you do not own and list them in your report). Never `pkill` or kill processes you did not start. The full suite runs once, in wave 3.
- Tests use `flutter_test`; DB tests use `sqflite_common_ffi` with `inMemoryDatabasePath` (see `test/data/library_repository_test.dart`: `sqfliteFfiInit(); databaseFactory = databaseFactoryFfi;` then `LibraryRepository.open(path: inMemoryDatabasePath)`; a test that must reopen a DB uses a temp file path). Widget tests override providers with fakes like `test/ui/phase2_hooks_test.dart`. No test needs a device, TDLib or network.
- Style: match existing code (small classes, doc comments saying why, `Diagnostics.log(tag, msg)` for notable events, `friendlyError(e)` from `lib/ui/util/errors.dart` for user-facing errors, `songCountLabel`, `formatDuration`, `tabularFigures`, `formatBytes` from `lib/ui/util/format.dart`). No hard-coded colors in screens, no `fontSize` in screens (use `textTheme` roles).
- Settings that persist use `SharedPreferences` through `sharedPreferencesProvider` (`lib/state/storage_providers.dart`), wrapped in try/catch so tests without prefs still build (pattern: `lib/state/stereo_swipe_provider.dart`).
- Report format: files changed, tests run with pass counts, analyze result for your files, any deviation or open question. Under 15 lines.

## Facts about the current code that shape this spec

- Favorites already exist: `tracks.favorite` (0/1), `repo.setFavorite`, the heart on Now Playing and the track sheet. There is NO new liked flag. "Liked" in this spec means `favorite = 1`; the UI label stays "Favorites" (existing terminology and chip).
- `tracks.play_count` and `tracks.last_played` exist; today `PlayerService._loadCurrent` calls `repo.markPlayed` when a track merely LOADS. Phase 3 replaces that with the play events below; counts become "qualified plays".
- The track sheet already has Play next and Add to queue (`PlayerService.playNext`, `addToQueue`). The lyrics screen already seeks on line tap. The Songs tab already has Favorites/Downloaded chips and a sort menu + direction toggle (in memory only, `songsQueryProvider`). Genres already live inside the Albums tab. Packages D, F, H below only add what is missing.
- `NavigationBar` allows at most 5 destinations and Phase 2 already uses 5. Adding Home forces one tab out. The owner decided (2026-10-14): Chats leaves the bar and becomes a "Chats" row in Settings that opens the existing ChatsTab as its own screen (see P0b).
- Persistence style in the repo: DB for library data, `SharedPreferences` for settings.

## Package overview

| Id | Package | Wave |
|----|---------|------|
| P0a | Foundation: DB v3, repository additions, PlayerService hooks (play events, tuning passthroughs, queue restore, bulk queue ops, normalization hook), PlayRecorder, QueueStore, skeleton DAOs/services/providers, main.dart, background.dart, Kotlin skeleton | 1 |
| P0b | UI hooks: Home tab + Chats moved to Settings, selection wiring, sort/filter bar relocation, Now Playing hooks, Settings rows, app.dart, stub screens/widgets | 1 |
| A | Play history, Stats screen, History screen | 2 |
| B | Home tab sections | 2 |
| C | Persistent queue | 2 |
| D | Multi-select bar, bulk actions, track sheet quick actions | 2 |
| E | Player background + pure black theme | 2 |
| F | Sort and filter persistence, search history | 2 |
| G | Playback tuning sheet | 2 |
| H | Lyrics: offset, romanization (tap-to-seek verified) | 2 |
| I | Backup and restore | 2 |
| Z | Integration review, fixes, CI, release | 3 |

Design principle (same as Phase 2): P0a and P0b create every shared-file edit and every file name up front, with final public APIs and no-op bodies ("skeleton") except where this spec says "real". A wave 2 package REPLACES the bodies of skeleton files it owns and adds new files in its own area. No wave 2 package edits `library_repository.dart`, `player_service.dart`, `providers.dart`, `main.dart`, `background.dart`, `app.dart`, `home_screen.dart`, `songs_tab.dart`, `group_detail_screen.dart`, `now_playing_screen.dart`, `settings_screen.dart`, `track_tile.dart`, `MainActivity.kt` or `pubspec.yaml`.

### Shared files and who owns them

| File | Wave 1 owner | Wave 2 owner | How others hook in |
|------|--------------|--------------|--------------------|
| `pubspec.yaml`, `AndroidManifest.xml` | nobody (no edits) | nobody | SAF needs no permission |
| `lib/data/library_repository.dart` | P0a (all DDL, plays/search/lyrics-offset schema, `recordPlay`, `updatePlay`, `tracksByIds`, ordering fixes) | nobody | feature DAOs wrap `repo.database` |
| `lib/core/models/play_event.dart` | P0a | nobody | |
| `lib/player/player_service.dart` | P0a | nobody | hooks: `playEvents`, `setSpeed/Pitch/SkipSilence`, `restoreQueue`, `playNextAll`, `addAllToQueue`, `setNormalize`, `gainResolver` |
| `lib/player/play_recorder.dart`, `lib/player/queue_store.dart` | P0a (real) | nobody | |
| `lib/main.dart`, `lib/state/background.dart` | P0a | nobody | each feature's boot provider is already listed |
| `lib/state/*_providers.dart` for the new features | P0a creates | the feature package owns its file (see tables) | |
| `lib/state/providers.dart` | P0a (removes `songsQueryProvider`) | nobody | |
| `android/.../MainActivity.kt` | P0a (registers `BackupChannel`, forwards `onActivityResult`) | nobody | |
| `android/.../BackupChannel.kt` | P0a (skeleton) | I | |
| `lib/ui/screens/home_screen.dart`, `songs_tab.dart`, `group_detail_screen.dart`, `now_playing_screen.dart`, `settings_screen.dart`, `lib/ui/app.dart`, `lib/ui/widgets/track_tile.dart`, `lib/ui/theme/app_theme.dart` (only `toBlack` stub) | P0b | nobody (E edits only the body of `AppTheme.toBlack`) | stub entry points listed in P0b |
| `lib/ui/widgets/track_actions.dart` | nobody | D | nobody else needs a new row |
| `DESIGN.md`, `PRODUCT.md`, `README.md`, `pubspec.yaml` version | nobody | nobody | Z |

---

## P0a: Foundation (data, player hooks, skeletons)

Owns: `lib/data/library_repository.dart`, `lib/core/models/play_event.dart`, `lib/player/player_service.dart`, `lib/player/play_recorder.dart`, `lib/player/queue_store.dart`, `lib/player/playback_tuning.dart` (skeleton), `lib/backup/backup_service.dart` (skeleton), `lib/data/plays_dao.dart`, `lib/data/home_dao.dart`, `lib/data/search_history_dao.dart` (skeletons), all new `lib/state/*_providers.dart` files, `lib/state/providers.dart` (removal only), `lib/main.dart`, `lib/state/background.dart`, `android/app/src/main/kotlin/com/amirhosin/tg_music/MainActivity.kt`, `.../BackupChannel.kt`, tests `test/data/migration_v3_test.dart`, `test/data/library_repository_test.dart` (additions), `test/player/play_recorder_test.dart`, `test/player/queue_store_test.dart`, `test/player/player_service_test.dart` (additions), `test/state/selection_providers_test.dart`, `test/skeleton3_test.dart`.

### 1. Database v3 (`library_repository.dart`)

Bump `_schemaVersion = 3`. `_createSchema` keeps calling `_createV2Tables(db)` and then calls `_createV3Tables(db)`. `onUpgrade` becomes `if (oldVersion < 2) {...existing...} if (oldVersion < 3) await _createV3Tables(db);` so v1 to v3 runs both. Do not edit `_createV2Tables` (the lyrics column is added by v3, guarded, so it works for fresh installs and upgrades alike).

```sql
CREATE TABLE IF NOT EXISTS plays (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  track_id TEXT NOT NULL,          -- tracks.id; no FK so a re-sync never loses history
  played_at INTEGER NOT NULL,      -- ms epoch, moment the play qualified
  listened_ms INTEGER NOT NULL,    -- media time actually listened (0 for backfilled rows)
  completed INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_plays_track ON plays(track_id, played_at);
CREATE INDEX IF NOT EXISTS idx_plays_time ON plays(played_at);

CREATE TABLE IF NOT EXISTS search_history (
  query TEXT PRIMARY KEY,
  used_at INTEGER NOT NULL
);

-- lyrics gains (only if the column is missing: check PRAGMA table_info(lyrics))
ALTER TABLE lyrics ADD COLUMN offset_ms INTEGER NOT NULL DEFAULT 0;  -- user timing offset, + means lyrics appear later
```
`_createV3Tables` also backfills history once, only when it creates the `plays` table in an upgrade (detect with `sqlite_master` before creating): `INSERT INTO plays(track_id, played_at, listened_ms, completed) SELECT id, last_played, 0, 0 FROM tracks WHERE last_played IS NOT NULL` so Recently played works on day one. Do not touch `tracks.play_count`.

New public members on `LibraryRepository`:
```dart
/// Records a qualified play and bumps tracks.play_count / last_played in one transaction. Returns the plays.id. Calls _notify().
Future<int> recordPlay(PlayEvent e);
/// Final numbers for a play row once the track stops (listened time, completed flag). Does not notify.
Future<void> updatePlay(int playId, {required int listenedMs, required bool completed});
/// Tracks for ids, in the order given; unknown ids are omitted; chunks of 500.
Future<List<Track>> tracksByIds(Iterable<String> ids);
/// Public alias of the private song key expression, for DAOs that must collapse duplicate copies of one song.
static const String songKeySql = _songKeySql;   // keep _songKeySql as the definition
```
Also: `removeSourceChat` deletes `plays` rows whose `track_id` belongs to the chat (same `IN (SELECT id FROM tracks WHERE chat_id = ?)` pattern already used) and `clearAll` deletes `plays` and `search_history`. Verify `tracks()` honours all seven UI sort keys (title, artist, album, dateAdded, playCount, duration, year) in both directions with the existing tie-breakers, and that `year` and `duration_ms = 0` sort NULL/zero LAST in both directions (`ORDER BY (year IS NULL), year ASC|DESC`). Add tests for each.

`PlayEvent` (`lib/core/models/play_event.dart`): `class PlayEvent { final String trackId; final DateTime playedAt; final int listenedMs; final bool completed; const PlayEvent({...}); PlayEvent copyWith({int? listenedMs, bool? completed}); }`.

### 2. PlayRecorder (real, `lib/player/play_recorder.dart`)

Pure Dart, no Flutter, fully unit-tested. It decides when a play counts.
```dart
class PlayRecorder {
  PlayRecorder({
    required Future<int> Function(PlayEvent) insert,
    required Future<void> Function(int playId, int listenedMs, bool completed) update,
    DateTime Function()? now,
    Duration minListen = const Duration(seconds: 30),
    double minFraction = 0.5,
    Duration completedFloor = const Duration(seconds: 5),
  });
  /// One event per qualifying play, emitted when it qualifies. Broadcast.
  Stream<PlayEvent> get events;
  void start(String trackId, Duration duration); // begins a new session; finish()es the previous one
  void tick(Duration position, bool playing);    // called from the 200 ms position stream
  void completed();                              // the track reached its end naturally
  void finish();                                 // track switched, stopped or app disposing
  void dispose();
}
```
Rules (all tested):
- `listened` accumulates media-time deltas between consecutive ticks only when `playing` and `0 < delta <= 1 s`. Seeks (larger or negative jumps), pauses and buffering add nothing. Speed is ignored (media time).
- A play QUALIFIES when `listened >= need`, `need = duration > 0 ? min(minListen, duration * minFraction) : minListen` (30 s or 50 %, whichever first). Or when `completed()` is called and `listened >= completedFloor` (completion shortcut; a scrub to the last second does not count).
- On qualifying: call `insert(PlayEvent(trackId, now(), listened, completed))`, remember the returned id (a `Future<int>`; later updates await it), push on `events`. Insert errors are swallowed (a DB error must never interrupt playback).
- `finish()`: if the session qualified and `listened` or the completed flag changed since the insert, call `update(id, listened, completed)`. No-op otherwise. `completed()` sets the completed flag (and qualifies if not yet), then the next `finish()` writes it.
- Repeat-one: PlayerService calls `completed()` then `start(sameId, duration)` for the next loop, so each loop is its own play.
- Calls with no active session are ignored.

### 3. PlayerService hooks (`player_service.dart`)

```dart
PlayerService(this.downloads, this.repo, {AudioPlayer? player, PlayRecorder? recorder})
```
Default recorder: `PlayRecorder(insert: (e) => repo.recordPlay(e), update: (id, ms, c) => repo.updatePlay(id, listenedMs: ms, completed: c))`, with `Diagnostics.log` on errors.
- Remove the `repo.markPlayed` call from `_loadCurrent`. Wiring: in `_loadCurrent` before anything async call `_recorder.finish()`; after a successful `setAudioSource` call `_recorder.start(id, _player.duration ?? track.duration)`. The existing 200 ms position listener also calls `_recorder.tick(_player.position, _player.playing)`. `_onTrackCompleted` calls `_recorder.completed()` first (and in the repeat-one branch also `_recorder.start(...)` again after the seek). `_stopPlayback()`, `playQueue([])` and `dispose()` call `_recorder.finish()`. The `events` stream is exposed as `Stream<PlayEvent> get playEvents => _recorder.events;`.
- Tuning passthroughs (no persistence here; G persists):
```dart
Future<void> setSpeed(double v) => _player.setSpeed(v.clamp(0.5, 2.0).toDouble());
Future<void> setPitch(double v) => _player.setPitch(v.clamp(0.5, 2.0).toDouble());
Future<void> setSkipSilence(bool on) => _player.setSkipSilenceEnabled(on);
double get speed => _player.speed;
double get pitch => _player.pitch;
bool get skipSilence => _player.skipSilenceEnabled;
```
- Normalization hook. Volume is already `_fadeFactor * _sleepFactor` in `_applyVolume`; add a third factor `_normFactor` (default 1.0) multiplied in. 
```dart
/// Resolves a ReplayGain-style gain in dB for a track, or null when unknown (G supplies it).
typedef GainResolver = Future<double?> Function(Track track);
GainResolver? gainResolver;
bool _normalize = false;
Future<void> setNormalize(bool on);   // stores, recomputes for the current track, applies
```
After `setAudioSource` succeeds, `_loadCurrent` runs `unawaited(_updateNormalization(track, token))`: if `_normalize` and a resolver exists, `db = await resolver(track)` (errors become null), then only if `token == _loadToken`: `_normFactor = db == null ? 1.0 : min(1.0, pow(10, db / 20)).toDouble()`; else `_normFactor = 1.0`; then `_applyVolume()`. It only ever attenuates (never boosts, so no clipping).
- Bulk queue ops (one emit, one prefetch, order preserved):
```dart
void playNextAll(List<Track> tracks);   // inserts after the current track in the given order; if nothing is playing, same as playQueue(tracks)
void addAllToQueue(List<Track> tracks); // appends in the given order; if nothing is playing, same as playQueue(tracks)
```
Implement on top of the same index bookkeeping `playNext`/`addToQueue` use (keep `_order` consistent; shuffle-aware like the existing methods).
- Queue restore (no playback, no network):
```dart
/// Restores a saved queue paused. No-op unless the queue is empty and nothing is loaded.
/// The track loads (and seeks to [position]) when play() is first called.
Future<void> restoreQueue(List<Track> tracks, {required int index, Duration position = Duration.zero, bool shuffle = false, RepeatMode repeat = RepeatMode.off});
```
Sets `_queue`, `_current = index.clamp`, `_shuffle`, `_repeat`, `_buildOrder()`, `_pendingSeek = position`, emits. It must NOT call `_prefetchNext()`. `snapshot.position` returns `_pendingSeek` while `_loadedId == null && _pendingSeek != null`. `_loadCurrent` applies `_pendingSeek` (if > 0) with `await _player.seek(...)` after `setAudioSource` and before `_startPlayback()`, then clears it. `_pendingSeek` is cleared by `_resetNavigation()` (so next/previous/skipTo/playQueue never inherit it) and when the playing track is removed from the queue. `seek()` with nothing loaded but a current track stores `_pendingSeek` and emits instead of returning silently.

Tests (`player_service_test.dart`, using the existing fakes; update `FakeRepo` to implement `recordPlay` returning ids and `updatePlay`): a track played past the threshold produces exactly one `playEvents` event and one `recordPlay`; completion updates the row via `updatePlay`; `setSpeed(3)` clamps to 2.0; `playNextAll` order and `addAllToQueue` order with and without shuffle; `restoreQueue` leaves `playing == false`, nothing loaded, position equals the saved one, first `play()` loads the right track; `next()` after a restore does not apply the old position; normalization attenuates by a resolver value of -6 dB (factor about 0.501) and never exceeds 1.0 for +3 dB.

### 4. QueueStore (real, `lib/player/queue_store.dart`)
```dart
class SavedQueue { final List<String> ids; final int index; final Duration position; final bool shuffle; final RepeatMode repeat; const SavedQueue({...}); }
class QueueStore {
  QueueStore(this.prefs);
  final SharedPreferences prefs;
  static const idsKey = 'queue_ids';           // List<String>
  static const indexKey = 'queue_index';       // int, index into ids (logical order)
  static const positionKey = 'queue_position_ms';
  static const shuffleKey = 'queue_shuffle';
  static const repeatKey = 'queue_repeat';     // RepeatMode.index
  Future<void> saveQueue({required List<String> ids, required int index, required bool shuffle, required RepeatMode repeat});
  Future<void> savePosition(Duration position);
  SavedQueue? load();      // null when no ids; out-of-range index clamps to 0; unknown repeat index -> off
  Future<void> clear();
}
```
All methods swallow exceptions (log). Test with `SharedPreferences.setMockInitialValues`.

### 5. Skeleton files (create exactly these signatures; no-op bodies; each compiles and is covered by `test/skeleton3_test.dart`)

```dart
// lib/data/plays_dao.dart (A)
enum StatsPeriod { week, month, year, all }   // spans 7, 30, 365 days, unbounded
class StatsSummary { final int plays; final int listenedMs; final int distinctSongs; const StatsSummary(this.plays, this.listenedMs, this.distinctSongs); }
class TopSong { final Track track; final int plays; final int listenedMs; const TopSong(this.track, this.plays, this.listenedMs); }
class TopArtist { final String artist; final int plays; final int listenedMs; final String? coverPath; const TopArtist(this.artist, this.plays, this.listenedMs, this.coverPath); }
class TopChat { final int chatId; final String title; final int plays; final int listenedMs; const TopChat(this.chatId, this.title, this.plays, this.listenedMs); }
class HistoryEntry { final int playId; final Track track; final DateTime playedAt; final int listenedMs; final bool completed; const HistoryEntry(...); }
class PlaysDao {
  PlaysDao(this.repo, {DateTime Function()? now});
  final LibraryRepository repo;
  Future<StatsSummary> summary(StatsPeriod p) async => const StatsSummary(0, 0, 0);
  Future<List<TopSong>> topSongs(StatsPeriod p, {int limit = 10}) async => const [];
  Future<List<TopArtist>> topArtists(StatsPeriod p, {int limit = 10}) async => const [];
  Future<List<TopChat>> topChats(StatsPeriod p, {int limit = 5}) async => const [];
  /// Newest first. [beforePlayId] pages: only rows with id < it.
  Future<List<HistoryEntry>> history({int limit = 100, int? beforePlayId}) async => const [];
  Future<void> deletePlay(int playId) async {}
  Future<void> clearHistory() async {}
}

// lib/data/home_dao.dart (B)
class HomeDao {
  HomeDao(this.repo, {DateTime Function()? now});
  final LibraryRepository repo;
  Future<List<Track>> quickPicks({int limit = 20}) async => const [];
  Future<List<Track>> recentlyPlayed({int limit = 20}) async => const [];
  Future<List<Track>> mostPlayed({int limit = 20, Duration window = const Duration(days: 30)}) async => const [];
  Future<List<Track>> forgottenFavorites({int limit = 20, Duration quiet = const Duration(days: 30)}) async => const [];
  Future<List<Track>> recentlyAdded({int limit = 20}) async => const [];
}

// lib/data/search_history_dao.dart (F)
class SearchHistoryDao {
  SearchHistoryDao(this.repo);
  final LibraryRepository repo;
  Future<List<String>> recent({int limit = 8}) async => const [];   // newest first
  Future<void> record(String query) async {}                          // trims; ignores < 2 chars; upsert used_at; keeps newest 30
  Future<void> remove(String query) async {}
  Future<void> clear() async {}
}

// lib/player/playback_tuning.dart (G)
class TuningSettings {
  const TuningSettings({this.speed = 1.0, this.pitch = 1.0, this.skipSilence = false, this.normalize = false});
  final double speed, pitch; final bool skipSilence, normalize;
  static const defaults = TuningSettings();
  bool get isDefault => this == defaults;   // implement == / hashCode
  TuningSettings copyWith({double? speed, double? pitch, bool? skipSilence, bool? normalize});
}
class PlaybackTuning {
  PlaybackTuning(this.prefs, this.player);
  final SharedPreferences prefs; final PlayerService player;
  TuningSettings get settings => TuningSettings.defaults;
  Stream<TuningSettings> get stream => const Stream.empty();
  Future<void> applySaved() async {}                 // called once from main, before any track loads
  Future<void> update(TuningSettings s) async {}
  Future<void> reset() async {}
}

// lib/backup/backup_service.dart (I)
class BackupSummary { final int playlists, playlistTracks, plays, searches, favorites, settings, lyricsOffsets; const BackupSummary({...all default 0}); }
abstract class BackupFiles {                         // the SAF seam, faked in tests
  Future<String?> save(String suggestedName, Uint8List bytes);   // returns a display name/URI, null if the user cancelled
  Future<Uint8List?> open();                                      // null if the user cancelled
}
class ChannelBackupFiles implements BackupFiles { /* skeleton: save/open return null */ }
class BackupService {
  BackupService(this.repo, this.prefs, {DateTime Function()? now});
  final LibraryRepository repo; final SharedPreferences prefs;
  Future<Uint8List> buildBackup() async => Uint8List(0);
  Future<BackupSummary> inspect(Uint8List bytes) async => throw UnimplementedError();   // throws FormatException on bad files
  Future<BackupSummary> restore(Uint8List bytes) async => throw UnimplementedError();
  String suggestedFileName() => 'tg-music-backup.tgmbackup';
}
```
Selection, appearance and sort/filter state are small and shared by P0b wiring, so P0a implements them **for real** (prefs-backed where noted):
```dart
// lib/state/selection_providers.dart (D owns afterwards)
class SelectionState {
  const SelectionState({this.scope, this.ids = const {}, this.visible = const []});
  final String? scope;           // 'songs' | 'group' ...; null = not selecting
  final Set<String> ids;         // selected track ids
  final List<Track> visible;     // the list on screen, in display order
  bool get active => scope != null;
  List<Track> get selectedTracks => [for (final t in visible) if (ids.contains(t.id)) t];  // display order
}
class SelectionNotifier extends Notifier<SelectionState> {
  void start(String scope, List<Track> visible, String firstId);  // replaces any other scope's selection
  void toggle(String id);          // removing the last id leaves selection mode (clear())
  void selectAll();                // ids = all visible
  void updateVisible(List<Track> visible);  // library changed: prune ids not visible; empty ids -> clear()
  void clear();
}
final selectionProvider = NotifierProvider<SelectionNotifier, SelectionState>(SelectionNotifier.new);

// lib/state/appearance_providers.dart (E owns afterwards)
enum PlayerBackgroundStyle { standard, gradient, blur }   // labels: Default, Gradient, Blur
const playerBackgroundPrefKey = 'player_background';       // enum name; unknown/missing -> standard
const blackThemePrefKey = 'black_theme';                   // bool; default false
final playerBackgroundProvider = NotifierProvider<PlayerBackgroundNotifier, PlayerBackgroundStyle>(...);  // .set(style)
final blackThemeProvider = NotifierProvider<BlackThemeNotifier, bool>(...);                                // .set(bool)

// lib/state/sort_filter_providers.dart (F owns afterwards)
class TrackListPrefs {
  const TrackListPrefs({this.sort = TrackSort.title, this.descending = false, this.favoritesOnly = false, this.downloadedOnly = false});
  final TrackSort sort; final bool descending, favoritesOnly, downloadedOnly;
  TrackListPrefs copyWith({...}); LibraryQuery applyTo(LibraryQuery base);   // base.copyWith(sort:, descending:, favoritesOnly:, downloadedOnly:)
  // == / hashCode
}
/// Family key = scope: 'songs' or 'group:<GroupField.name>'. In memory only in wave 1 (F adds persistence).
final trackListPrefsProvider = NotifierProvider.family<TrackListPrefsNotifier, TrackListPrefs, String>(...);  // .set(TrackListPrefs)
const uiSortKeys = <TrackSort>[TrackSort.title, TrackSort.artist, TrackSort.album, TrackSort.dateAdded, TrackSort.playCount, TrackSort.duration, TrackSort.year];
final searchHistoryDaoProvider = Provider<SearchHistoryDao>(...);
final recentSearchesProvider = FutureProvider.autoDispose<List<String>>((ref) => ref.watch(searchHistoryDaoProvider).recent());
```
Remaining provider skeletons (bodies as simple as possible, final names):
- `lib/state/stats_providers.dart` (A): `playsDaoProvider`, `statsPeriodProvider` (NotifierProvider<…, StatsPeriod>, default `month`), `statsSummaryProvider`, `topSongsProvider`, `topArtistsProvider`, `topChatsProvider` (each `FutureProvider.autoDispose`, watch `statsPeriodProvider` and `libraryVersionProvider`), `historyProvider` (FutureProvider.autoDispose<List<HistoryEntry>>, first page).
- `lib/state/home_providers.dart` (B): `homeDaoProvider` and `quickPicksProvider`, `recentlyPlayedProvider`, `mostPlayedProvider`, `forgottenFavoritesProvider`, `recentlyAddedProvider` (`FutureProvider.autoDispose<List<Track>>`, each watches `libraryVersionProvider`).
- `lib/state/queue_providers.dart` (C): `queueStoreProvider`, `queuePersistenceProvider`. `QueuePersistence` skeleton lives in `lib/player/queue_persistence.dart` (C): `QueuePersistence({required PlayerService player, required QueueStore store, required LibraryRepository repo})` with `Future<void> restore() async {}`, `void start() {}`, `void dispose() {}`.
- `lib/state/tuning_providers.dart` (G): `playbackTuningProvider` (`Provider<PlaybackTuning>`, overridden in main with the instance) and `tuningSettingsProvider` (StreamProvider that yields `tuning.settings` then `tuning.stream`, the same pattern as `eqSettingsProvider`).
- `lib/state/backup_providers.dart` (I): `backupFilesProvider` (`Provider<BackupFiles>` returning `ChannelBackupFiles()`), `backupServiceProvider`.
- `lib/state/lyrics_providers.dart` is H's; P0a does not touch it.

### 6. Startup (`main.dart`, `background.dart`)
`main.dart`, after the existing `effects.attach(audioPlayer)`: `final tuning = PlaybackTuning(prefs, player); unawaited(tuning.applySaved());` and the override `playbackTuningProvider.overrideWithValue(tuning)`. Keep everything else.

`background.dart` (inside the existing `ready` branch, keep the existing lines):
```dart
final queue = ref.read(queuePersistenceProvider);            // C
unawaited(queue.restore().whenComplete(queue.start));        // start() only AFTER restore, so the empty startup queue never overwrites the saved one
ref.onDispose(queue.dispose);
```

### 7. Kotlin skeleton
`BackupChannel.kt` (package `com.amirhosin.tg_music`): `class BackupChannel(private val activity: Activity) { fun register(m: BinaryMessenger) { MethodChannel(m, "com.amirhosin.tg_music/backup").setMethodCallHandler { _, result -> result.notImplemented() } }  fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean = false }`. `MainActivity.kt`: keep every existing line; add `private lateinit var backup: BackupChannel`, in `configureFlutterEngine` `backup = BackupChannel(this); backup.register(flutterEngine.dartExecutor.binaryMessenger)`, and
```kotlin
override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    if (!backup.onActivityResult(requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data)
}
```
(add the `android.app.Activity` / `Intent` imports as needed; `Intent` is already imported.)

### Tests (P0a)
- `migration_v3_test.dart`: temp-file DB; build a v2 database by hand (copy the CURRENT v2 DDL verbatim into the test: v1 tables + `downloaded_at` + `_createV2Tables` statements; insert 2 tracks, one with `last_played`, one lyrics row; `version: 2`), reopen through `LibraryRepository.open(path:)`, assert `plays`, `search_history` exist, `lyrics.offset_ms` exists with default 0 on the old row, one backfilled play for the track with `last_played` and none for the other, indexes exist, old rows intact. A second case upgrades a v1 file straight to v3. A third opens a fresh DB and checks `offset_ms` is present exactly once.
- `library_repository_test.dart` additions: `recordPlay` inserts, bumps `play_count`/`last_played`, notifies; `updatePlay` changes only the row; `tracksByIds` order and omission and >500 ids; `removeSourceChat` removes that chat's plays only; `clearAll` empties plays and search_history; sort order tests for all seven keys both directions, nulls last for year.
- `play_recorder_test.dart` (fake clock, fake insert/update): 30 s rule; 50 % rule on a 40 s track (qualifies at 20 s); unknown duration uses 30 s; seek jump adds nothing; pause adds nothing; completed shortcut needs 5 s; one event per session; repeat-one loop gives two events; `finish()` writes final numbers once; insert failure does not throw.
- `queue_store_test.dart`, `selection_providers_test.dart` (start/toggle last id clears/selectAll/updateVisible prune/scope switch), `skeleton3_test.dart` (construct every skeleton with fakes).
- Player tests as in section 3.

### Acceptance (P0a)
`flutter analyze lib/data lib/player lib/state lib/core lib/main.dart lib/backup test/data test/player test/state` clean; its tests pass; app behavior unchanged except: play counts now bump at qualification, not at load.

---

## P0b: UI hooks and stub screens

Owns: `lib/ui/screens/home_screen.dart`, `songs_tab.dart`, `group_detail_screen.dart`, `now_playing_screen.dart`, `settings_screen.dart`, `lib/ui/app.dart`, `lib/ui/widgets/track_tile.dart`, `lib/ui/theme/app_theme.dart` (add `toBlack` stub only), every stub file below, `test/ui/phase2_hooks_test.dart` (update), `test/ui/phase3_hooks_test.dart` (new). Runs in parallel with P0a using only names fixed in this spec; run the final analyze after P0a reports done (if a P0a name is missing, wait, do not create it).

### Stub files (valid minimal body; the wave 2 owner replaces it wholesale)
| Stub | Signature | Body owner |
|------|-----------|------------|
| `lib/ui/screens/home_tab.dart` | `class HomeTab extends ConsumerWidget` (`MessageView` icon `Icons.home_outlined`, "Nothing here yet") | B |
| `lib/ui/screens/stats_screen.dart` | `class StatsScreen extends ConsumerWidget` (Scaffold, AppBar "Listening stats") | A |
| `lib/ui/screens/history_screen.dart` | `class HistoryScreen extends ConsumerWidget` (Scaffold, AppBar "Play history") | A |
| `lib/ui/screens/backup_screen.dart` | `class BackupScreen extends ConsumerStatefulWidget` (Scaffold, AppBar "Backup and restore") | I |
| `lib/ui/widgets/selection_bar.dart` | `class SelectionTopBar extends ConsumerWidget implements PreferredSizeWidget` (64 dp tall; stub renders `SizedBox(height: 64)`) | D |
| `lib/ui/widgets/player_background.dart` | `class PlayerBackground extends ConsumerWidget { const PlayerBackground({super.key, required this.track, required this.child}); final Track track; final Widget child; }` stub paints exactly today's Now Playing gradient (`primaryContainer` alpha 0.55 to `surface`, top to bottom) behind `child` | E |
| `lib/ui/widgets/appearance_dialogs.dart` | `Future<void> showPlayerBackgroundDialog(BuildContext, WidgetRef)` (stub: a `SimpleDialog` with the three styles that calls `playerBackgroundProvider.notifier.set`; E restyles) | E |
| `lib/ui/widgets/sort_filter_bar.dart` | **real** (see below) | F |
| `lib/ui/widgets/recent_searches.dart` | `class RecentSearches extends ConsumerWidget { const RecentSearches({super.key, required this.onPick}); final ValueChanged<String> onPick; }` stub returns `SizedBox.shrink()` | F |
| `lib/ui/widgets/playback_tuning_button.dart` | `class PlaybackTuningButton extends ConsumerWidget` (`IconButton` `Icons.tune_rounded`, tooltip "Playback speed and tuning", onPressed calls `showPlaybackTuningSheet`) | G |
| `lib/ui/widgets/playback_tuning_sheet.dart` | `Future<void> showPlaybackTuningSheet(BuildContext, WidgetRef)` (stub: modal bottom sheet with title "Playback tuning") | G |

### Tab bar (`home_screen.dart`)
New order, five destinations: **Home, Songs, Artists, Albums, Playlists** (icons: `Icons.home_outlined/home_rounded`, `music_note_outlined/rounded`, keep the existing Artists and Albums icons, `queue_music_outlined/rounded`). Home is index 0 and the initial selection. Artists and Albums (with its existing Albums/Genres segment) stay exactly as today. Chats leaves the bar: add a "Chats" row at the top of Settings (icon `forum_rounded`, subtitle "Choose which chats to pull music from") that pushes a new `ChatsScreen` (Scaffold + AppBar "Chats" wrapping the existing `ChatsTab` body, with its add/sync actions in the AppBar). Any code that switched the bar to the Chats tab (e.g. empty-library prompts, first-run flow) must now push `ChatsScreen` instead: grep for the Chats tab index. The song search bar shows only on index 1 (Songs). Update `_titles`, the `IndexedStack` children and the rail.

Selection integration in `HomeScreen`: watch `selectionProvider.select((s) => s.active)`; while active, replace the title row (title + Settings button) with `SelectionTopBar()` (the search bar and sync banner hide too); wrap the scaffold in `PopScope(canPop: !active, onPopInvokedWithResult: (didPop, _) { if (!didPop) clear(); })`; selecting another tab calls `selectionNotifier.clear()`.

`_SongSearch` hooks: when `controller.text.trim().isEmpty` the suggestions builder returns `[RecentSearches(onPick: (q) => controller.text = q)]` instead of an empty list; when a result is tapped, call `ref.read(searchHistoryDaoProvider).record(text)` (fire and forget) before playing.

### Songs tab (`songs_tab.dart`)
- Remove the private `_Toolbar`; the first child of the column is `const SortFilterBar(scope: 'songs')`. The query is `ref.watch(trackListPrefsProvider('songs')).applyTo(const LibraryQuery()).copyWith(chatIds: ref.watch(_effectiveChatIdsProvider))` (keep the chat-filter logic exactly as the chat-filter worker left it). Remove `songsQueryProvider` from `providers.dart`.
- Selection: rows get `selectionMode: selection.active && selection.scope == 'songs'` and `selected: selection.ids.contains(track.id)`. `onLongPress`: if not selecting, `selectionNotifier.start('songs', list, track.id)` plus `HapticFeedback.selectionClick()`; if selecting, toggle. `onTap`: while selecting toggles, else plays as today. `onMore` stays `showTrackActions` (hidden by `TrackTile` while selecting). Call `selectionNotifier.updateVisible(list)` from a post-frame callback whenever `list` changes while selecting. Hide the Shuffle FAB while selecting.

### Group detail (`group_detail_screen.dart`)
Same selection wiring with scope `'group'` over its track list (rows, long press, hide Play/Shuffle row's FAB-like controls only if they overlap; keep them). While selecting, `appBar` is `PreferredSize(preferredSize: Size.fromHeight(64 + MediaQuery.paddingOf(context).top), child: const SelectionTopBar())` and a `PopScope` clears selection first. Add `SortMenuButton(scope: 'group:${field.name}')` to the app bar actions (before the existing overflow menu) and build the track query from `trackListPrefsProvider('group:${field.name}').applyTo(libraryQueryForGroup(field, groupKey))` (favorites/downloaded flags from that provider are ignored here: apply only `sort` and `descending`, via `base.copyWith(sort:, descending:)`).

### `SortFilterBar` and `SortMenuButton` (`sort_filter_bar.dart`, real in wave 1)
Move today's toolbar code from `songs_tab.dart` verbatim into `class SortFilterBar extends ConsumerWidget { const SortFilterBar({super.key, required this.scope}); }`, reading and writing `trackListPrefsProvider(scope)` instead of `songsQueryProvider` (behavior identical). Extract the sort popup + direction `IconButton` into `class SortMenuButton extends ConsumerWidget { const SortMenuButton({super.key, required this.scope}); }` (an `Icons.sort` popup of `uiSortKeys` with `CheckedPopupMenuItem`, followed by the direction toggle as a second `IconButton`). F redesigns both later.

### `TrackTile` (`track_tile.dart`)
Add `final bool selectionMode; final bool selected;` (defaults false). When `selectionMode`: hide the More button and trailing status except duration; draw the 52 dp cover with a 24 dp check badge at its bottom-end corner (`Icons.check_circle` in `primary` with a `surface` ring when selected, `Icons.circle_outlined` in `onSurfaceVariant` when not); the row `Material` color is `secondaryContainer` when selected; `Semantics(selected: selected)`. Not selecting: pixel-identical to today.

### Now Playing (`now_playing_screen.dart`)
Keep the status line and error container slots exactly as the gesture worker left them. Changes: (1) the `Scaffold` becomes `PlayerBackground(track: track, child: Scaffold(backgroundColor: Colors.transparent, appBar: ..., body: SafeArea(...)))`, i.e. the `DecoratedBox` gradient is removed from the body and the background widget sits behind the whole screen including the app bar; (2) `actions: const [SizedBox(width: 56, child: PlaybackTuningButton())]` replaces the empty `SizedBox(width: 56)` spacer so the centered title stays centered; (3) no other change (the secondary controls row already holds shuffle, repeat, lyrics, sleep timer).

### Settings (`settings_screen.dart`)
Add three groups in the existing grouped-container style, in this order after "Storage" and before the Music sources group:
- **Appearance**: "Player background" (`Icons.wallpaper_rounded`; subtitle "Default" / "Gradient" / "Blur" from `playerBackgroundProvider`; opens `showPlayerBackgroundDialog`), "Pure black theme" (`SwitchListTile`, `Icons.contrast_rounded`, subtitle "Darker surfaces in dark mode (saves power on OLED)"; value `blackThemeProvider`).
- **Listening**: "Listening stats" (`Icons.insights_rounded`, pushes `StatsScreen`), "Play history" (`Icons.history_rounded`, pushes `HistoryScreen`).
- **Data**: "Backup and restore" (`Icons.settings_backup_restore_rounded`, subtitle "Playlists, history and settings", pushes `BackupScreen`).
Existing rows untouched.

### App (`app.dart`, `app_theme.dart`)
`App` becomes a `ConsumerWidget`; `darkTheme: AppTheme.build(ref.watch(blackThemeProvider) ? AppTheme.toBlack(dark) : dark)`. In `app_theme.dart` add `static ColorScheme toBlack(ColorScheme dark) => dark;` (E fills it).

### Tests (`phase3_hooks_test.dart`, update `phase2_hooks_test.dart`)
Home shows five destinations (Home, Songs, Artists, Albums, Playlists), Home selected; Settings has a Chats row that opens ChatsScreen; the empty-library prompt opens ChatsScreen; the Songs tab shows the search bar and Home does not; long-press on a song row (override `libraryTracksProvider` with two tracks) starts selection, shows the check badge and replaces the title row; tapping the last selected row ends selection; system back clears selection first; Settings shows the three new groups and each row opens its stub; Now Playing shows the tune button (override `playerStateProvider` with a one-track snapshot); no overflow at 360 dp and text scale 1.3 for Home, Settings and Now Playing.

### Acceptance (P0b)
Analyze clean for `lib/ui test/ui`; hooks tests pass; every new control is reachable and opens its stub; app looks and behaves as before apart from the tab change, the tune button and the new settings rows.

---

## A: Play history and stats

Owns: `lib/data/plays_dao.dart`, `lib/state/stats_providers.dart`, `lib/ui/screens/stats_screen.dart`, `lib/ui/screens/history_screen.dart`, `test/data/plays_dao_test.dart`, `test/ui/stats_history_test.dart`.

### DAO (all queries on `repo.database`; `now` injectable)
Period start = `now - span` (week 7 d, month 30 d, year 365 d, all none), compared with `played_at`. Duplicate copies of one song (same `LibraryRepository.songKeySql`) are ONE song: join `plays p JOIN tracks t ON t.id = p.track_id`, `GROUP BY LibraryRepository.songKeySql`; rows whose track no longer exists are excluded.
- `summary(p)`: `plays = COUNT(*)`, `listenedMs = SUM(listened_ms)`, `distinctSongs = COUNT(DISTINCT songKey)`.
- `topSongs(p, limit)`: per song `COUNT(*) AS plays, SUM(listened_ms) AS ms`, representative track = the row with the latest `played_at` (use bare-column-with-MAX(played_at)); order by `plays DESC, ms DESC, MAX(played_at) DESC`. Songs with only backfilled rows (all `listened_ms = 0`) still count.
- `topArtists(p, limit)`: group by `t.artist COLLATE NOCASE`, exclude `Track.unknownArtist`; order by `ms DESC, plays DESC`; `coverPath` = the cover of the most played song of that artist (first non-null).
- `topChats(p, limit)`: group by `t.chat_id`, title from `source_chats` (skip chats that are no longer sources); order by `plays DESC`.
- `history({limit, beforePlayId})`: `ORDER BY p.id DESC LIMIT ?` (id order equals time order), join tracks, build `HistoryEntry`.
- `deletePlay(id)`: transaction: delete the row, `UPDATE tracks SET play_count = MAX(play_count - 1, 0)` for its track, then recompute `last_played` as the max remaining `played_at` or NULL; `repo.notifyChanged()`.
- `clearHistory()`: transaction: `DELETE FROM plays; UPDATE tracks SET play_count = 0, last_played = NULL`; notify.

### Stats screen (`StatsScreen`)
Large title row "Listening stats" (AppBar). Below it a single-select row of 4 `ChoiceChip`s (stadium, 48 dp): This week, This month, This year, All time (`statsPeriodProvider`, default month). Content as a `ListView` with 16 dp gutters:
1. Summary card (`secondaryContainer`, 28 dp radius): Display Small total time via a new local helper `formatListeningTime(int ms)` ("12 h 34 min", under an hour "34 min", under a minute "45 s", zero "0 min"; put it in `stats_screen.dart` and unit test it), label "Time listened", and a Body Medium line "N plays · M songs".
2. "Top songs" (up to 10), "Top artists" (up to 10), "Top chats" (up to 5): section header Title Medium, rows 56 dp: rank number (Label Large, tabular, 24 dp wide), 40 dp cover (`CoverArt`, radius `Corners.m`) for songs and artists (artists use the cover path or the tonal placeholder with `Icons.person_outline`; chats use `Icons.forum_outlined`), title (Title Medium) + subtitle (artist for songs; "N plays" otherwise), trailing a plays count (Label Large, tabular) and under the row a 4 dp rounded proportion bar (`primary` on `surfaceContainerHigh`, width = value / first value of the list). Tapping a song plays it as a one-item queue and tapping an artist opens `GroupDetailScreen(field: GroupField.artist, ...)`; long-pressing a song opens `showTrackActions`.
3. Skeleton rows while loading. Empty state (no plays in the period): 48 dp `Icons.insights_outlined`, "No listening yet", "Songs you play for 30 seconds show up here." (for a non-All period add TextButton "Show all time" that selects All).

### History screen (`HistoryScreen`)
AppBar "Play history" with an overflow action "Clear history" (confirm dialog, error-colored confirm; snackbar "History cleared"). Body: `ListView.builder` of rows grouped under day headers ("Today", "Yesterday", then `2026-10-12` style dates; Label Large, `onSurfaceVariant`), each row a `TrackTile` (`trailing`: the time of day `HH:mm`, tabular) that plays that song (one-item queue) on tap and opens `showTrackActions` from a long press and More. Swipe end-to-start (`Dismissible`, error container background, `Icons.delete_outline`) calls `deletePlay` and shows a snackbar "Removed from history" with no undo. Pagination: first page 100, load the next page (`beforePlayId` = last id) when scrolled within 600 px of the end; the bottom shows an `ExpressiveLoader` only while loading more. Empty state: `Icons.history_rounded`, "No history yet", "Songs you listen to appear here."

### Tests
DAO (fake `now`): period boundaries (a play 8 days ago is in month not week), duplicate-copy collapse, ordering and tie-breaks, unknown artist excluded, deleted source chat excluded, `deletePlay` decrements `play_count` (never below 0) and fixes `last_played`, `clearHistory` resets, history paging with `beforePlayId`. Pure: `formatListeningTime`. Widget: stats empty state and chips switch the period (override the DAO providers), history day grouping and swipe-to-delete.

### Acceptance
Play a song for 35 s, it appears at the top of History and in Top songs for every period; deleting it removes it from both; the stats screen shows no overflow at 360 dp and scale 1.3; analyze/tests green.

---

## B: Home tab sections

Owns: `lib/data/home_dao.dart`, `lib/state/home_providers.dart`, `lib/ui/screens/home_tab.dart`, `lib/ui/widgets/home_carousel.dart` (new), `test/data/home_dao_test.dart`, `test/ui/home_tab_test.dart`.

### DAO
All lists collapse duplicate copies with `LibraryRepository.songKeySql` and return the representative `Track` (the most recently played copy for play-based lists, the earliest added copy for Recently added). `now` is injectable. Every list returns at most `limit` tracks.
- `recentlyPlayed`: `SELECT t.*, MAX(p.played_at) AS at FROM plays p JOIN tracks t ON t.id = p.track_id GROUP BY songKey ORDER BY at DESC LIMIT ?`.
- `mostPlayed(window)`: plays with `played_at >= now - window`, per song `COUNT(*) AS n`, order `n DESC, MAX(played_at) DESC`.
- `forgottenFavorites(quiet)`: songs that HAVE plays but none with `played_at >= now - quiet`: `GROUP BY songKey HAVING MAX(p.played_at) < :cutoff`, ordered by `MAX(t.favorite) DESC, SUM(p.listened_ms) DESC, COUNT(*) DESC, MAX(p.played_at) DESC` (favorites first, then by total play time; ties by count and recency).
- `recentlyAdded`: tracks ordered by `date_added DESC`, collapsed.
- `quickPicks`: build three candidate lists: L1 the 10 most recently played songs, L2 the 10 most played songs in the last 7 days, L3 the 10 most played songs overall. Score per song = number of lists containing it + 0.5 if favorite; sort by score DESC then `last_played` DESC; dedupe; take `limit`. No filler: a user with no plays gets an empty list.

### Providers
Already declared by P0a; B fills them: each `FutureProvider.autoDispose` calls its DAO method and watches `libraryVersionProvider` (a qualified play notifies the repository, so sections refresh by themselves).

### Home tab (`HomeTab`)
A `RefreshIndicator` (invalidates the five providers) over a `ListView`. Sections in this order, each shown only when non-empty: **Quick picks, Recently played, Most played, Forgotten favorites, Recently added**. Section header row: Title Medium text (16 dp start gutter), and for Recently played a trailing `TextButton` "History" pushing `HistoryScreen`; for Most played a trailing `TextButton` "Stats" pushing `StatsScreen`. Carousel (`HomeCarousel({required String title, required List<Track> tracks, required void Function(int index) onPlay, Widget? trailing})`): horizontal `ListView` 208 dp tall with 16 dp gutters and 12 dp gaps; each item is a 140 dp wide column: `CoverArt(size: 140, radius: Corners.lg)` (placeholder when no cover), title (Title Small, 1 line), artist (Body Medium, `onSurfaceVariant`, 1 line), with an equalizer glyph over the cover for the currently playing track (same visual as `TrackTile`), whole item is a 48 dp+ tap target with `Semantics(label: 'Play <title> by <artist>')`. Tap plays that section as a queue starting at the item (`playQueue(list, startIndex: i)`); long-press opens `showTrackActions`. No cards around items (flat, per DESIGN.md).
- Loading: skeleton carousels (three `SurfaceContainerHigh` rounded blocks per section for the first two sections only), no spinner.
- New user, library has songs but there are no plays: show only Recently added, preceded by a one-line hint container (`surfaceContainerLow`, 16 dp radius, `Icons.play_circle_outline`, "Play something and your picks show up here").
- Library empty: `MessageView` `Icons.library_music_outlined`, "No songs yet", "Choose the chats that contain your music.", FilledButton.tonal "Choose chats" opening `ChatPickerScreen`.
- Bottom padding 16 dp (the mini player sits in the bottom bar).

### Tests
DAO with in-memory repo and a fixed clock: recently played order and collapse; most played window; forgotten favorites includes a song played only 40 days ago, excludes one also played yesterday and one never played, favorites rank first; quick picks scoring example; recently added order; limits. Widget: empty library state, plays-less state shows only Recently added plus the hint, all five sections present with fake providers, tapping an item calls `playQueue` with the right start index (use a recording fake `PlayerService` like the existing UI tests), no overflow at 360 dp and scale 1.3.

### Acceptance
New install: hint + Recently added; after a few plays Recently played and Quick picks appear; a song played 31 days ago and not since shows under Forgotten favorites; analyze/tests green.

---

## C: Persistent queue

Owns: `lib/player/queue_persistence.dart`, `lib/state/queue_providers.dart`, `test/player/queue_persistence_test.dart`. (`QueueStore`, `PlayerService.restoreQueue` and the startup call are P0a's and already exist.)

### Behavior
```dart
class QueuePersistence {
  QueuePersistence({required PlayerService player, required QueueStore store, required LibraryRepository repo, Duration debounce = const Duration(seconds: 1), Duration positionEvery = const Duration(seconds: 10)});
  Future<void> restore();   // called once at startup
  void start();             // called after restore() completes (background.dart already does this)
  void dispose();
}
```
- `restore()`: `saved = store.load()`; if null or the player already has a queue (`player.snapshot.queue.isNotEmpty`) return. Resolve `repo.tracksByIds(saved.ids)` (one call; the repository chunks). Unknown ids are dropped; the restored index is the position of the originally current id in the resolved list (if that track vanished use the nearest following survivor, else 0; empty result clears the store and returns). Then `player.restoreQueue(tracks, index:, position: saved.position, shuffle:, repeat:)`. The player stays PAUSED, nothing is downloaded, `Diagnostics.log('queue', 'restored N tracks')`. Wrap in try/catch: a failure must never block startup.
- `start()`: subscribe to `player.snapshots`. Structural state = (identity-compared queue list contents by track id, index, shuffle, repeat). When it changes, schedule a debounced `store.saveQueue` (1 s, reset on each change so a burst of queue edits writes once). Position: while `playing`, `store.savePosition` every `positionEvery`; also immediately when playback pauses and when the current track changes (position 0). Never write on every position tick.
- The initial empty startup queue must never overwrite the saved one: only clear the store (`store.clear()`) when the snapshot queue becomes empty AFTER this session has seen a non-empty queue (log out and `playQueue([])` therefore clear it).
- Save ids in logical queue order (not play order); index is the logical index of the current track.

### Tests
Fake `QueueStore` over mock prefs, fake player exposing a snapshot stream and recording `restoreQueue`, in-memory repo: restore resolves and drops missing ids and re-maps the index; restore does nothing when the player already has a queue; restore of an all-missing queue clears the store; debounce writes once for five rapid changes (use `fakeAsync`); position written every 10 s only while playing and on pause; the startup empty snapshot does not clear; clearing after a non-empty session does; restore failure is swallowed.

### Acceptance
Queue 50 songs, play song 7 to 1:12, kill the app, reopen: Mini player shows song 7 paused, Now Playing seek bar at 1:12, "Up next" shows the rest, shuffle/repeat as before; pressing play resumes at 1:12 (streams or downloads on demand, may buffer); log out clears it. Analyze/tests green.

---

## D: Multi-select and queue actions

Owns: `lib/ui/widgets/selection_bar.dart`, `lib/state/selection_providers.dart` (extend only if needed), `lib/ui/widgets/track_actions.dart`, `test/ui/selection_test.dart`, `test/ui/track_actions_test.dart`.

### SelectionTopBar
`SelectionTopBar extends ConsumerWidget implements PreferredSizeWidget`, `preferredSize = Size.fromHeight(64)`. A `Material` of `secondaryContainer` color, 64 dp tall, content in a `Row`. On Home it replaces the title row, which already sits inside the screen's `SafeArea`. In group detail it is the `appBar`, where the status bar is NOT inset for it, so build it as `Material(child: SafeArea(bottom: false, child: SizedBox(height: 64, child: Row(...))))` and report `preferredSize` as `64 + MediaQuery.paddingOf(context).top` computed with a `LayoutBuilder`-free approach: make `preferredSize` a constant `Size.fromHeight(64)` and give the group-detail call site (`appBar: PreferredSize(preferredSize: Size.fromHeight(64 + MediaQuery.paddingOf(context).top), child: const SelectionTopBar())`), which P0b already writes that way. Verify at 360 dp that the status bar does not overlap.
Contents, in order: close `IconButton` (`Icons.close_rounded`, tooltip "Cancel selection", clears), the count (`'$n selected'`, Title Medium, `Expanded`, 1 line, tabular figures, `Semantics(liveRegion: true)`), **Select all** (`Icons.select_all_rounded`, tooltip "Select all"; toggles to `Icons.deselect_rounded` "Deselect all" when everything is selected), **Play** (`Icons.play_arrow_rounded`), **Add to playlist** (`Icons.library_add_outlined`), and an overflow `PopupMenuButton` (`Icons.more_vert`) with **Play next**, **Add to queue**, **Save to phone**. Five 48 dp buttons plus the count fit at 360 dp and scale 1.3 (the count ellipsizes). All foreground uses `onSecondaryContainer`.
Actions use `selection.selectedTracks` (display order). After a successful action, clear the selection and show a floating snackbar:
- Play: `player.playQueue(selected, startIndex: 0)` (does not touch shuffle); snackbar none.
- Play next: `player.playNextAll(selected)`; "Will play 12 songs next" (singular "Will play next").
- Add to queue: `player.addAllToQueue(selected)`; "Added 12 songs to the queue".
- Add to playlist: `await showAddToPlaylistSheet(context, ref, selected)` (existing from Phase 2); clear the selection after the sheet closes.
- Save to phone: `exportTracksWithUi(context, ref, selected, label: '12 songs')` (existing); clear selection immediately.
All actions are disabled (null `onPressed`) when `selected` is empty (cannot happen via normal flow, still guard). Capture `ScaffoldMessenger`/`Navigator` before awaiting.

### Track sheet (`track_actions.dart`)
Play next and Add to queue already exist and work for every `showTrackActions` caller (Songs, group detail, playlist detail, search results, Now Playing more button). Audit that every `TrackTile` with an `onMore` in `lib/ui` routes to `showTrackActions` (list the findings in your report; do not edit files you do not own: a missing call in a file you do not own is reported). Change the sheet: replace the first three rows (Play next, Add to queue, Add to playlist) with a **quick-action row** of three equal `FilledButton.tonal`-style tiles (icon above a Label Large caption, 72 dp tall, 12 dp gaps, 16 dp gutters, `secondaryContainer`, each a 48 dp+ target with Semantics label) calling the same code; every other row stays. Row order afterwards: quick actions, Favorite, Download, Save to phone, Lyrics, Go to artist, Go to album.

### Tests
Widget tests with fake `PlayerService` recording calls: bar shows count, Select all selects all visible and toggles label, Play passes tracks in display order not tap order, Play next / Add to queue call the bulk methods and show the right snackbar text, actions clear the selection, close clears, bar fits at 360 dp scale 1.3. Sheet: quick row has three tiles and tapping each calls the right method.

### Acceptance
Long-press a song, tap four more, Play next: the four appear after the current song in list order; Add to queue appends; Select all then Add to playlist adds the whole filtered list; selection survives scrolling and ends on back; analyze/tests green.

---

## E: Player background and pure black theme

Owns: `lib/ui/widgets/player_background.dart`, `lib/ui/widgets/appearance_dialogs.dart`, `lib/state/appearance_providers.dart`, `lib/ui/theme/cover_palette.dart` (new), the body of `AppTheme.toBlack` in `lib/ui/theme/app_theme.dart` (no other edit to that file), `test/ui/player_background_test.dart`, `test/ui/app_theme_black_test.dart`.

Note: DESIGN.md says "no glass blur". The Blur style is an explicit opt-in setting and the default stays today's look; Z records this exception in DESIGN.md. Nothing else in the app uses blur.

### `PlayerBackground(track, child)`
Fills its parent (`Stack`, `fit: StackFit.expand`): background layer, then `child` on top. Watches `playerBackgroundProvider`.
- `standard`: today's gradient (`primaryContainer` alpha 0.55 to `surface`).
- `gradient`: colors from the cover. `coverSchemeProvider = FutureProvider.autoDispose.family<ColorScheme?, ({String path, Brightness brightness})>` in `cover_palette.dart` using `ColorScheme.fromImageProvider(provider: ResizeImage(FileImage(File(path)), width: 112, height: 112), brightness: brightness, dynamicSchemeVariant: DynamicSchemeVariant.vibrant)`, cached per (path, brightness) in a `static final Map` so a track is analyzed once; any error or missing cover yields null. Paint a vertical `LinearGradient` `[cover.primaryContainer, Color.lerp(cover.primaryContainer, scheme.surface, 0.6)!, scheme.surface]` with stops `[0, 0.55, 1]`, where `scheme` is the app theme. While the palette loads, or when null, show the `standard` gradient. Cross-fade between tracks with `AnimatedSwitcher` (400 ms; `Duration.zero` when `MediaQuery.disableAnimationsOf`).
- `blur`: the cover image (`Image.file`, `fit: BoxFit.cover`, `cacheWidth: 200`) behind an `ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40, tileMode: TileMode.clamp))`, scaled 1.4 so edges do not show, then a scrim `ColoredBox(color: scheme.surface.withValues(alpha: kBlurScrimAlpha))` with `const kBlurScrimAlpha = 0.78` and a bottom fade into solid `surface` over the last 35 % so the control area is calm. No cover: fall back to `standard`. Wrap the blur layer in `RepaintBoundary` (the position ticks above it must not repaint the blur).
- Contrast rule (tested): for both brightnesses of `AppTheme.fallbackScheme`, `onSurface` over `Color.alphaBlend(surface @ 0.78, worst)` for each worst-case backdrop pixel in {black, white, pure red, pure blue} has contrast ratio >= 4.5, and `onSurfaceVariant` >= 3.0. Implement `double contrastRatio(Color a, Color b)` (WCAG relative luminance) in `cover_palette.dart` and test it. If a combination fails, raise `kBlurScrimAlpha` until the test passes (max 0.9) and keep the constant in sync.
- The overlay controls on Now Playing keep using theme roles (`onSurface`, `onSurfaceVariant`, `primary`), unchanged.

### Settings dialog
`showPlayerBackgroundDialog`: `SimpleDialog` "Player background" with three `RadioListTile`-style rows (Default, Gradient, Blur), each with a one-line description ("Soft tint from your theme", "Colors from the album cover", "Blurred album cover"), 48 dp+ rows; selecting saves and closes.

### Pure black theme
`AppTheme.toBlack(ColorScheme s)`: if `s.brightness != Brightness.dark` return `s`. Else `s.copyWith(surface: Colors.black, surfaceDim: Colors.black, surfaceContainerLowest: Colors.black, surfaceContainerLow: Color(0xFF0B0B0B), surfaceContainer: Color(0xFF111111), surfaceContainerHigh: Color(0xFF191919), surfaceContainerHighest: Color(0xFF222222))`. All accent roles unchanged. (Literal colors are allowed here only: this is the theme definition, not a screen.) Light mode ignores the toggle. `scaffoldBackgroundColor` already follows `scheme.surface`.

### Tests
Provider defaults and persistence; `contrastRatio` known values (black/white = 21); the scrim contrast test above for both brightnesses; `toBlack` on the fallback dark scheme: surface is `Colors.black`, `primary` unchanged, `onSurface` vs surface >= 7, light scheme returned unchanged; `PlayerBackground` widget tests with `blur` and a missing cover falls back without throwing, `gradient` uses the standard gradient while the palette future is pending (override `coverSchemeProvider`).

### Acceptance
Settings: switching Default/Gradient/Blur changes Now Playing live; changing track changes the tint smoothly; text and controls stay legible on a bright and on a dark cover; pure black makes dark surfaces black in dark mode only; no jank when scrubbing (blur layer does not repaint on position ticks); analyze/tests green.

---

## F: Sort, filter and search history

Owns: `lib/ui/widgets/sort_filter_bar.dart`, `lib/state/sort_filter_providers.dart`, `lib/data/search_history_dao.dart`, `lib/ui/widgets/recent_searches.dart`, `test/state/sort_filter_providers_test.dart`, `test/data/search_history_dao_test.dart`, `test/ui/sort_filter_bar_test.dart`, `test/ui/recent_searches_test.dart`.

### Persistence
`TrackListPrefsNotifier` (family by scope) loads from `SharedPreferences` in `build()` and saves on every `set`. Keys: `sort_<scope>` = `'<TrackSort.name>:<asc|desc>'`, `filter_liked_<scope>` (bool), `filter_downloaded_<scope>` (bool); the scope string contains `:` for groups, which is fine in a key. Unknown or missing values fall back to defaults (title, ascending, filters off); a `TrackSort` outside `uiSortKeys` (for example `genre` from an older state) falls back to title. Defaults when the user picks a key: Date added, Play count and Year start DESCENDING, the others ascending; the direction toggle still overrides.

### Sort and filter UI
Rewrite `SortFilterBar(scope)` as one row (48 dp tall, 16 dp start gutter): a horizontally scrolling chip group (Favorites, Downloaded; `FilterChip`, stadium, `showCheckmark: false`, leading `Icons.favorite_outline`/`Icons.download_done_outlined` or `Icons.check` when selected; the chip label stays "Favorites") that combines with the chat chips below it (the existing `_ChatChips`, untouched) by ANDing, then a `SortMenuButton`. The visible sort label is not repeated elsewhere. `SortMenuButton`: a `TextButton.icon`-style stadium button showing `sortLabel(key)` and an arrow icon for the direction (tooltip "Sort by <label>, ascending/descending"), opening a bottom sheet or `MenuAnchor` menu listing the seven `uiSortKeys` as radio rows with `sortLabel`, a divider and a two-option "Ascending / Descending" segmented control. Tapping the already selected key toggles the direction. Last-used choices persist per scope and survive restart. Group-detail uses only the sort part.
`sortLabel` in `lib/ui/util/format.dart` already covers every key; do not edit that file. The Songs tab already shows "No songs match these filters" for an empty combined result; a "Clear filters" button there is outside your files, so just expose `bool get hasActiveFilters` on `TrackListPrefs` and mention it in your report for Z.

### Search history
`SearchHistoryDao` per its P0a signature: `record(query)` trims, ignores queries shorter than 2 characters, upserts `(query, used_at = now)` case-insensitively (store the latest casing; compare with `lower(query)`; if an equal-lowercase row exists with different casing, replace it), and trims the table to the newest 30 rows in the same transaction. `recent(limit)` newest first. `RecentSearches`: a `Wrap` (8 dp spacing) of `InputChip`s (stadium, label = query, `onPressed: () => onPick(q)`, `onDeleted` removes it, delete tooltip "Remove <query>") under a Label Large header "Recent searches" with a trailing `TextButton` "Clear"; nothing is rendered when the list is empty; reads `recentSearchesProvider`, invalidated after remove/clear.

### Tests
Provider: defaults, persistence round trip through mock prefs, per-scope isolation, unknown sort fallback, default direction per key, `applyTo` composes with chat filters (a `LibraryQuery` with `chatIds` keeps them). DAO: record/dedupe by case/trim/min length/limit 30/remove/clear/order. Widget: bar chips toggle prefs, menu selection updates the label and persists, tapping the selected key flips direction, recent chips call `onPick`, delete removes, no overflow at 360 dp scale 1.3.

### Acceptance
Songs: pick Play count, favorites on, one chat selected: list is the intersection, most played first; restart keeps sort and filters; Group detail remembers its own sort per field; typing in search shows recent searches when the field is empty; analyze/tests green.

---

## G: Playback tuning

Owns: `lib/player/playback_tuning.dart`, `lib/player/replaygain.dart` (new), `lib/state/tuning_providers.dart`, `lib/ui/widgets/playback_tuning_button.dart`, `lib/ui/widgets/playback_tuning_sheet.dart`, `test/player/playback_tuning_test.dart`, `test/player/replaygain_test.dart`, `test/ui/playback_tuning_test.dart`.

### Engine
`PlaybackTuning` persists in prefs under `tune_speed` (double 0.5..2.0, default 1.0), `tune_pitch` (double 0.5..2.0, default 1.0), `tune_skip_silence` (bool), `tune_normalize` (bool). Values are clamped on load and on `update`. `update(s)`: store, emit on `stream`, then `player.setSpeed/setPitch/setSkipSilence/setNormalize` for the fields that changed (each wrapped in try/catch with `Diagnostics.log('tuning', ...)`; platform failures such as unsupported pitch must not throw). `applySaved()` (called from `main`, before any source loads) loads prefs, sets `player.gainResolver = replayGainFor` when normalize is on (always assign it; `setNormalize` decides) and applies every field once. `reset()` = `update(defaults)`. just_audio stores speed and pitch before a source exists and re-applies them when the platform player is created, so applying early is correct.

### ReplayGain (`replaygain.dart`)
`Future<double?> replayGainFor(Track track)`: returns the track gain in dB or null. Only for downloaded tracks (`track.isDownloaded`); not-downloaded tracks return null. Reads the file's tags with `readAllMetadata(File(path), getImage: false)` inside `Isolate.run` (as `readEmbeddedLyrics` does) and takes the first entry of `replayGainTrackGain` (Vorbis comments: Ogg, Opus, FLAC; `audio_metadata_reader` 1.8.1 exposes these fields on its Vorbis metadata type; if that type is not exported, read the field through `dynamic`). Parse with `parseReplayGainDb(String)`: accepts `"-6.20 dB"`, `"+3.1dB"`, `"-6.2"`; trims; returns null for garbage; clamps to [-20, +20]. Memoize results per track id in a small map (max 200 entries). MP3/M4A files without readable tags return null (documented limit: "Uses ReplayGain tags when a file has them; other songs play unchanged").

### UI
`PlaybackTuningButton`: `IconButton` (48 dp, `Icons.tune_rounded`, tooltip "Playback speed and tuning"); becomes `IconButton.filledTonal` when `!tuningSettingsProvider.settings.isDefault`. Opens `showPlaybackTuningSheet`.
`showPlaybackTuningSheet`: modal bottom sheet (drag handle, scrollable, safe area), title "Playback tuning" (Title Large). Sections:
1. **Speed**: big value `1.25×` (Display Small, tabular), a `Slider` 0.5..2.0 with `divisions: 30` (0.05 steps), and a row of `ChoiceChip`s 0.75×, 1×, 1.25×, 1.5×, 2× (48 dp, `Wrap`). Persist on `onChangeEnd`; apply live on `onChanged` (throttle 100 ms).
2. **Pitch**: value `1.00×` and the semitone equivalent in Body Medium (`12 * log(ratio) / ln2`, one decimal, e.g. "+2.0 semitones"), `Slider` 0.5..2.0, 30 divisions.
3. `SwitchListTile` **Skip silence** (helper "Skips quiet gaps in songs and speech").
4. `SwitchListTile` **Normalize volume** (helper "Evens out loud and quiet songs when files carry ReplayGain tags. Other songs play unchanged.").
5. `TextButton` **Reset** (disabled when default).
Slider semantics: "Speed, 1.25 times". Theme roles only. Not Android (tests): everything still renders.

### Tests
`parseReplayGainDb` table (valid, positive, no unit, garbage, clamp); `PlaybackTuning` with a fake `PlayerService` recording calls: clamps, persists, only changed fields forwarded, failures swallowed, `reset`; settings equality; widget: sheet shows defaults, chip selects 1.5× and persists, Reset disabled at default, button style changes when non-default, no overflow at 360 dp scale 1.3.

### Acceptance
On device: 1.5× speeds playback up, the pitch slider audibly shifts pitch, skip silence trims gaps, settings persist across restart and apply to the first track played; analyze/tests green.

---

## H: Lyrics upgrades

Owns: `lib/lyrics/**` (new `romanize.dart`), `lib/data/lyrics_dao.dart`, `lib/state/lyrics_providers.dart`, `lib/ui/screens/lyrics_screen.dart`, `test/lyrics/**`, `test/ui/lyrics_screen_test.dart`.

Tap-to-seek already exists in `_SyncedLyricsState._seek`; keep it (it must keep working after the offset change: seek to the line's displayed time).

### Per-track offset
The `lyrics` table already has `offset_ms INTEGER NOT NULL DEFAULT 0` (P0a). Positive means the lyrics appear LATER (the user presses "Later" when lines come too early).
- `LyricsDao`: add `Future<int> offsetMs(String trackId)` (0 when no row) and `Future<void> setOffsetMs(String trackId, int ms)` (clamp +-30000; if no row exists insert a placeholder `source: 'none', fetched_at: 0, offset_ms: ms` — a `none` row with `fetched_at` 0 is already treated as an expired negative cache, so lyrics are looked up again; if the offset is 0 and the row is that placeholder, delete it). **`put` must now preserve `offset_ms`** (today it uses `ConflictAlgorithm.replace`, which would reset it): change it to an upsert that does not write the column (`INSERT ... ON CONFLICT(track_id) DO UPDATE SET source=excluded.source, synced_lrc=excluded.synced_lrc, plain=excluded.plain, instrumental=excluded.instrumental, fetched_at=excluded.fetched_at`). Test that a refresh keeps the offset. Add `offsetMs` to `LyricsRow` with default 0.
- Provider (`lyrics_providers.dart`): `lyricsOffsetProvider = AsyncNotifierProvider.autoDispose.family<LyricsOffsetNotifier, int, String>` (key = track id): `build` reads the DAO; `adjust(int deltaMs)` clamps, writes, updates state.
- Screen: the active line uses `activeLineIndex(lines, position - Duration(milliseconds: offset))`, and a tap seeks to `line.time + offset`. Add an AppBar action `IconButton` (`Icons.tune_rounded`, tooltip "Lyrics options") opening a bottom sheet "Lyrics options" with: (1) **Timing**: a row `[ - ]  +0.5 s  [ + ]` of two 48 dp `IconButton.filledTonal` (`Icons.remove_rounded` "Earlier 0.5 seconds", `Icons.add_rounded` "Later 0.5 seconds") around the value text (Title Large, tabular, signed, one decimal, "0.0 s" at zero), each press adds -/+500 ms (range +-30 s), helper text "Use Later if lyrics show up too early." and a `TextButton` "Reset" (disabled at 0); shown only when the lyrics are synced; (2) **Romanize** switch (below).

### Romanization (`romanize.dart`, pure)
`bool hasArabicScript(String s)` (any code unit in U+0600-U+06FF, U+0750-U+077F, U+FB50-U+FDFF, U+FE70-U+FEFF) and `String romanize(String s)`. Character by character, no network, no word list:
- Letters: ا a, آ a, أ a, إ i, ب b, پ p, ت t, ث s, ج j, چ ch, ح h, خ kh, د d, ذ z, ر r, ز z, ژ zh, س s, ش sh, ص s, ض z, ط t, ظ z, ع ', غ gh, ف f, ق gh, ک k, ك k, گ g, ل l, م m, ن n, ه h, ة h, ء ', ئ ', ؤ '.
- و: `v` at the start of a word or after another و/vowel letter; otherwise `u`. ی and ي: `y` at the start of a word, otherwise `i`. ا at the start of a word is `a` (as above), elsewhere `a` too.
- Diacritics: fatha U+064E `a`, kasra U+0650 `e`, damma U+064F `o`, tanwin fath U+064B `an`, tanwin kasra U+064D `en`, tanwin damma U+064C `on`, shadda U+0651 doubles the previous Latin consonant (`b` + shadda -> `bb`), sukun U+0652 and tatweel U+0640 and ZWNJ U+200C / ZWJ U+200D dropped (ZWNJ becomes nothing).
- Digits: Persian U+06F0-U+06F9 and Arabic-Indic U+0660-U+0669 become 0-9. Punctuation: ، -> `,`, ؛ -> `;`, ؟ -> `?`, « » -> `"`.
- Every other character (Latin, spaces, newlines, symbols, Cyrillic, CJK) passes through unchanged; output never throws on any input.
- The result is intentionally approximate (short vowels are not guessed). Document that in the doc comment.
Persisted global setting: `lyricsRomanizeProvider` (`NotifierProvider<…, bool>`, prefs key `lyrics_romanize`, default false) in `lyrics_providers.dart`. In the options sheet: `SwitchListTile` "Romanize Arabic and Persian" (helper "Show Latin letters under non-Latin lyrics. Approximate."); disabled with helper "No Arabic or Persian text in these lyrics" when `hasArabicScript` is false for all lines/plain text. When on, every line that `hasArabicScript` shows the original (Headline Small, as today) with the romanized text beneath it (Body Large, `onSurfaceVariant`, same alignment; active line gets `onSurface`); plain lyrics get the romanization under each paragraph. Seek semantics label stays the original text. The line count and keys do not change (needed for scroll-to-active).

### Tests
`romanize`: a table of at least 15 cases that assert exactly what the rules above produce (for example "سلام" -> "slam", "دوست" -> "dvst", "کتاب" -> "ktab"; plus diacritics, shadda doubling, digits, mixed Latin and Persian, empty string, a lone diacritic), and `hasArabicScript`. DAO: `setOffsetMs` insert/update/clamp/placeholder removal, `put` preserves offset. Screen: offset shifts the highlighted line (fixture lines at 5 s, 10 s, 15 s: at position 10.5 s with offset 0 line 2 is active; with offset +1000 ms, line 2 is active only from 11 s, so at 10.5 s line 1 is), tap seeks to `line.time + offset` (recording fake player), romanize toggle shows second line only for Arabic-script lines, sheet buttons change the value, no overflow at 360 dp scale 1.3.

### Acceptance
Open lyrics of a song whose lines come early, tap Later three times: highlight moves 1.5 s later and sticks across restarts and a lyrics refresh; Persian lyrics show Latin letters beneath when enabled; tap-to-seek still lands on the shown time; analyze/tests green.

---

## I: Backup and restore

Choice: no new package. The backup is a single file written by a ~70-line SAF channel (`ACTION_CREATE_DOCUMENT` / `ACTION_OPEN_DOCUMENT`, no permission needed), containing gzip-compressed JSON built in Dart with `dart:io` `gzip` and `dart:convert` (the SQLite file itself is NOT copied: a live DB copy is unsafe and large). `archive`, `file_picker` and `share_plus` are not dependencies and are not added.

Owns: `lib/backup/**`, `lib/state/backup_providers.dart`, `lib/ui/screens/backup_screen.dart`, `android/app/src/main/kotlin/com/amirhosin/tg_music/BackupChannel.kt`, tests `test/backup/backup_service_test.dart`, `test/ui/backup_screen_test.dart`.

### File format
Extension `.tgmbackup`, MIME for the picker `application/octet-stream`. Content = `gzip.encode(utf8.encode(jsonEncode(doc)))`, with
```json
{
  "format": "tg_music_backup", "version": 1, "createdAt": 1760000000000, "schema": 3,
  "playlists":       [{"id":1,"name":"Road Trip","created_at":0,"updated_at":0}],
  "playlist_tracks": [{"playlist_id":1,"track_id":"123_456","position":0,"added_at":0}],
  "plays":           [{"track_id":"123_456","played_at":0,"listened_ms":0,"completed":0}],
  "search_history":  [{"query":"daft","used_at":0}],
  "favorites":       ["123_456"],
  "track_stats":     [{"track_id":"123_456","play_count":4,"last_played":0}],
  "lyrics_offsets":  [{"track_id":"123_456","offset_ms":500}],
  "prefs": {"eq_enabled": {"t":"bool","v":true}, "eq_gains": {"t":"string","v":"[0,1]"}, "x": {"t":"stringList","v":["a"]}}
}
```
`prefs` holds every `SharedPreferences` key EXCEPT those starting with `queue_` (the queue is device state), with type tags `bool|int|double|string|stringList`. Nothing secret is in it: the Telegram session lives in TDLib's own database and is never included. No `tracks` rows and no files: tracks come back from Telegram sync.

### Service
`buildBackup()` reads the tables above through `repo.database` (favorites = ids with `favorite = 1`; `track_stats` = ids with `play_count > 0`; `lyrics_offsets` = rows with `offset_ms != 0`), builds the document, returns the gzip bytes. `inspect(bytes)` decodes and validates (`format` and `version == 1`; newer versions throw `FormatException('This backup was made by a newer app version')`; any other problem throws `FormatException('This is not a TG Music backup')`) and returns a `BackupSummary` without writing anything. `restore(bytes)` calls `inspect` first, then in ONE transaction: deletes all rows of `playlists` (cascade clears members), `playlist_tracks`, `plays`, `search_history`, inserts the backup rows (explicit ids so playlist membership keeps pointing at the right playlist), applies favorites and track stats with `UPDATE tracks ... WHERE id = ?` (rows for tracks not in the library yet are skipped and counted, never inserted), applies lyrics offsets through the same placeholder rule as H (`INSERT ... ON CONFLICT(track_id) DO UPDATE SET offset_ms`, new rows get `source 'none', fetched_at 0`), commits, calls `repo.notifyChanged()`, then writes prefs (skipping `queue_` keys and unknown types) and `await prefs.reload()`. Returned summary counts what was applied; `favorites` counts only those that matched a track, and the screen shows "N songs weren't in your library yet; sync, then restore again to recover their favorites" when any were skipped. A restore that throws leaves the database unchanged (transaction).
`suggestedFileName()` returns `tg-music-backup-YYYY-MM-DD.tgmbackup` from `now()`.

### Dart channel (`ChannelBackupFiles`)
`MethodChannel('com.amirhosin.tg_music/backup')`. `save(name, bytes)` -> `invokeMethod<String?>('saveFile', {'name': name, 'bytes': bytes})` (Uint8List maps to byte[]); returns the saved document's display name or null on cancel. `open()` -> `invokeMethod<Uint8List?>('openFile')`. Both catch `PlatformException` (log, rethrow as `StateError(message)`) and `MissingPluginException` (treated as unsupported platform: throw `StateError('Backup is not available on this device')`).

### Kotlin (`BackupChannel.kt`)
```kotlin
class BackupChannel(private val activity: Activity) {
    private var pending: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(m: BinaryMessenger) {
        MethodChannel(m, CHANNEL).setMethodCallHandler { call, result ->
            if (pending != null) {
                result.error("BUSY", "Another backup action is running", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "saveFile" -> {
                    pending = result
                    pendingBytes = call.argument<ByteArray>("bytes")
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "tg-music-backup.tgmbackup")
                    }
                    activity.startActivityForResult(intent, REQ_SAVE)
                }
                "openFile" -> {
                    pending = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                    }
                    activity.startActivityForResult(intent, REQ_OPEN)
                }
                else -> result.notImplemented()
            }
        }
    }

    /// Returns true when the request code belonged to this channel.
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_SAVE && requestCode != REQ_OPEN) return false
        val result = pending ?: return true
        val bytes = pendingBytes
        pending = null
        pendingBytes = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        io.execute {
            try {
                val reply: Any? = if (requestCode == REQ_SAVE) {
                    activity.contentResolver.openOutputStream(uri, "wt")!!.use { it.write(bytes ?: ByteArray(0)) }
                    displayName(uri)
                } else {
                    val size = activity.contentResolver.openInputStream(uri)!!.use { it.readBytes() }
                    if (size.size > MAX_BYTES) throw IllegalStateException("The file is too large to be a backup")
                    size
                }
                main.post { result.success(reply) }
            } catch (e: Exception) {
                main.post { result.error("BACKUP_FAILED", e.message, null) }
            }
        }
        return true
    }

    private fun displayName(uri: Uri): String {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0)
        }
        return uri.lastPathSegment ?: "backup"
    }

    companion object {
        const val CHANNEL = "com.amirhosin.tg_music/backup"
        const val REQ_SAVE = 7301
        const val REQ_OPEN = 7302
        const val MAX_BYTES = 64 * 1024 * 1024
    }
}
```
Imports: `android.app.Activity`, `android.content.Intent`, `android.net.Uri`, `android.os.Handler`, `android.os.Looper`, `android.provider.OpenableColumns`, `io.flutter.plugin.common.BinaryMessenger`, `io.flutter.plugin.common.MethodChannel`, `java.util.concurrent.Executors`. A save replies the display name (String), an open replies the bytes (ByteArray, which Dart receives as `Uint8List`), a cancel replies null, any failure replies `error("BACKUP_FAILED", message, null)`. IO runs on `io`, replies post to `main`. Do not touch `MainActivity.kt` (P0a already forwards the result).

### Screen (`BackupScreen`)
Large title "Backup and restore" (AppBar). Two grouped containers (Settings style, `surfaceContainerLow`): **Back up** row (`Icons.upload_file_rounded`, "Save a backup file", subtitle "Playlists, history, favorites and settings") and **Restore** row (`Icons.download_rounded`, "Restore from a backup file", subtitle "Replaces playlists, history and settings on this device"). Below them a Body Medium note: "Songs themselves are not included; they come back from Telegram. Sync your chats first, then restore, so favorites can be matched."
- Back up: busy state with `ExpressiveLoader(size: 20)` in the row; `files.save(service.suggestedFileName(), await buildBackup())`; null (cancelled) shows nothing; success snackbar "Backup saved" (+ the file name).
- Restore: `files.open()`; null = cancelled; then `inspect` (FormatException -> snackbar with its message, nothing changes); then a confirmation `AlertDialog` "Restore this backup?" listing the counts ("3 playlists, 1,204 plays, 18 favorites, 42 settings"), body "This replaces your current playlists, play history and settings.", actions Cancel / FilledButton Restore; after `restore`, a dialog "Backup restored" with the skipped-favorites sentence when relevant, body "Restart the app to apply every setting.", actions "Later" and FilledButton "Close app" (`SystemNavigator.pop()`).
- Errors use `friendlyError(e)` in a snackbar; buttons are disabled while busy.

### Tests
Service with in-memory repo + mock prefs: round trip (build -> restore into a fresh repo with the same tracks -> same playlists, order, plays, search history, favorites, stats, offsets, prefs); `queue_*` prefs excluded; restore replaces rather than merges; favorites for unknown tracks counted as skipped, not inserted; invalid JSON, wrong format name and newer version throw `FormatException`; a failing restore leaves existing data unchanged (inject a corrupt row type); file name format. Screen with a fake `BackupFiles`: cancel paths do nothing, confirm dialog shows counts, restore calls the service, the restart dialog appears; no overflow at 360 dp scale 1.3.

### Acceptance
On device: back up, wipe playlists, restore, playlists return in order; backup file opens in Files app as a single small file; restoring a file from another app is rejected with a clear message; analyze/tests green; Kotlin reviewed by Z (CI compiles it).

---

## Waves

Conflict check rule: no two packages in the same wave own the same file (see the tables above).

### Wave 1 (2 packages in parallel)
- **P0a** Foundation. **P0b** UI hooks and stubs. Disjoint files. P0b compiles fully only once P0a's provider names exist: start both together and let P0b run its final analyze after P0a reports done.
- Both start AFTER the chat-filter, gesture and cover/thumbnail workers have finished. Both re-read the current files first (see the top of this document).
- Gate (run by the coordinator, once, with nothing else running): `flutter pub get && flutter analyze && flutter test`. The APK build is left to CI because Kotlin cannot be compiled locally.

### Wave 2 (9 packages, fully parallel)
A, B, C, D, E, F, G, H, I own disjoint files (A: stats/history; B: home; C: queue persistence; D: selection bar + track actions; E: background + theme; F: sort/filter + search history; G: tuning; H: lyrics; I: backup + Kotlin). If an agent limit is needed run two batches: (A, B, D, F, I) then (C, E, G, H); they do not conflict either way. Each package runs only its own tests. Cross-package seams (all hooked in wave 1): Home tab calls A's `HistoryScreen`/`StatsScreen` and D's `showTrackActions`; D's bar calls Phase 2's playlist and export helpers and P0a's bulk queue methods; I reads the `lyrics.offset_ms` column that H writes; C relies on `PlayerService.restoreQueue`; G relies on `setSpeed/setPitch/setSkipSilence/setNormalize/gainResolver`; F's `RecentSearches` is mounted by `home_screen.dart`.

### Wave 3 (Z: Sonnet review, then Haiku fixes, then release)
1. Sonnet integration review (read-only, `docs/REVIEW.md` style) of the whole phase 3 diff. Checklist: every skeleton body replaced; no wave 2 package edited a file it does not own; `markPlayed` no longer called at load and `play_count` semantics consistent between `recordPlay`, `deletePlay` and backups; the three factors in `_applyVolume` (sleep, fade, normalize) never fight; `restoreQueue` leaves no download or prefetch running; selection cleared on tab change/back/library change; every new screen at 360 dp and scale 1.3; all colors from roles (except `toBlack`); Kotlin in `BackupChannel.kt` reviewed line by line (imports, nullability, main-thread replies); DESIGN.md exception for the Blur background recorded; the Songs empty state could use `hasActiveFilters` (F's note).
2. Haiku fix packages, one per finding cluster, each owning only the files named in the finding.
3. Coordinator runs once: `flutter pub get && flutter analyze && flutter test`, then push so CI compiles Kotlin and builds the APK; fix CI failures.
4. Device checklist (Android 10+ and Android 9 emulator): history and stats fill after real listening; Home sections; queue survives kill/reopen paused at the right position; long-press selection and bulk actions; each background style and pure black; sort/filter persistence and search history; speed/pitch/skip silence/normalize; lyrics offset and romanization; backup save and restore through the system picker.
5. Release: bump `pubspec.yaml` version to `0.4.0+1` (CI sets the patch from the build number), update `README.md` and `PRODUCT.md` feature lists and `DESIGN.md` (Home tab, Chats moved to Settings, selection bar, opt-in blur exception), tag/publish per the existing release process.

### Package choices summary
- No new runtime package for any of A to I: SQLite via `sqflite`, settings via `shared_preferences`, palette via Flutter's `ColorScheme.fromImageProvider`, tuning via `just_audio`'s built-in speed/pitch/skip-silence, backup via `dart:io` gzip plus a small SAF Kotlin channel, ReplayGain via the already-present `audio_metadata_reader`.
- Native code: one new Kotlin file (`BackupChannel.kt`) plus a three-line forward in `MainActivity.kt`; no manifest change.

---

## J: Recycle bin and permanent delete (added 2026-10-14 by the owner's request)

Owns: `lib/ui/widgets/recycle_bin_actions.dart`, `lib/ui/screens/recycle_bin_screen.dart`, `lib/telegram/message_delete_service.dart` (bodies only; P0a/P0b created the files and APIs), `test/recycle_bin/**`.

Hooks already created in wave 1: `tracks.hidden_at` + `RecycleBinDao` (hide, restore, hiddenTracks, removeRows), `hiddenTracksProvider`, `allowChatDeleteProvider` (pref `allow_chat_delete`, default false), `DeleteResult`, the track-action and multi-select rows, the Settings "Recycle bin" row and the "Danger zone" switch.

1. `moveToRecycleBin(context, ref, tracks)`: calls `hide`. If one of the tracks is playing or queued, remove it from the queue (skip to next if it is the current one). Floating snackbar "Moved to recycle bin" (or "N songs moved…") with an Undo action that calls `restore`.
2. `RecycleBinScreen`: AppBar "Recycle bin" with an overflow "Empty recycle bin". List of hidden tracks (TrackTile with cover), newest first, each with a Restore icon button; long-press multi-select with Restore and (only when chat delete is allowed) "Delete from chat". Empty state: icon + "Nothing here. Songs you remove from your library show up here and can be restored." "Empty recycle bin" is local only: it calls `removeRows`, which forgets those songs in the app (they come back only if that chat is fully re-synced) and never touches Telegram. It asks for confirmation with a dialog saying exactly that.
3. `confirmEnableChatDelete`: a full-screen-blocking `AlertDialog` with `Icons.warning_rounded` in `colorScheme.error`, title "Delete songs from Telegram?", body: "This lets TG Music permanently delete the message that contains a song from the Telegram chat it came from, for everyone in that chat if you have the right. This can't be undone, not even from Telegram." A checkbox "I understand this is permanent" must be ticked before the red "Turn on" button enables. Returns true only then; the switch stays off otherwise.
4. `deleteFromChatWithUi(context, ref, tracks)`: guard on `allowChatDeleteProvider`. Confirmation dialog every time (error colors), listing the song title(s) and chat title(s), with a red "Delete forever" button. Then for each track call `MessageDeleteService.deleteFromChat`: `GetMessage(chatId, messageId)`; if `canBeDeletedForAllUsers` → `DeleteMessages(chatId, [messageId], revoke: true)`; else if `canBeDeletedOnlyForSelf` → ask once more ("You can only remove it for yourself in this chat") then `revoke: false`; else `notAllowed`. On `deleted`: delete the local file via the existing cache/download service clear-track path, then `RecycleBinDao.removeRows`. Snackbar summary: "Deleted N", "N couldn't be deleted (no permission)". Log each result via `Diagnostics.log('delete', ...)`.
5. Tests: dialog gating (button disabled until checkbox), hide + undo, restore, removeRows after a fake `deleted`, `notAllowed` path leaves the row, fake TdClient for `deleteFromChat` with the three message permission cases.

## J: Recycle bin and permanent delete

Placeholder written by P0a (package details to be filled in by the J owner). P0a created:
- Schema v3 column `tracks.hidden_at INTEGER` (null = visible), in the fresh-install CREATE and as a guarded upgrade step. Every list, group, count, `tracksByIds` and the sync upsert honour it (upsert keeps `hidden_at`). Wave 2 queries outside `LibraryRepository` (search, home, stats, playlists) must add `hidden_at IS NULL` themselves.
- `lib/data/recycle_bin_dao.dart` (`RecycleBinDao`: `hide`, `restore`, `hiddenTracks`, `removeRows`; real bodies).
- `lib/telegram/message_delete_service.dart` (`enum DeleteResult { deleted, notAllowed, failed }`, `MessageDeleteService.deleteFromChat`; skeleton returns `failed`).
- `lib/state/recycle_bin_providers.dart` (`recycleBinDaoProvider`, `hiddenTracksProvider`, `allowChatDeletePrefKey = 'allow_chat_delete'`, `RecycleBinPrefs`, `allowChatDeleteProvider`).
