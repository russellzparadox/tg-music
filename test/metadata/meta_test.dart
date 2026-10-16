import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/metadata/meta_candidate.dart';
import 'package:tg_music/metadata/meta_service.dart';
import 'package:tg_music/metadata/meta_sources.dart';

import 'meta_fixtures.dart';

final _jpeg = <int>[0xFF, 0xD8, ...List.filled(200, 7)];

Track _track(int n,
        {String title = 'Yellow',
        String artist = 'Coldplay',
        int seconds = 267,
        String? coverPath}) =>
    Track(
      id: Track.makeId(1, n),
      chatId: 1,
      messageId: n,
      fileId: n,
      remoteUniqueId: 'ru_$n',
      title: title,
      artist: artist,
      duration: Duration(seconds: seconds),
      fileSize: 1000,
      mimeType: 'audio/mpeg',
      fileName: 'a.mp3',
      dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
      coverPath: coverPath,
    );

MetaCandidate _c(String title, String artist, {int? sec, Set<MetaSource>? s}) =>
    MetaCandidate(
      title: title,
      artist: artist,
      sources: s ?? {MetaSource.itunes},
      duration: sec == null ? null : Duration(seconds: sec),
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('parsers', () {
    test('iTunes', () {
      final r = parseItunes(itunesBody);
      expect(r, hasLength(2));
      expect(r[0].title, 'Yellow');
      expect(r[0].artist, 'Coldplay');
      expect(r[0].album, 'Parachutes');
      expect(r[0].genre, 'Alternative');
      expect(r[0].year, 2000);
      expect(r[0].trackNumber, 5);
      expect(r[0].duration, const Duration(milliseconds: 269000));
      expect(r[0].artworkUrl, endsWith('/600x600bb.jpg'));
      expect(r[1].album, isNull);
      expect(r[1].duration, isNull);
    });

    test('Deezer', () {
      final r = parseDeezer(deezerBody);
      expect(r.single.title, 'Yellow');
      expect(r.single.artist, 'Coldplay');
      expect(r.single.album, 'Parachutes');
      expect(r.single.duration, const Duration(seconds: 267));
      expect(r.single.artworkUrl, contains('500x500'));
      expect(() => parseDeezer(deezerErrorBody), throwsFormatException);
    });

    test('MusicBrainz picks the earliest release', () {
      final r = parseMusicBrainz(musicBrainzBody);
      expect(r.single.title, 'Yellow');
      expect(r.single.artist, 'Coldplay');
      expect(r.single.album, 'Parachutes');
      expect(r.single.year, 2000);
      expect(r.single.trackNumber, 5);
      expect(r.single.duration, const Duration(milliseconds: 266000));
      expect(r.single.artworkUrl, contains('rel-early'));
    });

    test('garbage throws FormatException', () {
      expect(() => parseItunes('<html>'), throwsFormatException);
      expect(parseItunes('{"results":[]}'), isEmpty);
    });
  });

  group('normalisation and ranking', () {
    test('Persian and Arabic variants fold together', () {
      expect(normalizeMeta('علي كريمي'), normalizeMeta('علی کریمی'));
      expect(normalizeMeta('آهنگ ۱۲۳'), 'اهنگ 123');
      expect(normalizeMeta('می‌خوام'), 'می خوام');
      expect(normalizeMeta('Yellow (Remastered 2011) [feat. X]'), 'yellow');
      expect(normalizeMeta('Song feat. Other'), 'song');
      expect(normalizeMeta('Song - 2011 Remaster'), 'song');
    });

    test('artists match as sets', () {
      expect(artistsMatch('Coldplay', 'coldplay'), isTrue);
      expect(artistsMatch('Ed Sheeran', 'Ed Sheeran & Justin Bieber'), isTrue);
      expect(artistsMatch('Coldplay', 'Muse'), isFalse);
    });

    test('rank prefers matching text and length', () {
      final q = MetaQuery(
          title: 'Yellow', artist: 'Coldplay', duration: const Duration(seconds: 267));
      final ranked = MetaRanker.rank(q, [
        _c('Yellow Submarine', 'The Beatles', sec: 158),
        _c('Yellow', 'Coldplay', sec: 300),
        _c('Yellow', 'Coldplay', sec: 268),
      ]);
      expect(ranked[0].duration, const Duration(seconds: 268));
      expect(ranked[1].duration, const Duration(seconds: 300));
      expect(ranked[2].artist, 'The Beatles');
    });

    test('merge joins sources and fills gaps', () {
      final merged = MetaRanker.merge([
        parseItunes(itunesBody).first,
        parseDeezer(deezerBody).first,
      ]);
      expect(merged, hasLength(1));
      expect(merged.single.sources, {MetaSource.itunes, MetaSource.deezer});
      expect(merged.single.genre, 'Alternative');
    });
  });

  group('confidence rule', () {
    final q = MetaQuery(
        title: 'Yellow', artist: 'Coldplay', duration: const Duration(seconds: 267));
    test('accepts title+artist+duration within 3 s', () {
      expect(MetaRanker.isConfident(q, _c('Yellow (Remastered)', 'COLDPLAY', sec: 270)), isTrue);
    });
    test('rejects a different length, title, artist or no length', () {
      expect(MetaRanker.isConfident(q, _c('Yellow', 'Coldplay', sec: 271)), isFalse);
      expect(MetaRanker.isConfident(q, _c('Yellow Two', 'Coldplay', sec: 267)), isFalse);
      expect(MetaRanker.isConfident(q, _c('Yellow', 'Muse', sec: 267)), isFalse);
      expect(MetaRanker.isConfident(q, _c('Yellow', 'Coldplay')), isFalse);
    });
    test('unknown artist is never confident', () {
      final u = MetaQuery.fromTrack(_track(1, artist: Track.unknownArtist));
      expect(u.artist, isNull);
      expect(MetaRanker.isConfident(u, _c('Yellow', 'Coldplay', sec: 267)), isFalse);
    });
  });

  group('client', () {
    test('merges sources, survives one failing source', () async {
      final client = MetadataClient(fetcher: (uri) async {
        if (uri.host == 'itunes.apple.com') return const MetaHttpResponse(200, itunesBody);
        if (uri.host == 'api.deezer.com') return const MetaHttpResponse(503, '');
        return const MetaHttpResponse(200, musicBrainzBody);
      }, delay: (_) async {});
      final r = await client.search(MetaQuery(
          title: 'Yellow', artist: 'Coldplay', duration: const Duration(seconds: 268)));
      expect(r.first.title, 'Yellow');
      expect(r.first.sources, containsAll([MetaSource.itunes, MetaSource.musicbrainz]));
    });

    test('throws when every source fails', () async {
      final client = MetadataClient(
          fetcher: (_) async => throw const SocketException('offline'));
      expect(
          () => client.search(const MetaQuery(title: 'x', artist: 'y')),
          throwsA(isA<MetaUnavailableException>()));
    });

    test('MusicBrainz requests are spaced by the interval', () async {
      var clock = DateTime(2026);
      final waits = <Duration>[];
      final client = MetadataClient(
        fetcher: (_) async => const MetaHttpResponse(200, musicBrainzBody),
        now: () => clock,
        delay: (d) async {
          waits.add(d);
          clock = clock.add(d);
        },
      );
      const q = MetaQuery(title: 'Yellow', artist: 'Coldplay');
      await client.search(q, sources: {MetaSource.musicbrainz});
      await client.search(q, sources: {MetaSource.musicbrainz});
      expect(waits, [const Duration(milliseconds: 1100)]);
    });
  });

  group('database', () {
    late Directory dir;
    late LibraryRepository repo;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('tg_meta');
      repo = await LibraryRepository.open(path: p.join(dir.path, 'a.db'));
    });
    tearDown(() async {
      await repo.close();
      dir.deleteSync(recursive: true);
    });

    test('migration from v5 adds meta_edited idempotently', () async {
      final path = p.join(dir.path, 'm.db');
      final fresh = await LibraryRepository.open(path: path);
      await fresh.upsertTracks([_track(1)]);
      await fresh.database.execute('ALTER TABLE tracks DROP COLUMN meta_edited');
      await fresh.database.execute('PRAGMA user_version = 5');
      await fresh.close();
      final up = await LibraryRepository.open(path: path);
      final cols = await up.database.rawQuery('PRAGMA table_info(tracks)');
      expect(cols.where((c) => c['name'] == 'meta_edited'), hasLength(1));
      expect((await up.trackById(Track.makeId(1, 1)))!.metaEdited, 0);
      await up.close();
    });

    test('edit survives re-sync and tag reading; groups follow', () async {
      await repo.upsertTracks([_track(1, title: 'Old', artist: 'Old Artist')]);
      final svc = MetaService(
        repo: repo,
        client: MetadataClient(),
        coversDir: () async => Directory(p.join(dir.path, 'covers')),
        imageFetcher: (_) async => _jpeg,
        pause: Duration.zero,
      );
      final t = (await repo.trackById(Track.makeId(1, 1)))!;
      final saved = await svc.saveEdit(
        t,
        const MetaEdit(
            title: 'New', artist: 'New Artist', album: 'Alb', genre: 'Pop',
            year: 2001, trackNumber: 3, coverUrl: 'https://x/y.jpg'),
      );
      expect(saved!.metaEdited, 1);
      expect(LibraryRepository.isCustomCoverPath(saved.coverPath), isTrue);
      expect(File(saved.coverPath!).existsSync(), isTrue);

      // Re-sync with Telegram's original values.
      await repo.upsertTracks([_track(1, title: 'Old', artist: 'Old Artist')]);
      // Tag reader result.
      await repo.saveDownloadResult(t.id,
          fileId: 1, localPath: '/x/a.mp3', coverPath: '/covers/tag.jpg',
          tagsRead: true, title: 'Tag', artist: 'Tag Artist', album: 'Tag Album',
          genre: 'Rock', year: 1999, trackNumber: 9);
      final after = (await repo.trackById(t.id))!;
      expect(after.title, 'New');
      expect(after.artist, 'New Artist');
      expect(after.album, 'Alb');
      expect(after.year, 2001);
      expect(after.trackNumber, 3);
      expect(after.coverPath, saved.coverPath);
      expect(after.localPath, '/x/a.mp3');
      expect(after.metaEdited, 1);

      final groups = await repo.groups(GroupField.artist);
      expect(groups.map((g) => g.label), ['New Artist']);
    });

    test('tags still apply to untouched songs', () async {
      await repo.upsertTracks([_track(2)]);
      await repo.saveDownloadResult(Track.makeId(1, 2),
          fileId: 2, localPath: '/x/b.mp3', tagsRead: true, title: 'Tag');
      expect((await repo.trackById(Track.makeId(1, 2)))!.title, 'Tag');
    });

    test('auto fix updates a sure match, skips edited and unsure', () async {
      await repo.upsertTracks([
        _track(1, title: 'yellow', artist: 'coldplay'),
        _track(2, title: 'Yellow', artist: 'Coldplay'),
        _track(3, title: 'Other', artist: 'Nobody'),
      ]);
      await repo.saveMetaEdit(Track.makeId(1, 2),
          title: 'Mine', artist: 'Coldplay', album: 'A', genre: 'G');
      final client = MetadataClient(fetcher: (uri) async {
        if (uri.host == 'itunes.apple.com') {
          return const MetaHttpResponse(200, itunesBody);
        }
        return const MetaHttpResponse(200, '{"data":[],"recordings":[]}');
      }, delay: (_) async {});
      final svc = MetaService(
        repo: repo,
        client: client,
        coversDir: () async => Directory(p.join(dir.path, 'covers')),
        imageFetcher: (_) async => _jpeg,
        pause: Duration.zero,
      );
      final all = await repo.tracksByIds([for (var i = 1; i <= 3; i++) Track.makeId(1, i)]);
      final s = await svc.autoFix(all);
      expect(s.updated, 1);
      expect(s.skippedEdited, 1);
      expect(s.noMatch, 1);
      expect(s.skipped, 2);
      final fixed = (await repo.trackById(Track.makeId(1, 1)))!;
      expect(fixed.title, 'Yellow');
      expect(fixed.album, 'Parachutes');
      expect(fixed.genre, 'Alternative');
      expect(fixed.metaEdited, 2);
      expect(fixed.coverPath, isNotNull);
      expect((await repo.trackById(Track.makeId(1, 2)))!.title, 'Mine');
    });
  });
}
