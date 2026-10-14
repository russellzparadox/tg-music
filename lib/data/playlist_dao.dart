import '../core/models/track.dart';
import 'library_repository.dart';

/// A user playlist as listed on the Playlists tab.
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.trackCount,
    required this.updatedAt,
  });

  final int id;
  final String name;
  final int trackCount;
  final DateTime updatedAt;
}

/// Playlist storage (feature B). Wraps [LibraryRepository.database] so the
/// repository itself stays free of playlist code.
class PlaylistDao {
  PlaylistDao(this.repo);
  final LibraryRepository repo;

  Future<List<Playlist>> playlists() async => const [];
  Future<Playlist> create(String name) async => throw UnimplementedError();
  Future<void> rename(int id, String name) async {}
  Future<void> delete(int id) async {}
  Future<List<Track>> tracks(int playlistId) async => const [];

  /// Returns the number of tracks actually added (duplicates are skipped).
  Future<int> addTracks(int playlistId, List<String> trackIds) async => 0;
  Future<void> removeTrack(int playlistId, String trackId) async {}
  Future<void> reorder(int playlistId, int oldIndex, int newIndex) async {}
  Future<Set<int>> playlistsContaining(String trackId) async => {};
}
