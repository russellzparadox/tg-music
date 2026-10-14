import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/library_query.dart';
import '../core/models/tg_chat.dart';
import '../data/library_repository.dart';
import '../player/player_service.dart';
import '../telegram/audio_sync_service.dart';
import '../telegram/auth_service.dart';
import '../telegram/chat_service.dart';
import '../telegram/download_service.dart';
import '../telegram/td_client.dart';

/// Overridden in main() with real instances created at startup.
final tdClientProvider = Provider<TdClient>((ref) => throw UnimplementedError());
final repositoryProvider =
    Provider<LibraryRepository>((ref) => throw UnimplementedError());

final authServiceProvider = Provider<AuthService>((ref) {
  final s = AuthService(ref.watch(tdClientProvider));
  s.start();
  return s;
});
final authStateProvider = StreamProvider<AuthState>(
    (ref) => ref.watch(authServiceProvider).state);

final chatServiceProvider =
    Provider<ChatService>((ref) => ChatService(ref.watch(tdClientProvider)));
final chatsProvider =
    StreamProvider<List<TgChat>>((ref) => ref.watch(chatServiceProvider).chats);

final downloadServiceProvider = Provider<DownloadService>((ref) =>
    DownloadService(ref.watch(tdClientProvider), ref.watch(repositoryProvider)));
final syncServiceProvider = Provider<AudioSyncService>((ref) =>
    AudioSyncService(ref.watch(tdClientProvider), ref.watch(repositoryProvider)));
final syncProgressProvider = StreamProvider<SyncProgress>(
    (ref) => ref.watch(syncServiceProvider).progress);

final playerServiceProvider = Provider<PlayerService>((ref) {
  final p = PlayerService(
      ref.watch(downloadServiceProvider), ref.watch(repositoryProvider));
  ref.onDispose(p.dispose);
  return p;
});
final playerSnapshotProvider = StreamProvider<PlayerSnapshot>(
    (ref) => ref.watch(playerServiceProvider).snapshots);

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

final sourceChatsProvider = FutureProvider<List<SourceChat>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(repositoryProvider).sourceChats();
});

/// Current sort/filter for the Songs tab.
final songsQueryProvider =
    NotifierProvider<SongsQueryNotifier, LibraryQuery>(SongsQueryNotifier.new);

class SongsQueryNotifier extends Notifier<LibraryQuery> {
  @override
  LibraryQuery build() => const LibraryQuery();
  void set(LibraryQuery q) => state = q;
}
