# TG Music Phase 2 spec (features A to H)

Audience: Haiku implementers working in parallel. Make no design decisions; everything here is decided. If something is ambiguous pick the simplest reading and note it in your report.

Prerequisites: the streaming worker (docs/STREAMING_SPEC.md) and the design-polish worker (docs/IMPECCABLE_SPEC.md) have FINISHED. Read the current `lib/player/player_service.dart`, `lib/ui/screens/now_playing_screen.dart`, `lib/ui/widgets/track_actions.dart` before starting: line numbers and exact code may have moved. Read `DESIGN.md` and `PRODUCT.md`; the "Do's and Don'ts" are acceptance rules (theme roles only, `MediaQuery.disableAnimationsOf`, 48 dp touch targets, `ExpressiveLoader` not `CircularProgressIndicator`, snackbars floating).

Common rules for every package:
- `export PATH=/home/claude/.flutter-sdk/bin:$PATH`. Run `flutter analyze` and `flutter test` before reporting; fix everything you caused.
- Edit ONLY files your package owns (table in each section). If you need a change in a file you do not own, you are probably missing a hook that Wave 1 created: use it. If none exists, do not edit, report it.
- Never edit `pubspec.yaml` outside package P0a. No new packages except `home_widget` (added by P0a). Use `dart:io` `HttpClient` for HTTP, `shared_preferences` for settings, `sqflite` for data.
- Tests: use `flutter_test`; DB tests use `sqflite_common_ffi` with `inMemoryDatabasePath` like `test/data/library_repository_test.dart`. Do not require a device or TDLib.
- Coding style: match the existing code (small classes, doc comments saying why, `Diagnostics.log(tag, msg)` for notable events, `friendlyError(e)` for user-facing errors in `lib/ui/util/errors.dart`).

## Package overview

| Id | Package | Wave |
|----|---------|------|
| P0a | Foundation: DB v2, models, PlayerService hooks, pubspec, skeleton service files, providers, startup | 1 |
| P0b | UI hooks: Home tabs, track actions, settings rows, Now Playing buttons, stub screens | 1 |
| A | Save to phone (MediaStore export) | 2 |
| B | Playlists | 2 |
| C | Sleep timer | 2 |
| D | Equalizer | 2 |
| E | Synced lyrics | 2 |
| F | Auto-sync new songs | 2 |
| G | Storage management | 2 |
| H | Home-screen widget | 2 |
| Z | Integration, device checklist, review | 3 |

Design principle that makes Wave 2 conflict-free: P0a and P0b create every shared-file edit and every file name up front, with the final public API and no-op bodies ("skeleton"). A Wave 2 package then only REPLACES the bodies of the skeleton files it owns and adds new files in its own directory. No Wave 2 package edits `library_repository.dart`, `providers.dart`, `main.dart`, `track_actions.dart`, `settings_screen.dart`, `now_playing_screen.dart`, `home_screen.dart`, `pubspec.yaml`, `track.dart` or `player_service.dart`.

### Shared files and who owns them

| File | Owner | How others hook in |
|------|-------|--------------------|
| `pubspec.yaml` | P0a (adds `home_widget: ^0.10.0` only) | nobody else |
| `lib/data/library_repository.dart` | P0a (all DDL, `database`, `notifyChanged`, tiny queries) | feature DAOs in their own files wrap `repo.database` |
| `lib/core/models/track.dart` | P0a (`downloadedAt`) | |
| `lib/player/player_service.dart` | P0a (`setVolume`, `stopAfterCurrentTrack`) | C uses these; D builds `AudioPlayer` in main |
| `lib/main.dart`, `lib/state/background.dart` | P0a | each feature's boot provider is already listed in `background.dart` |
| `lib/state/*_providers.dart` | P0a creates one per feature (skeleton), the feature package owns it afterwards | |
| `lib/ui/widgets/track_actions.dart`, `lib/ui/screens/settings_screen.dart`, `lib/ui/screens/now_playing_screen.dart`, `lib/ui/screens/home_screen.dart`, `lib/ui/screens/group_detail_screen.dart`, `lib/ui/app.dart` | P0b | call stub entry points (listed in P0b); the owner of each stub replaces its body |
| `android/app/src/main/AndroidManifest.xml` | P0a for the storage permission (wave 1); H for the widget `<receiver>` (wave 2); nobody else | |
| `android/app/src/main/kotlin/.../MainActivity.kt` | A only (registers the export channel) | |

---

## P0a: Foundation (data, player hooks, skeletons)

Owns: `pubspec.yaml`, `android/app/src/main/AndroidManifest.xml` (permission only), `lib/data/library_repository.dart`, `lib/core/models/track.dart`, `lib/player/player_service.dart`, `lib/main.dart`, `lib/state/background.dart`, all skeleton files listed below, `test/data/library_repository_test.dart`, `test/data/migration_v2_test.dart`, `test/player/player_service_test.dart` (additions only).

### 1. pubspec
Add under dependencies: `home_widget: ^0.10.0` (verified on pub.dev: v0.10.0 published 2026-09-17, 160/160 pub points, 240k downloads/30 days, Android supported). Run `flutter pub get`. Add nothing else.

### 2. Manifest
Add inside `<manifest>`:
```xml
<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28"/>
```

### 3. Database v2 (`library_repository.dart`)
Bump `_schemaVersion = 2`. Add `onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON')` to `openDatabase`. Split DDL: `_createSchema` creates v1 tables then calls `_createV2Tables(db)`; `onUpgrade` runs `if (oldVersion < 2) { await db.execute('ALTER TABLE tracks ADD COLUMN downloaded_at INTEGER'); await _createV2Tables(db); }` inside the sqflite upgrade transaction. `_createV2Tables` uses `CREATE TABLE IF NOT EXISTS` so a failed partial run is safe.

```sql
-- tracks gains (new installs: add to the CREATE TABLE tracks statement, keep column order, put last)
downloaded_at INTEGER            -- ms epoch, set when local_path first becomes non-null

CREATE TABLE IF NOT EXISTS playlists (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS playlist_tracks (
  playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
  track_id TEXT NOT NULL,           -- tracks.id; no FK so a re-sync never loses playlist membership
  position INTEGER NOT NULL,        -- 0-based, dense, rewritten on reorder/remove
  added_at INTEGER NOT NULL,
  PRIMARY KEY (playlist_id, track_id)
);
CREATE INDEX IF NOT EXISTS idx_playlist_tracks_order ON playlist_tracks(playlist_id, position);

CREATE TABLE IF NOT EXISTS lyrics (
  track_id TEXT PRIMARY KEY,        -- tracks.id
  source TEXT NOT NULL,             -- 'lrclib' | 'embedded' | 'none'
  synced_lrc TEXT,                  -- raw LRC text or null
  plain TEXT,                       -- plain text or null
  instrumental INTEGER NOT NULL DEFAULT 0,
  fetched_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS track_exports (
  track_id TEXT PRIMARY KEY,
  uri TEXT NOT NULL,                -- content:// URI or file path of the copy
  relative_path TEXT NOT NULL,      -- 'Music/TG Music/Artist/Title.mp3'
  exported_at INTEGER NOT NULL
);
```
`saveDownloadResult`: when `localPath` is passed and the existing row has `downloaded_at IS NULL`, set `downloaded_at = now`. Do it with `UPDATE ... SET downloaded_at = COALESCE(downloaded_at, ?)`.

`Track` gets `final DateTime? downloadedAt` (constructor, `copyWith`, `toMap` key `downloaded_at`, `fromMap`; `fromMap` must tolerate a missing key via `m['downloaded_at'] as int?`). `upsertTracks` must keep `downloaded_at` for existing rows (add it to the preserved-keys list).

New public members on `LibraryRepository` (the ONLY new repository API; feature DAOs do the rest):
```dart
Database get database => _db;
void notifyChanged() => _notify();
/// Newest message id stored for a chat, or 0. Used by incremental sync (F).
Future<int> maxMessageId(int chatId);
/// Sum of file_size of tracks with a local_path (G).
Future<int> downloadedBytes({int? chatId});
/// Downloaded tracks ordered least recently used first: COALESCE(last_played, downloaded_at, 0) ASC (G).
Future<List<Track>> downloadedTracksLru({int? chatId});
/// Sets local_path = NULL (file deleted) and notifies (G).
Future<void> clearLocalPaths(Iterable<String> trackIds);
/// Tracks of a chat that have a local file (G, A).
Future<List<Track>> downloadedTracks({int? chatId});
```
`removeSourceChat` and `clearAll` must also delete the matching rows from `lyrics`, `track_exports` and (for `clearAll`) `playlist_tracks`/`playlists` inside the same transaction. For `removeSourceChat` delete `playlist_tracks` rows whose `track_id` is in that chat's tracks.

