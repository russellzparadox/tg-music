import 'library_query.dart';
import 'track.dart';

/// The sections of a library search. A view asks only for the ones it shows.
enum LibrarySection { songs, artists, albums, genres, playlists }

/// A playlist whose name matched a search.
class PlaylistHit {
  const PlaylistHit({
    required this.id,
    required this.name,
    required this.trackCount,
  });

  final int id;
  final String name;
  final int trackCount;
}

/// Matches of one library search (see LibraryRepository.search).
class LibrarySearchResults {
  const LibrarySearchResults({
    this.songs = const [],
    this.songTotal = 0,
    this.artists = const [],
    this.albums = const [],
    this.genres = const [],
    this.playlists = const [],
  });

  static const empty = LibrarySearchResults();

  /// Matching songs, at most the requested limit, in title order.
  final List<Track> songs;

  /// How many songs match in all, even when [songs] is cut short.
  final int songTotal;
  final List<LibraryGroup> artists;
  final List<LibraryGroup> albums;
  final List<LibraryGroup> genres;
  final List<PlaylistHit> playlists;

  bool get isEmpty =>
      songTotal == 0 &&
      artists.isEmpty &&
      albums.isEmpty &&
      genres.isEmpty &&
      playlists.isEmpty;
}
