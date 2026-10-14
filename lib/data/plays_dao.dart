import '../core/models/track.dart';
import 'library_repository.dart';

/// Stats window. Spans 7, 30, 365 days; [all] is unbounded.
enum StatsPeriod { week, month, year, all }

class StatsSummary {
  final int plays;
  final int listenedMs;
  final int distinctSongs;
  const StatsSummary(this.plays, this.listenedMs, this.distinctSongs);
}

class TopSong {
  final Track track;
  final int plays;
  final int listenedMs;
  const TopSong(this.track, this.plays, this.listenedMs);
}

class TopArtist {
  final String artist;
  final int plays;
  final int listenedMs;
  final String? coverPath;
  const TopArtist(this.artist, this.plays, this.listenedMs, this.coverPath);
}

class TopChat {
  final int chatId;
  final String title;
  final int plays;
  final int listenedMs;
  const TopChat(this.chatId, this.title, this.plays, this.listenedMs);
}

class HistoryEntry {
  final int playId;
  final Track track;
  final DateTime playedAt;
  final int listenedMs;
  final bool completed;
  const HistoryEntry(
    this.playId,
    this.track,
    this.playedAt,
    this.listenedMs,
    this.completed,
  );
}

/// Listening history and the numbers behind the stats screen.
///
/// Every read joins `plays` to `tracks`, so plays of tracks that were removed
/// (a source chat dropped) or hidden (recycle bin) never show up. Duplicate
/// copies of one song (same [LibraryRepository.songKeySql]) count as one song.
class PlaysDao {
  PlaysDao(this.repo, {DateTime Function()? now}) : _now = now ?? DateTime.now;
  final LibraryRepository repo;
  final DateTime Function() _now;

  static const _key = LibraryRepository.songKeySql;

  /// Base FROM/WHERE for period queries; `t` columns are referenced bare by
  /// [_key], which is safe because `plays` shares no column name with them
  /// except `id`.
  static const _from =
      'FROM plays p JOIN tracks t ON t.id = p.track_id WHERE t.hidden_at IS NULL';

  /// Start of [p] in ms epoch, or null for all time.
  int? _since(StatsPeriod p) {
    final days = switch (p) {
      StatsPeriod.week => 7,
      StatsPeriod.month => 30,
      StatsPeriod.year => 365,
      StatsPeriod.all => null,
    };
    if (days == null) return null;
    return _now().subtract(Duration(days: days)).millisecondsSinceEpoch;
  }

  /// Extra WHERE clause and its args for [p].
  (String, List<Object?>) _period(StatsPeriod p) {
    final since = _since(p);
    return since == null ? ('', const []) : (' AND p.played_at >= ?', [since]);
  }

  static int _int(Object? v) => (v as num?)?.toInt() ?? 0;

  Future<StatsSummary> summary(StatsPeriod p) async {
    final (where, args) = _period(p);
    final rows = await repo.database.rawQuery(
      'SELECT COUNT(*) AS n, SUM(p.listened_ms) AS ms, '
      'COUNT(DISTINCT $_key) AS songs $_from$where',
      args,
    );
    final r = rows.first;
    return StatsSummary(_int(r['n']), _int(r['ms']), _int(r['songs']));
  }

  /// Most played songs. The representative copy is the one played last
  /// (SQLite's bare column next to MAX()).
  Future<List<TopSong>> topSongs(StatsPeriod p, {int limit = 10}) async {
    final (where, args) = _period(p);
    final rows = await repo.database.rawQuery(
      'SELECT t.*, COUNT(*) AS stat_plays, SUM(p.listened_ms) AS stat_ms, '
      'MAX(p.played_at) AS stat_last $_from$where '
      'GROUP BY $_key '
      'ORDER BY stat_plays DESC, stat_ms DESC, stat_last DESC LIMIT ?',
      [...args, limit],
    );
    return [
      for (final r in rows)
        TopSong(Track.fromMap(r), _int(r['stat_plays']), _int(r['stat_ms'])),
    ];
  }

