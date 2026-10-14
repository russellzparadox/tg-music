# TG Music review (integration seams)

Ordered most severe first. Line numbers refer to the files as they are now.
Each fix is meant to be applied literally; run `flutter analyze` and `flutter test` afterwards.

## Verified OK (no change needed)

- `convertJsonToObject` DOES fill `extra` from `"@extra"` for every class a function can return (checked `Ok`, `TdError`, `File`, `Message`, `Chat`, `FoundChatMessages`, `AuthorizationState*`). The 334 classes without `@extra` are nested value objects, never top-level results. Request/response matching in `TdClient` works.
- Receive isolate is sound: `TdPlugin.instance` is a per-isolate `static late`, so the `initialize()` inside `_receiveLoop` is required and correct; `td_receive` is only called from that one isolate; `TdObject`s are plain Dart objects and can be sent over the `SendPort`. Using the client id returned by `tdCreateClientId` for every `tdSend` is right.
- Updates emitted before `AuthService` subscribes are lost, but `AuthService.start()` recovers with `GetAuthorizationState`, and `_paramsSent` stops a double `SetTdlibParameters`. Chat and file updates only matter after `LoadChats`, which runs after `ChatService.start()` (via `sessionStartProvider` in `_ReadyGate`), so nothing important is lost.
- `PlayerService.moveInQueue(from, to)` matches `ReorderableListView.onReorderItem`: that callback (unlike the old `onReorder`) already passes the index AFTER removal, so no `-1` adjustment is needed. Do not add one. The `remap` logic is correct.
- `start()` on `AuthService`, `ChatService` and `DownloadService` is guarded by `_sub != null`; no duplicate subscriptions.
- `SearchChatMessages`, `DownloadFile`, `LoadChats`, `SetTdlibParameters` field names all match the tdapi classes.

---

## 1. [blocker] Android: just_audio_background cannot start (manifest and MainActivity are the Flutter defaults)

Files: `android/app/src/main/AndroidManifest.xml` (whole file), `android/app/src/main/kotlin/com/amirhosin/tg_music/MainActivity.kt:1-5`.

Problem: no audio service, no media button receiver, no permissions, `MainActivity` extends `FlutterActivity`. `JustAudioBackground.init` in `main.dart` throws (or playback crashes), so the app lands on the "could not start" screen. Android 14 also kills the foreground service without `FOREGROUND_SERVICE_MEDIA_PLAYBACK`. The label is the raw `tg_music`.

Fix:
1. `MainActivity.kt` becomes exactly:
```kotlin
package com.amirhosin.tg_music

import com.ryanheise.audioservice.AudioServiceActivity

class MainActivity : AudioServiceActivity()
```
2. In `AndroidManifest.xml`:
   - add `xmlns:tools="http://schemas.android.com/tools"` to the `<manifest>` tag;
   - as the first children of `<manifest>` (before `<application>`) add:
```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.WAKE_LOCK"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>
<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
```
   - change `android:label="tg_music"` to `android:label="TG Music"`;
   - inside `<application>`, after the `</activity>` tag and before the `flutterEmbedding` meta-data, add:
```xml
<service
    android:name="com.ryanheise.audioservice.AudioService"
    android:foregroundServiceType="mediaPlayback"
    android:exported="true"
    tools:ignore="Instantiable">
    <intent-filter>
        <action android:name="android.media.browse.MediaBrowserService"/>
    </intent-filter>
</service>
<receiver
    android:name="com.ryanheise.audioservice.MediaButtonReceiver"
    android:exported="true"
    tools:ignore="Instantiable">
    <intent-filter>
        <action android:name="android.intent.action.MEDIA_BUTTON"/>
    </intent-filter>
</receiver>
```
   (`android:exported="true"` on the existing MainActivity is already present.)

## 2. [major] Android 13+: notification and lock-screen controls never appear (POST_NOTIFICATIONS is not requested at runtime)

File: `lib/main.dart:~21` (after `JustAudioBackground.init`), `pubspec.yaml`.

Problem: declaring the permission (item 1) is not enough on Android 13+; it must be requested at runtime, otherwise the media notification is suppressed.

