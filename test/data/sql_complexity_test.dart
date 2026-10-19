import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

/// Regression guard for Android's SQLite. Its parser has a small stack, so
/// deeply nested function calls (such as the REPLACE chain of schema v10 and
/// v11) fail to compile there, while the desktop SQLite used by these tests
/// accepts them. Every statement the repository runs must stay shallow.
const _maxCallDepth = 20;

/// The deepest parenthesis nesting of [sql], outside string literals.
int maxParenDepth(String sql) {
  var depth = 0;
  var max = 0;
  var inString = false;
  for (var i = 0; i < sql.length; i++) {
    final c = sql[i];
    // A doubled quote inside a literal toggles twice, which is right.
    if (c == "'") {
      inString = !inString;
    } else if (!inString && c == '(') {
      depth++;
      if (depth > max) max = depth;
    } else if (!inString && c == ')') {
      depth--;
    }
  }
  return max;
}

/// The problems of one statement, empty when it is fine.
List<String> problemsOf(String sql) {
  final problems = <String>[];
  final depth = maxParenDepth(sql);
  if (depth > _maxCallDepth) {
    problems.add('nests $depth levels deep (limit $_maxCallDepth)');
  }
  if (RegExp(r'^\s*CREATE\s+TRIGGER', caseSensitive: false).hasMatch(sql)) {
    final begin = RegExp(r'\bBEGIN\b', caseSensitive: false).firstMatch(sql);
    final body = begin == null ? sql : sql.substring(begin.end);
    if (body.toUpperCase().contains('REPLACE(')) {
      problems.add('a trigger body calls REPLACE(');
    }
  }
  return problems;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late List<String> logged;
  setUp(() {
    logged = [];
    // The logger is marked experimental; it only wraps this test's database.
    // ignore: experimental_member_use
    databaseFactory = SqfliteDatabaseFactoryLogger(
      databaseFactoryFfi,
      options: SqfliteLoggerOptions(
        log: (event) {
          if (event is SqfliteLoggerSqlEvent) logged.add(event.sql);
          if (event is SqfliteLoggerBatchEvent) {
            logged.addAll([for (final op in event.operations) op.sql]);
          }
        },
      ),
    );
  });
  tearDown(() => databaseFactory = databaseFactoryFfi);

  test('the guard flags deep nesting and REPLACE in a trigger', () {
    expect(maxParenDepth('SELECT ${'LOWER(' * 25}x${')' * 25}'), 25);
    expect(maxParenDepth("SELECT '((((((((' || ')' AS x"), 0);
    expect(problemsOf('SELECT ${'LOWER(' * 25}x${')' * 25}'), isNotEmpty);
    expect(
      problemsOf(
        'CREATE TRIGGER t AFTER INSERT ON tracks BEGIN '
        "UPDATE tracks SET search_key = LOWER(REPLACE(NEW.title, 'a', 'b')) "
        'WHERE id = NEW.id; END',
      ),
      isNotEmpty,
    );
    expect(
      problemsOf(
        'CREATE TRIGGER t AFTER INSERT ON tracks BEGIN '
        "UPDATE tracks SET search_key = '' WHERE id = NEW.id; END",
      ),
      isEmpty,
    );
  });

  test('every statement of create, migrations v4 to v12, search and groups is shallow', () async {
    final dir = Directory.systemTemp.createTempSync('tg_music_sql');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'tg_music.db');
    final checked = <String>[];

    // onCreate: the whole schema, on a logging database.
    logged.clear();
    final created = await openDatabase(inMemoryDatabasePath);
    await LibraryRepository.createSchema(created);
    await created.close();
    checked.addAll(logged);
    expect(
      checked.any((s) => RegExp(r'^\s*CREATE TRIGGER').hasMatch(s)),
      isTrue,
      reason: 'the trigger statements must be captured',
    );

    // Real data on the current schema.
    final fresh = await LibraryRepository.open(path: path);
    await fresh.upsertTracks([
      for (var i = 1; i <= 5; i++)
        Track(
          id: Track.makeId(1, i),
          chatId: 1,
          messageId: i,
          fileId: i,
          remoteUniqueId: 'ru_$i',
          title: 'Song $i',
          artist: i.isEven ? 'علی' : 'Artist',
          album: 'Album ${i % 2}',
          genre: 'Pop',
          duration: const Duration(minutes: 3),
          fileSize: 1000,
          mimeType: 'audio/mpeg',
          fileName: 'Song $i.mp3',
          dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * i),
        ),
    ]);
    await fresh.close();

    // Every upgrade step from v4 to v12, run on the same data.
    for (var version = 4; version <= 11; version++) {
      final db = await openDatabase(path);
      logged.clear();
      await LibraryRepository.upgradeSchema(db, version);
      checked.addAll(logged);
      await db.close();
    }

    // Searches on the current schema.
    final repo = await LibraryRepository.open(path: path);
    addTearDown(() => repo.close());
    logged.clear();
    await repo.search('علی');
    await repo.search('song 3 mp3');
    await repo.groups(GroupField.artist, search: 'علی');
    await repo.groups(GroupField.album, search: 'album');
    await repo.groups(GroupField.genre);
    await repo.tracks(const LibraryQuery(search: 'علی'));
    checked.addAll(logged);

    expect(checked.length, greaterThan(50));
    final problems = <String>[
      for (final sql in checked)
        for (final problem in problemsOf(sql)) '$problem: $sql',
    ];
    expect(problems, isEmpty);
  });
}