### 4. PlayerService hooks (small, additive)
```dart
/// Output volume 0..1 (sleep timer fade). Not persisted.
Future<void> setVolume(double v) => _player.setVolume(v.clamp(0, 1));
double get volume => _player.volume;

/// When true, the next time a track finishes playing naturally the player
/// pauses (queue position advanced to the next track, position 0) instead of
/// starting it, and the flag resets to false. Used by the sleep timer.
bool stopAfterCurrentTrack = false;
```
Implement the pause in `_onTrackCompleted` (see current code): if the flag is set, clear it, advance the index to the next track WITHOUT calling `play`, load it paused (reuse the existing "next but do not auto play" path if one exists; otherwise just `_player.pause()` and keep the finished track selected at the end position), emit a snapshot. Add a `Stream<void> get trackCompleted` is NOT needed. Add a test in `player_service_test.dart` using the existing fake player pattern: flag set, complete a track, expect `playing == false` and flag cleared.

### 5. Skeleton files (create exactly these signatures; bodies no-op / empty results; each compiles and is covered by a trivial test)
Every service takes its dependencies in the constructor so Wave 2 can unit-test it.

```dart
// lib/data/playlist_dao.dart (B)
class Playlist { final int id; final String name; final int trackCount; final DateTime updatedAt; ... }
class PlaylistDao {
  PlaylistDao(this.repo);
  final LibraryRepository repo;
  Future<List<Playlist>> playlists() async => const [];
  Future<Playlist> create(String name) async => throw UnimplementedError();
  Future<void> rename(int id, String name) async {}
  Future<void> delete(int id) async {}
  Future<List<Track>> tracks(int playlistId) async => const [];
  Future<int> addTracks(int playlistId, List<String> trackIds) async => 0; // returns number actually added (dupes skipped)
  Future<void> removeTrack(int playlistId, String trackId) async {}
  Future<void> reorder(int playlistId, int oldIndex, int newIndex) async {}
  Future<Set<int>> playlistsContaining(String trackId) async => {};
}
// lib/data/lyrics_dao.dart (E)
class LyricsRow { final String trackId, source; final String? syncedLrc, plain; final bool instrumental; final DateTime fetchedAt; ... }
class LyricsDao { LyricsDao(this.repo); Future<LyricsRow?> get(String trackId) async => null; Future<void> put(LyricsRow row) async {} Future<void> delete(String trackId) async {} }
// lib/data/export_dao.dart (A)
class ExportDao { ExportDao(this.repo); Future<Map<String,String>> exportedUris(Iterable<String> trackIds) async => {}; Future<void> put(String trackId, String uri, String relativePath) async {} Future<bool> isExported(String trackId) async => false; }

// lib/export/media_export_service.dart (A)
class ExportProgress { final int done, total; final String? currentTitle; final int saved, skipped, failed; final bool finished; ... }
class MediaExportService {
  MediaExportService(this.downloads, this.exports);
  final DownloadService downloads; final ExportDao exports;
  Stream<ExportProgress> exportTracks(List<Track> tracks, {bool downloadMissing = false}) => const Stream.empty();
  Future<bool> ensurePermission() async => true; // pre-Android-10 only
}

// lib/player/sleep_timer.dart (C)
enum SleepMode { off, duration, endOfTrack }
class SleepTimerState { final SleepMode mode; final Duration? remaining; final DateTime? endsAt; final bool fading; const SleepTimerState.off() ...; }
class SleepTimerService {
  SleepTimerService(this.player);
  final PlayerService player;
  SleepTimerState get state => const SleepTimerState.off();
  Stream<SleepTimerState> get states => const Stream.empty();
  void startDuration(Duration d) {}
  void startEndOfTrack() {}
  void cancel() {}
  void dispose() {}
}

// lib/player/audio_effects.dart (D)
class EqSettings { final bool enabled; final String preset; final List<double> bandGains; final double loudnessDb; ... }
class AudioEffects {
  AudioEffects(this.prefs);
  final SharedPreferences prefs;
  final AudioPipeline pipeline = AudioPipeline();   // D replaces with the real effects
  EqSettings get settings => const EqSettings(...);
  Stream<EqSettings> get settingsStream => const Stream.empty();
  /// null when the device exposes no equalizer yet / at all.
  Future<EqBands?> bands() async => null;
  Future<void> attach(AudioPlayer player) async {}   // call once, from main
  Future<void> update(EqSettings s) async {}
}
class EqBands { final double minDb, maxDb; final List<double> centerHz; }

// lib/lyrics/lyrics_service.dart (E)
class LyricLine { final Duration time; final String text; }
class Lyrics { final List<LyricLine> lines; final String? plain; final bool instrumental; final String source; bool get synced => lines.isNotEmpty; }
class LyricsService { LyricsService(this.dao); final LyricsDao dao; Future<Lyrics?> lyricsFor(Track track, {bool forceRefresh = false}) async => null; }

// lib/storage/cache_manager.dart (G)
class CacheStats { final int totalBytes; final int trackCount; final Map<int,int> bytesByChat; }
class CacheManager {
  CacheManager(this.client, this.repo, this.prefs, this.player);
  Future<CacheStats> stats() async => const CacheStats(0, 0, {});
  Future<int> clearAll() async => 0;                // returns bytes freed
  Future<int> clearChat(int chatId) async => 0;
  Future<int> clearTrack(Track t) async => 0;
  int get maxBytes => 0;  // 0 = unlimited
  Future<void> setMaxBytes(int bytes) async {}
  Future<int> enforceLimit() async => 0;
}

// lib/widget/widget_bridge.dart (H)
class WidgetBridge { WidgetBridge(this.player); final PlayerService player; Future<void> start() async {} Future<void> dispose() async {} }
```
AudioSyncService (F, `lib/telegram/audio_sync_service.dart`) gets two no-op methods: `void startLive() {}` `void stopLive() {}` and `Future<void> syncNew() async {}` (P0a adds them only; F fills them in Wave 2).

### 6. Providers: one file per feature (skeleton, owned by the feature package afterwards)
- `lib/state/playlist_providers.dart`: `playlistDaoProvider`, `playlistsProvider` (FutureProvider, watches `libraryVersionProvider`), `playlistTracksProvider` = `FutureProvider.family<List<Track>, int>`.
- `lib/state/export_providers.dart`: `exportDaoProvider`, `mediaExportServiceProvider`.
- `lib/state/sleep_providers.dart`: `sleepTimerServiceProvider` (Provider, `ref.onDispose(dispose)`), `sleepTimerStateProvider` (StreamProvider with `initialData`-style first value via `async*`: yield `service.state` then `service.states`).
- `lib/state/effects_providers.dart`: `audioEffectsProvider` (overridden in main with the instance), `eqSettingsProvider`, `eqBandsProvider` (FutureProvider).
- `lib/state/lyrics_providers.dart`: `lyricsDaoProvider`, `lyricsServiceProvider`, `lyricsProvider` = `FutureProvider.family<Lyrics?, Track>` keyed on track id (use a small record or `String` id + read the track from repo to avoid identity issues).
- `lib/state/storage_providers.dart`: `sharedPreferencesProvider` (overridden in main), `cacheManagerProvider`, `cacheStatsProvider` (FutureProvider, watches `libraryVersionProvider`).
- `lib/state/widget_providers.dart`: `widgetBridgeProvider`.

### 7. Startup (`lib/state/background.dart`, `lib/main.dart`)
`main.dart`: `final prefs = await SharedPreferences.getInstance(); final effects = AudioEffects(prefs); final audioPlayer = AudioPlayer(audioPipeline: effects.pipeline); final player = PlayerService(downloads, repo, player: audioPlayer); await effects.attach(audioPlayer);` Add overrides `sharedPreferencesProvider`, `audioEffectsProvider`. Keep everything else.

`lib/state/background.dart`:
```dart
/// Starts long-lived services once the user is logged in. Watched by the ready screen in app.dart.
final backgroundServicesProvider = Provider<void>((ref) {
  final auth = ref.watch(authStateProvider).value;
  if (auth is! AuthReady) return;           // use the real ready state class name from auth_service.dart
  ref.read(sleepTimerServiceProvider);       // C
  final sync = ref.read(syncServiceProvider); // F
  sync.startLive();
  unawaited(sync.syncNew());
  ref.onDispose(sync.stopLive);
  unawaited(ref.read(cacheManagerProvider).enforceLimit()); // G
  ref.read(widgetBridgeProvider);            // H (Provider constructs and calls start())
});
```
`lib/ui/app.dart` (owned by P0b) will `ref.watch(backgroundServicesProvider)` in `_ReadyGate`.

### Tests (P0a)
- `migration_v2_test.dart`: build a v1 database by hand (copy the v1 CREATE statements into the test, insert one track and one source chat, `version: 1`), close, open through `LibraryRepository.open(path:)` on the same file, assert tables `playlists`, `playlist_tracks`, `lyrics`, `track_exports` exist, `tracks.downloaded_at` exists, old rows intact, foreign keys pragma returns 1. Use a temp file path (ffi), not memory, because the DB must be reopened.
- `library_repository_test.dart`: `saveDownloadResult` sets `downloadedAt` once and does not overwrite it; `downloadedTracksLru` order; `maxMessageId`; `clearLocalPaths`; `removeSourceChat` removes lyrics/exports/playlist rows of that chat only.
- player test described above.
- Skeleton smoke test `test/skeleton_test.dart` constructing each skeleton with fakes.

### Acceptance
`flutter analyze` clean, all tests pass, `flutter build apk --debug` succeeds, app behavior unchanged.

---

