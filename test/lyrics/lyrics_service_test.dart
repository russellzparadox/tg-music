import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/lyrics_dao.dart';
import 'package:tg_music/lyrics/lrclib_client.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';

import 'lyrics_fixtures.dart';

const _syncedJson =
    r'{"syncedLyrics":"[00:01.00]hi\n[00:02.00]there","plainLyrics":"hi\nthere",'
    r'"instrumental":false}';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late LyricsDao dao;
  late DateTime now;
  late List<Uri> requests;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = LyricsDao(repo);
    now = DateTime(2026, 6, 1, 12);
    requests = [];
  });

  tearDown(() => repo.close());

  /// LRCLIB stand-in: [answer] gets the request and returns a response.
  LrclibClient remote(Future<LrclibHttpResponse> Function(Uri uri) answer) =>
      LrclibClient(
        retryDelay: Duration.zero,
        fetcher: (uri) {
          requests.add(uri);
          return answer(uri);
        },
      );

  LyricsService service(
    LrclibClient client, {
    String? embedded,
    List<String>? embeddedReads,
  }) =>
      LyricsService(
        dao,
        client: client,
        clock: () => now,
        readEmbedded: (path) async {
          embeddedReads?.add(path);
          return embedded;
        },
      );

  Future<LrclibHttpResponse> synced(Uri _) async =>
      LrclibHttpResponse(200, _syncedJson);
  Future<LrclibHttpResponse> miss(Uri uri) async => uri.path == '/api/get'
      ? LrclibHttpResponse(404, '')
      : LrclibHttpResponse(200, '[]');
  Future<LrclibHttpResponse> offline(Uri _) async =>
      throw const SocketException('offline');

  test('a cached lrclib row is served without any request', () async {
    await dao.put(LyricsRow(
      trackId: '1_2',
      source: 'lrclib',
      syncedLrc: '[00:01.00]cached',
      fetchedAt: now,
    ));
    final lyrics = await service(remote(synced)).lyricsFor(lyricsTrack());

    expect(requests, isEmpty);
    expect(lyrics!.source, 'lrclib');
    expect(lyrics.lines.single.text, 'cached');
  });

  test('LRCLIB synced text arrives under syncedLyrics and is used', () async {
    final lyrics = await service(remote(synced)).lyricsFor(lyricsTrack());

    expect(lyrics!.synced, isTrue);
    expect(lyrics.lines.map((l) => l.text), ['hi', 'there']);
  });

  test('a plain-only row saved before the synced fix is looked up again',
      () async {
    now = DateTime.utc(2026, 10, 16);
    await dao.put(LyricsRow(
      trackId: '1_2',
      source: 'lrclib',
      plain: 'hi there',
      fetchedAt: DateTime.utc(2026, 10, 14),
    ));
    final lyrics = await service(remote(synced)).lyricsFor(lyricsTrack());

    expect(requests, isNotEmpty);
    expect(lyrics!.synced, isTrue);
  });

  test('a recent plain-only row is served without a request', () async {
    now = DateTime.utc(2026, 10, 20);
    await dao.put(LyricsRow(
      trackId: '1_2',
      source: 'lrclib',
      plain: 'hi there',
      fetchedAt: DateTime.utc(2026, 10, 16),
    ));
    final lyrics = await service(remote(synced)).lyricsFor(lyricsTrack());

    expect(requests, isEmpty);
    expect(lyrics!.synced, isFalse);
  });

  test('a fresh negative row is a miss without a request', () async {
    await dao.put(LyricsRow(
      trackId: '1_2',
      source: 'none',
      fetchedAt: now.subtract(const Duration(hours: 12)),
    ));
    final lyrics = await service(remote(synced)).lyricsFor(lyricsTrack());

    expect(lyrics, isNull);
    expect(requests, isEmpty);
  });

  test('a negative row older than a day is asked again', () async {
    await dao.put(LyricsRow(
      trackId: '1_2',
      source: 'none',
      fetchedAt: now.subtract(const Duration(days: 2)),
    ));
    final lyrics = await service(remote(synced)).lyricsFor(lyricsTrack());

    expect(requests, isNotEmpty);
    expect(lyrics!.synced, isTrue);
    expect((await dao.get('1_2'))!.source, 'lrclib');
  });

  test('embedded synced lyrics short-circuit the network', () async {
    final lyrics = await service(
      remote(synced),
      embedded: '[00:01.00]from tags\n[00:02.00]second',
    ).lyricsFor(lyricsTrack(localPath: '/music/song.mp3'));

    expect(requests, isEmpty);
    expect(lyrics!.source, 'embedded');
    expect(lyrics.lines.first.text, 'from tags');
    expect((await dao.get('1_2'))!.source, 'embedded');
  });

  test('plain embedded text is the fallback when LRCLIB has nothing',
      () async {
    final lyrics = await service(remote(miss), embedded: 'words only')
        .lyricsFor(lyricsTrack(localPath: '/music/song.mp3'));

    expect(requests, isNotEmpty);
    expect(lyrics!.source, 'embedded');
    expect(lyrics.synced, isFalse);
    expect(lyrics.plain, 'words only');
    expect((await dao.get('1_2'))!.source, 'embedded');
  });

  test('a network error is not cached as a miss and throws', () async {
    await expectLater(
      service(remote(offline)).lyricsFor(lyricsTrack()),
      throwsA(isA<LyricsUnavailableException>()),
    );
    expect(await dao.get('1_2'), isNull);
  });

  test('a network error still shows plain embedded text', () async {
    final lyrics = await service(remote(offline), embedded: 'tag text')
        .lyricsFor(lyricsTrack(localPath: '/music/song.mp3'));

    expect(lyrics!.plain, 'tag text');
  });

  test('a refresh that cannot reach LRCLIB keeps the cached answer', () async {
    await dao.put(LyricsRow(
      trackId: '1_2',
      source: 'lrclib',
      syncedLrc: '[00:01.00]old',
      fetchedAt: now,
    ));
    final lyrics = await service(remote(offline))
        .lyricsFor(lyricsTrack(), forceRefresh: true);

    expect(lyrics!.lines.single.text, 'old');
    expect(requests, isNotEmpty);
  });

  test('a forced refresh replaces the cached answer', () async {
    await dao.put(LyricsRow(
      trackId: '1_2',
      source: 'lrclib',
      syncedLrc: '[00:01.00]old',
      fetchedAt: now,
    ));
    final lyrics = await service(remote(synced))
        .lyricsFor(lyricsTrack(), forceRefresh: true);

    expect(lyrics!.lines.first.text, 'hi');
    expect(requests, isNotEmpty);
    expect((await dao.get('1_2'))!.syncedLrc, '[00:01.00]hi\n[00:02.00]there');
  });

  test('instrumental is cached and shown as instrumental', () async {
    final client = remote((_) async => LrclibHttpResponse(
          200,
          '{"syncedLyrics":null,"plainLyrics":null,"instrumental":true}',
        ));
    final first = await service(client).lyricsFor(lyricsTrack());
    expect(first!.instrumental, isTrue);

    requests.clear();
    final second = await service(client).lyricsFor(lyricsTrack());
    expect(second!.instrumental, isTrue);
    expect(requests, isEmpty);
  });

  test('a clean miss is remembered as a negative row', () async {
    final lyrics = await service(remote(miss)).lyricsFor(lyricsTrack());

    expect(lyrics, isNull);
    expect((await dao.get('1_2'))!.source, 'none');
  });

  test('a streamed track with no local file never reads tags', () async {
    final reads = <String>[];
    await service(remote(miss), embeddedReads: reads)
        .lyricsFor(lyricsTrack());

    expect(reads, isEmpty);
  });

  test('a downloaded track reads its tags from the local path', () async {
    final reads = <String>[];
    await service(remote(miss), embeddedReads: reads)
        .lyricsFor(lyricsTrack(localPath: '/music/song.mp3'));

    expect(reads, ['/music/song.mp3']);
  });
}
