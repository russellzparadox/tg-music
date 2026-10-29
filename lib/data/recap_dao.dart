import '../core/models/track.dart';
import 'library_repository.dart';
import 'plays_dao.dart';

/// The listening a recap covers: one calendar year, or the last 30 days
/// (today and the 29 days before it).
class RecapPeriod {
  const RecapPeriod.year(int this.year);
  const RecapPeriod.last30Days() : year = null;

  /// Null for the last 30 days.
  final int? year;

  bool get isLast30Days => year == null;

  @override
  bool operator ==(Object other) => other is RecapPeriod && other.year == year;

  @override
  int get hashCode => year.hashCode;

  @override
  String toString() =>
      isLast30Days ? 'RecapPeriod(last30Days)' : 'RecapPeriod($year)';
}

/// A name with its plays and listened time: a top artist, album or genre.
class RecapGroup {
  final String name;
  final int plays;
  final int listenedMs;
  final String? coverPath;
  const RecapGroup(this.name, this.plays, this.listenedMs, this.coverPath);
}

/// The most played calendar month of a recap (1 = January).
class RecapMonth {
  final int month;
  final int plays;
  final int listenedMs;
  const RecapMonth(this.month, this.plays, this.listenedMs);
}

/// Every number a yearly recap shows, for one [RecapPeriod].
class Recap {
  final RecapPeriod period;
  final int plays;
  final int listenedMs;
  final int distinctSongs;

  /// Days with at least one play (local time).
  final int activeDays;

  /// Longest run of consecutive days with a play (local time).
  final int longestStreakDays;

  /// Most played songs, by plays. Duplicate copies count as one song.
  final List<TopSong> topSongs;

  /// Artists, albums and genres ranked by listened time, as on the stats
  /// screen. Unknown artist / album / genre are left out.
  final List<RecapGroup> topArtists;
  final List<RecapGroup> topAlbums;
  final List<RecapGroup> topGenres;

  /// Null when the period has no plays.
  final RecapMonth? topMonth;

  /// The first play in the period (the earliest by time).
  final HistoryEntry? firstPlay;

  /// Artists whose first ever play falls in the period.
  final int newArtists;

  const Recap({
    required this.period,
    required this.plays,
    required this.listenedMs,
    required this.distinctSongs,
    required this.activeDays,
    required this.longestStreakDays,
    required this.topSongs,
    required this.topArtists,
    required this.topAlbums,
    required this.topGenres,
    required this.topMonth,
    required this.firstPlay,
    required this.newArtists,
  });

  bool get isEmpty => plays == 0;

  /// Whole minutes listened.
  int get listenedMinutes => listenedMs ~/ 60000;
}