## P0b: UI hooks and stub screens

Owns: `lib/ui/screens/home_screen.dart`, `lib/ui/widgets/track_actions.dart`, `lib/ui/screens/settings_screen.dart`, `lib/ui/screens/now_playing_screen.dart`, `lib/ui/screens/group_detail_screen.dart`, `lib/ui/app.dart`, and the stub files below. Runs in parallel with P0a (it only uses names fixed in this spec; if `flutter analyze` complains about a missing provider from P0a, wait for P0a, do not create it).

### Stub files (create with a valid minimal body; the Wave 2 owner replaces them wholesale)
| Stub | Signature | Owner of body |
|------|-----------|---------------|
| `lib/ui/widgets/export_actions.dart` | `Future<void> exportTracksWithUi(BuildContext, WidgetRef, List<Track> tracks, {String? label})`, `Future<void> exportAllDownloadedWithUi(BuildContext, WidgetRef)` | A |
| `lib/ui/widgets/add_to_playlist_sheet.dart` | `Future<void> showAddToPlaylistSheet(BuildContext, WidgetRef, List<Track> tracks)` | B |
| `lib/ui/screens/playlists_tab.dart` | `class PlaylistsTab extends ConsumerWidget` (empty state only) | B |
| `lib/ui/screens/playlist_detail_screen.dart` | `class PlaylistDetailScreen extends ConsumerWidget { const PlaylistDetailScreen({super.key, required this.playlistId, required this.name}); }` | B |
| `lib/ui/widgets/sleep_timer_button.dart` | `class SleepTimerButton extends ConsumerWidget` (IconButton `Icons.bedtime_outlined`, tooltip "Sleep timer", onPressed no-op) | C |
| `lib/ui/widgets/sleep_timer_sheet.dart` | `Future<void> showSleepTimerSheet(BuildContext, WidgetRef)` | C |
| `lib/ui/screens/equalizer_screen.dart` | `class EqualizerScreen extends ConsumerWidget` (Scaffold, AppBar "Equalizer") | D |
| `lib/ui/screens/lyrics_screen.dart` | `class LyricsScreen extends ConsumerStatefulWidget { const LyricsScreen({super.key, required this.track}); final Track track; }` | E |
| `lib/ui/screens/storage_screen.dart` | `class StorageScreen extends ConsumerWidget` | G |

### Home tabs (`home_screen.dart`)
M3 NavigationBar allows at most 5 destinations. New order: **Songs, Artists, Albums, Playlists, Chats**. Genres moves into the Albums tab: at the top of the Albums tab content put a `SegmentedButton<_BrowseMode>` with two segments "Albums" and "Genres" (48 dp tall, full width minus 16 dp gutters); the selected segment decides whether `GroupsTab(albums)` or `GenresTab` is shown; the Home title row text follows ("Albums" / "Genres"). The Playlists tab uses icon `Icons.queue_music_rounded` / outlined variant, and a trailing `FloatingActionButton.small`-style "New playlist" action is owned by B inside `PlaylistsTab` itself. Update `_titles`, the `IndexedStack` children and the destinations. Song search bar visibility rule stays as the polish worker left it.

