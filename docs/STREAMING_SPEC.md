# Streaming spec: play while TDLib downloads

Goal: tapping a song starts playback within a second or two, while TDLib keeps downloading the file. Today PlayerService waits for `DownloadService.ensureLocal` (full download) before `setAudioSource`.

## Design

Use just_audio's `StreamAudioSource` (it serves bytes to ExoPlayer through just_audio's local proxy). The source pulls bytes from the partially downloaded TDLib file.

### New file `lib/telegram/telegram_audio_source.dart`

```dart
class TelegramAudioSource extends StreamAudioSource {
  TelegramAudioSource(this.track, this.downloads, {super.tag});
  final Track track;
  final DownloadService downloads;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final s = start ?? 0;
    final file = await downloads.startStreaming(track, offset: s); // td.File
    final total = file.expectedSize > 0 ? file.expectedSize : file.size;
    final e = (end ?? total).clamp(s, total);
    return StreamAudioResponse(
      rangeRequestsSupported: true,
      sourceLength: total,
      contentLength: e - s,
      offset: s,
      contentType: track.mimeType.isNotEmpty ? track.mimeType : 'audio/mpeg',
      stream: downloads.readRange(track, s, e),
    );
  }
}
```

### New DownloadService methods

- `Future<td.File> startStreaming(Track track, {required int offset})`:
  sends `DownloadFile(fileId, priority: 32, offset: offset, limit: 0, synchronous: false)`
  (reuse the stale-file-id refresh from `_download`), returns the File. Starting from
  `offset` makes seeks fast: TDLib moves its download window there.
- `Stream<List<int>> readRange(Track track, int start, int end)`: an async* generator that
  loops: ask `GetFileDownloadedPrefixSize(fileId, offset: pos)`; if it is > 0, read
  `min(available, 256 KB, end - pos)` bytes from `local.path` with `RandomAccessFile`
  (`setPosition(pos)`, `read(n)`) and yield them; else wait for the next `updateFile` for
  that file id (or 250 ms, whichever first) and retry. Stop at `end`. If no progress for
  30 s, throw `TimeoutException('Stream stalled')`. Close the file in `finally`.
  The local path can be empty until TDLib creates the file: wait for an updateFile with a
  non-empty `local.path`.
- When the download completes (existing updateFile handling), save `localPath` to the
  repo and read tags afterwards, unawaited (as today), so the library learns about it.
- Track the "streaming" file ids so the existing `_waiters` logic and progress stream keep
  working (progress events should still fire for the Now Playing status line).

### PlayerService

- In `_loadCurrent`: if the track is already local (`File(localPath).existsSync()`),
  use `AudioSource.file` as today. Otherwise use `TelegramAudioSource(track, downloads)`
  immediately, without awaiting a full download. Keep the 20 s setAudioSource timeout
  and the lastError handling.
- Prefetch of the next track: keep using `ensureLocal` (full download, low priority 8),
  so the next track is usually local by the time it plays.
- Seeking beyond the downloaded part works through range requests (`request(start)`).

### Tests

- Unit-test `readRange` with a fake: a temp file that grows in steps (write chunks with
  delays) and a fake prefix-size function; assert the yielded bytes equal the file bytes
  for a full range and a mid-file range, and that it times out when the file stops growing.
  To make this testable, put the loop in a function that takes
  `Future<int> Function(int offset) prefixSize`, `Future<String> Function() path` and a
  `Stream<void> fileUpdates`.

## Acceptance

`flutter analyze` clean, `flutter test` passes. Manual (on device): tapping an undownloaded
song starts playing within a few seconds; seeking ahead works after a short buffer; once
fully downloaded the song is marked downloaded in the library.