Fix: run `flutter pub add permission_handler`. In `main.dart` add `import 'dart:async';` and `import 'package:permission_handler/permission_handler.dart';`. Right after `runApp(ProviderScope(...));` inside the `try` block, add:
```dart
unawaited(Permission.notification.request().catchError((Object _) => PermissionStatus.denied));
```
Playback works if the user declines; only the notification is hidden.

## 3. [major] Download results overwrite favorite / play_count / last_played with a stale Track

Files: `lib/telegram/download_service.dart:143` (`repo.updateTrack(updated)` in `_download`), `:118` (`readMissingTags`), `lib/data/library_repository.dart:161-170` (`updateTrack` writes every column from `Track.toMap()`).

Problem: `_download` starts from the `Track` the caller held when the download began (seconds to minutes ago, or a queue copy). Writing the whole row back resets `favorite`, `play_count`, `last_played` changed meanwhile (e.g. user hearts the playing track while the prefetch of another finishes; `markPlayed` racing with the write).

Fix (narrow repo method, then stop using `updateTrack` for downloads):
1. In `library_repository.dart`, replace `updateTrack` with:
```dart
/// Writes only download/tag results; never touches favorite, play_count,
/// last_played or the sync-owned columns. Returns the fresh row.
Future<Track?> saveDownloadResult(
  String id, {
  required int fileId,
  required String localPath,
  String? coverPath,
  bool? tagsRead,
  String? title,
  String? artist,
  String? album,
  String? genre,
  int? year,
  int? trackNumber,
}) async {
  final values = <String, Object?>{
    'file_id': fileId,
    'local_path': localPath,
    if (coverPath != null) 'cover_path': coverPath,
    if (tagsRead != null) 'tags_read': tagsRead ? 1 : 0,
    if (title != null) 'title': title,
    if (artist != null) 'artist': artist,
    if (album != null) 'album': album,
    if (genre != null) 'genre': genre,
    if (year != null) 'year': year,
    if (trackNumber != null) 'track_number': trackNumber,
  };
  await _db.update('tracks', values, where: 'id = ?', whereArgs: [id]);
  _notify();
  return trackById(id);
}
```
   Keep `updateTrack` only if a test uses it (check `grep -rn updateTrack lib test`); otherwise delete it.
2. In `download_service.dart`, make `_readTags` return the parsed `Track` as now (it is a pure function of the file), then in `_download` replace `await repo.updateTrack(updated); ... return updated;` with:
```dart
final saved = await repo.saveDownloadResult(
  track.id,
  fileId: done.id,
  localPath: path,
  coverPath: updated.coverPath,
  tagsRead: updated.tagsRead ? true : null,
  title: updated.tagsRead ? updated.title : null,
  artist: updated.tagsRead ? updated.artist : null,
  album: updated.tagsRead ? updated.album : null,
  genre: updated.tagsRead ? updated.genre : null,
  year: updated.year,
  trackNumber: updated.trackNumber,
);
final result = saved ?? updated;
_progress.add(DownloadProgress(track.id, total, total, completed: true));
return result;
```
   Do the same in `readMissingTags` (line 118): replace `await repo.updateTrack(updated)` with a `saveDownloadResult(track.id, fileId: track.fileId, localPath: path, ...)` using the same mapping.
3. Add a test in `test/data/library_repository_test.dart`: insert a track, `setFavorite(id,true)`, call `saveDownloadResult` with a title, assert `favorite` is still true and the title changed.

## 4. [major] AudioSyncService: wrong paging, no chat precondition, no re-entrancy guard, errors invisible

File: `lib/telegram/audio_sync_service.dart:56-105`, `lib/ui/widgets/sync_banner.dart`, `lib/ui/screens/chats_tab.dart:42,100`.

