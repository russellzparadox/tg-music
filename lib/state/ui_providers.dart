import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/library_query.dart';
import '../core/models/track.dart';
import '../player/player_service.dart';
import '../telegram/audio_sync_service.dart';
import '../telegram/download_service.dart';
import 'providers.dart';

final libraryTracksProvider =
    FutureProvider.autoDispose.family<List<Track>, LibraryQuery>((ref, query) {
  ref.watch(libraryVersionProvider);
  ref.watch(favoriteVersionProvider);
  return ref.watch(repositoryProvider).tracks(query);
});

final groupListProvider =
    FutureProvider.autoDispose.family<List<LibraryGroup>, GroupField>((ref, field) {
  ref.watch(libraryVersionProvider);
  return ref.watch(repositoryProvider).groups(field);
});

final trackByIdProvider =
    FutureProvider.autoDispose.family<Track?, String>((ref, id) {
  ref.watch(libraryVersionProvider);
  ref.watch(favoriteTickProvider);
  return ref.watch(repositoryProvider).trackById(id);
});

/// Library query for a group's tracks (Artists / Albums / Genres / Years / Chats).
LibraryQuery libraryQueryForGroup(GroupField field, String key) =>
    switch (field) {
      GroupField.artist => LibraryQuery(artist: key),
      GroupField.album => LibraryQuery(album: key),
      GroupField.genre => LibraryQuery(genre: key),
      GroupField.year => LibraryQuery(year: int.tryParse(key)),
      GroupField.chat => LibraryQuery(chatId: int.tryParse(key)),
    };

/// Latest download event while a file is still downloading; null otherwise.
final activeDownloadProvider = Provider<DownloadProgress?>((ref) {
  final p = ref.watch(downloadProgressProvider).value;
  return p == null || p.completed ? null : p;
});

final downloadProgressProvider = StreamProvider<DownloadProgress>(
    (ref) => ref.watch(downloadServiceProvider).progress);

/// Live download progress by TDLib file id. Several downloads can run at once,
/// and tracks that share a file id (same audio posted in two chats) share one
/// entry, so every row of that file shows the percent. An entry is removed
/// when its download completes, fails or is cancelled.
final downloadsByFileProvider =
    NotifierProvider<DownloadsByFile, Map<int, DownloadProgress>>(
        DownloadsByFile.new);

class DownloadsByFile extends Notifier<Map<int, DownloadProgress>> {
  @override
  Map<int, DownloadProgress> build() {
    ref.listen(downloadProgressProvider, (_, next) {
      final p = next.value;
      if (p != null) apply(p);
    });
    return const {};
  }

  /// Folds one service event into the map.
  void apply(DownloadProgress p) {
    final next = Map<int, DownloadProgress>.of(state);
    if (p.completed) {
      if (next.remove(p.fileId) == null) {
        // Event without a file id: drop by track id.
        next.removeWhere((_, v) => v.trackId == p.trackId);
      }
    } else {
      next[p.fileId] = p;
    }
    if (next.length != state.length || next[p.fileId] != state[p.fileId]) {
      state = next;
    }
  }
}

/// Latest progress of one track while it is downloading; null otherwise.
final downloadForTrackProvider = Provider.family<DownloadProgress?, String>(
    (ref, trackId) {
  final all = ref.watch(downloadsByFileProvider);
  for (final p in all.values) {
    if (p.trackId == trackId) return p;
  }
  return null;
});

/// Latest sync event while a chat is still syncing; null when idle.
final activeSyncProvider = Provider<SyncProgress?>((ref) {
  final p = ref.watch(syncProgressProvider).value;
  return p == null || p.done ? null : p;
});

/// Player snapshot that is never null, even before the first stream event.
final playerStateProvider = Provider<PlayerSnapshot>((ref) =>
    ref.watch(playerSnapshotProvider).value ??
    ref.read(playerServiceProvider).snapshot);

final currentTrackIdProvider = Provider<String?>(
    (ref) => ref.watch(playerStateProvider.select((s) => s.current?.id)));

/// Starts the Telegram services that need a logged-in session. Watched by the
/// root gate once the user is Ready; the provider runs only once.
final sessionStartProvider = Provider<void>((ref) {
  ref.read(chatServiceProvider).start();
  final downloads = ref.read(downloadServiceProvider);
  ref.read(playerServiceProvider).thumbnails = ref.read(thumbnailServiceProvider);
  downloads.start();
  unawaited(downloads.readMissingTags().catchError((Object e) {}));
});
