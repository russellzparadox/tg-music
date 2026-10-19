import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/metadata/meta_service.dart';
import 'package:tg_music/metadata/meta_sources.dart';

import 'meta_fixtures.dart';

final _jpeg = <int>[0xFF, 0xD8, ...List.filled(200, 7)];

Track _track(int n, {String title = 'Yellow', String artist = 'Coldplay'}) =>
    Track(
      id: Track.makeId(1, n),
      chatId: 1,
      messageId: n,
      fileId: n,
      remoteUniqueId: 'ru_$n',
      title: title,
      artist: artist,
      duration: const Duration(seconds: 267),
      fileSize: 1000,
      mimeType: 'audio/mpeg',
      fileName: 'a.mp3',
      dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  late LibraryRepository repo;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('tg_meta_changed');
    repo = await LibraryRepository.open(path: p.join(dir.path, 'a.db'));
  });

  tearDown(() async {
    await repo.close();
    dir.deleteSync(recursive: true);
  });

  test('saveEdit reports the old track and the fresh row, once', () async {
    await repo.upsertTracks([_track(1, title: 'Old', artist: 'Old Artist')]);
    final seen = <(Track, Track)>[];
    final svc = MetaService(
      repo: repo,
      client: MetadataClient(),
      coversDir: () async => Directory(p.join(dir.path, 'covers')),
      imageFetcher: (_) async => _jpeg,
      pause: Duration.zero,
      onChanged: (before, after) async {
        seen.add((before, after));
      },
    );
    final t = (await repo.trackById(Track.makeId(1, 1)))!;

    final saved = await svc.saveEdit(
      t,
      MetaEdit(
        title: 'New',
        artist: 'New Artist',
        album: 'Alb',
        genre: 'Pop',
        coverBytes: _jpeg,
      ),
    );

    expect(seen, hasLength(1));
    final (before, after) = seen.single;
    expect(before.title, 'Old');
    expect(after.title, 'New');
    expect(after.artist, 'New Artist');
    expect(after.coverPath, saved!.coverPath);
    expect(after.coverPath, isNot(t.coverPath), reason: 'a new cover file');
  });

  test('a manual edit without a cover keeps the cover path', () async {
    await repo.upsertTracks([_track(1)]);
    final seen = <(Track, Track)>[];
    final svc = MetaService(
      repo: repo,
      client: MetadataClient(),
      coversDir: () async => Directory(p.join(dir.path, 'covers')),
      imageFetcher: (_) async => _jpeg,
      pause: Duration.zero,
      onChanged: (before, after) async {
        seen.add((before, after));
      },
    );
    final t = (await repo.trackById(Track.makeId(1, 1)))!;

    await svc.saveEdit(t, const MetaEdit(title: 'Renamed', artist: '', album: '', genre: ''));

    expect(seen.single.$2.title, 'Renamed');
    expect(seen.single.$2.artist, Track.unknownArtist);
    expect(seen.single.$2.coverPath, t.coverPath);
  });

  test('auto fix reports each updated song, not the unchanged ones', () async {
    await repo.upsertTracks([
      _track(1, title: 'yellow', artist: 'coldplay'),
      _track(2, title: 'Other', artist: 'Nobody'),
    ]);
    final client = MetadataClient(fetcher: (uri) async {
      if (uri.host == 'itunes.apple.com') {
        return const MetaHttpResponse(200, itunesBody);
      }
      return const MetaHttpResponse(200, '{"data":[],"recordings":[]}');
    }, delay: (_) async {});
    final seen = <String>[];
    final svc = MetaService(
      repo: repo,
      client: client,
      coversDir: () async => Directory(p.join(dir.path, 'covers')),
      imageFetcher: (_) async => _jpeg,
      pause: Duration.zero,
      onChanged: (before, after) async {
        seen.add(after.id);
      },
    );
    final all = await repo.tracksByIds([Track.makeId(1, 1), Track.makeId(1, 2)]);

    final s = await svc.autoFix(all);

    expect(s.updated, 1);
    expect(seen, [Track.makeId(1, 1)]);
  });
}
