# Debug report: build-7 "playback never starts after download"

Log: `docs/device-logs/2026-10-14-build7.txt`. Build-7 code: commit `6c4ac86`
("Fix password keyboard, start playback right after download, ...").

## 1. Root cause (certain)

`lib/telegram/download_service.dart`, `ensureLocal` (build-7 lines 110-111, HEAD ~221):

```dart
final future = _download(track, priority: priority)
    .whenComplete(() => _inFlight.remove(track.id));
_inFlight[track.id] = future;
return future;
```

`Future.whenComplete(action)` is `FutureOr<void> Function()`. If `action`
returns a Future, the future returned by `whenComplete` **waits for it**.
`Map.remove` returns the removed value, and the removed value is `future`
itself (the object `whenComplete` returned, stored two lines later). So when
`_download` finishes, the callback returns the whenComplete future, which then
waits for itself: it never completes, with neither value nor error. The
analyzer does not flag it because the arrow returns a non-void value into
`FutureOr<void>`.

### Why the log fits exactly

* "complete ..." and the "[tags] read" line are both printed. `_tagInBackground`
  is started right before `return saved` in `_download`, so the whole of
  `_download` (including `repo.saveDownloadResult`) had finished. The hang is
  after `_download`, in the `whenComplete` wrapper.
* The awaiting `PlayerService._loadCurrent` (`await downloads.ensureLocal`)
  never resumes, so "ensureLocal returned", "superseded" and "failed" are never
  logged. `_loadToken` was never bumped, and nothing threw, so no silent
  catch/return path is involved.
* A re-tap works because `_hasLocalFile` is true and `ensureLocal` returns
  `Future.value(track)` ("already on disk"). Nothing is left in `_inFlight`
  after the first completion, because `remove` did run.
* Token 3 (fileId 6381 already downloaded under another track id): TDLib answers
  `isDownloadingCompleted=true` at once, `_apply` completes the waiter, same
  hang. Token 4: same.
* "joining running download" (23:48:00) returns the same never-completing
  future, so every joiner also hangs forever. `downloadAll` hangs on its first
  track (it awaits `ensureLocal`), so "Download all" stops after one track.

### Things I checked and ruled out

* Exception in the catch path / token check returning silently: both paths log
  (or the superseded log would appear); token was unchanged (no `playQueue`
  between 23:47:46 and 23:48:01).
* `Isolate.run` tag reading: runs in `_tagInBackground`, not awaited by
  `_download`; "tags read" proves it finished anyway.
* sqflite deadlock: `saveDownloadResult` is a plain `_db.update` (no
  transaction); `upsertTracks`/`removeSourceChat` use transactions but sqflite
  serialises them, it does not deadlock on a single update. Again, `_download`
  demonstrably got past it.
* `changes` stream listeners: `_notify()` is a sync broadcast add; listeners
  only invalidate providers. Nothing calls player APIs.
* Same fileId for two track ids: `_onFile` loops over all waiters and
  `_apply`s each, so both complete. Covered by a test.
* Unexplained "ensureLocal start" lines with no player log: the only
  `ensureLocal` callers in build-7 are `PlayerService._loadCurrent` (logs),
  `PlayerService._prefetchNext` (no log of its own; triggered also by
  `setShuffle`, `cycleRepeat`, `playNext`, `addToQueue`), the UI "Download"
  action (`lib/ui/widgets/track_actions.dart:78`, shows "Downloading ...") and
  Settings "Download all" (`downloadAll`, priority 8). They are one of these,
  most likely the track menu Download or prefetch from the shuffle/repeat/
  queue buttons; the log does not distinguish them and it does not matter,
  since all of them hang the same way.

### Proof

`test/telegram/download_service_test.dart` drives the real `DownloadService`
with a fake `TdClient` (DownloadFile answers "active", the test later emits the
completed `updateFile`) and an in-memory sqflite repository. With the build-7
line all four tests fail with `TimeoutException after 0:00:05: Future not
completed` (verified by temporarily reverting the fix); with the fix all four
pass, plus the two `text_test.dart` tests (6/6). `dart analyze` on the changed
files: no issues. Note: concurrent `flutter test` runs by several workers
OOM-killed the frontend compiler ("Dart compiler exited unexpectedly"); run
tests one at a time.

## 2. Is HEAD affected?

* `PlayerService._loadCurrent` at HEAD no longer calls `ensureLocal`: non-local
  tracks use `downloads.startStreaming` + `TelegramAudioSource`, and
  `_saveCompleted` is reached from `_download` (waiter path) or
  `_onStreamFile`. The primary symptom (current track never starts) is gone on
  the streaming path.
