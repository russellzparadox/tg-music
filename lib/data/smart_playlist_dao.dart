import 'package:sqflite/sqflite.dart';

import '../core/models/track.dart';
import 'library_repository.dart';
import 'smart_playlist.dart';

/// A compiled track query: [sql] with `?` placeholders and their [args].
/// Only column names taken from fixed enums appear in [sql]; every value is
/// an argument.
class SmartQuery {
  const SmartQuery(this.sql, this.args);
  final String sql;
  final List<Object?> args;
}

/// Turns a [SmartPlaylist] into SQL over the tracks table (feature P).
///
/// Visibility (recycle bin, YouTube switch, Telegram switch) is applied the
/// same way as for playlists. Songs are collapsed to one row per song, as in
/// the Liked songs list, so a song with a device copy and a Telegram copy is
/// listed once; the rules are judged on that listed row.
class SmartQueryBuilder {
  const SmartQueryBuilder._();

  /// Builds the query for [playlist]. [now] anchors the "within N days"
  /// rules; [visibilitySql] is the SQL (no AND) for the visibility rules,
  /// normally `repo.youtubeShownSql('tracks.')`.
  static SmartQuery build(
    SmartPlaylist playlist, {
    required DateTime now,
    required String visibilitySql,
  }) {
    final args = <Object?>[];
    final conditions = <String>[];
    for (final rule in playlist.rules) {
      final (sql, ruleArgs) = condition(rule, now);
      conditions.add(sql);
      args.addAll(ruleArgs);
    }
    final String ruleWhere;
    if (conditions.isEmpty) {
      ruleWhere = '1 = 1';
    } else {
      final joiner = playlist.match == SmartMatch.any ? ' OR ' : ' AND ';
      ruleWhere = conditions.map((c) => '($c)').join(joiner);
    }

    final where = 'hidden_at IS NULL AND ($visibilitySql)';
    final sql = StringBuffer()
      ..write('SELECT * FROM (')
      ..write(
        'SELECT tracks.*, MIN($_representativeRankSql) AS representative_rank ',
      )
      ..write('FROM tracks WHERE $where ')
      ..write('GROUP BY ${LibraryRepository.songKeySql}) ')
      // The rules run on the one row of each song that is listed, so the
      // row shown always satisfies its own rules.
      ..write('WHERE $ruleWhere ')
      ..write('ORDER BY ${_orderSql(playlist.sort)}');
    if (playlist.limit != null) {
      sql.write(' LIMIT ?');
      args.add(playlist.limit);
    }
    return SmartQuery(sql.toString(), args);
  }

  /// Ranks the copies of one song: downloaded copies first, then the earliest
  /// added. Same rule as the library lists.
  static const _representativeRankSql =
      "(CASE WHEN local_path IS NULL OR local_path = '' THEN 1 ELSE 0 END) "
      '* 10000000000000 + date_added';

  static String _orderSql(SmartSort sort) => switch (sort) {
    SmartSort.mostPlayed => 'play_count DESC, title COLLATE NOCASE, id',
    SmartSort.recentlyPlayed =>
      'last_played IS NULL, last_played DESC, title COLLATE NOCASE, id',
    SmartSort.recentlyAdded => 'date_added DESC, id',
    SmartSort.title => 'title COLLATE NOCASE, id',
    SmartSort.random => 'RANDOM()',
  };

  /// One rule as a parenthesis-free SQL condition and its arguments.
  static (String, List<Object?>) condition(SmartRule rule, DateTime now) {
    switch (rule) {
      case SmartTextRule(:final field, :final op, :final text):
        final column = switch (field) {
          SmartTextField.genre => 'genre',
          SmartTextField.artist => 'artist',
          SmartTextField.album => 'album',
        };
        return switch (op) {
          SmartTextOp.is_ => ('$column = ? COLLATE NOCASE', [text.trim()]),
          SmartTextOp.contains => (
            "$column LIKE ? ESCAPE '\\'",
            ['%${_escapeLike(text.trim())}%'],
          ),
        };
      case SmartYearRule(:final min, :final max):
        final parts = <String>['year IS NOT NULL'];
        final args = <Object?>[];
        if (min != null) {
          parts.add('year >= ?');
          args.add(min);
        }
        if (max != null) {
          parts.add('year <= ?');
          args.add(max);
        }
        return (parts.join(' AND '), args);
      case SmartPlayCountRule(:final compare, :final count):
        final op = compare == SmartCompare.atLeast ? '>=' : '<=';
        return ('play_count $op ?', [count]);
      case SmartLastPlayedRule(:final within, :final days):
        final cutoff = _daysAgo(now, days);
        if (within) return ('last_played >= ?', [cutoff]);
        return ('(last_played IS NULL OR last_played < ?)', [cutoff]);
      case SmartAddedRule(:final days):
        return ('date_added >= ?', [_daysAgo(now, days)]);
      case SmartLikedRule(:final liked):
        return ('favorite = ?', [liked ? 1 : 0]);
      case SmartSourceRule(:final source):
        return ('source = ?', [source.wire]);
      case SmartDurationRule(:final minSeconds, :final maxSeconds):
        final parts = <String>[];
        final args = <Object?>[];
        if (minSeconds != null) {
          parts.add('duration_ms >= ?');
          args.add(minSeconds * 1000);
        }
        if (maxSeconds != null) {
          parts.add('duration_ms <= ?');
          args.add(maxSeconds * 1000);
        }
        return (parts.isEmpty ? '1 = 1' : parts.join(' AND '), args);
    }
  }