Problems:
a. Paging uses `res.messages.isEmpty` and `last == from`. TDLib documents that it may return fewer than `limit` (even zero with more pages) and that `fromMessageId` with `offset: 0` includes the cursor message itself, so every page after the first re-reads one message (inflates `found`). Use `FoundChatMessages.nextFromMessageId` (0 means end).
b. After an app restart a source chat may not be loaded in this TDLib session; `SearchChatMessages` can fail with 400 "Chat not found". Load it first.
c. Two `syncChat` runs can overlap (picker "Start listening" then the Chats tab buttons, `syncing` flag flickers off between chats).
d. A failed sync emits `done: true, error: ...` which `activeSyncProvider` hides, so the user never sees the failure (`syncAll` swallows the exception).

Fix:
1. In `syncChat`, as the first statement inside `try`, add `await client.send<td.Chat>(td.GetChat(chatId: chatId));`.
2. Replace the loop body tail (current lines 80 and 91-94) with:
```dart
if (res.messages.isEmpty && res.nextFromMessageId == 0) break;
... (tracks handling unchanged) ...
if (res.nextFromMessageId == 0 || res.nextFromMessageId == from) break;
from = res.nextFromMessageId;
```
   and delete the `final last = ...; if (last == from) break; from = last;` lines. Keep the existing `if (res.messages.isEmpty)` only as part of the combined condition above (do not `break` on an empty page when `nextFromMessageId != 0`).
3. Add a guard field `final _running = <int>{};` and at the top of `syncChat`: `if (!_running.add(chatId)) return;` with `_running.remove(chatId)` in a `finally` wrapping the whole body. In `syncAll` also set a bool `_syncingAll` and return early if already true. Expose `bool get isBusy => _running.isNotEmpty;`.
4. Surface errors: in `lib/ui/widgets/sync_banner.dart` change the build to also `ref.listen(syncProgressProvider, (prev, next) { final p = next.value; if (p != null && p.done && p.error != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sync failed: ${p.error}'))); });` (listen must be called inside `build`). Use `friendlyError`-style text if the error is a `TdException` (`import '../util/errors.dart'` and pass the original error; simplest: keep `error: e.toString()`).
5. In `syncAll`, emit nothing between chats: the banner flicker is minor, but to avoid it make `activeSyncProvider` (ui_providers.dart:109-112) stay non-null until the whole `syncAll` ends by having `AudioSyncService` emit `done: true` only from `syncChat` when called directly. Simplest: add an optional `bool last = true` parameter to `syncChat` that controls whether the `done: true` event is emitted, and have `syncAll` pass `last: chat == chats.last`.

## 5. [major] Logout leaves the previous account's library and keeps playing

File: `lib/ui/screens/settings_screen.dart:~68-99` (`_logOut`), `lib/data/library_repository.dart`.

Problem: TDLib deletes its database on logout but `tracks`/`source_chats` stay. A new login (possibly another account) sees tracks whose `file_id`s and messages no longer exist; every play fails with 400/404. Playback continues during logout. After `AuthClosed` the user must restart the app (see item 6).

Fix:
1. Add to `LibraryRepository`:
```dart
Future<void> clearAll() async {
  await _db.transaction((txn) async {
    await txn.delete('tracks');
    await txn.delete('source_chats');
  });
  _notify();
}
```
2. In `_logOut`, before `popUntil`, read `final player = ref.read(playerServiceProvider); final repo = ref.read(repositoryProvider);` and after the confirmation add `await player.playQueue(const []);` (this stops playback and clears the queue) and, inside the `try` BEFORE `await auth.logOut();`, `await repo.clearAll();`. Change the dialog text to: "This signs you out of Telegram and removes your library from this device."
3. Optionally delete the covers directory: skip for now.

## 6. [major] AuthService has no state for email/registration/premium and swallows SetTdlibParameters errors, leaving a permanent splash

File: `lib/telegram/auth_service.dart:143-146` (default branch), `:157-159` (swallowed error), `lib/ui/app.dart` (RootGate switch).

Problems: TDLib 1.8.36 can answer a phone number with `AuthorizationStateWaitEmailAddress` / `WaitEmailCode` (new devices when the account needs email login), `WaitRegistration` (number not registered) or `WaitPremiumPurchase`. These fall into `default:` so the UI stays on whatever screen it had, with the spinner stuck. If `getApplicationSupportDirectory` or `SetTdlibParameters` fails, the user sees the splash forever.