* The buggy `whenComplete` line is still at HEAD (`ensureLocal`, ~line 221), so
  these still hang: `_prefetchNext` (its `.then(_replaceTrack)` never runs, so
  the queue copy of the next track never gets `localPath`, and `_prefetchId`
  blocks any retry), the track-menu Download (the "Downloading ..." flow never
  finishes), `downloadAll` (stalls after the first track), and any joiner.
  Also, a downloaded-by-prefetch track is never marked in the queue, so when
  it becomes current `_loadCurrent` sees `localPath == null` and streams again
  from TDLib (works, but wastes the prefetch).
* Fixed in this tree (section 3.1).

## 3. Fixes

### 3.1 Applied (files I may edit)

`lib/telegram/download_service.dart` `ensureLocal`:

```dart
final future = _download(track, priority: priority).whenComplete(() {
  _inFlight.remove(track.id);
});
_inFlight[track.id] = future;
return future;
```

Rule to keep: never write `whenComplete(() => something.remove(...))` where
the value could be a Future; use a block body.

Also in `download_service.dart`: `_nonEmpty` (tag strings) now runs
`sanitizeUtf16` (see 3.3). Tests added: `test/telegram/download_service_test.dart`
(4 tests: completes, joiner completes, two track ids sharing a fileId, retry
after completion) and `test/core/text_test.dart`. New file `lib/core/text.dart`.

### 3.2 Patch for `lib/player/player_service.dart` (apply later; not required for the hang)

Hardening so a future hang cannot freeze playback silently, and so the
prefetch result reaches the queue:

1. Log when `_loadCurrent` is waiting on a long operation, and bound the wait:

   ```dart
   // in _loadCurrent, only on the ensureLocal path if it is ever used again
   final ready = await downloads
       .ensureLocal(track)
       .timeout(const Duration(minutes: 5));
   ```

   (At HEAD the streaming path has `startStreaming`, whose `client.send`
   already has a 60 s timeout, so no change is needed there.)

2. Make `_prefetchNext` retryable and observable:

   ```dart
   unawaited(downloads.ensureLocal(track, priority: 8).then(
     _replaceTrack,
     onError: (Object e) {
       if (_prefetchId == track.id) _prefetchId = null; // allow a retry
       Diagnostics.log('player', 'prefetch of ${track.id} failed: $e');
     },
   ));
   ```

3. `_loadCurrent`: when `_queue[index]` has no `localPath` but the DB row does
   (prefetch finished before `_replaceTrack` ran), re-read it:
   `final fresh = await repo.trackById(track.id); if (fresh?.localPath != null) track = fresh!;`
   (optional; `FakeRepo` in tests needs `trackById`).

### 3.3 Invalid UTF-16 ("string is not well-formed UTF-16")

Cause (high confidence): the four errors at 23:47:22-25 occur while the chat
lists are first built, before any download. Two widgets cut a chat title with
`substring(0, 1)`; a title starting with an emoji (a surrogate pair, two code
units) then yields half a pair, which `TextSpan`/`RenderParagraph` rejects:

* `lib/ui/screens/chats_tab.dart:89` `s.title.substring(0, 1).toUpperCase()`
* `lib/ui/screens/chat_picker_screen.dart:362` `title.substring(0, 1).toUpperCase()`

Telegram itself does not need to send a broken string for this; but strings
from audio tags (UTF-16 ID3 decoders) can also contain lone surrogates, and
`AudioSyncService._stripExtension`/`name.substring(0, dot)` cannot split a
pair (the cut is at an ASCII dot) so it is safe.

Added (new, safe file) `lib/core/text.dart`:

* `sanitizeUtf16(String)` replaces unpaired surrogates with U+FFFD, returns the
  same instance when the string is fine.
* `initialOf(String, {fallback: '?'})` first whole code point, upper-cased.

Applied: tag strings in `download_service.dart` go through `sanitizeUtf16`.

Patches for other files (apply later; they are outside what I may edit):

```dart
// lib/ui/screens/chats_tab.dart, line ~87-89
import '../../core/text.dart';
child: Text(initialOf(s.title)),

// lib/ui/screens/chat_picker_screen.dart, line ~362
import '../../core/text.dart';
final initial = initialOf(entry.title);

// lib/telegram/audio_sync_service.dart, trackFromMessage: wrap the three
// Telegram strings (defense in depth, also covers search and file names)
import '../core/text.dart';
static String? _nonEmpty(String? s) {
  final t = sanitizeUtf16(s ?? '').trim();
  return t.isEmpty ? null : t;
}
// and in _track(...): fileName: sanitizeUtf16(fileName)

// lib/telegram/chat_service.dart, _chatFrom (line ~154) and the
// UpdateChatTitle branch (line ~81): title: sanitizeUtf16(chat.title)
```

`lib/ui/util/errors.dart:35` and `settings_screen.dart:255` use `[0]`/`substring(1)`
on ASCII words only; no change needed.