### Track actions (`track_actions.dart`)
Order of items: Play next, Add to queue, **Add to playlist** (`Icons.library_add_outlined`, calls `showAddToPlaylistSheet(context, ref, [track])` after closing the sheet), Favorite, Download, **Save to phone** (`Icons.save_alt_rounded`; calls `exportTracksWithUi(context, ref, [track], label: track.title)`; when the track is not downloaded the subtitle reads "Downloads first"), **Lyrics** (`Icons.lyrics_outlined`, pushes `LyricsScreen(track: track)` via the project's expressive route helper), Go to artist, Go to album. Capture `context`-dependent objects (navigator, messenger) before closing the sheet as the existing code does.

### Group detail (`group_detail_screen.dart`)
In the app bar add a `PopupMenuButton` (more_vert) with "Save downloaded songs to phone" which calls `exportTracksWithUi(context, ref, tracksOfThisGroupThatAreDownloaded, label: groupLabel)`, and "Add all to playlist" calling `showAddToPlaylistSheet(context, ref, allTracksOfGroup)`. Disabled with helper text when nothing is downloaded (export only).

### Settings (`settings_screen.dart`)
Add a new group "Audio" and one under "Storage", in the same grouped-container style as the existing rows:
- Equalizer (`Icons.equalizer_rounded`, subtitle shows preset name via `eqSettingsProvider`, e.g. "Off" / "Rock") pushes `EqualizerScreen`.
- Storage (`Icons.storage_rounded`, subtitle "1.4 GB used" from `cacheStatsProvider`, "Calculating..." while loading) pushes `StorageScreen`.
- Save downloaded songs to phone (`Icons.save_alt_rounded`) calls `exportAllDownloadedWithUi`.
Keep existing rows (chats, sync, download all, diagnostics, log out) untouched.

### Now Playing (`now_playing_screen.dart`)
Keep the polish worker's slots (status line, error container). In the secondary controls row (shuffle, repeat, queue) the new order is: shuffle, repeat, **Lyrics** (`Icons.lyrics_outlined`, pushes `LyricsScreen`), **`SleepTimerButton`**, queue. The row must fit at 360 dp width and font scale 1.3: five 48 dp buttons, spaced with `MainAxisAlignment.spaceEvenly`. Add a "more" IconButton (`Icons.more_vert`) at the trailing end of the track info row that calls `showTrackActions` for the current track (equalizer is reachable from Settings only, and from this track-actions sheet we add nothing more). The sleep remaining time is rendered by `SleepTimerButton` itself (C), so this row needs no other change.

### App (`app.dart`)
In `_ReadyGate.build` add `ref.watch(backgroundServicesProvider);`.

### Tests
Widget tests (`test/ui/phase2_hooks_test.dart`): Home shows 5 destinations including "Playlists" and no "Genres"; Albums tab has the segmented control and switching shows genres; track actions sheet contains "Add to playlist", "Save to phone", "Lyrics" (override providers with fakes as the existing UI tests do).

### Acceptance
Analyze clean; tests pass; every new control reachable and opens its stub; no overflow at 360 dp and text scale 1.3; no hard-coded colors.

---

## A: Save to phone (MediaStore export)

Choice: a small Kotlin MethodChannel, no package. Reason: the only maintained pub packages for this either wrap the old `MediaStore` flow poorly or pull in a broad storage permission model; the platform code needed is about 120 lines, and we control dedupe and metadata. `permission_handler` (already a dependency) covers WRITE_EXTERNAL_STORAGE on Android 9 and below.

Owns: `android/app/src/main/kotlin/com/amirhosin/tg_music/MainActivity.kt`, `android/app/src/main/kotlin/com/amirhosin/tg_music/MediaExporter.kt` (new), `lib/export/**`, `lib/data/export_dao.dart`, `lib/state/export_providers.dart`, `lib/ui/widgets/export_actions.dart`, tests `test/export/**`, `test/data/export_dao_test.dart`.

### Behavior
- Destination: `Music/TG Music/<Artist>/<Title>.<ext>`. Artist and title sanitized in Dart: replace `\ / : * ? " < > |` and control chars with `_`, trim, collapse whitespace, strip trailing dots, cap each at 80 chars, empty artist becomes `Unknown artist`. Extension from `track.localPath` (lowercase, default `mp3`). If two different tracks map to the same relative path (same artist and title), append ` (2)`, ` (3)`... in Dart by checking `ExportDao` for existing relative paths of other track ids.
- Already exported tracks (row in `track_exports`) are skipped and counted as `skipped`. The Kotlin side also checks MediaStore for an existing row with the same RELATIVE_PATH + DISPLAY_NAME and returns it as `existing` instead of creating a duplicate.
- `downloadMissing: false` (batch actions): non-downloaded tracks are ignored. Single-track action from the track sheet and Now Playing uses `downloadMissing: true` (calls `downloads.ensureLocal`).
- Sequential processing, one file at a time. A failure on one file is counted as `failed`, logged to Diagnostics, and does not stop the batch.

### Dart API (`lib/export/media_export_service.dart`)
```dart
class MediaExportService {
  static const _channel = MethodChannel('com.amirhosin.tg_music/media_export');

  Stream<ExportProgress> exportTracks(List<Track> tracks, {bool downloadMissing = false}) async* {
    if (!await ensurePermission()) { yield ExportProgress.permissionDenied(); return; }
    var done = 0, saved = 0, skipped = 0, failed = 0;
    for (final t in tracks) {
      yield ExportProgress(done: done, total: tracks.length, currentTitle: t.title, saved: saved, skipped: skipped, failed: failed);
      try {
        var track = t;
        if (!track.isDownloaded) {
          if (!downloadMissing) { skipped++; done++; continue; }
          track = await downloads.ensureLocal(track);
        }
        if (await exports.isExported(track.id)) { skipped++; done++; continue; }
        final rel = await _uniqueRelativePath(track);        // 'Music/TG Music/Artist/Title.mp3'
        final result = await _channel.invokeMapMethod<String, Object?>('exportAudio', {
          'sourcePath': track.localPath, 'displayName': p.basename(rel),
          'relativeDir': p.dirname(rel), 'mimeType': _mime(track),
          'title': track.title, 'artist': track.artist, 'album': track.album,
          'year': track.year, 'trackNumber': track.trackNumber,
          'durationMs': track.duration.inMilliseconds,
        });
        await exports.put(track.id, result!['uri'] as String, rel);
        saved++;
      } catch (e, st) { failed++; Diagnostics.recordError('export', e, st); }
      done++;
    }
    yield ExportProgress(done: done, total: tracks.length, saved: saved, skipped: skipped, failed: failed, finished: true);
  }
}
```
`_mime`: from `track.mimeType` if it starts with `audio/`, else from extension (`mp3` audio/mpeg, `m4a` audio/mp4, `flac` audio/flac, `ogg`/`opus` audio/ogg, `wav` audio/x-wav, `aac` audio/aac). `ensurePermission()`: true when `Platform.isAndroid` is false (tests) or SDK >= 29 (use `device_info`-free check: `int.parse` of `Platform.operatingSystemVersion` is unreliable, so ask Kotlin: channel method `sdkInt` returns `Build.VERSION.SDK_INT`); on SDK <= 28 request `Permission.storage` through `permission_handler`.

### Kotlin (`MediaExporter.kt`, registered in `MainActivity`)
```kotlin
class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MediaExporter(applicationContext).register(flutterEngine.dartExecutor.binaryMessenger)
    }
}

class MediaExporter(private val ctx: Context) {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(m: BinaryMessenger) {
        MethodChannel(m, "com.amirhosin.tg_music/media_export").setMethodCallHandler { call, result ->
            when (call.method) {
                "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                "exportAudio" -> io.execute {
                    try { val r = export(call); main.post { result.success(r) } }
                    catch (e: Exception) { main.post { result.error("EXPORT_FAILED", e.message, null) } }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun export(call: MethodCall): Map<String, Any> {
        val src = File(call.argument<String>("sourcePath")!!)
        val name = call.argument<String>("displayName")!!
        val relDir = call.argument<String>("relativeDir")!!            // 'Music/TG Music/Artist'
        val mime = call.argument<String>("mimeType")!!
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val coll = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            ctx.contentResolver.query(coll, arrayOf(MediaStore.Audio.Media._ID),
                "${MediaStore.Audio.Media.RELATIVE_PATH}=? AND ${MediaStore.Audio.Media.DISPLAY_NAME}=?",
                arrayOf("$relDir/", name), null)?.use { c ->
                if (c.moveToFirst()) return mapOf("uri" to ContentUris.withAppendedId(coll, c.getLong(0)).toString(), "existing" to true)
            }
            val values = ContentValues().apply {
                put(MediaStore.Audio.Media.DISPLAY_NAME, name)
                put(MediaStore.Audio.Media.MIME_TYPE, mime)
                put(MediaStore.Audio.Media.RELATIVE_PATH, relDir)
                put(MediaStore.Audio.Media.IS_PENDING, 1)
                put(MediaStore.Audio.Media.TITLE, call.argument<String>("title"))
                put(MediaStore.Audio.Media.ARTIST, call.argument<String>("artist"))
                put(MediaStore.Audio.Media.ALBUM, call.argument<String>("album"))
                call.argument<Int>("year")?.let { put(MediaStore.Audio.Media.YEAR, it) }
                call.argument<Int>("trackNumber")?.let { put(MediaStore.Audio.Media.TRACK, it) }
                call.argument<Int>("durationMs")?.let { put(MediaStore.Audio.Media.DURATION, it) }
                put(MediaStore.Audio.Media.IS_MUSIC, 1)
            }
            val uri = ctx.contentResolver.insert(coll, values) ?: error("MediaStore insert failed")
            try {
                ctx.contentResolver.openOutputStream(uri)!!.use { out -> src.inputStream().use { it.copyTo(out, 256 * 1024) } }
                val done = ContentValues().apply { put(MediaStore.Audio.Media.IS_PENDING, 0) }
                ctx.contentResolver.update(uri, done, null, null)
            } catch (e: Exception) { ctx.contentResolver.delete(uri, null, null); throw e }
            return mapOf("uri" to uri.toString(), "existing" to false)
        }
        // Android 9 and below: write directly under public Music and scan.
        val dest = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC), relDir.removePrefix("Music/") + "/" + name)
        dest.parentFile!!.mkdirs()
        if (!dest.exists()) src.copyTo(dest)
        MediaScannerConnection.scanFile(ctx, arrayOf(dest.absolutePath), arrayOf(mime), null)
        return mapOf("uri" to dest.absolutePath, "existing" to false)
    }
}
```
Imports to add: `android.content.ContentUris, ContentValues, Context`, `android.media.MediaScannerConnection`, `android.os.Build, Environment, Handler, Looper`, `android.provider.MediaStore`, `io.flutter.embedding.engine.FlutterEngine`, `io.flutter.plugin.common.BinaryMessenger, MethodCall, MethodChannel`, `java.io.File`, `java.util.concurrent.Executors`. Cover art is not written separately: the audio file's embedded tags carry it.

### UI (`export_actions.dart`)
- `exportTracksWithUi`: if `tracks` is empty show snackbar "Nothing downloaded to save"; for more than 1 track and when some are not downloaded, only downloaded ones are exported (helper text in the final snackbar: "N not downloaded were skipped"). Collect the `ScaffoldMessenger` before awaiting. Show ONE persistent snackbar (`duration: Duration(days: 1)`) whose content is a `ValueListenableBuilder` over a `ValueNotifier<ExportProgress>`: a Row with `ExpressiveLoader(size: 20)`, `Text('Saving 3 of 12: Title')` (Label Large, `onInverseSurface`) and no dismiss. When the stream finishes, hide it and show the result snackbar: "Saved 12 songs to Music/TG Music" (singular "Saved Title to Music/TG Music"), plus ", 2 already saved" and/or ", 1 failed" when applicable; failure case uses `friendlyError`. Permission denied: "Allow storage access to save songs" with a SnackBarAction "Settings" calling `openAppSettings()`.
- `exportAllDownloadedWithUi`: `repo.downloadedTracks()` then `exportTracksWithUi(..., label: 'library')`; confirm dialog when more than 50 songs ("Save N songs to Music/TG Music?" Cancel/Save).
- Track row/sheet: "Save to phone" shows "Saved" (disabled, check icon) when `ExportDao.isExported`; this check is done inside the sheet via a `FutureBuilder` in P0b? No: keep P0b simple; the item stays enabled and re-tapping reports "already saved" through `skipped`. (Result snackbar then reads "Already saved".)

### Tests
- `export_dao_test.dart`: put/isExported/exportedUris; removing the source chat clears rows.
- `media_export_service_test.dart` with a fake channel (`TestDefaultBinaryMessengerBinding...setMockMethodCallHandler`) and fake `DownloadService`: sanitization (`AC/DC` becomes `AC_DC`), duplicate path suffix ` (2)`, skip already exported, skip non-downloaded when `downloadMissing` false, download when true, failure counted and batch continues, progress sequence ends with `finished`.
- Pure function tests for `sanitizeFileName`.

### Acceptance
Analyze/test/`flutter build apk --debug` green. Device checklist (Z): on Android 10+ and on Android 9 emulator, saving a track makes it visible in the system Files app under Music/TG Music/Artist and in another music app; saving twice does not duplicate; snackbar shows progress and result; no storage permission prompt on Android 10+.

---

## B: Playlists

Owns: `lib/data/playlist_dao.dart`, `lib/state/playlist_providers.dart`, `lib/ui/screens/playlists_tab.dart`, `lib/ui/screens/playlist_detail_screen.dart`, `lib/ui/widgets/add_to_playlist_sheet.dart`, `lib/ui/widgets/playlist_name_dialog.dart` (new), `test/data/playlist_dao_test.dart`, `test/ui/playlists_test.dart`.

### DAO (schema is created by P0a; do not touch the repository)
- `create(name)`: trims; empty name throws `ArgumentError`; names are not unique-constrained but the dialog warns on an exact (case-insensitive) duplicate and still allows it. Returns the row.
- `playlists()`: `SELECT p.*, (SELECT COUNT(*) FROM playlist_tracks pt JOIN tracks t ON t.id = pt.track_id WHERE pt.playlist_id = p.id) AS track_count ... ORDER BY updated_at DESC`.
- `tracks(id)`: `SELECT t.* FROM playlist_tracks pt JOIN tracks t ON t.id = pt.track_id WHERE playlist_id = ? ORDER BY pt.position`. Tracks that vanished (chat removed) are simply not returned.
- `addTracks(id, ids)`: transaction; skip ids already present (PK conflict, use `INSERT OR IGNORE`); positions continue from `MAX(position)+1` in the given order; sets `updated_at`; returns the count of rows actually inserted. Calls `repo.notifyChanged()` after commit.
- `removeTrack`, then renumber positions densely (`UPDATE ... SET position = (SELECT COUNT(*) FROM playlist_tracks p2 WHERE p2.playlist_id = playlist_tracks.playlist_id AND p2.position < playlist_tracks.position)`), `reorder(playlistId, oldIndex, newIndex)` using the Flutter `ReorderableListView` convention (when `newIndex > oldIndex` subtract 1), implemented by loading ordered track ids, moving in Dart, rewriting positions in one transaction.
- `delete(id)`: cascade removes membership rows (foreign keys are on). `rename(id, name)`.
- `playlistsContaining(trackId)` for the check marks in the add sheet.

### UI
- `PlaylistsTab` (Home tab 4): list of playlists as flat 72 dp rows (same row vocabulary as the track row): 52 dp rounded-16 tile showing a 2x2 mosaic of up to 4 cover arts (fallback `Icons.queue_music_rounded` on `secondaryContainer`), title (Title Medium), subtitle "12 songs" (use `songCountLabel`). Trailing More button: Rename, Delete (confirm dialog with error-colored FilledButton). Tap opens `PlaylistDetailScreen`. A `FloatingActionButton.extended` is NOT used; instead a first list item "New playlist" row (`Icons.add_rounded` on `primaryContainer` tile) opens `showPlaylistNameDialog`. Empty state per DESIGN.md: 48 dp icon, "No playlists yet", "Create one to group songs your way.", FilledButton "New playlist".
- `PlaylistDetailScreen`: large title header (`displaySmall`, like group detail), a row with FilledButton "Play" (stadium, 56 dp) and FilledButton.tonal "Shuffle" (`playQueue` then `setShuffle(true)`, or shuffled copy: use `playerService.setShuffle(true)` before `playQueue`, mirroring what group detail does; read it and copy), then a `ReorderableListView` of the existing `TrackTile` with drag handles (`ReorderableDragStartListener` on a trailing 48 dp `Icons.drag_handle_rounded`), swipe to remove (`Dismissible`, end-to-start, error container background, snackbar "Removed from playlist" with Undo that re-adds at the old position), app bar menu: Rename, Delete playlist, Save downloaded songs to phone (`exportTracksWithUi`). Tapping a row plays the whole playlist from that index. Reordering uses optimistic local list state so the drag does not flicker; persist on drop.
- `showAddToPlaylistSheet(context, ref, tracks)`: modal bottom sheet with drag handle: first row "New playlist" (opens the name dialog, creates, adds, closes), then playlists with a leading check icon when ALL given tracks are already inside (single-track case uses `playlistsContaining`). Tap adds (`addTracks`) and closes with snackbar "Added to Road Trip" or "Already in Road Trip" when 0 inserted; for N tracks "Added 8 songs to Road Trip". Rows 56 dp min height.
- `playlist_name_dialog.dart`: `AlertDialog` with a filled borderless `TextField` (20 dp radius per DESIGN.md Inputs), max 60 chars, autofocus, Save disabled when empty; returns trimmed name.

### Tests
DAO: create/rename/delete cascade; addTracks ordering and dupe skip count; remove renumbers; reorder both directions; tracks missing from `tracks` table are omitted; playlistsContaining; migration-created DB works. Widget: empty state; add sheet adds and shows snackbar text.

### Acceptance
Create, rename, delete, add from track actions and group menus, reorder survives app restart, play/shuffle works, analyze/test green.

---

## C: Sleep timer

Owns: `lib/player/sleep_timer.dart`, `lib/state/sleep_providers.dart`, `lib/ui/widgets/sleep_timer_button.dart`, `lib/ui/widgets/sleep_timer_sheet.dart`, `test/player/sleep_timer_test.dart`, `test/ui/sleep_timer_test.dart`.

### Service
Constructor takes `PlayerService` and an injectable clock/ticker for tests: `SleepTimerService(this.player, {DateTime Function()? now, Duration tick = const Duration(milliseconds: 250)})`.
- `startDuration(d)`: cancels any previous state, sets `endsAt = now() + d`, starts a periodic timer (`tick`). State mode `duration`.
- Each tick: `remaining = endsAt - now()`. If `remaining <= 10 s` set `fading = true` and `player.setVolume(curve(remaining / 10 s))` with `curve(x) = x * x` (perceptually smoother than linear), never below 0. If `remaining <= 0`: `await player.pause()`, then `player.setVolume(1.0)`, state off, cancel timer.
- `startEndOfTrack()`: `player.stopAfterCurrentTrack = true`, mode `endOfTrack`, no countdown. The fade for end-of-track mode: when the current track's `duration - position <= 10 s` (read from `player.snapshots`) fade the volume the same way; when the player pauses because of the flag (state transitions to not playing and the flag has cleared) set volume back to 1.0 and state off.
- `cancel()`: stop timer, `stopAfterCurrentTrack = false`, volume 1.0, state off.
- Any manual `play()` while the volume is below 1 after a fire must find it at 1.0 (fire path restores it; also restore it on `dispose`).
- If the player is paused when the duration expires, nothing to pause; just reset.
- State stream is a broadcast `StreamController<SleepTimerState>`; emit on every tick only when the displayed second changes, plus on every mode change.

```dart
double fadeVolume(Duration remaining) {
  const fade = Duration(seconds: 10);
  if (remaining >= fade) return 1.0;
  final x = (remaining.inMilliseconds / fade.inMilliseconds).clamp(0.0, 1.0);
  return x * x;
}
```

### UI
- `SleepTimerButton`: when off, a 48 dp `IconButton` (`Icons.bedtime_outlined`); when active, a `FilledButton.tonal`-style stadium pill (48 dp tall, `secondaryContainer`) with `Icons.bedtime_rounded` 18 dp and tabular-figure text `12:34` (Label Large; uses the same tabular format helper as the track durations, `lib/ui/util/format.dart`) or the text "End of track". During the fade the text shows "Fading out". Tap opens `showSleepTimerSheet`. Semantics label "Sleep timer, 12 minutes 34 seconds left, double tap to change". The pill appears in the controls row where P0b put the button, so the row must still fit: give the button `Flexible` constraints and let the pill collapse to an icon + "12m" below 340 dp width.
- `showSleepTimerSheet`: bottom sheet, title "Sleep timer" (Title Large), a `Wrap` of `ChoiceChip`s (48 dp min): 5, 10, 15, 30, 45, 60 min and "End of track" (Wrap spacing 8). Selecting one starts the timer, closes the sheet and shows snackbar "Sleep timer set for 30 minutes" / "Will stop after this track". When active, the first element is a status line with remaining time and a `TextButton` "Turn off timer" (cancel + snackbar "Sleep timer off").

### Tests
Fake clock + `FakePlayerService` (see how `audio_handler_test.dart` builds fakes): timer fires pause at expiry and restores volume to 1.0; fade volumes at 10 s, 5 s, 1 s, 0 are 1.0, 0.25, 0.01, 0; cancel restores volume; end-of-track sets then clears the flag and resets state; restarting replaces the old timer. Widget: sheet shows seven options; active pill shows mm:ss.

### Acceptance
Select 5 min: remaining counts down on Now Playing, last 10 s fades audibly, playback pauses, volume is full on the next manual play; end-of-track pauses at the track end; cancel works. Analyze/test green.

---

## D: Equalizer

Owns: `lib/player/audio_effects.dart`, `lib/state/effects_providers.dart`, `lib/ui/screens/equalizer_screen.dart`, `test/player/audio_effects_test.dart`, `test/ui/equalizer_screen_test.dart`.

### Engine
`AudioEffects` (constructed in main by P0a before the `AudioPlayer`):
```dart
class AudioEffects {
  AudioEffects(this.prefs)
      : _eq = Platform.isAndroid ? AndroidEqualizer() : null,
        _loud = Platform.isAndroid ? AndroidLoudnessEnhancer() : null {
    pipeline = AudioPipeline(androidAudioEffects: [if (_eq != null) _eq!, if (_loud != null) _loud!]);
    _settings = EqSettings.fromPrefs(prefs);
  }
  late final AudioPipeline pipeline;
  ...
  Future<void> attach(AudioPlayer player) async {
    // Effect parameters only exist after the platform player is created, which happens when
    // the first source loads. Apply once the player leaves idle and again whenever the
    // audio session id changes (just_audio recreates effects on a new session).
    player.processingStateStream.firstWhere((s) => s != ProcessingState.idle).then((_) => _apply());
    player.androidAudioSessionIdStream.listen((_) => _apply());
  }
}
```
`_apply()`: `_eq.setEnabled(settings.enabled)`, fetch `await _eq.parameters` once (cache as `EqBands`), set each band gain `bands[i].setGain(settings.bandGains[i].clamp(minDb, maxDb))`, `_loud.setEnabled(settings.enabled && loudnessDb > 0)`, `_loud.setTargetGain(loudnessDb)`. Wrap everything in try/catch and log with Diagnostics (devices without effects must not break playback; `bands()` then returns null and the screen shows "Equalizer isn't available on this device").
Settings persisted in SharedPreferences under keys `eq_enabled` (bool), `eq_preset` (string id), `eq_gains` (JSON list of doubles in dB for the CURRENT device band count), `eq_loudness_db` (double, 0 to 10).

Presets are defined as curves over normalized frequency position and resampled to the device's band count (devices have 5 bands typically, some 6 to 10). Define 5-point reference arrays in dB (low to high) and linearly interpolate across `bandCount`, then clamp to device min/max:
Flat `[0,0,0,0,0]`, Bass boost `[5,3,0,0,0]`, Treble boost `[0,0,0,3,5]`, Vocal `[-2,0,3,3,0]`, Rock `[4,2,-1,2,4]`, Pop `[-1,2,4,2,-1]`, Jazz `[3,1,-1,1,3]`, Classical `[3,2,-1,2,3]`, Custom (id `custom`, uses stored gains). Changing a slider switches the preset to `custom`. `EqSettings.preset` default `flat`, enabled default false.

### Screen
`EqualizerScreen`: AppBar "Equalizer" with a `Switch` (enable) at the trailing side; body: preset chips in a horizontally scrolling row of `ChoiceChip`s; below, the band sliders: one vertical slider per band (use `RotatedBox(quarterTurns: 3, child: Slider(...))` inside a SizedBox height 220) with the dB value above (tabular, "+3") and the frequency label below ("60 Hz", "1 kHz", "14 kHz"); a "Loudness boost" section with a horizontal `Slider` 0 to 10 dB and helper text "Makes quiet music louder. High values can distort."; a "Reset" `TextButton` (sets Flat, loudness 0). Sliders are disabled (reduced opacity, with helper text "Turn the equalizer on to adjust") while disabled. Persist on `onChangeEnd` (apply live on `onChanged` throttled to 50 ms). Uses theme roles only; sliders have `semanticFormatterCallback` "60 hertz, plus 3 decibels". Empty/unsupported state per DESIGN.md.

### Tests
Pure logic: preset resampling for 5, 6 and 10 bands; clamping to device range; JSON round trip of `EqSettings`; unknown preset id falls back to flat; band-count change resets custom gains to zeros. Widget: screen with a fake `AudioEffects` (inject through `audioEffectsProvider` override): toggling a preset updates sliders; unsupported state text.

### Acceptance
On device: enabling Bass boost audibly changes sound, setting persists after app restart, no crash on a device/emulator without effects (logs only). Analyze/test green.

---

## E: Synced lyrics

Owns: `lib/lyrics/**` (lrc_parser.dart, lrclib_client.dart, lyrics_service.dart, embedded_lyrics.dart), `lib/data/lyrics_dao.dart`, `lib/state/lyrics_providers.dart`, `lib/ui/screens/lyrics_screen.dart`, tests `test/lyrics/**`, `test/ui/lyrics_screen_test.dart`.

### LRC parser (`lrc_parser.dart`)
`List<LyricLine> parseLrc(String raw)`; pure function.
- Line tags `[mm:ss.xx]`, `[mm:ss.xxx]`, `[mm:ss]`, `[m:ss]`, minutes may exceed 59. A line may carry several leading tags (`[00:10.00][01:20.00]chorus`); emit one `LyricLine` per tag.
- `[offset:+500]` metadata (ms, positive means lyrics appear earlier): apply `time - offset`, clamp at zero. Other metadata tags (`[ar:]`, `[ti:]`, `[al:]`, `[by:]`, `[length:]`) ignored.
- Strip enhanced-LRC inline word tags `<00:12.30>`; trim; keep empty-text lines (they are instrumental gaps) but collapse consecutive empties.
- Sort by time (stable). `bool looksSynced(String)` returns true when at least two timestamp tags are found.
- `int activeLineIndex(List<LyricLine> lines, Duration position)`: last index with `time <= position + 150 ms` via binary search; -1 before the first line.

### LRCLIB client (`lrclib_client.dart`)
`dart:io` `HttpClient`, `userAgent = 'TG Music (github.com/russellzparadox/tg-music)'`, connection timeout 8 s, overall 12 s, one retry on `SocketException`/5xx, HTTP injectable (`Future<HttpClientRequest> Function(Uri)` or take an `HttpClient`) for tests.
- `GET https://lrclib.net/api/get?artist_name=&track_name=&album_name=&duration=` with Uri query encoding (use `Uri.https('lrclib.net', '/api/get', {...})`). `duration` in whole seconds from `track.duration`; omit `album_name` when unknown and omit `duration` when 0. 404 means no match (not an error).
- Fallback `GET /api/search?track_name=&artist_name=` (omit artist when unknown): pick the first result whose `|duration - track.duration| <= 3 s` (if durations are known; otherwise first), preferring one with non-empty `syncedLrc`; if none within tolerance, take none.
- Response fields: `syncedLrc`, `plainLyrics`, `instrumental` (bool), `duration`. Return `LrclibResult` with those.
- Clean query inputs: strip file-extension-like suffixes, bracketed noise from the title (`(Official Video)`, `[HD]`, `(Lyrics)`), and when the artist is "Unknown artist" parse `"Artist - Title"` from the title or file name before calling.

### Embedded lyrics (`embedded_lyrics.dart`)
`Future<String?> readEmbeddedLyrics(String path)`: run in `Isolate.run` (like `_readMetadataSync` in download_service): `readMetadata(File(path), getImage: false).lyrics`. Works for ID3 USLT, Vorbis LYRICS/UNSYNCEDLYRICS, MP4 ©lyr (provided by `audio_metadata_reader`). Empty strings become null. Embedded text that `looksSynced` is parsed as LRC.

### Service (`lyrics_service.dart`)
```dart
Future<Lyrics?> lyricsFor(Track track, {bool forceRefresh = false}) async {
  final cached = forceRefresh ? null : await dao.get(track.id);
  if (cached != null) {
    final negative = cached.source == 'none';
    if (!negative || DateTime.now().difference(cached.fetchedAt) < const Duration(days: 7)) return _fromRow(cached);
  }
  String? embedded;
  if (track.isDownloaded) embedded = await readEmbeddedLyrics(track.localPath!);
  if (embedded != null && looksSynced(embedded)) { await dao.put(row('embedded', synced: embedded)); return ...; }
  final remote = await client.fetch(track).catchError((_) => null);   // network failure: do not cache a miss
  if (remote has syncedLrc or plain) { store 'lrclib'; return; }
  if (embedded != null) { store 'embedded' plain; return; }
  await dao.put(row('none'));  // only when the network call succeeded with 404/empty
  return null;
}
```
A network error (timeout, offline) returns null WITHOUT writing a negative cache row, so the next open retries. `instrumental == true` is cached and shown as "Instrumental".
The streaming worker may play tracks that are not fully downloaded: lyrics lookup must not depend on a local file.

### Screen (`lyrics_screen.dart`)
Full screen route from Now Playing and track actions. Layout: top app bar (back, track title Title Medium, artist Body Medium), body = lyrics, bottom = a compact transport (play/pause `ExpressivePlayButton` 48 dp and position via the same `playerSnapshotProvider`), so the user can control playback without leaving.
- Loading: skeleton lines (SurfaceContainerHigh blocks), not a spinner. Not found: empty state (48 dp `Icons.lyrics_outlined`, "No lyrics found", sentence "We looked on LRCLIB and in the file's tags.", `TextButton` "Try again" that calls `forceRefresh`). Offline error: inline error container with Retry. Instrumental: "Instrumental".
- Synced: `ListView` with vertical padding of half the viewport, each line a `Text` in Headline Small; current line `onSurface` and w700, others `onSurfaceVariant` at 0.6 opacity (animated with `AnimatedDefaultTextStyle`/`AnimatedOpacity`, 220 ms, skipped when `MediaQuery.disableAnimationsOf`). Auto-scroll: a `GlobalKey` per line; when the active index changes call `Scrollable.ensureVisible(key.currentContext!, alignment: 0.38, duration: 350 ms, curve: Curves.easeOutCubic)` (duration zero with reduced motion). If the user drags the list manually, pause auto-scroll for 3 s (track via `NotificationListener<UserScrollNotification>`), and show a small tonal "Jump to current line" button until auto-scroll resumes. Tap on a line: `playerService.seek(line.time)` and snackbar-free feedback (the line highlights). Empty-text lines render as a 24 dp spacer with a `Icons.music_note_rounded` glyph.
- Unsynced (plain text): selectable `SelectableText` in Body Large with 1.6 line height, no highlighting; a caption "Not synced" (Label Medium).
- The active index is read with `ref.watch(playerSnapshotProvider.select((s) => activeLineIndex(lines, s.value?.position ?? Duration.zero)))` so the list does not rebuild at every position tick. When the current track changes while the screen is open, reload for the new track.
- Accessibility: each line a `Semantics(button: true, label: 'Seek to <text>')`; the highlighted line has `liveRegion: false` (no spam); respect text scale (use `Text` not fixed heights).

### Tests
Parser: multiple tags, offset, enhanced tags, bad lines, ordering, `activeLineIndex` boundaries; client with a fake HTTP (200 with synced, 404 then search fallback with duration tolerance, offline error does not cache); service: cache hit, negative cache expiry, embedded synced short-circuit, embedded plain fallback when LRCLIB empty, no negative row on network error; `readEmbeddedLyrics` against a tiny fixture with ID3 USLT built in the test (use `updateMetadata` with `lyric` on a copied minimal mp3 if one exists in the repo test assets; otherwise skip that test with a note); widget: highlighted line follows position, tap seeks.

### Acceptance
Opening Lyrics for a typical song shows synced lyrics within a few seconds, highlight stays within 0.3 s of the audio, auto-scroll is smooth, tap seeks, second open is instant (cached) and works offline, plain lyrics render. Analyze/test green.

---

## F: Auto-sync new songs

Owns: `lib/telegram/audio_sync_service.dart` (fills the `startLive`, `stopLive`, `syncNew` methods P0a added; existing methods unchanged), `test/telegram/audio_sync_live_test.dart`.

### Live updates
`TdClient.updates` is a broadcast `Stream<td.TdObject>`. Implementation:
```dart
StreamSubscription<td.TdObject>? _liveSub;
StreamSubscription<void>? _chatsSub;
Set<int> _sourceIds = {};
final _pending = <Track>[];
Timer? _flush;

void startLive() {
  if (_liveSub != null) return;
  Future<void> reload() async => _sourceIds = (await repo.sourceChats()).map((c) => c.chatId).toSet();
  unawaited(reload());
  _chatsSub = repo.changes.listen((_) => reload());
  _liveSub = client.updates.listen((u) {
    if (u is! td.UpdateNewMessage) return;
    final msg = u.message;
    if (!_sourceIds.contains(msg.chatId)) return;
    final track = trackFromMessage(msg);     // same filter as full sync: audio messages and audio documents
    if (track == null) return;
    _pending.add(track);
    _flush ??= Timer(const Duration(milliseconds: 500), _flushPending);   // batch bursts (forwarded albums)
  });
}
Future<void> _flushPending() async {
  final batch = List.of(_pending); _pending.clear(); _flush = null;
  try { final added = await repo.upsertTracks(batch); if (added > 0) Diagnostics.log('sync', 'live: +$added'); }
  catch (e) { Diagnostics.log('sync', 'live upsert failed: $e'); }
}
void stopLive() { _liveSub?.cancel(); _chatsSub?.cancel(); _flush?.cancel(); _liveSub = _chatsSub = null; _flush = null; }
```
Also handle `td.UpdateDeleteMessages` (`chatId`, `messageIds`, `isPermanent`, `fromCache`): when `isPermanent && !fromCache` and the chat is a source, call a new repository-free path: use `repo.database` via a small helper in this file, `DELETE FROM tracks WHERE chat_id = ? AND message_id IN (...)`, then `repo.notifyChanged()`. (The repository is not edited; using `repo.database` is allowed.) Ignore tracks currently playing: they simply vanish from lists; PlayerService keeps its in-memory queue.
A new track appears in the library through `repo.changes`, so UI lists refresh without extra code. Show no snackbar; a subtle `SyncBanner` update is not needed.

### Incremental sync on start
`Future<void> syncNew()`:
for each source chat (sequential): `final since = await repo.maxMessageId(chatId)`; if `since == 0` skip (chat was never synced; the user triggers a full sync from the UI; do not auto-run a full sync). Else paginate `SearchChatMessages` newest first for each filter (audio and document, same as `_syncChat`), from_message_id 0, page 100, stop the filter as soon as a page contains a message with `id <= since` (drop those and stop); collect tracks via `trackFromMessage`; `upsertTracks`; do NOT touch `last_synced` semantic beyond `setLastSynced(now)`. Errors per chat are logged and the loop continues. Do not emit `SyncProgress` events (silent), except one `done` is NOT sent either; the banner should stay hidden. Guard re-entrancy with a `_syncingNew` flag; reuse `_running` to skip chats already syncing. Call `client.send(GetChat)` first as `_syncChat` does.

### Tests
Using the existing `audio_sync_service_test.dart` fakes for `TdClient` (read how it fakes `send` and `updates`; if `updates` is not fakeable add a constructor-injected `Stream<td.TdObject>? updates` parameter to `AudioSyncService` defaulting to `client.updates`): new audio message in a source chat is inserted after the flush delay (use `fakeAsync`); message in a non-source chat ignored; non-audio ignored; burst of 5 results in one upsert; `stopLive` stops reacting; `syncNew` stops at the known id and inserts only newer; `syncNew` skips never-synced chats; permanent delete removes rows.

### Acceptance
With the app open, sending a song to a picked chat from another device makes it appear in Songs within a couple of seconds; restarting the app after songs were posted while closed adds only the new ones, fast. Analyze/test green.

---

## G: Storage management

Owns: `lib/storage/**`, `lib/state/storage_providers.dart`, `lib/ui/screens/storage_screen.dart`, `test/storage/cache_manager_test.dart`, `test/ui/storage_screen_test.dart`.

### CacheManager
Dependencies: `TdClient client`, `LibraryRepository repo`, `SharedPreferences prefs`, `PlayerService player`.
- `stats()`: `totalBytes` and `trackCount` from `repo.downloadedBytes()` / `repo.downloadedTracks().length` (cheap, DB based; these are full local copies). Per chat: `repo.downloadedBytes(chatId: ...)` for each source chat. Also call `td.GetStorageStatistics(chatLimit: 100)` (returns `StorageStatistics{size,count,byChat}`) to get TDLib's real total including partial/streamed files and covers; `CacheStats.tdlibBytes` shows it as "Telegram cache". Catch errors (offline start) and leave it null. Cover images in `<appSupport>/covers` are counted separately via a directory walk and listed as "Covers".
- `clearTrack(track)`: `client.send(td.DeleteFile(fileId: track.fileId))` (ignore error 400/404), delete `track.localPath` file if still present, `repo.clearLocalPaths([track.id])`. Returns bytes freed (`track.fileSize`).
- `clearChat(chatId)` and `clearAll()`: for the set of downloaded tracks (excluding the one currently playing and the next in the queue, read from `player.snapshot`) do `DeleteFile` for each (sequential, with a small concurrency of 4), then `repo.clearLocalPaths`. Additionally call `td.OptimizeStorage(size: -1, ttl: -1, count: -1, immunityDelay: 0, fileTypes: const [td.FileTypeAudio()], chatIds: [chatId] (or empty), excludeChatIds: const [], returnDeletedFileStatistics: false, chatLimit: 20)` to drop partial files TDLib still holds. Report bytes freed as the pre/post difference of `downloadedBytes()`.
- `maxBytes`/`setMaxBytes`: SharedPreferences key `cache_max_bytes` (0 = unlimited, the default). `keepFavorites` key `cache_keep_favorites` (default true).
- `enforceLimit()`: if `maxBytes == 0` return 0; `total = repo.downloadedBytes()`; if `total <= maxBytes` return 0; walk `repo.downloadedTracksLru()` (least recently played first), skipping the playing track, the next 2 queue tracks and (if `keepFavorites`) favorites, deleting via `clearTrack` until `total <= maxBytes * 0.9` (hysteresis so it does not run on every download). Log to Diagnostics. Called at app start (background.dart) and after downloads complete: subscribe in the constructor? No: `cacheManagerProvider` listens to `repo.changes` with a 30 s debounce and runs `enforceLimit` only if `maxBytes > 0`; dispose the subscription via `ref.onDispose`.

### Screen (`StorageScreen`, reached from Settings)
Large title "Storage". Sections in the grouped-container style used in Settings:
1. Summary card (SecondaryContainer, 28 dp radius): big number "1.4 GB" (Display Small), label "Downloaded songs", a segmented bar (4 dp rounded) of downloaded vs the max limit when a limit is set; below it "Telegram cache 1.6 GB" and "Covers 24 MB" in Body Medium. Use `formatBytes` from `lib/ui/util/format.dart` (add it only if missing: it is the one allowed edit in that file, if the polish worker has not already added one, otherwise reuse).
2. "Cache limit" row: opens a bottom sheet with radio choices Unlimited, 1 GB, 2 GB, 5 GB, 10 GB, 20 GB; subtitle shows current. Beneath it a `SwitchListTile` "Keep favorites" with helper "Least recently played songs are removed first when the limit is reached."
3. "By chat" list: for each source chat a row with title, "N songs, 340 MB" and a trailing `TextButton` "Clear" (confirm dialog: "Remove downloaded files for <chat>? Songs stay in your library and download again when played. Copies saved to Music are not touched." Error-colored confirm).
4. FilledButton.tonal "Clear all downloads" at the bottom (same confirm), loading state via `ExpressiveLoader` in the button, result snackbar "Freed 1.2 GB".
Empty state when nothing is downloaded: icon, "Nothing downloaded", "Songs you play or download are kept here so they work offline."

### Tests
Fake `TdClient` and in-memory repo: `clearTrack` calls DeleteFile and nulls `local_path`; `clearAll` skips the playing track; `enforceLimit` deletes oldest-played first until under 90% of the limit, keeps favorites when set, does nothing when unlimited or under the limit; LRU uses `downloaded_at` when never played; byte accounting. Widget: limit sheet persists the choice; clear confirmation flow.

### Acceptance
Numbers match what is on disk within the TDLib rounding; clearing a chat frees space and tracks still play (re-download); setting a 1 GB limit with 2 GB downloaded trims to about 900 MB on next start. Analyze/test green.

---

## H: Home-screen widget

Choice: `home_widget` ^0.10.0 (pub.dev: maintained, 0.10.0 on 2026-09-17, 160/160 points, 240k downloads/30 days, `topic:home-screen-widget`). It provides the shared-preferences bridge (`HomeWidget.saveWidgetData`) and `HomeWidget.updateWidget`; the native `HomeWidgetProvider` base class reads that data. Buttons do NOT use home_widget's Dart background callbacks (they run in a separate isolate with no player); they send media-button broadcasts to audio_service's existing receiver, which drives the same `TgAudioHandler`.

Owns: `lib/widget/**`, `lib/state/widget_providers.dart`, `android/app/src/main/AndroidManifest.xml` (widget receiver only; wave 2, nobody else edits it), `android/app/src/main/kotlin/com/amirhosin/tg_music/MusicWidgetProvider.kt` (new), `android/app/src/main/res/layout/music_widget.xml`, `res/xml/music_widget_info.xml`, `res/drawable/widget_*.xml`, `res/values/widget_strings.xml`, `test/widget/widget_bridge_test.dart`.

### Dart (`widget_bridge.dart`)
`WidgetBridge(PlayerService player, {WidgetData sink})` where the sink is an injectable thin wrapper over `HomeWidget` for tests. `start()` subscribes to `player.snapshots`, de-duplicates on (track id, playing, coverPath) so it does not write at the 200 ms position tick, and for a change does:
```dart
await HomeWidget.saveWidgetData<String>('title', t?.title ?? 'TG Music');
await HomeWidget.saveWidgetData<String>('artist', t?.artist ?? 'Nothing playing');
await HomeWidget.saveWidgetData<String>('cover', t?.coverPath ?? '');
await HomeWidget.saveWidgetData<bool>('playing', s.playing);
await HomeWidget.updateWidget(qualifiedAndroidName: 'com.amirhosin.tg_music.MusicWidgetProvider');
```
Catch all errors (no widget placed is not an error). Skip entirely when not Android. The provider `widgetBridgeProvider` constructs, calls `start()`, `ref.onDispose(dispose)`.

### Manifest (inside `<application>`)
```xml
<receiver android:name=".MusicWidgetProvider" android:exported="true">
  <intent-filter><action android:name="android.appwidget.action.APPWIDGET_UPDATE"/></intent-filter>
  <meta-data android:name="android.appwidget.provider" android:resource="@xml/music_widget_info"/>
</receiver>
```

### Kotlin (`MusicWidgetProvider.kt`)
```kotlin
class MusicWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray, prefs: SharedPreferences) {
        ids.forEach { id ->
            val v = RemoteViews(ctx.packageName, R.layout.music_widget)
            v.setTextViewText(R.id.w_title, prefs.getString("title", "TG Music"))
            v.setTextViewText(R.id.w_artist, prefs.getString("artist", "Nothing playing"))
            v.setImageViewResource(R.id.w_play, if (prefs.getBoolean("playing", false)) R.drawable.widget_pause else R.drawable.widget_play)
            val cover = prefs.getString("cover", "") ?: ""
            val bmp = if (cover.isNotEmpty()) decodeScaled(cover, 256) else null
            if (bmp != null) v.setImageViewBitmap(R.id.w_cover, bmp) else v.setImageViewResource(R.id.w_cover, R.drawable.widget_cover_placeholder)
            v.setOnClickPendingIntent(R.id.w_prev, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_PREVIOUS, 1))
            v.setOnClickPendingIntent(R.id.w_play, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, 2))
            v.setOnClickPendingIntent(R.id.w_next, mediaButton(ctx, KeyEvent.KEYCODE_MEDIA_NEXT, 3))
            val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
            v.setOnClickPendingIntent(R.id.w_root, PendingIntent.getActivity(ctx, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            mgr.updateAppWidget(id, v)
        }
    }
    private fun mediaButton(ctx: Context, key: Int, req: Int): PendingIntent {
        val i = Intent(Intent.ACTION_MEDIA_BUTTON).setComponent(ComponentName(ctx, "com.ryanheise.audioservice.MediaButtonReceiver"))
            .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, key))
        return PendingIntent.getBroadcast(ctx, req, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
    private fun decodeScaled(path: String, size: Int): Bitmap? { /* BitmapFactory.Options inJustDecodeBounds, inSampleSize, decodeFile; null on failure */ }
}
```
`R` is `com.amirhosin.tg_music.R`. If a device ignores a DOWN-only key event, also send the matching `ACTION_UP` (a second broadcast is not possible from one PendingIntent, so the receiver may need both: verify on device in Z; if needed set `FLAG_ACTIVITY`-free workaround: route through a tiny `WidgetActionReceiver` that fires both events to `MediaButtonReceiver`; spec this only if the device test fails).

### Resources
- `res/xml/music_widget_info.xml`: `minWidth="250dp" minHeight="110dp" targetCellWidth="4" targetCellHeight="2" resizeMode="horizontal|vertical" updatePeriodMillis="0" initialLayout="@layout/music_widget" previewLayout="@layout/music_widget" widgetCategory="home_screen"`.
- `res/layout/music_widget.xml`: root `LinearLayout` (id `w_root`, horizontal, padding 12dp, `@drawable/widget_background`: rounded 28dp rectangle, color `?android:attr/colorBackground`-like: use `@android:color/system_neutral1_800` in `values-night-v31` and `system_neutral1_50` in `values-v31`, fixed colors fallback `#FF1E1B20` / `#FFFFFBFF` for older versions in `values/colors_widget.xml`); left `ImageView w_cover` 72dp square with rounded 16dp outline (`android:clipToOutline`, `outlineProvider="background"` with a rounded drawable); middle vertical `LinearLayout` weight 1 with `w_title` (16sp bold, single line, ellipsize end) and `w_artist` (14sp, single line, secondary color), below it a horizontal row with three 44dp `ImageButton`s `w_prev`, `w_play`, `w_next` (transparent background with `?android:attr/selectableItemBackgroundBorderless`, content descriptions "Previous", "Play or pause", "Next"). Vector drawables `widget_prev`, `widget_play`, `widget_pause`, `widget_next`, `widget_cover_placeholder` (24dp Material icons paths).
- Dynamic color tint for glyphs via `@android:color/system_accent1_600` on v31+, `#FF6750A4` fallback.

### Limitation to document in the app (a one-line Diagnostics note and in the PR description)
Buttons control playback while the audio service is alive (playing or paused with notification). If the app process was killed they open nothing; tapping the widget body launches the app.

### Tests
`widget_bridge_test.dart`: fake sink records writes; a snapshot stream with identical track and playing state writes once; changing playing or track writes again; sink errors are swallowed; no writes before the first snapshot with a track other than the idle placeholder.

### Acceptance
`flutter build apk --debug` compiles Kotlin and resources; on device the widget can be added, shows cover/title/artist, updates when the track changes, prev/play/next work while the notification exists. Analyze/test green.

---

## Waves

Conflict check rule: no two packages in the same wave own the same file (see the ownership tables above).

### Wave 1 (2 packages in parallel)
- **P0a** Foundation (pubspec, manifest permission, DB v2, Track, repository additions, PlayerService hooks, main, background, all skeleton service files and provider files).
- **P0b** UI hooks and stub screens (home/tabs, track actions, settings, Now Playing, group detail, app.dart, nine stub UI files).
They touch disjoint files. P0b only compiles fully once P0a's provider names exist; start both together and let P0b run its final analyze after P0a reports done (or start P0b a few minutes later).

Gate: `flutter pub get && flutter analyze && flutter test && flutter build apk --debug` all green on the merged result before Wave 2.

### Wave 2 (8 packages fully parallel: A, B, C, D, E, F, G, H)
Each owns a disjoint set of files (A: export + MainActivity.kt; B: playlists; C: sleep; D: effects; E: lyrics; F: audio_sync_service.dart; G: storage; H: widget + manifest receiver). Dependencies between them are only on skeleton APIs fixed in Wave 1. If an agent budget limit is needed, run as two batches of four: (A, B, E, G) then (C, D, F, H); the batches do not conflict either.

Reminder of cross-package seams (all already hooked up in Wave 1):
- B's playlist detail menu and group detail call A's `exportTracksWithUi`.
- Now Playing buttons call E's `LyricsScreen` and C's `SleepTimerButton`; Settings rows call D's and G's screens and A's `exportAllDownloadedWithUi`.
- G deletes files that A's exported copies do not depend on (copies in Music are independent files).

### Wave 3 (1 package)
**Z Integration** (sequential, may be done by a stronger model): merge all, run `flutter analyze`, `flutter test`, `flutter build apk --release` (or debug), fix cross-feature issues, device checklist (export visible in Files app, playlist reorder persistence, sleep fade, EQ audible, lyrics sync, live sync, cache limit, widget buttons), update `README`/`PRODUCT.md` feature lists, and run a read-only review (`docs/REVIEW.md` style) of the whole diff.

### Package choices summary
- No new runtime package for A, B, C, D, E, F, G: Kotlin MethodChannel for MediaStore, `dart:io` HttpClient for LRCLIB, just_audio's built-in `AndroidEqualizer`/`AndroidLoudnessEnhancer`/`AudioPipeline`, `audio_metadata_reader` (already present) for embedded lyrics, `shared_preferences` for settings.
- One new package: `home_widget ^0.10.0` (H), verified on pub.dev.