Fix (minimal; no new login flows):
1. Add a state class:
```dart
class AuthUnsupported extends AuthState {
  final String message;
  const AuthUnsupported(this.message);
}
```
2. In `_onAuthorizationState`, replace the `default:` branch with explicit cases:
```dart
case td.AuthorizationStateWaitEmailAddress() || td.AuthorizationStateWaitEmailCode():
  _replay.add(const AuthUnsupported(
      'Telegram asked for email verification for this account. This app cannot do that yet. Log in with the official Telegram app first, then try again.'));
case td.AuthorizationStateWaitRegistration():
  _replay.add(const AuthUnsupported(
      'This phone number is not registered on Telegram. Create the account in the official Telegram app first.'));
case td.AuthorizationStateClosing():
  break;
default:
  _replay.add(const AuthUnsupported('Telegram requested a login step this app does not support.'));
```
   (Keep `Closing` ignored; the `default` covers `WaitPremiumPurchase` and any future state.)
3. In `_sendParameters`, change the `catchError` handler to `(Object e) { _paramsSent = false; _replay.add(AuthUnsupported('Could not start Telegram: ${e is TdException ? e.message : e}')); }`.
4. In `RootGate` (`lib/ui/app.dart`, inside the `data:` switch, before `AuthReady()`) add `AuthUnsupported(:final message) => ErrorScreen(title: 'Sign-in not possible', message: message),`. The switch is exhaustive over a sealed class, so the analyzer flags the case if forgotten.

## 7. [major] Tag reading runs on the UI isolate and blocks scrolling

File: `lib/telegram/download_service.dart:219` (`readMetadata(File(path), getImage: true)` in `_readTags`) and the loop in `readMissingTags:113-120`, started from `lib/state/ui_providers.dart:128`.

Problem: `readMetadata` is synchronous file I/O plus parsing (FLAC/MP3 with multi-MB covers). On startup `readMissingTags` does it for every untagged downloaded track back to back without yielding, and every playback download does one on the UI thread.

Fix: add `import 'dart:isolate';` and change line 219 to
```dart
final meta = await Isolate.run(() => readMetadata(File(path), getImage: true));
```
(`AudioMetadata` and its subclasses are plain Dart objects, sendable.) In `readMissingTags` add `await Future<void>.delayed(const Duration(milliseconds: 10));` at the end of each loop iteration so the DB notifications do not storm the UI.

## 8. [major] Lock-screen / notification next and previous buttons will not work (design limitation)

File: `lib/player/player_service.dart:394-429` (`_loadCurrent` gives just_audio ONE `AudioSource.file` at a time).

Problem: `just_audio_background` derives the notification's skip buttons from the player's own sequence (`hasNext`/`hasPrevious`). With a single source only play/pause/seek are shown, and headset next/previous do nothing. The in-app buttons are fine.

Decision needed from the planner, no code change in this round:
- Option A (recommended for v1): accept it, add one line to README ("lock-screen shows play/pause and seek only").
- Option B (later): replace `just_audio_background` with `audio_service` and a `BaseAudioHandler` subclass whose `skipToNext`/`skipToPrevious` call `PlayerService.next()/previous()`. This is a separate task.

## 9. [major] sqflite: groups for Years are sorted as text; ORDER BY is also wrong for NOCASE groups on non-indexed columns

File: `lib/data/library_repository.dart:281-285` and `:315`.

Problem: `ORDER BY label COLLATE NOCASE` sorts the year label as a string (1999 < 200 < 2001 style errors for 3-digit values and, more importantly, ascending order shows old years first; the usual UI expectation is newest first).

Fix: before the query, build `final order = field == GroupField.year ? 'year DESC' : 'label COLLATE NOCASE';` and use `ORDER BY $order` in the SQL. For the year field `year` is the column in `tracks`, which is valid because the query groups by it. Add a test: insert tracks with years 1999, 2001, 985 and assert labels come back `['2001','1999','985']`.

## 10. [minor] Download waiter can hang forever; bulk "Download all" competes with playback

File: `lib/telegram/download_service.dart:36-46, 122-149, 189-205`, `lib/ui/screens/settings_screen.dart:~57`.

