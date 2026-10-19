import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';
import 'package:tg_music/youtube/innertube/parsers/account_parser.dart';
import 'package:tg_music/youtube/innertube/parsers/browse_parser.dart';

import '../fixture_loader.dart';

void main() {
  group('account_menu', () {
    test('full answer: name, handle and the largest avatar', () {
      final account = parseAccountMenu(loadYtFixture('account_menu.json'));
      expect(account, isNotNull);
      expect(account!.name, 'Amir Hosseini');
      expect(account.handle, '@amirhosseini');
      expect(account.avatarUrl, 'https://lh3.googleusercontent.com/Acc1=s88-c-k');
      expect(account.displayName, 'Amir Hosseini');
    });

    test('degraded answer: runs text is read, missing parts are null', () {
      final account = parseAccountMenu(
        loadYtFixture('account_menu_degraded.json'),
      );
      expect(account?.name, 'Amir');
      expect(account?.handle, isNull);
      expect(account?.avatarUrl, isNull);
    });

    test('an answer with no account header gives null, never throws', () {
      expect(parseAccountMenu(<String, Object?>{}), isNull);
      expect(parseAccountMenu(null), isNull);
      expect(parseAccountMenu('garbage'), isNull);
      expect(parseAccountMenu({'actions': []}), isNull);
    });

    test('a YtAccount without a name shows a fallback', () {
      expect(const YtAccount().displayName, 'YouTube Music account');
      expect(const YtAccount(handle: '@x').displayName, '@x');
    });
  });

  group('liked songs and history (song shelves)', () {
    test('liked music: songs in order, with album and continuation', () {
      final page = parseSongsPage(loadYtFixture('browse_liked.json'));
      expect(page.songs.map((s) => s.videoId), ['Kx9bT2mQe7A', 'p3Lw8QzVn0E']);

      final first = page.songs.first;
      expect(first.title, 'Midnight Drive');
      expect(first.artists.single.name, 'Nova');
      expect(first.album?.name, 'Night Lines');
      expect(first.album?.browseId, 'MPREb_NightLines01');
      expect(first.durationMs, 215000);
      expect(first.thumbnail, 'https://lh3.googleusercontent.com/Lk1=w226-h226');

      expect(page.songs.last.durationMs, 242000);
      expect(page.continuation, 'LIKED_CONT_TOKEN_2');
    });

    test('liked music degraded: unreadable rows are skipped, token kept', () {
      final page = parseSongsPage(loadYtFixture('browse_liked_degraded.json'));
      expect(page.songs.map((s) => s.videoId), ['Ef3Gh4Ij5Kl']);
      expect(page.songs.single.title, 'Degraded Song');
      expect(page.songs.single.artists, isEmpty);
      expect(page.songs.single.durationMs, isNull);
      expect(page.continuation, 'LIKED_DEG_TOKEN');
    });

    test('history: one shelf per day, all songs in order', () {
      final page = parseSongsPage(loadYtFixture('browse_history.json'));
      expect(page.songs.map((s) => s.title), [
        'Harbour Lights',
        'Midnight Drive',
      ]);
      expect(page.songs.last.artists.single.name, 'Nova');
      expect(page.continuation, 'HISTORY_CONT_TOKEN_2');
    });

    test('history degraded: a row without a video id is dropped', () {
      final page = parseSongsPage(loadYtFixture('browse_history_degraded.json'));
      expect(page.songs, isEmpty);
      expect(page.continuation, isNull);
    });

    test('an unknown answer gives an empty page, never throws', () {
      expect(parseSongsPage(<String, Object?>{}).songs, isEmpty);
      expect(parseSongsPage(null).songs, isEmpty);
    });
  });

  group('library playlists', () {
    test('full answer: playlists and albums are split, "New playlist" dropped',
        () {
      final list = parseLibraryPlaylists(
        loadYtFixture('browse_library_playlists.json'),
      );
      expect(list.map((p) => p.playlistId), [
        'PLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu',
        'LM',
      ]);
      final mix = list.first;
      expect(mix.title, 'Late Night Drive Mix');
      expect(mix.author, 'Amir Hosseini');
      expect(mix.songCount, 48);
      expect(mix.browseId, 'VLPLx8Vq2Wm4Ye9Tn1Rb7Zk3Hs5Dg6Fj0Cu');
      expect(list.last.title, 'Liked Music');
      expect(list.last.songCount, 312);
    });

    test('degraded answer: only items with a playlist id survive', () {
      final list = parseLibraryPlaylists(
        loadYtFixture('browse_library_playlists_degraded.json'),
      );
      expect(list.map((p) => p.playlistId), ['PLkeptMixId']);
      expect(list.single.title, 'Kept Mix');
    });

    test('an unknown answer gives an empty list', () {
      expect(parseLibraryPlaylists(<String, Object?>{}), isEmpty);
    });
  });
}
