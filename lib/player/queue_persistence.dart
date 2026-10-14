import '../data/library_repository.dart';
import 'player_service.dart';
import 'queue_store.dart';

// Skeleton (P0a). Package C replaces the bodies.

class QueuePersistence {
  QueuePersistence({required this.player, required this.store, required this.repo});
  final PlayerService player;
  final QueueStore store;
  final LibraryRepository repo;

  Future<void> restore() async {}
  void start() {}
  void dispose() {}
}