Problems:
- `await waiter.completer.future` has no timeout. If TDLib reports `isDownloadingActive == false` and not completed on the first response (flood wait, offline), or an `updateFile` is missed, `ensureLocal` never completes, the player stays on "buffering" and `_inFlight` is stuck.
- `downloadAll` uses priority 32, the same as the track being played.

Fix:
1. In `_Waiter` add `DateTime lastActivity = DateTime.now();`; at the top of `_apply` add `waiter.lastActivity = DateTime.now();`.
2. In `_download`, before `final done = await waiter.completer.future;` add:
```dart
final watchdog = Timer.periodic(const Duration(seconds: 15), (_) {
  if (!waiter.completer.isCompleted &&
      DateTime.now().difference(waiter.lastActivity) > const Duration(seconds: 90)) {
    waiter.completer.completeError(TimeoutException('Download stalled'));
  }
});
```
   and cancel it in the existing `finally` (`watchdog.cancel()`; declare `Timer? watchdog;` before the `try` so `finally` can see it).
3. Add a `int priority = 32` parameter to `ensureLocal`, `_download`, `_requestDownload` (store it on `_Waiter`); `downloadAll` passes `priority: 8`. Because `_inFlight` joins by track id, a later playback request for the same track keeps the low priority; accept that.

## 11. [minor] CoverArt decodes full-resolution images when no size is given

File: `lib/ui/widgets/cover_art.dart:~41` (`cacheWidth: size == null ? null : ...`).

Problem: the album grid (`GroupCard`) and the now-playing screen use `size: null`, so a 3000x3000 embedded cover is decoded at full size per tile (tens of MB each, OOM risk on the Albums grid).

Fix: change to `cacheWidth: size == null ? 600 : (size! * dpr).round(),`.

## 12. [minor] Move LibraryQuery equality into the model and delete LibraryKey

Files: `lib/core/models/library_query.dart:8-60`, `lib/state/ui_providers.dart:12-48, 71-75`, `lib/ui/screens/songs_tab.dart:23,36`, `lib/ui/screens/group_detail_screen.dart:~34,~105`, `lib/state/providers.dart:~70-80`.

Fix:
1. In `LibraryQuery` add (after `copyWith`):
```dart
@override
bool operator ==(Object other) =>
    other is LibraryQuery &&
    other.sort == sort &&
    other.descending == descending &&
    other.search == search &&
    other.artist == artist &&
    other.album == album &&
    other.genre == genre &&
    other.year == year &&
    other.chatId == chatId &&
    other.favoritesOnly == favoritesOnly &&
    other.downloadedOnly == downloadedOnly;

@override
int get hashCode => Object.hash(sort, descending, search, artist, album, genre,
    year, chatId, favoritesOnly, downloadedOnly);
```
2. In `ui_providers.dart` delete the `LibraryKey` class and change `libraryTracksProvider` to `FutureProvider.autoDispose.family<List<Track>, LibraryQuery>((ref, query) { ...; return ref.watch(repositoryProvider).tracks(query); })`.
3. In `songs_tab.dart` delete `final key = LibraryKey(query);`, use `libraryTracksProvider(query)` and `ref.invalidate(libraryTracksProvider(query))`. In `group_detail_screen.dart` replace `LibraryKey(libraryQueryForGroup(field, groupKey))` with `libraryQueryForGroup(field, groupKey)` (variable renamed `query`) and update both usages.
4. In `providers.dart` delete the unused `tracksProvider`, `groupsProvider` (nothing references them) and `libraryChangesProvider`; make `sourceChatsProvider` watch `libraryVersionProvider` (import `ui_providers.dart`; if that creates a circular import, move `libraryVersionProvider` into `providers.dart` and re-export). This also debounces source-chat reloads during a sync, which currently re-query after every batch.
5. Add a test in a new `test/core/library_query_test.dart`: two equal queries are `==` and have equal `hashCode`; different `sort` is not equal.

## 13. [minor] Queue sheet keys include the index

File: `lib/ui/widgets/queue_sheet.dart:64`.

