import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/innertube/parsers/browse_parser.dart';
import 'package:tg_music/youtube/models.dart';

import '../fixture_loader.dart';

void main() {
  group('parseHome', () {
    test('carousels become shelves; empty shelves are dropped', () {
      final feed = parseHome(loadYtFixture('browse_home.json'));

      expect(feed.shelves.map((s) => s.title), ['Quick picks', 'Listen again']);
      final quick = feed.shelves.first.items;
      expect(quick, hasLength(3));

      final song = quick[0] as YtSong;
      expect(song.videoId, 'Kx9bT2mQe7A');
      expect(song.artists.single.name, 'Lena Vale');
      expect(song.album?.name, 'Night Lines');
      expect(song.thumbnail, 'https://lh3.googleusercontent.com/Mq1=w226-h226');

      final album = quick[1] as YtAlbum;
      expect(album.browseId, 'MPREb_NlQx7vTa2Rw');
      expect(album.title, 'Night Lines');
      expect(album.year, '2024');
      expect(album.artists.single.name, 'Lena Vale');

      final playlist = quick[2] as YtPlaylist;
      expect(playlist.playlistId, 'PLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu');
      expect(playlist.author, 'YouTube Music');

      final listen = feed.shelves.last.items.single as YtSong;
      expect(listen.title, 'Paper Harbor');
      expect(listen.durationMs, 242000);
    });

    test('degraded home: partial items and unknown renderers are skipped', () {
      final feed = parseHome(loadYtFixture('browse_home_degraded.json'));

      expect(feed.shelves, hasLength(1));
      expect(feed.shelves.single.title, '');
      final item = feed.shelves.single.items.single as YtAlbum;
      expect(item.title, 'Bare Album');
      expect(item.browseId, 'MPREb_Bare0001');
      expect(item.artists, isEmpty);
      expect(item.year, isNull);
    });

    test('no sections gives an empty feed', () {
      expect(parseHome(null).shelves, isEmpty);
      expect(parseHome(<String, dynamic>{'contents': {}}).shelves, isEmpty);
    });
  });

  group('parseAlbumPage', () {
    test('header and songs, with the album filled in on each song', () {
      final page = parseAlbumPage(
        loadYtFixture('browse_album.json'),
        browseId: 'MPREb_NlQx7vTa2Rw',
      );

      expect(page.album.title, 'Night Lines');
      expect(page.album.browseId, 'MPREb_NlQx7vTa2Rw');
      expect(page.album.artists.single.name, 'Lena Vale');
      expect(page.album.year, '2024');
      expect(
        page.album.thumbnail,
        'https://lh3.googleusercontent.com/Alb9=w544-h544',
      );

      expect(page.songs.map((s) => s.title), [
        'Midnight Drive',
        'Paper Harbor',
        'Night Lines (Reprise)',
      ]);
      for (final song in page.songs) {
        expect(song.album?.name, 'Night Lines');
        expect(song.album?.browseId, 'MPREb_NlQx7vTa2Rw');
      }

      expect(page.songs[0].artists.single.name, 'Lena Vale');
      expect(page.songs[0].durationMs, 225000);
      expect(page.songs[1].explicit, isTrue);
      expect(page.songs[1].durationMs, 242000);
      // No artist link and no subtitle on this row.
      expect(page.songs[2].artists, isEmpty);
      expect(page.songs[2].durationMs, 110000);
    });

    test('degraded album: no header, rows without ids are skipped', () {
      final page = parseAlbumPage(
        loadYtFixture('browse_album_degraded.json'),
        browseId: 'MPREb_Degraded',
      );

      expect(page.album.browseId, 'MPREb_Degraded');
      expect(page.album.title, '');
      expect(page.album.artists, isEmpty);
      expect(page.album.thumbnail, isNull);
      // The playlist card in the shelf is not a song, so it is skipped too.
      expect(page.songs, isEmpty);
    });
  });

  group('parseArtistPage', () {
    test('header, then shelves in page order', () {
      final page = parseArtistPage(
        loadYtFixture('browse_artist.json'),
        browseId: 'UCa1bK3oPq9xYt7wLz2NfM0A',
      );

      expect(page.artist.name, 'Lena Vale');
      expect(page.artist.browseId, 'UCa1bK3oPq9xYt7wLz2NfM0A');
      expect(
        page.artist.thumbnail,
        'https://lh3.googleusercontent.com/Lv1=w1080-h1080',
      );

      expect(page.shelves.map((s) => s.title), [
        'Songs',
        'Albums',
        'Fans might also like',
      ]);

      final topSongs = page.shelves[0].items.cast<YtSong>();
      expect(topSongs.map((s) => s.title), ['Midnight Drive', 'Paper Harbor']);
      expect(topSongs[0].explicit, isTrue);
      expect(topSongs[0].album?.name, 'Night Lines');

      final albums = page.shelves[1].items.cast<YtAlbum>();
      expect(albums.map((a) => a.year), ['2024', '2021']);

      final similar = page.shelves[2].items.single as YtArtist;
      expect(similar.name, 'Harbor Kids');
      expect(similar.subtitle, '480K subscribers');
    });

    test('degraded artist: no header still yields the albums', () {
      final page = parseArtistPage(
        loadYtFixture('browse_artist_degraded.json'),
        browseId: 'UCx',
      );
      expect(page.artist.name, '');
      expect(page.shelves.single.title, 'Albums');
      expect(
        (page.shelves.single.items.single as YtAlbum).title,
        'Orphan album',
      );
    });
  });

  group('parsePlaylistPage', () {
    test('header, songs and continuation token', () {
      final page = parsePlaylistPage(
        loadYtFixture('browse_playlist.json'),
        playlistId: 'PLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu',
      );

      expect(page.playlist.playlistId, 'PLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu');
      expect(page.playlist.browseId, 'VLPLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu');
      expect(page.playlist.title, 'Late Night Drive Mix');
      expect(page.playlist.author, 'Hn Radio');
      expect(page.playlist.songCount, 48);
      expect(
        page.playlist.thumbnail,
        'https://lh3.googleusercontent.com/Pl9=w544-h544',
      );

      expect(page.songs.map((s) => s.videoId), [
        'Kx9bT2mQe7A',
        'p3Lw8QzVn0E',
        'Zq1rH6vNs2M',
      ]);
      expect(page.songs[0].artists.single.name, 'Lena Vale');
      expect(page.songs[2].durationMs, 4329000);
      expect(page.songs[2].artists.single.name, 'Harbor Kids');

      expect(page.continuation, startsWith('4qmFsgI8EhZWTFBMeDhWcTJX'));
    });

    test('degraded playlist: editable header, rows without data', () {
      final page = parsePlaylistPage(
        loadYtFixture('browse_playlist_degraded.json'),
        playlistId: 'PLdeg',
      );
      expect(page.playlist.title, 'My Mix');
      expect(page.songs, isEmpty);
      expect(page.continuation, 'TOKEN_DEG_1');
    });
  });

  group('parsePlaylistContinuation', () {
    test('appended rows and next token', () {
      final page = parsePlaylistContinuation(
        loadYtFixture('browse_playlist_continuation.json'),
      );
      expect(page.songs.map((s) => s.title), ['Harbor Lights', 'Low Tide']);
      expect(page.songs[0].album?.name, 'Harbor Lights EP');
      expect(page.songs[0].artists.single.name, 'Harbor Kids');
      expect(page.continuation, endsWith('%3D2'));
    });

    test('unknown shape gives an empty page', () {
      final page = parsePlaylistContinuation(<String, dynamic>{});
      expect(page.songs, isEmpty);
      expect(page.continuation, isNull);
    });
  });
}
