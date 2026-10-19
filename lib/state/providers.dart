import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/tg_chat.dart';
import '../data/library_repository.dart';
import '../player/player_service.dart';
import '../telegram/audio_sync_service.dart';
import '../telegram/auth_service.dart';
import '../telegram/chat_service.dart';
import '../telegram/download_service.dart';
import '../telegram/td_client.dart';
import '../telegram/thumbnail_service.dart';
import 'sources_providers.dart';

/// Overridden in main() with real instances created at startup.
final tdClientProvider = Provider<TdClient>(
  (ref) => throw UnimplementedError(),
);
final repositoryProvider = Provider<LibraryRepository>(
  (ref) => throw UnimplementedError(),
);

/// Overridden in main(): the audio handler and the UI must share one player.
final downloadServiceProvider = Provider<DownloadService>(
  (ref) => throw UnimplementedError(),
);
final playerServiceProvider = Provider<PlayerService>(
  (ref) => throw UnimplementedError(),
);

final authServiceProvider = Provider<AuthService>((ref) {
  final s = AuthService(ref.watch(tdClientProvider));
  s.start();
  return s;
});
final authStateProvider = StreamProvider<AuthState>(
  (ref) => ref.watch(authServiceProvider).state,
);

final chatServiceProvider = Provider<ChatService>(
  (ref) => ChatService(ref.watch(tdClientProvider)),
);

/// Chats of the Telegram account. Empty while Telegram is off (TDLib is not
/// touched then).
final chatsProvider = StreamProvider<List<TgChat>>((ref) {
  if (!ref.watch(telegramOnProvider)) return const Stream.empty();
  return ref.watch(chatServiceProvider).chats;
});

final syncServiceProvider = Provider<AudioSyncService>(
  (ref) => AudioSyncService(
    ref.watch(tdClientProvider),
    ref.watch(repositoryProvider),
  ),
);
final syncProgressProvider = StreamProvider<SyncProgress>((ref) {
  if (!ref.watch(telegramOnProvider)) return const Stream.empty();
  return ref.watch(syncServiceProvider).progress;
});

final playerSnapshotProvider = StreamProvider<PlayerSnapshot>(
  (ref) => ref.watch(playerServiceProvider).snapshots,
);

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

/// Raw like/unlike events, not debounced: lets a single-track view (Now
/// Playing heart) refetch its one row at once.
final favoriteTickProvider = StreamProvider<int>((ref) async* {
  var n = 0;
  await for (final _ in ref.watch(repositoryProvider).favoriteChanges) {
    yield ++n;
  }
});

/// Like/unlike events, debounced, for the lists that show hearts or filter on
/// likes (songs, Liked songs, playlists, history). A like never bumps
/// [libraryVersionProvider], so home, stats, storage and the sync stay idle.
final favoriteVersionProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(repositoryProvider);
  final controller = StreamController<int>();
  var version = 0;
  Timer? timer;
  final sub = repo.favoriteChanges.listen((_) {
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 250), () {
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

final sourceChatsProvider = FutureProvider<List<SourceChat>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(repositoryProvider).sourceChats();
});

final thumbnailServiceProvider = Provider<ThumbnailService>((ref) {
  return ThumbnailService(
    client: ref.watch(tdClientProvider),
    coversDir: () async => Directory(
      p.join((await getApplicationSupportDirectory()).path, 'covers'),
    ),
    saveCover: ref.watch(repositoryProvider).setCoverPathIfEmpty,
    isReady: () => ref.read(authStateProvider).value is AuthReady,
  );
});

/// Triggers a Telegram thumbnail fetch for a cover-less track. Disposed when
/// its row leaves the screen, which drops the request if it is still queued.
final thumbProvider = FutureProvider.autoDispose.family<String?, String>((
  ref,
  trackId,
) async {
  // Telegram thumbnails only: nothing to fetch while Telegram is off.
  if (!ref.watch(telegramOnProvider)) return null;
  final service = ref.watch(thumbnailServiceProvider);
  ref.onDispose(() => service.cancel(trackId));
  final track = await ref.read(repositoryProvider).trackById(trackId);
  if (track == null) return null;
  return service.ensureThumb(track);
});
