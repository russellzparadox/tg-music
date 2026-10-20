import 'package:sqflite/sqflite.dart';

import '../core/models/track.dart';
import 'library_repository.dart';

/// Lists behind the Home tab sections. Every list collapses duplicate copies
/// of one song (see [LibraryRepository.songKeySql]) and skips tracks in the
/// recycle bin (`hidden_at IS NULL`).
class HomeDao {
  HomeDao(
    this.repo, {
    DateTime Function()? now,
    this.downloadedOnly = false,
    this.cachedYoutubeIds = const {},
  }) : _now = now ?? DateTime.now;

  final LibraryRepository repo;
  final DateTime Function() _now;

  /// Only songs that play with no network (see
  /// [LibraryRepository.playableOfflineSql]); [cachedYoutubeIds] are the
  /// YouTube songs whose stream is cached.
  final bool downloadedOnly;
  final Set<String> cachedYoutubeIds;

  Database get _db => repo.database;

  static const _key = LibraryRepository.songKeySql;

  /// AND clause for the downloaded-only filter, or '' when it is off.
  String _playable(String alias) => downloadedOnly
      ? ' AND ${repo.playableOfflineSql(cachedYoutubeIds, alias)}'
      : '';

  /// Songs ranked by recent, frequent and all-time listening. A song scores one
  /// point per candidate list it is in, plus 0.5 when it is a favorite. No
  /// filler: a library with no plays gives an empty list.
  Future<List<Track>> quickPicks({int limit = 20}) =>
      repo.timedRead('home.quickPicks', () => _quickPicks(limit: limit));

  Future<List<Track>> _quickPicks({int limit = 20}) async {
    final lists = [
      await _recent(10),
      await _mostPlayed(10, _cutoff(const Duration(days: 7))),
      await _mostPlayed(10, null),
    ];
    final picks = <String, _Pick>{};
    for (final list in lists) {
      for (final s in list) {
        final pick = picks.putIfAbsent(s.key, () => _Pick(s));
        pick.lists++;
      }
    }
    final sorted = picks.values.toList()
      ..sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        if (byScore != 0) return byScore;
        return b.song.lastPlayedMs.compareTo(a.song.lastPlayedMs);
      });
    return [for (final p in sorted.take(limit)) p.song.track];
  }

  /// Newest play first; the copy shown is the one played most recently.
  Future<List<Track>> recentlyPlayed({int limit = 20}) => repo.timedRead(
    'home.recentlyPlayed',
    () async => [for (final s in await _recent(limit)) s.track],
  );

  /// Most plays within [window], ties by the latest play.
  Future<List<Track>> mostPlayed({
    int limit = 20,
    Duration window = const Duration(days: 30),
  }) => repo.timedRead(
    'home.mostPlayed',
    () async => [
      for (final s in await _mostPlayed(limit, _cutoff(window))) s.track,
    ],
  );

  /// Songs played before but not within [quiet]. Favorites first, then by
  /// total listening time, play count and recency.
  Future<List<Track>> forgottenFavorites({
    int limit = 20,
    Duration quiet = const Duration(days: 30),
  }) => repo.timedRead(
    'home.forgottenFavorites',
    () => _forgottenFavorites(limit: limit, quiet: quiet),
  );

  Future<List<Track>> _forgottenFavorites({
    int limit = 20,
    Duration quiet = const Duration(days: 30),
  }) async {
    // Only one MIN/MAX aggregate in the select list, so SQLite takes the bare
    // t.* columns from the most recently played copy.
    final rows = await _db.rawQuery(
      '''
      SELECT t.*, MAX(p.played_at) AS song_last_played,
             SUM(t.favorite) > 0 AS song_favorite,
             SUM(p.listened_ms) AS song_listened,
             COUNT(*) AS song_plays
      FROM plays p JOIN tracks t ON t.id = p.track_id
      WHERE t.hidden_at IS NULL AND ${repo.youtubeShownSql('t.')}${_playable('t.')}
      GROUP BY $_key
      HAVING MAX(p.played_at) < ?
      ORDER BY song_favorite DESC, song_listened DESC, song_plays DESC,
               song_last_played DESC, t.id
      LIMIT ?''',
      [_cutoff(quiet), limit],
    );
    return rows.map(Track.fromMap).toList();
  }

  /// Newest songs first. Each song is dated and represented by its earliest
  /// added copy, so a re-post does not bring an old song back to the top.
  Future<List<Track>> recentlyAdded({int limit = 20}) =>
      repo.timedRead('home.recentlyAdded', () => _recentlyAdded(limit: limit));

  Future<List<Track>> _recentlyAdded({int limit = 20}) async {
    final rows = await _db.rawQuery(
      '''
      SELECT t.*, MIN(t.date_added) AS song_added
      FROM tracks t
      WHERE t.hidden_at IS NULL AND ${repo.libraryShownSql('t.')}${_playable('t.')}
      GROUP BY $_key
      ORDER BY song_added DESC, t.id DESC
      LIMIT ?''',
      [limit],
    );
    return rows.map(Track.fromMap).toList();
  }

  int _cutoff(Duration d) => _now().subtract(d).millisecondsSinceEpoch;

  Future<List<_Song>> _recent(int limit) async {
    final rows = await _db.rawQuery(
      '''
      SELECT t.*, $_key AS song_key, MAX(p.played_at) AS song_last_played
      FROM plays p JOIN tracks t ON t.id = p.track_id
      WHERE t.hidden_at IS NULL AND ${repo.youtubeShownSql('t.')}${_playable('t.')}
      GROUP BY $_key
      ORDER BY song_last_played DESC, t.id
      LIMIT ?''',
      [limit],
    );
    return rows.map(_Song.fromRow).toList();
  }

  /// [sinceMs] null counts every play.
  Future<List<_Song>> _mostPlayed(int limit, int? sinceMs) async {
    final rows = await _db.rawQuery(
      '''
      SELECT t.*, $_key AS song_key, COUNT(*) AS song_plays,
             MAX(p.played_at) AS song_last_played
      FROM plays p JOIN tracks t ON t.id = p.track_id
      WHERE t.hidden_at IS NULL AND ${repo.youtubeShownSql('t.')}${_playable('t.')}${sinceMs == null ? '' : ' AND p.played_at >= ?'}
      GROUP BY $_key
      ORDER BY song_plays DESC, song_last_played DESC, t.id
      LIMIT ?''',
      [?sinceMs, limit],
    );
    return rows.map(_Song.fromRow).toList();
  }
}

/// A collapsed song row: its key, representative track and latest play.
class _Song {
  _Song(this.key, this.track, this.lastPlayedMs);

  factory _Song.fromRow(Map<String, Object?> r) => _Song(
    r['song_key'] as String,
    Track.fromMap(r),
    (r['song_last_played'] as num?)?.toInt() ?? 0,
  );

  final String key;
  final Track track;
  final int lastPlayedMs;
}

class _Pick {
  _Pick(this.song);

  /// First list wins, so the copy shown is the most recently played one when
  /// the song is in the recent list.
  final _Song song;
  int lists = 0;

  double get score => lists + (song.track.favorite ? 0.5 : 0);
}