/// Computes [Recap]s from `plays` joined to `tracks`, with the same visibility
/// rules as [PlaysDao]: removed and recycled tracks never count.
///
/// Calendar days and months are local time, as SQLite's `localtime` modifier
/// gives them. The period bounds are local midnights, so a year covers
/// Jan 1 to Dec 31 on the phone's clock.
class RecapDao {
  RecapDao(this.repo, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final LibraryRepository repo;
  final DateTime Function() _now;

  static const _key = LibraryRepository.songKeySql;
  static const _topN = 5;

  /// Same base as [PlaysDao]: plays of visible tracks only.
  static const _from =
      'FROM plays p JOIN tracks t ON t.id = p.track_id WHERE t.hidden_at IS NULL';

  /// Local calendar day of a play, as 'YYYY-MM-DD'.
  static const _day = "date(p.played_at / 1000, 'unixepoch', 'localtime')";

  static int _int(Object? v) => (v as num?)?.toInt() ?? 0;

  /// Start (inclusive) and end (exclusive) of [period], in ms epoch.
  (int, int) range(RecapPeriod period) {
    final year = period.year;
    if (year != null) {
      return (
        DateTime(year).millisecondsSinceEpoch,
        DateTime(year + 1).millisecondsSinceEpoch,
      );
    }
    final now = _now();
    return (
      DateTime(now.year, now.month, now.day - 29).millisecondsSinceEpoch,
      DateTime(now.year, now.month, now.day + 1).millisecondsSinceEpoch,
    );
  }

  /// Years that have at least one visible play, newest first.
  Future<List<int>> availableYears() async {
    final rows = await repo.database.rawQuery(
      "SELECT DISTINCT strftime('%Y', p.played_at / 1000, 'unixepoch', "
      "'localtime') AS y $_from ORDER BY y DESC",
    );
    return [for (final r in rows) ?int.tryParse(r['y'] as String? ?? '')];
  }

  /// All recap numbers for [period]. Each query is bounded by the period, so
  /// the work follows the listening in it, not the whole history. The one
  /// exception is [newArtists], which needs every artist's first play.
  Future<Recap> recap(RecapPeriod period) async {
    final (start, end) = range(period);
    final where = ' AND p.played_at >= ? AND p.played_at < ?';
    final args = <Object?>[start, end];
    final db = repo.database;

    final totals = (await db.rawQuery(
      'SELECT COUNT(*) AS n, SUM(p.listened_ms) AS ms, '
      'COUNT(DISTINCT $_key) AS songs $_from$where',
      args,
    )).first;

    final days = await db.rawQuery(
      'SELECT $_day AS day, COUNT(*) AS n, SUM(p.listened_ms) AS ms '
      '$_from$where GROUP BY day ORDER BY day',
      args,
    );

    final songRows = await db.rawQuery(
      'SELECT t.*, COUNT(*) AS stat_plays, SUM(p.listened_ms) AS stat_ms, '
      'MAX(p.played_at) AS stat_last $_from$where '
      'GROUP BY $_key '
      'ORDER BY stat_plays DESC, stat_ms DESC, stat_last DESC LIMIT ?',
      [...args, _topN],
    );

    final artists = await _groups('t.artist', Track.unknownArtist, start, end);
    final albums = await _groups('t.album', Track.unknownAlbum, start, end);
    final genres = await _groups('t.genre', Track.unknownGenre, start, end);

    final firstRows = await db.rawQuery(
      'SELECT t.*, p.id AS play_id, p.played_at AS play_at, '
      'p.listened_ms AS play_ms, p.completed AS play_completed '
      '$_from$where ORDER BY p.played_at ASC, p.id ASC LIMIT 1',
      args,
    );

    final newRows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM ('
      'SELECT MIN(p.played_at) AS first_at $_from '
      'AND t.artist <> ? COLLATE NOCASE '
      'GROUP BY t.artist COLLATE NOCASE) '
      'WHERE first_at >= ? AND first_at < ?',
      [Track.unknownArtist, start, end],
    );

    final dayCounts = [
      for (final r in days)
        (day: r['day'] as String, plays: _int(r['n']), ms: _int(r['ms'])),
    ];

    return Recap(
      period: period,
      plays: _int(totals['n']),
      listenedMs: _int(totals['ms']),
      distinctSongs: _int(totals['songs']),
      activeDays: dayCounts.length,
      longestStreakDays: _longestStreak(dayCounts.map((d) => d.day)),
      topSongs: [
        for (final r in songRows)
          TopSong(Track.fromMap(r), _int(r['stat_plays']), _int(r['stat_ms'])),
      ],
      topArtists: artists,
      topAlbums: albums,
      topGenres: genres,
      topMonth: _topMonth(dayCounts),
      firstPlay: firstRows.isEmpty
          ? null
          : HistoryEntry(
              _int(firstRows.first['play_id']),
              Track.fromMap(firstRows.first),
              DateTime.fromMillisecondsSinceEpoch(
                _int(firstRows.first['play_at']),
              ),
              _int(firstRows.first['play_ms']),
              _int(firstRows.first['play_completed']) != 0,
            ),
      newArtists: _int(newRows.first['n']),
    );
  }

  /// Top [_topN] values of [column] by listened time, collapsing case. The
  /// cover is the first non-empty cover among the group's tracks.
  Future<List<RecapGroup>> _groups(
    String column,
    String unknown,
    int start,
    int end,
  ) async {
    final rows = await repo.database.rawQuery(
      'SELECT MIN($column) AS name, COUNT(*) AS stat_plays, '
      'SUM(p.listened_ms) AS stat_ms, '
      "MAX(CASE WHEN t.cover_path IS NOT NULL AND t.cover_path <> '' "
      'THEN t.cover_path END) AS cover '
      '$_from AND p.played_at >= ? AND p.played_at < ? '
      "AND $column <> '' AND $column <> ? COLLATE NOCASE "
      'GROUP BY $column COLLATE NOCASE '
      'ORDER BY stat_ms DESC, stat_plays DESC, name LIMIT ?',
      [start, end, unknown, _topN],
    );
    return [
      for (final r in rows)
        RecapGroup(
          r['name'] as String,
          _int(r['stat_plays']),
          _int(r['stat_ms']),
          r['cover'] as String?,
        ),
    ];
  }

  /// Most plays in one calendar month; ties go to the earlier month.
  static RecapMonth? _topMonth(List<({String day, int plays, int ms})> days) {
    if (days.isEmpty) return null;
    final byMonth = <int, (int, int)>{};
    for (final d in days) {
      final month = int.parse(d.day.substring(5, 7));
      final (p, ms) = byMonth[month] ?? (0, 0);
      byMonth[month] = (p + d.plays, ms + d.ms);
    }
    RecapMonth? best;
    for (final month in byMonth.keys.toList()..sort()) {
      final (p, ms) = byMonth[month]!;
      if (best == null || p > best.plays) best = RecapMonth(month, p, ms);
    }
    return best;
  }

  /// Longest run of consecutive 'YYYY-MM-DD' days. Input must be sorted and
  /// distinct. Dates are compared in UTC so DST never splits a day.
  static int _longestStreak(Iterable<String> sortedDays) {
    var best = 0;
    var run = 0;
    DateTime? prev;
    for (final s in sortedDays) {
      final d = DateTime.utc(
        int.parse(s.substring(0, 4)),
        int.parse(s.substring(5, 7)),
        int.parse(s.substring(8, 10)),
      );
      run = prev != null && d.difference(prev).inDays == 1 ? run + 1 : 1;
      if (run > best) best = run;
      prev = d;
    }
    return best;
  }
}