  /// Artists by time listened. The cover is that of the artist's most played
  /// song that has one.
  Future<List<TopArtist>> topArtists(StatsPeriod p, {int limit = 10}) async {
    final (where, args) = _period(p);
    final db = repo.database;
    final rows = await db.rawQuery(
      'SELECT MIN(t.artist) AS artist, COUNT(*) AS stat_plays, '
      'SUM(p.listened_ms) AS stat_ms $_from$where '
      'AND t.artist <> ? COLLATE NOCASE '
      'GROUP BY t.artist COLLATE NOCASE '
      'ORDER BY stat_ms DESC, stat_plays DESC LIMIT ?',
      [...args, Track.unknownArtist, limit],
    );
    final result = <TopArtist>[];
    for (final r in rows) {
      final artist = r['artist'] as String;
      final covers = await db.rawQuery(
        'SELECT MAX(t.cover_path) AS cover $_from$where '
        "AND t.artist = ? COLLATE NOCASE AND t.cover_path IS NOT NULL "
        "AND t.cover_path <> '' "
        'GROUP BY $_key ORDER BY COUNT(*) DESC, SUM(p.listened_ms) DESC LIMIT 1',
        [...args, artist],
      );
      result.add(
        TopArtist(
          artist,
          _int(r['stat_plays']),
          _int(r['stat_ms']),
          covers.isEmpty ? null : covers.first['cover'] as String?,
        ),
      );
    }
    return result;
  }

  /// Source chats by plays; chats that are no longer sources are skipped.
  Future<List<TopChat>> topChats(StatsPeriod p, {int limit = 5}) async {
    final (where, args) = _period(p);
    final rows = await repo.database.rawQuery(
      'SELECT t.chat_id AS chat_id, MIN(c.title) AS title, '
      'COUNT(*) AS stat_plays, SUM(p.listened_ms) AS stat_ms '
      'FROM plays p JOIN tracks t ON t.id = p.track_id '
      'JOIN source_chats c ON c.chat_id = t.chat_id '
      'WHERE t.hidden_at IS NULL$where '
      'GROUP BY t.chat_id ORDER BY stat_plays DESC, stat_ms DESC LIMIT ?',
      [...args, limit],
    );
    return [
      for (final r in rows)
        TopChat(
          _int(r['chat_id']),
          r['title'] as String? ?? '',
          _int(r['stat_plays']),
          _int(r['stat_ms']),
        ),
    ];
  }

  /// Newest first. [beforePlayId] pages: only rows with id < it.
  Future<List<HistoryEntry>> history({
    int limit = 100,
    int? beforePlayId,
  }) async {
    final rows = await repo.database.rawQuery(
      'SELECT t.*, p.id AS play_id, p.played_at AS play_at, '
      'p.listened_ms AS play_ms, p.completed AS play_completed '
      '$_from${beforePlayId == null ? '' : ' AND p.id < ?'} '
      'ORDER BY p.id DESC LIMIT ?',
      [?beforePlayId, limit],
    );
    return [
      for (final r in rows)
        HistoryEntry(
          _int(r['play_id']),
          Track.fromMap(r),
          DateTime.fromMillisecondsSinceEpoch(_int(r['play_at'])),
          _int(r['play_ms']),
          _int(r['play_completed']) != 0,
        ),
    ];
  }

  /// Removes one play and keeps the track's play_count / last_played in step.
  Future<void> deletePlay(int playId) async {
    final changed = await repo.database.transaction<bool>((txn) async {
      final rows = await txn.query(
        'plays',
        columns: ['track_id'],
        where: 'id = ?',
        whereArgs: [playId],
      );
      if (rows.isEmpty) return false;
      final trackId = rows.first['track_id'] as String;
      await txn.delete('plays', where: 'id = ?', whereArgs: [playId]);
      await txn.rawUpdate(
        'UPDATE tracks SET play_count = MAX(play_count - 1, 0), '
        'last_played = (SELECT MAX(played_at) FROM plays WHERE track_id = ?) '
        'WHERE id = ?',
        [trackId, trackId],
      );
      return true;
    });
    if (changed) repo.notifyChanged();
  }

  /// Forgets all listening history, including the per-track counters.
  Future<void> clearHistory() async {
    await repo.database.transaction((txn) async {
      await txn.delete('plays');
      await txn.rawUpdate(
        'UPDATE tracks SET play_count = 0, last_played = NULL',
      );
    });
    repo.notifyChanged();
  }
}
