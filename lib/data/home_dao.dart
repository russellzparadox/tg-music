import '../core/models/track.dart';
import 'library_repository.dart';

// Skeleton (P0a). Package B replaces the bodies.

class HomeDao {
  HomeDao(this.repo, {DateTime Function()? now});
  final LibraryRepository repo;

  Future<List<Track>> quickPicks({int limit = 20}) async => const [];
  Future<List<Track>> recentlyPlayed({int limit = 20}) async => const [];
  Future<List<Track>> mostPlayed({int limit = 20, Duration window = const Duration(days: 30)}) async =>
      const [];
  Future<List<Track>> forgottenFavorites({int limit = 20, Duration quiet = const Duration(days: 30)}) async =>
      const [];
  Future<List<Track>> recentlyAdded({int limit = 20}) async => const [];
}
