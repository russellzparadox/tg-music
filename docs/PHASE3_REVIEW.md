# Phase 3 integration review (Z) — fixes to apply

Findings 1–16 from the Sonnet review of phase3 @6790a22. Fix groups are disjoint by file.

1. Empty recycle bin must tombstone, not delete: add `RecycleBinDao.purge(List<String> ids)`: one transaction, per id chunk delete from playlist_tracks, lyrics, track_exports, then `UPDATE tracks SET hidden_at = -1, local_path = NULL, downloaded_at = NULL WHERE id IN (..)`. `hiddenTracks()` uses `hidden_at IS NOT NULL AND hidden_at > 0`. Reason: deleted rows get re-imported by syncNew (maxMessageId falls back to remaining rows). RecycleBinScreen._empty calls purge; removeRows stays for delete-from-chat.
2. RecycleBinScreen._empty: before purge, for each downloaded track call `ref.read(cacheManagerProvider).clearTrack(t)` in try/catch logging Diagnostics.log('recycle', ...). Import '../../state/storage_providers.dart'.
3. PlaylistDao.reorder (playlist_dao.dart ~190): indices are for the visible list. Select `pt.track_id, (t.id IS NOT NULL AND t.hidden_at IS NULL) AS vis FROM playlist_tracks pt LEFT JOIN tracks t ON t.id = pt.track_id WHERE pt.playlist_id = ? ORDER BY pt.position`; apply old/new index (same rules) to the vis=1 subsequence; rebuild the full list keeping hidden rows in their slots; write position = index for all.
4. favorited_at (v3 is unreleased, so extend v3): CREATE TABLE tracks adds `favorited_at INTEGER`; `_createV3Tables` adds the column if missing, then `UPDATE tracks SET favorited_at = COALESCE(last_played, now) WHERE favorite = 1 AND favorited_at IS NULL`. setFavorite sets favorited_at = now or null. New `LibraryRepository.likedTracks()`: `SELECT * FROM (${_uniqueSongsSql("WHERE hidden_at IS NULL AND favorite = 1")}) ORDER BY favorited_at IS NULL, favorited_at DESC, title COLLATE NOCASE, id`. liked_songs_providers uses it. Backup: export favorites ordered by favorited_at, id; restore sets `favorite = 1, favorited_at = COALESCE(favorited_at, nowMs - (n - i))` and counts via rawUpdate's return.
5. setFavorite applies to all copies of the song: `UPDATE tracks SET favorite=?, favorited_at=? WHERE $_songKeySql = (SELECT $_songKeySql FROM tracks WHERE id = ?)`.
6. player_service.dart `_prefetchNext`: first line `if (_loadedId == null && !_loading) { _prefetchToken++; _prefetchRunning = false; return; }` (no downloads while a restored queue sits paused and unloaded).
7. backup_service.dart `_skipPref`: also skip `allow_chat_delete`.
8. Restore: after `await txn.delete('search_history');` add `await txn.rawUpdate('UPDATE tracks SET play_count = 0, last_played = NULL');`. Insert plays and playlist_tracks via txn.batch() + commit(noResult: true).
9. player_service.dart `_endOfQueue`: call `_recorder.finish()` first. In `play()`, in the branch where `_loadedId == _queue[current].id`, just before `_startPlayback()`, add `_recorder.start(_loadedId!, _player.duration ?? _queue[current].duration);`.
10. queue_persistence.dart: `start()` drops the `_disposed` guard; `restore()` resets `_disposed = false` at the top.
11. chat_filter_sheet.dart ~212 Select all: `notifier.setAll(needle.isEmpty ? {for (final c in _order) c.chatId} : {...selected, for (final c in visible) c.chatId})`.
12. sort_filter_bar.dart doc comment: "The Songs tab also shows the ChatFilterChip under this row; its chat filter combines (AND) with these chips."
14. test/skeleton3_test.dart: `TestWidgetsFlutterBinding.ensureInitialized();` first in main(); line ~115 use `BackupService(repo, prefs, now: () => DateTime(2026, 10, 14))` and expect 'tg-music-backup-2026-10-14.tgmbackup'; line ~116 `await expectLater(ChannelBackupFiles().open(), throwsA(isA<StateError>()));`; `_SilentPlayer` overrides processingState (idle), playing (false), position (zero), duration (null).
15. queue_persistence.dart `_onSnapshot`: skip rebuilding the id list when `identical(s.queue, _lastQueueRef)`.

Groups:
- A (data): library_repository.dart (4, 5), recycle_bin_dao.dart (1), playlist_dao.dart (3), backup_service.dart (4, 7, 8), liked_songs_providers.dart (4); tests under test/data, test/backup, test/recycle_bin.
- B (player/tests): player_service.dart (6, 9), queue_persistence.dart (10, 15), test/skeleton3_test.dart (14); tests under test/player.
- C (UI): recycle_bin_screen.dart (2, and call `purge` from A — name agreed: `purge(List<String> ids)`), chat_filter_sheet.dart (11), sort_filter_bar.dart (12); tests under test/ui and test/recycle_bin (UI parts).
