import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/library_query.dart';
import '../core/models/track.dart';
import '../player/player_service.dart';
import '../telegram/audio_sync_service.dart';
import '../telegram/download_service.dart';
import 'providers.dart';

/// Value-equal key for a [LibraryQuery], which has no == of its own.
class LibraryKey {
  const LibraryKey(this.query);

  final LibraryQuery query;

  @override
  bool operator ==(Object other) {
    if (other is! LibraryKey) return false;
    final a = query;
    final b = other.query;
    return a.sort == b.sort &&
        a.descending == b.descending &&
        a.search == b.search &&
        a.artist == b.artist &&
        a.album == b.album &&
        a.genre == b.genre &&
        a.year == b.year &&
        a.chatId == b.chatId &&
        a.favoritesOnly == b.favoritesOnly &&
        a.downloadedOnly == b.downloadedOnly;
  }

  @override
  int get hashCode => Object.hash(
        query.sort,
        query.descending,
        query.search,
        query.artist,
        query.album,
        query.genre,
        query.year,
        query.chatId,
        query.favoritesOnly,
        query.downloadedOnly,
      );
}

/// Repository changes, debounced so a sync that inserts many rows reloads
/// the visible lists once instead of once per batch.
final libraryVersionProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(repositoryProvider);
  final controller = StreamController<int>();
  var version = 0;
  Timer? timer;
  final sub = repo.changes.listen((_) {
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 300), () {
      if (!controller.isClosed) controller.add(++version);
    });
  });
  ref.onDispose(() {
    timer?.cancel();
    sub.cancel();
    controller.close();
  });
  return controller.stream;
});

final libraryTracksProvider =
    FutureProvider.autoDispose.family<List<Track>, LibraryKey>((ref, key) {
  ref.watch(libraryVersionProvider);
  return ref.watch(repositoryProvider).tracks(key.query);
});

final groupListProvider =
    FutureProvider.autoDispose.family<List<LibraryGroup>, GroupField>((ref, field) {
  ref.watch(libraryVersionProvider);
  return ref.watch(repositoryProvider).groups(field);
});

final trackByIdProvider =
    FutureProvider.autoDispose.family<Track?, String>((ref, id) {
  ref.watch(libraryVersionProvider);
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
  downloads.start();
  unawaited(downloads.readMissingTags().catchError((Object e) {}));
});
