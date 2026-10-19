import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/cache/yt_cached_fetch.dart';
import 'package:tg_music/youtube/cache/yt_codec.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/models.dart';

import '../../support/yt_fakes.dart';

const _feed = YtHomeFeed(
  shelves: [
    YtShelf(
      title: 'Quick picks',
      items: [
        YtSong(
          videoId: 'Kx9bT2mQe7A',
          title: 'Midnight Drive',
          artists: [YtRef(name: 'Nova', browseId: 'UC1')],
          album: YtRef(name: 'Night Lines', browseId: 'MPREb_1'),
          durationMs: 215000,
          thumbnail: 'https://x/t.jpg',
          explicit: true,
        ),
      ],
    ),
    YtShelf(
      title: 'Albums',
      items: [
        YtAlbum(browseId: 'MPREb_1', title: 'Night Lines', year: '2025'),
        YtArtist(browseId: 'UC1', name: 'Nova', subtitle: '1M'),
        YtPlaylist(
          playlistId: 'PL1',
          title: 'Mix',
          author: 'Me',
          songCount: 3,
        ),
      ],
    ),
  ],
);

void main() {
  group('codec', () {
    test('a home feed survives a round trip, every item kind included', () {
      final back = decodeHomeFeed(encodeHomeFeed(_feed));
      expect(back, isNotNull);
      expect(back!.shelves.map((s) => s.title), ['Quick picks', 'Albums']);
      final song = back.shelves.first.items.single as YtSong;
      expect(song.videoId, 'Kx9bT2mQe7A');
      expect(song.artists.single, const YtRef(name: 'Nova', browseId: 'UC1'));
      expect(song.album?.browseId, 'MPREb_1');
      expect(song.durationMs, 215000);
      expect(song.explicit, isTrue);
      final items = back.shelves.last.items;
      expect((items[0] as YtAlbum).year, '2025');
      expect((items[1] as YtArtist).subtitle, '1M');
      expect((items[2] as YtPlaylist).songCount, 3);
    });

    test('damaged or foreign JSON decodes to null, never throws', () {
      expect(decodeHomeFeed('not json'), isNull);
      expect(decodeHomeFeed('{"songs": []}'), isNull);
      expect(decodeSongs('[1,2'), isNull);
      expect(decodePlaylists('{}'), isNull);
      expect(decodeAccount('[]'), isNull);
    });

    test('an item with an unknown kind or no title is skipped', () {
      final back = decodeHomeFeed(
        '{"shelves":[{"t":"S","items":[{"k":"?","id":"a","t":"x"},'
        '{"k":"s","id":"b"},{"k":"s","id":"c","t":"Good"}]}]}',
      );
      expect(back!.shelves.single.items.single, isA<YtSong>());
      expect((back.shelves.single.items.single as YtSong).title, 'Good');
    });

    test('song and playlist lists round trip', () {
      const songs = [YtSong(videoId: 'Kx9bT2mQe7A', title: 'A')];
      expect(decodeSongs(encodeSongs(songs))!.single.videoId, 'Kx9bT2mQe7A');
      const lists = [YtPlaylist(playlistId: 'LM', title: 'Liked')];
      expect(decodePlaylists(encodePlaylists(lists))!.single.title, 'Liked');
    });
  });

  group('ytCachedPage', () {
    late MemoryYtCache cache;

    setUp(() => cache = MemoryYtCache());

    Future<YtHomeFeed> fresh() async => _feed;

    test('with no cache: one view with the fresh answer', () async {
      final views = await ytCachedPage<YtHomeFeed>(
        cache: cache,
        key: 'home:anon',
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        fetch: fresh,
      ).toList();
      expect(views.map((v) => v.fresh), [true]);
      expect(views.last.data?.shelves.length, 2);
      expect(cache.rows.containsKey('home:anon'), isTrue, reason: 'saved');
    });

    test('with a cache: the saved page first, then the fresh one', () async {
      await cache.write('home:anon', encodeHomeFeed(const YtHomeFeed()));
      final views = await ytCachedPage<YtHomeFeed>(
        cache: cache,
        key: 'home:anon',
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        isEmpty: (f) => f.shelves.isEmpty,
        fetch: fresh,
      ).toList();
      expect(views.length, 2);
      expect(views.first.fresh, isFalse);
      expect(views.last.fresh, isTrue);
      expect(views.last.data!.shelves.length, 2);
    });

    test('a network failure keeps the saved page and says it is offline',
        () async {
      await cache.write('home:anon', encodeHomeFeed(_feed));
      final views = await ytCachedPage<YtHomeFeed>(
        cache: cache,
        key: 'home:anon',
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        fetch: () async => throw const YtException(
          YtMessages.offline,
          network: true,
          retryable: true,
        ),
      ).toList();
      expect(views.last.data?.shelves.length, 2);
      expect(views.last.offline, isTrue);
      expect(views.last.error, isA<YtException>());
    });

    test('a failure with nothing saved gives an error and no data', () async {
      final views = await ytCachedPage<YtHomeFeed>(
        cache: cache,
        key: 'home:anon',
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        fetch: () async => throw const YtException(YtMessages.offline),
      ).toList();
      expect(views.single.data, isNull);
      expect(views.single.error, isNotNull);
      expect(views.single.offline, isFalse);
    });

    test('an empty answer never replaces a saved page', () async {
      await cache.write('home:anon', encodeHomeFeed(_feed));
      final views = await ytCachedPage<YtHomeFeed>(
        cache: cache,
        key: 'home:anon',
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        isEmpty: (f) => f.shelves.isEmpty,
        fetch: () async => YtHomeFeed.empty,
      ).toList();
      expect(views.last.data?.shelves.length, 2);
      expect(decodeHomeFeed((await cache.read('home:anon'))!.json)!.shelves.length, 2);
    });

    test('without a cache store it still fetches', () async {
      final views = await ytCachedPage<YtHomeFeed>(
        cache: null,
        key: 'home:anon',
        decode: decodeHomeFeed,
        encode: encodeHomeFeed,
        fetch: fresh,
      ).toList();
      expect(views.single.data, isNotNull);
    });
  });
}
