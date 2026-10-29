import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/smart_playlist.dart';
import 'package:tg_music/data/smart_playlist_dao.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final now = DateTime.utc(2026, 10, 1, 12);
  DateTime ago(Duration d) => now.subtract(d);

  late LibraryRepository repo;
  late SmartPlaylistDao dao;

  // Ids of the rows created in setUp, by title.
  late Map<String, String> ids;

  Track track({
    required int msg,
    required String title,
    String artist = 'Artist',
    String genre = 'Other',
    int? year,
    required int seconds,
    required DateTime added,
    String source = Track.sourceTelegram,
    int chatId = 1,
    String? remote,
    String? localPath,
  }) => Track(
    id: Track.makeId(chatId, msg),
    chatId: chatId,
    messageId: msg,
    fileId: msg * 10,
    remoteUniqueId: remote ?? 'ru_$msg',
    title: title,
    artist: artist,
    genre: genre,
    year: year,
    duration: Duration(seconds: seconds),
    fileSize: 1000,
    mimeType: 'audio/mpeg',
    fileName: '$title.mp3',
    localPath: localPath,
    dateAdded: added,
    source: source,
  );

  Future<void> setRow(
    String title, {
    int? playCount,
    DateTime? lastPlayed,
    bool? favorite,
    bool? hidden,
  }) async {
    final values = <String, Object?>{};
    if (playCount != null) values['play_count'] = playCount;
    if (lastPlayed != null) {
      values['last_played'] = lastPlayed.millisecondsSinceEpoch;
    }
    if (favorite != null) values['favorite'] = favorite ? 1 : 0;
    if (hidden == true) values['hidden_at'] = now.millisecondsSinceEpoch;
    await repo.database.update(
      'tracks',
      values,
      where: 'id = ?',
      whereArgs: [ids[title]],
    );
  }

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = SmartPlaylistDao(repo, clock: () => now);
    final rows = [
      track(
        msg: 1,
        title: 'Alpha',
        artist: 'Ali',
        genre: 'Rock',
        year: 1995,
        seconds: 200,
        added: ago(const Duration(days: 1)),
      ),
      track(
        msg: 2,
        title: 'Beta',
        artist: 'Bob',
        genre: 'Jazz',
        year: 2010,
        seconds: 60,
        added: ago(const Duration(days: 20)),
      ),
      track(
        msg: 3,
        title: 'Gamma',
        artist: 'Ali',
        genre: 'Pop 100%',
        year: 2001,
        seconds: 400,
        added: ago(const Duration(hours: 36)),
      ),
      track(
        msg: 4,
        title: 'Delta',
        artist: 'Dee',
        genre: 'rock_n',
        seconds: 120,
        added: ago(const Duration(days: 3)),
        source: Track.sourceYoutube,
        chatId: LibraryRepository.youtubeChatId,
        remote: 'yt:delta',
      ),
      track(
        msg: 5,
        title: 'Hidden',
        artist: 'Ali',
        genre: 'Rock',
        seconds: 200,
        added: ago(const Duration(days: 1)),
      ),
      // A device copy of Alpha: same song, so the list shows it once, and
      // the downloaded copy is the one kept.
      track(
        msg: 99,
        title: 'Alpha',
        artist: 'Ali',
        genre: 'Rock',
        year: 1995,
        seconds: 200,
        added: ago(const Duration(days: 1)),
        source: Track.sourceDevice,
        chatId: LibraryRepository.deviceChatId,
        remote: 'ru_1',
        localPath: '/music/alpha.mp3',
      ),
    ];
    await repo.upsertTracks(rows);
    ids = {
      for (final t in rows)
        if (t.source != Track.sourceDevice) t.title: t.id,
    };
    await setRow(
      'Alpha',
      playCount: 5,
      lastPlayed: ago(const Duration(days: 1)),
      favorite: true,
    );
    await setRow('Beta', playCount: 0);
    await setRow(
      'Gamma',
      playCount: 2,
      lastPlayed: ago(const Duration(days: 60)),
      favorite: true,
    );
    await setRow('Delta', playCount: 1);
    await setRow('Hidden', hidden: true);
    // The device copy of Alpha carries the same play state, as a real song's
    // copies do after a like or a play of either copy is mirrored.
    await repo.database.update(
      'tracks',
      {
        'play_count': 5,
        'last_played': ago(const Duration(days: 1)).millisecondsSinceEpoch,
        'favorite': 1,
      },
      where: 'id = ?',
      whereArgs: [Track.makeId(LibraryRepository.deviceChatId, 99)],
    );
  });

  tearDown(() async {
    await repo.close();
  });

  /// Titles of [playlist]'s tracks, in order.
  Future<List<String>> titles(SmartPlaylist playlist) async => [
    for (final t in await dao.tracksFor(playlist)) t.title,
  ];

  SmartPlaylist rule(
    List<SmartRule> rules, {
    SmartMatch match = SmartMatch.all,
    SmartSort sort = SmartSort.title,
    int? limit,
  }) => SmartPlaylist(
    name: 'T',
    rules: rules,
    match: match,
    sort: sort,
    limit: limit,
  );

  group('rule matching', () {
    test('no rules matches every visible song once', () async {
      expect(await titles(rule([])), ['Alpha', 'Beta', 'Delta', 'Gamma']);
    });

    test('genre contains is case-insensitive', () async {
      final r = rule([
        const SmartTextRule(
          field: SmartTextField.genre,
          op: SmartTextOp.contains,
          text: 'ROCK',
        ),
      ]);
      expect(await titles(r), ['Alpha', 'Delta']);
    });

    test('LIKE wildcards in the user text match literally', () async {
      Future<List<String>> genreContains(String text) => titles(
        rule([
          SmartTextRule(
            field: SmartTextField.genre,
            op: SmartTextOp.contains,
            text: text,
          ),
        ]),
      );
      expect(await genreContains('_'), ['Delta']);
      expect(await genreContains('%'), ['Gamma']);
      expect(await genreContains('100%'), ['Gamma']);
    });

    test('artist is is an exact match ignoring case', () async {
      final r = rule([
        const SmartTextRule(
          field: SmartTextField.artist,
          op: SmartTextOp.is_,
          text: 'ali',
        ),
      ]);
      expect(await titles(r), ['Alpha', 'Gamma']);
      final partial = rule([
        const SmartTextRule(
          field: SmartTextField.artist,
          op: SmartTextOp.is_,
          text: 'al',
        ),
      ]);
      expect(await titles(partial), isEmpty);
    });

    test('album contains matches nothing when no album is set', () async {
      final r = rule([
        const SmartTextRule(
          field: SmartTextField.album,
          op: SmartTextOp.contains,
          text: 'x',
        ),
      ]);
      expect(await titles(r), isEmpty);
    });

    test('match any joins rules with OR', () async {
      final r = rule([
        const SmartTextRule(
          field: SmartTextField.genre,
          op: SmartTextOp.is_,
          text: 'Jazz',
        ),
        const SmartTextRule(
          field: SmartTextField.artist,
          op: SmartTextOp.is_,
          text: 'Dee',
        ),
      ], match: SmartMatch.any);
      expect(await titles(r), ['Beta', 'Delta']);
    });

    test('match all joins rules with AND', () async {
      final r = rule([
        const SmartTextRule(
          field: SmartTextField.artist,
          op: SmartTextOp.is_,
          text: 'Ali',
        ),
        const SmartPlayCountRule(compare: SmartCompare.atLeast, count: 3),
      ]);
      expect(await titles(r), ['Alpha']);
    });

    test('year range with open and closed bounds', () async {
      expect(await titles(rule([const SmartYearRule(min: 2000, max: 2010)])), [
        'Beta',
        'Gamma',
      ]);
      expect(await titles(rule([const SmartYearRule(min: 2002)])), ['Beta']);
      expect(await titles(rule([const SmartYearRule(max: 1999)])), ['Alpha']);
    });

    test('play count at least and at most', () async {
      expect(
        await titles(
          rule([
            const SmartPlayCountRule(compare: SmartCompare.atMost, count: 0),
          ]),
        ),
        ['Beta'],
      );
      expect(
        await titles(
          rule([
            const SmartPlayCountRule(compare: SmartCompare.atLeast, count: 2),
          ]),
        ),
        ['Alpha', 'Gamma'],
      );
    });

    test('last played within N days', () async {
      expect(
        await titles(rule([const SmartLastPlayedRule(within: true, days: 7)])),
        ['Alpha'],
      );
    });

    test('last played not within N days includes never played', () async {
      expect(
        await titles(
          rule([const SmartLastPlayedRule(within: false, days: 30)]),
        ),
        ['Beta', 'Delta', 'Gamma'],
      );
    });

    test('added within N days', () async {
      expect(await titles(rule([const SmartAddedRule(days: 2)])), [
        'Alpha',
        'Gamma',
      ]);
    });

    test('liked true and false', () async {
      expect(await titles(rule([const SmartLikedRule(liked: true)])), [
        'Alpha',
        'Gamma',
      ]);
      expect(await titles(rule([const SmartLikedRule(liked: false)])), [
        'Beta',
        'Delta',
      ]);
    });

    test('source', () async {
      expect(
        await titles(
          rule([const SmartSourceRule(source: SmartSource.youtube)]),
        ),
        ['Delta'],
      );
      expect(
        await titles(rule([const SmartSourceRule(source: SmartSource.device)])),
        ['Alpha'],
      );
    });

    test('duration range in seconds', () async {
      expect(
        await titles(
          rule([const SmartDurationRule(minSeconds: 100, maxSeconds: 250)]),
        ),
        ['Alpha', 'Delta'],
      );
      expect(await titles(rule([const SmartDurationRule(minSeconds: 300)])), [
        'Gamma',
      ]);
    });

    test('a switched-off Telegram source leaves Telegram songs out', () async {
      repo.setTelegramVisible(false);
      expect(await titles(rule([])), ['Alpha', 'Delta']);
      repo.setTelegramVisible(true);
    });

    test('hidden songs never match', () async {
      expect(
        await titles(
          rule([
            const SmartTextRule(
              field: SmartTextField.artist,
              op: SmartTextOp.is_,
              text: 'Ali',
            ),
          ]),
        ),
        isNot(contains('Hidden')),
      );
    });
  });

  group('sort and limit', () {
    Future<List<String>> sorted(SmartSort sort, {int? limit}) =>
        titles(rule([], sort: sort, limit: limit));

    test('most played', () async {
      expect(await sorted(SmartSort.mostPlayed), [
        'Alpha',
        'Gamma',
        'Delta',
        'Beta',
      ]);
    });

    test('recently played puts never-played songs last', () async {
      expect(await sorted(SmartSort.recentlyPlayed), [
        'Alpha',
        'Gamma',
        'Beta',
        'Delta',
      ]);
    });

    test('recently added, newest first', () async {
      expect(await sorted(SmartSort.recentlyAdded), [
        'Alpha',
        'Gamma',
        'Delta',
        'Beta',
      ]);
    });

    test('title', () async {
      expect(await sorted(SmartSort.title), [
        'Alpha',
        'Beta',
        'Delta',
        'Gamma',
      ]);
    });

    test('random keeps the same songs', () async {
      final list = await sorted(SmartSort.random);
      expect(list.toSet(), {'Alpha', 'Beta', 'Delta', 'Gamma'});
      expect(list, hasLength(4));
    });

    test('limit caps the result after sorting', () async {
      expect(await sorted(SmartSort.mostPlayed, limit: 2), ['Alpha', 'Gamma']);
      expect(await sorted(SmartSort.mostPlayed, limit: 1), ['Alpha']);
    });
  });

  group('SQL builder', () {
    test('values are arguments, never text in the SQL', () {
      const hostile = "x' OR 1=1 --";
      final query = SmartQueryBuilder.build(
        rule([
          SmartTextRule(
            field: SmartTextField.genre,
            op: SmartTextOp.is_,
            text: hostile,
          ),
          const SmartPlayCountRule(compare: SmartCompare.atLeast, count: 4),
        ], limit: 7),
        now: now,
        visibilitySql: '1 = 1',
      );
      expect(query.sql, isNot(contains(hostile)));
      expect(query.sql, isNot(contains('4')));
      expect(query.args, [hostile, 4, 7]);
      expect(RegExp(r'\?').allMatches(query.sql), hasLength(3));
    });

    test('the limit placeholder comes after the rule placeholders', () {
      final query = SmartQueryBuilder.build(
        rule(
          [const SmartAddedRule(days: 3)],
          sort: SmartSort.recentlyAdded,
          limit: 5,
        ),
        now: now,
        visibilitySql: '1 = 1',
      );
      expect(query.sql.indexOf('?'), lessThan(query.sql.lastIndexOf('?')));
      expect(query.args.last, 5);
      expect(
        query.args.first,
        now.subtract(const Duration(days: 3)).millisecondsSinceEpoch,
      );
    });

    test('a hostile LIKE pattern cannot widen or break the query', () async {
      final result = await titles(
        rule([
          const SmartTextRule(
            field: SmartTextField.genre,
            op: SmartTextOp.contains,
            text: "'; DROP TABLE tracks; --",
          ),
        ]),
      );
      expect(result, isEmpty);
      final count = Sqflite.firstIntValue(
        await repo.database.rawQuery('SELECT COUNT(*) FROM tracks'),
      );
      expect(count, greaterThan(0));
    });
  });

  group('storage', () {
    test('create trims the name, stores rules and returns the id', () async {
      final saved = await dao.create(
        const SmartPlaylist(
          name: '  Rock nights  ',
          rules: [
            SmartTextRule(
              field: SmartTextField.genre,
              op: SmartTextOp.contains,
              text: 'rock',
            ),
          ],
          sort: SmartSort.mostPlayed,
          limit: 10,
        ),
      );
      expect(saved.id, isNotNull);
      expect(saved.name, 'Rock nights');

      final all = await dao.all();
      expect(all, hasLength(1));
      final back = all.single;
      expect(back.id, saved.id);
      expect(back.name, 'Rock nights');
      expect(back.sort, SmartSort.mostPlayed);
      expect(back.limit, 10);
      expect(back.rules.single, isA<SmartTextRule>());
      expect(
        back.createdAt!.millisecondsSinceEpoch,
        now.millisecondsSinceEpoch,
      );
      expect(await titles(back), ['Alpha', 'Delta']);
    });

    test('byId returns the playlist or null', () async {
      final saved = await dao.create(const SmartPlaylist(name: 'One'));
      expect((await dao.byId(saved.id!))?.name, 'One');
      expect(await dao.byId(9999), isNull);
    });

    test('all lists saved playlists oldest first', () async {
      await dao.create(const SmartPlaylist(name: 'First'));
      await dao.create(const SmartPlaylist(name: 'Second'));
      expect((await dao.all()).map((p) => p.name), ['First', 'Second']);
    });

    test('update replaces rules, sort and limit', () async {
      final saved = await dao.create(const SmartPlaylist(name: 'Edit me'));
      await dao.update(
        SmartPlaylist(
          id: saved.id,
          name: 'Edited',
          rules: const [SmartLikedRule(liked: true)],
          sort: SmartSort.title,
          limit: 1,
        ),
      );
      final back = (await dao.byId(saved.id!))!;
      expect(back.name, 'Edited');
      expect(back.rules.single, isA<SmartLikedRule>());
      expect(back.sort, SmartSort.title);
      expect(back.limit, 1);
      expect(await titles(back), ['Alpha']);
    });

    test('update refuses built-ins and unsaved drafts', () async {
      await expectLater(
        dao.update(SmartPlaylist.builtIns.first),
        throwsArgumentError,
      );
      await expectLater(
        dao.update(const SmartPlaylist(name: 'Draft')),
        throwsArgumentError,
      );
    });

    test('delete removes the playlist', () async {
      final saved = await dao.create(const SmartPlaylist(name: 'Gone'));
      await dao.delete(saved.id!);
      expect(await dao.all(), isEmpty);
    });

    test('an empty name or a limit below 1 is refused', () async {
      await expectLater(
        dao.create(const SmartPlaylist(name: '   ')),
        throwsArgumentError,
      );
      await expectLater(
        dao.create(const SmartPlaylist(name: 'Zero', limit: 0)),
        throwsArgumentError,
      );
      expect(await dao.all(), isEmpty);
    });

    test('a stored row with broken rules_json still loads', () async {
      await repo.database.insert('smart_playlists', {
        'name': 'Broken',
        'rules_json': '{oops',
        'sort': 'nonsense',
        'limit': null,
        'created_at': now.millisecondsSinceEpoch,
      });
      final list = await dao.all();
      expect(list.single.name, 'Broken');
      expect(list.single.rules, isEmpty);
      expect(list.single.sort, SmartSort.recentlyAdded);
    });

    test('built-ins resolve without being stored', () async {
      final recent = SmartPlaylist.builtIns.firstWhere(
        (p) => p.builtinKey == 'recently_added',
      );
      expect(await titles(recent), ['Alpha', 'Gamma', 'Delta']);
      expect(await dao.all(), isEmpty);
    });
  });
}
