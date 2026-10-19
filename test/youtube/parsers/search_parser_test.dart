import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/innertube/parsers/search_parser.dart';

import '../fixture_loader.dart';

void main() {
  group('parseSearch', () {
    test(
      'full songs shelf: fields, thumbnail, duration, explicit, artists',
      () {
        final result = parseSearch(loadYtFixture('search_songs.json'));

        expect(result.songs, hasLength(3));
        expect(result.albums, isEmpty);
        expect(result.artists, isEmpty);
        expect(result.playlists, isEmpty);

        final first = result.songs[0];
        expect(first.videoId, 'Kx9bT2mQe7A');
        expect(first.title, 'Midnight Drive');
        expect(first.artists.single.name, 'Lena Vale');
        expect(first.artists.single.browseId, 'UCa1bK3oPq9xYt7wLz2NfM0A');
        expect(first.album?.name, 'Night Lines');
        expect(first.album?.browseId, 'MPREb_NlQx7vTa2Rw');
        expect(first.durationMs, 225000);
        expect(first.explicit, isTrue);
        // The largest of the three thumbnails (226 px), not the first.
        expect(
          first.thumbnail,
          'https://lh3.googleusercontent.com/Ab1CdEf=w226-h226-l90-rj',
        );
      },
    );

    test('videoId from playlistItemData and duration from fixed column', () {
      final result = parseSearch(loadYtFixture('search_songs.json'));
      final second = result.songs[1];
      expect(second.videoId, 'p3Lw8QzVn0E');
      expect(second.title, 'Paper Harbor');
      expect(second.durationMs, 242000);
      expect(second.explicit, isFalse);
    });

    test('hour-long durations and artist without album', () {
      final result = parseSearch(loadYtFixture('search_songs.json'));
      final third = result.songs[2];
      expect(third.title, 'Glass Tide (Acoustic)');
      expect(third.durationMs, 4329000);
      expect(third.album, isNull);
      expect(third.artists.single.name, 'Harbor Kids');
    });

    test('degraded shelf: skips unreadable rows, keeps partial songs', () {
      final result = parseSearch(loadYtFixture('search_songs_degraded.json'));

      expect(result.songs.map((s) => s.videoId), [
        'Cc3Oo4Nn5Ll',
        'Dd4Pp5Oo6Mm',
      ]);

      final plain = result.songs[0];
      expect(plain.title, 'Plain Track');
      expect(plain.artists, isEmpty);
      expect(plain.album, isNull);
      expect(plain.durationMs, isNull);
      expect(plain.thumbnail, isNull);
      expect(plain.explicit, isFalse);

      final quiet = result.songs[1];
      expect(quiet.title, 'Quiet Room');
      // Plain-text artist when there is no link; simpleText duration.
      expect(quiet.artists.single.name, 'Unknown artist');
      expect(quiet.artists.single.browseId, isNull);
      expect(quiet.durationMs, 150000);
    });

    test('unfiltered search sorts items by type and drops duplicates', () {
      final result = parseSearch(loadYtFixture('search_all.json'));

      expect(result.songs.map((s) => s.videoId), ['Kx9bT2mQe7A']);

      expect(result.albums, hasLength(1));
      final album = result.albums.single;
      expect(album.browseId, 'MPREb_NlQx7vTa2Rw');
      expect(album.year, '2024');
      expect(album.artists.single.name, 'Lena Vale');

      // Top-result card (Lena Vale) comes first, then the Artists shelf.
      expect(result.artists.map((a) => a.name), ['Lena Vale', 'Harbor Kids']);
      expect(result.artists.first.subtitle, '2.1M subscribers');
      expect(
        result.artists.first.thumbnail,
        'https://lh3.googleusercontent.com/Lena=w544-h544',
      );
      expect(result.artists.last.subtitle, '480K subscribers');

      expect(result.playlists, hasLength(1));
      final playlist = result.playlists.single;
      expect(playlist.playlistId, 'PLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu');
      expect(playlist.browseId, 'VLPLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu');
      expect(playlist.songCount, 48);
      expect(playlist.author, 'Hn Radio');
    });

    test('missing root gives an empty result and never throws', () {
      expect(parseSearch(null).isEmpty, isTrue);
      expect(parseSearch(<String, dynamic>{}).isEmpty, isTrue);
      expect(parseSearch('not json at all').isEmpty, isTrue);
      expect(
        parseSearch({
          'contents': {
            'tabbedSearchResultsRenderer': {'tabs': 'broken'},
          },
        }).isEmpty,
        isTrue,
      );
    });
  });

  group('parseSearchSuggestions', () {
    test('returns suggestions in order, without case-only duplicates', () {
      expect(parseSearchSuggestions(loadYtFixture('search_suggestions.json')), [
        'midnight drive',
        'midnight drive lena vale',
        'midnight rain',
      ]);
    });

    test('degraded input gives an empty list', () {
      expect(
        parseSearchSuggestions(
          loadYtFixture('search_suggestions_degraded.json'),
        ),
        isEmpty,
      );
      expect(parseSearchSuggestions(null), isEmpty);
    });
  });
}