  static int _daysAgo(DateTime now, int days) =>
      now.subtract(Duration(days: days)).millisecondsSinceEpoch;

  /// Escapes the LIKE wildcards so user text matches literally (the query
  /// uses ESCAPE '\').
  static String _escapeLike(String text) => text
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');
}

/// Smart playlist storage (feature P): the saved rule sets in
/// smart_playlists, and resolving a rule set into tracks. Built-ins are not
/// stored; see [SmartPlaylist.builtIns].
class SmartPlaylistDao {
  SmartPlaylistDao(this.repo, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final LibraryRepository repo;
  final DateTime Function() _clock;

  Database get _db => repo.database;

  /// The saved (user) smart playlists, oldest first.
  Future<List<SmartPlaylist>> all() async {
    final rows = await _db.rawQuery(
      'SELECT id, name, rules_json, sort, "limit", created_at '
      'FROM smart_playlists ORDER BY created_at, id',
    );
    return rows.map(SmartPlaylist.fromRow).toList();
  }

  /// One saved playlist, or null when it does not exist.
  Future<SmartPlaylist?> byId(int id) async {
    final rows = await _db.rawQuery(
      'SELECT id, name, rules_json, sort, "limit", created_at '
      'FROM smart_playlists WHERE id = ?',
      [id],
    );
    return rows.isEmpty ? null : SmartPlaylist.fromRow(rows.first);
  }

  /// Saves a new playlist from [draft] (its id, builtinKey and createdAt are
  /// ignored) and returns it with its id. The name is trimmed; an empty name
  /// or a limit below 1 throws [ArgumentError].
  Future<SmartPlaylist> create(SmartPlaylist draft) async {
    final name = _cleanName(draft.name);
    _checkLimit(draft.limit);
    final now = _clock();
    final id = await _db.insert('smart_playlists', {
      'name': name,
      'rules_json': draft.rulesJson,
      'sort': draft.sort.wire,
      'limit': draft.limit,
      'created_at': now.millisecondsSinceEpoch,
    });
    repo.notifyChanged();
    return SmartPlaylist(
      id: id,
      name: name,
      match: draft.match,
      rules: draft.rules,
      sort: draft.sort,
      limit: draft.limit,
      createdAt: now,
    );
  }

  /// Replaces the stored rules, sort, limit and name of the playlist with
  /// [playlist].id. Throws [ArgumentError] for a built-in or an unsaved draft.
  Future<void> update(SmartPlaylist playlist) async {
    final id = playlist.id;
    if (id == null || playlist.isBuiltIn) {
      throw ArgumentError('only saved smart playlists can be updated');
    }
    final name = _cleanName(playlist.name);
    _checkLimit(playlist.limit);
    await _db.update(
      'smart_playlists',
      {
        'name': name,
        'rules_json': playlist.rulesJson,
        'sort': playlist.sort.wire,
        'limit': playlist.limit,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    repo.notifyChanged();
  }

  Future<void> delete(int id) async {
    await _db.delete('smart_playlists', where: 'id = ?', whereArgs: [id]);
    repo.notifyChanged();
  }

  /// The songs [playlist] matches right now, in its sort order, capped by
  /// its limit. Works for built-ins and saved playlists alike.
  Future<List<Track>> tracksFor(SmartPlaylist playlist) async {
    final query = SmartQueryBuilder.build(
      playlist,
      now: _clock(),
      visibilitySql: repo.youtubeShownSql('tracks.'),
    );
    final rows = await _db.rawQuery(query.sql, query.args);
    return rows.map(Track.fromMap).toList();
  }

  static String _cleanName(String name) {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('name must not be empty');
    return clean;
  }

  static void _checkLimit(int? limit) {
    if (limit != null && limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'must be at least 1');
    }
  }
}
