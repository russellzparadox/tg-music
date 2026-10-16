import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/lyrics/lrclib_client.dart';
import 'package:tg_music/lyrics/lyrics_matching.dart';
import 'package:tg_music/lyrics/lyrics_provider.dart';
import 'package:tg_music/lyrics/providers/lrclib_provider.dart';
import 'package:tg_music/lyrics/providers/netease_provider.dart';
import 'package:tg_music/lyrics/providers/ovh_provider.dart';
import 'package:tg_music/lyrics/providers/qq_provider.dart';

import 'lyrics_fixtures.dart';

// Fixtures follow the documented response shapes of each service. They could
// not be fetched from the build machine (outbound traffic is blocked), so
// they are hand-written to match those shapes, not captured.
const _neteaseSearch = '''
{"result":{"songs":[
 {"id":111,"name":"Yellow (Live)","artists":[{"id":1,"name":"Coldplay"}],
  "album":{"id":9,"name":"Live"},"duration":312000,"status":0},
 {"id":222,"name":"Yellow","artists":[{"id":1,"name":"Coldplay"}],
  "album":{"id":8,"name":"Parachutes"},"duration":269000,"status":0},
 {"id":333,"name":"Yellow","artists":[{"id":2,"name":"Someone Else"}],
  "album":{"id":7,"name":"Cover"},"duration":268000,"status":0}
],"songCount":3},"code":200}''';

const _neteaseLyric = '''
{"sgc":false,"sfy":false,"qfy":false,
 "lrc":{"version":5,"lyric":"[00:00.000] 作词 : Chris Martin\\n[00:12.340]Look at the stars\\n[00:16.500]Look how they shine for you\\n"},
 "klyric":{"version":0,"lyric":""},"tlyric":{"version":0,"lyric":""},"code":200}''';

const _qqSearch = '''
{"code":0,"data":{"keyword":"Coldplay Yellow","song":{"curnum":2,"curpage":1,
 "list":[
  {"songid":1,"songmid":"AAA111","songname":"Yellow (Acoustic)","interval":300,
   "singer":[{"id":5,"mid":"x","name":"Coldplay"}],"albumname":"Single"},
  {"songid":2,"songmid":"003BBB222","songname":"Yellow","interval":269,
   "singer":[{"id":5,"mid":"x","name":"Coldplay"}],"albumname":"Parachutes"}
 ],"totalnum":2}}}''';

const _qqLyric = '{"retcode":0,"code":0,"subcode":0,"lyric":'
    r'"[ti:Yellow]\n[ar:Coldplay]\n[00:00.00]Yellow\n[00:12.34]Look at the stars'
    r'\n[00:16.50]Look how they shine for you","trans":""}';

const _qqLyricEscaped = '{"retcode":0,"code":0,"lyric":'
    r'"[00&#58;12&#46;34]Look at the stars&#10;[00&#58;16&#46;50]It&apos;s yours"}';

