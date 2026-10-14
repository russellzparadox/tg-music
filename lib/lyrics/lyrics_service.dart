import '../core/models/track.dart';
import '../data/lyrics_dao.dart';

/// One timed line of synced lyrics.
class LyricLine {
  const LyricLine({required this.time, required this.text});
  final Duration time;
  final String text;
}

/// Lyrics for one track (feature E). [source] is 'lrclib', 'embedded' or
/// 'none'.
class Lyrics {
  const Lyrics({
    this.lines = const [],
    this.plain,
    this.instrumental = false,
    required this.source,
  });

  final List<LyricLine> lines;
  final String? plain;
  final bool instrumental;
  final String source;

  bool get synced => lines.isNotEmpty;
}

/// Finds lyrics: cache, then embedded tags, then LRCLIB (feature E).
/// Skeleton: the Wave 2 owner replaces the bodies.
class LyricsService {
  LyricsService(this.dao);
  final LyricsDao dao;

  Future<Lyrics?> lyricsFor(Track track, {bool forceRefresh = false}) async =>
      null;
}