Problem: `ValueKey('$i-${track.id}')` changes whenever the order changes, so Flutter rebuilds rather than moves items and the reorder animation flickers. Ids can repeat in the queue, so plain `track.id` is not safe either.

Fix: keep the queue stable with an occurrence counter. Before `ReorderableListView.builder`, compute
```dart
final seen = <String, int>{};
final keys = [for (final t in state.queue) ValueKey('${t.id}#${seen.update(t.id, (n) => n + 1, ifAbsent: () => 0)}')];
```
and use `key: keys[i]`.

## 14. [minor] Player snapshot is rebuilt and fanned out every 200 ms

File: `lib/player/player_service.dart:55-61, 107` (`List.unmodifiable(_queue)` copy on each emit), `lib/state/ui_providers.dart:115-120`.

Problem: playing a 10k-song list copies the queue 5 times per second and rebuilds every widget that watches `playerStateProvider` (mini player, queue sheet, now playing).

Fix: in `snapshot`, replace `List.unmodifiable(_queue)` with a cached view: add field `late final List<Track> _queueView = UnmodifiableListView(_queue);` (import `dart:collection`) and pass `queue: _queueView`. This is O(1) and still reflects mutations; consumers that need change detection already rebuild on every emit. (A separate position stream is a later optimisation.)

## 15. [minor] Case-insensitive grouping is not indexed

File: `lib/data/library_repository.dart:71-75`.

Problem: `GROUP BY artist COLLATE NOCASE`, `album = ? COLLATE NOCASE` and the correlated subtitle query at 271-275 cannot use the binary-collation indexes. With several thousand tracks the Albums tab does a full scan per album.

Fix (the schema has never shipped, so edit in place, keep `_schemaVersion = 1`; devices that already ran an earlier build must clear app data): change the three indexes to `CREATE INDEX idx_tracks_artist ON tracks(artist COLLATE NOCASE)`, same for `album` and `genre`.

## 16. [minor] TDLib receive loop has no error handling around `tdReceive`

File: `lib/telegram/td_client.dart:79-95`.

Problem: only `convertJsonToObject` is inside `try`; an exception from `tdReceive` (e.g. failed symbol lookup) silently kills the isolate and every later request times out after 60 s.

Fix: wrap the entire `while` body in `try { ... } catch (_) { await Future<void>.delayed(const Duration(milliseconds: 200)); }` so the loop survives and retries.

## 17. [minor] Picker re-syncs every chat on each save; "Load more" does nothing useful

Files: `lib/ui/screens/chat_picker_screen.dart:189`, `lib/telegram/chat_service.dart:54-65`.

- `syncAll()` after saving re-scans all sources even if only one was added. Fix: add `Future<void> syncChats(Iterable<int> ids)` to `AudioSyncService` (loop over ids calling `syncChat`, same try/catch as `syncAll`) and in `_save` call `sync.syncChats(toAdd)`; skip the call when `toAdd` is empty.
- `loadChats` loops until TDLib answers 404, so the whole chat list is fetched at once; the scroll listener and "Load more chats" button are redundant but harmless. Leave as is; archived chats are not offered (known limitation, put it in README).

## 18. [minor] Smaller items

- `android/app/build.gradle.kts` (inside `defaultConfig`): handy_tdlib ships tdjson for 4 ABIs (about 82 MB total). Add `ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }` to keep debug/release APKs reasonable. minSdk is 24 (Flutter default), above handy_tdlib's 21; NDK 28.2 is fine because only prebuilt `.so` files are used; no change.
- `README.md` is still the Flutter template: replace with the build instructions from PLAN.md (`--dart-define-from-file=dart_defines.json`, copy `dart_defines.example.json`).
- `lib/ui/screens/group_detail_screen.dart:42-47`: "Shuffle" calls `setShuffle(true)` and then `playQueue(startIndex: random)`; works, but shuffle stays on for later plain "Play". Intended; leave.
- `lib/telegram/auth_service.dart`: no way back from the code screen if the phone number was wrong. Acceptable for v1; users can wait for the code to expire.
- `lib/data/library_repository.dart:393`: `removeSourceChat` leaves downloaded files and covers on disk. Document in the Settings text or add a cleanup in phase 2.