void main() {
  final yellow = lyricsTrack(
    title: 'Yellow',
    artist: 'Coldplay',
    duration: const Duration(seconds: 269),
  );

  group('NetEase', () {
    test('picks the song whose title, artist and length match', () {
      expect(NeteaseProvider.pickSong(yellow, _neteaseSearch), 222);
    });

    test('rejects hits that are the wrong length', () {
      final other = lyricsTrack(
        title: 'Yellow',
        artist: 'Coldplay',
        duration: const Duration(seconds: 200),
      );
      expect(NeteaseProvider.pickSong(other, _neteaseSearch), isNull);
    });

    test('an empty result is a miss, not an error', () {
      expect(
        NeteaseProvider.pickSong(yellow, '{"result":{"songCount":0},"code":200}'),
        isNull,
      );
    });

    test('parses synced lyrics from lrc.lyric', () {
      final r = NeteaseProvider.parseLyric(_neteaseLyric)!;
      expect(r.synced, contains('[00:12.340]Look at the stars'));
      expect(r.plain, isNull);
    });

    test('no lyrics and instrumental markers', () {
      expect(NeteaseProvider.parseLyric('{"nolyric":true,"code":200}'), isNull);
      expect(NeteaseProvider.parseLyric('{"lrc":{"lyric":""},"code":200}'),
          isNull);
      final inst = NeteaseProvider.parseLyric(
          '{"lrc":{"lyric":"[00:00.00] 纯音乐，请欣赏"},"code":200}')!;
      expect(inst.instrumental, isTrue);
    });

    test('lyric text without stamps is plain', () {
      final r = NeteaseProvider.parseLyric(
          '{"lrc":{"lyric":"just words\\nmore words"},"code":200}')!;
      expect(r.plain, 'just words\nmore words');
      expect(r.synced, isNull);
    });

    test('an HTML error page is unavailable, not a miss', () {
      expect(() => NeteaseProvider.parseLyric('<html>blocked</html>'),
          throwsA(isA<ProviderUnavailableException>()));
    });

    test('fetch searches then fetches the lyric of the matching id', () async {
      final seen = <Uri>[];
      final p = NeteaseProvider(get: (uri, headers) async {
        seen.add(uri);
        return LrclibHttpResponse(
            200, uri.path == '/api/search/get' ? _neteaseSearch : _neteaseLyric);
      });
      final r = await p.fetch(yellow);
      expect(r!.synced, isNotNull);
      expect(seen.first.queryParameters,
          containsPair('s', 'Coldplay Yellow'));
      expect(seen.first.queryParameters, containsPair('type', '1'));
      expect(seen.last.queryParameters, containsPair('id', '222'));
    });

    test('a blocked host (403) is unavailable', () async {
      final p = NeteaseProvider(
          get: (uri, headers) async => LrclibHttpResponse(403, ''));
      await expectLater(
          p.fetch(yellow), throwsA(isA<ProviderUnavailableException>()));
    });
  });

  group('QQ Music', () {
    test('picks the songmid that matches', () {
      expect(QqMusicProvider.pickSong(yellow, _qqSearch), '003BBB222');
    });

    test('reads the new_json field names too', () {
      const body = '{"code":0,"data":{"song":{"list":['
          '{"mid":"M1","name":"Yellow","interval":270,'
          '"singer":[{"name":"Coldplay"}]}]}}}';
      expect(QqMusicProvider.pickSong(yellow, body), 'M1');
    });

    test('parses plain JSON lyric and drops header tags', () {
      final r = QqMusicProvider.parseLyric(_qqLyric)!;
      expect(r.synced, startsWith('[00:00.00]Yellow'));
      expect(r.synced, isNot(contains('[ti:')));
    });

    test('decodes HTML entities', () {
      final r = QqMusicProvider.parseLyric(_qqLyricEscaped)!;
      expect(r.synced, "[00:12.34]Look at the stars\n[00:16.50]It's yours");
    });

    test('unwraps a JSONP callback and non-zero codes are misses', () {
      expect(QqMusicProvider.parseLyric('MusicJsonCallback($_qqLyric)'),
          isNotNull);
      expect(QqMusicProvider.parseLyric('{"retcode":-1901,"code":-1901}'),
          isNull);
    });

    test('fetch sends the Referer header and the songmid', () async {
      final calls = <(Uri, Map<String, String>)>[];
      final p = QqMusicProvider(get: (uri, headers) async {
        calls.add((uri, headers));
        return LrclibHttpResponse(
            200, uri.path.contains('client_search') ? _qqSearch : _qqLyric);
      });
      final r = await p.fetch(yellow);
      expect(r!.synced, isNotNull);
      expect(calls.every((c) => c.$2['Referer'] == 'https://y.qq.com/'), isTrue);
      expect(calls.last.$1.queryParameters, containsPair('songmid', '003BBB222'));
      expect(calls.last.$1.queryParameters, containsPair('nobase64', '1'));
    });
  });

  group('lyrics.ovh', () {
    test('parses plain lyrics and drops the French header line', () {
      final r = OvhProvider.parse(
          r'{"lyrics":"Paroles de la chanson Yellow par Coldplay\r\nLook at the stars\r\nLook how they shine"}')!;
      expect(r.plain, 'Look at the stars\nLook how they shine');
      expect(r.synced, isNull);
    });

    test('empty lyrics are a miss', () {
      expect(OvhProvider.parse('{"lyrics":"  "}'), isNull);
      expect(OvhProvider.parse('{"error":"No lyrics found"}'), isNull);
    });

    test('fetch asks /v1/<artist>/<title>; 404 is a miss', () async {
      final seen = <Uri>[];
      final p = OvhProvider(get: (uri, headers) async {
        seen.add(uri);
        return LrclibHttpResponse(404, '{"error":"No lyrics found"}');
      });
      expect(await p.fetch(yellow), isNull);
      expect(seen.first.host, 'api.lyrics.ovh');
      expect(seen.first.pathSegments, ['v1', 'Coldplay', 'Yellow']);
    });

    test('a track with no artist is not guessed at', () async {
      var asked = false;
      final p = OvhProvider(get: (uri, headers) async {
        asked = true;
        return LrclibHttpResponse(404, '');
      });
      final t = lyricsTrack(title: 'Yellow', artist: 'Unknown artist');
      expect(await p.fetch(t), isNull);
      expect(asked, isFalse);
    });
  });

  group('LRCLIB provider', () {
    test('maps a client answer and an outage', () async {
      final ok = LrclibProvider(LrclibClient(
        fetcher: (_) async => LrclibHttpResponse(200,
            '{"syncedLyrics":"[00:01.00]hi","plainLyrics":"hi","instrumental":false}'),
      ));
      expect((await ok.fetch(yellow))!.synced, '[00:01.00]hi');

      final down = LrclibProvider(LrclibClient(
        retryDelay: Duration.zero,
        fetcher: (_) async => throw Exception('tls'),
      ));
      await expectLater(
          down.fetch(yellow), throwsA(isA<ProviderUnavailableException>()));
    });
  });

  group('matching', () {
    LyricsCandidate c(String t, List<String> a, double? d) =>
        LyricsCandidate(title: t, artists: a, durationSeconds: d);

    test('accepts the same song with feat. and bracket noise', () {
      final t = lyricsTrack(
          title: 'Song (feat. Guest)',
          artist: 'Artist',
          duration: const Duration(seconds: 200));
      expect(LyricsMatcher.score(t, c('Song', ['Artist'], 201)), isNotNull);
    });

    test('rejects a different song, a far length and a different artist', () {
      final t = lyricsTrack(
          title: 'Song', artist: 'Artist', duration: const Duration(seconds: 200));
      expect(LyricsMatcher.score(t, c('Another', ['Artist'], 200)), isNull);
      expect(LyricsMatcher.score(t, c('Song', ['Artist'], 210)), isNull);
      expect(LyricsMatcher.score(t, c('Song', ['Nobody'], 203)), isNull);
    });

    test('accepts a transliterated artist only on an identical title and length',
        () {
      final t = lyricsTrack(
          title: 'Song', artist: 'Artist', duration: const Duration(seconds: 200));
      expect(LyricsMatcher.score(t, c('Song', ['艺术家'], 200.5)), isNotNull);
      expect(LyricsMatcher.score(t, c('Song', ['艺术家'], 202.9)), isNull);
    });

    test('Persian letter variants fold together', () {
      expect(LyricsMatcher.fold('كيان'), LyricsMatcher.fold('کیان'));
      final t = lyricsTrack(
          title: 'دلتنگی', artist: 'محسن', duration: const Duration(seconds: 180));
      expect(LyricsMatcher.score(t, c('دلتنگي', ['محسن'], 181)), isNotNull);
    });

    test('with no length on either side a title alone is not enough', () {
      final t = lyricsTrack(title: 'Song', artist: 'Unknown artist', duration: Duration.zero);
      expect(LyricsMatcher.score(t, c('Song', ['Artist'], null)), isNull);
    });

    test('prefers the closer length among several matches', () {
      final t = lyricsTrack(
          title: 'Song', artist: 'Artist', duration: const Duration(seconds: 200));
      final best = LyricsMatcher.pick(
        t,
        [c('Song', ['Artist'], 202), c('Song', ['Artist'], 200.2)],
        (x) => x,
      );
      expect(best!.durationSeconds, 200.2);
    });
  });
}
