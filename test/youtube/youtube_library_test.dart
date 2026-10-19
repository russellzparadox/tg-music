import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/home_dao.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/youtube/models.dart';

const _song = YtSong(
  videoId: 'Kx9bT2mQe7A',
  title: 'Played only',
  artists: [YtRef(name: 'Nova')],
  album: YtRef(name: 'Night Lines'),
  durationMs: 215000,
);

final _now = DateTime.utc(2026, 10, 19, 12);

Track _track() => Track.fromYtSong(_song, now: _now);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
  });
  tearDown(() => repo.close());

  Future<List<String>> listed() async => [
    for (final t in await repo.tracks(const LibraryQuery())) t.id,
  ];

  group('a played song that is not in the library', () {
    test('keeps a row, but no library list shows it', () async {
      await repo.rememberPlayedYoutube(_track());

      expect(await repo.trackById(_track().id), isNotNull);
      expect(await listed(), isEmpty, reason: 'Songs');
      expect(await repo.groups(GroupField.artist), isEmpty, reason: 'Artists');
      expect(await repo.groups(GroupField.album), isEmpty, reason: 'Albums');
      expect(await repo.likedTracks(), isEmpty);
    });

    test('is found by plays, so history and Home list it', () async {
      final home = HomeDao(repo, now: () => _now);
      await repo.rememberPlayedYoutube(_track());
      await repo.recordPlay(
        PlayEvent(
          trackId: _track().id,
          playedAt: _now,
          listenedMs: 90000,
          completed: true,
        ),
      );

      final recent = await home.recentlyPlayed();
      expect([for (final t in recent) t.id], [_track().id]);
    });

    test('is still there after a restart, for the queue', () async {
      final dir = Directory.systemTemp.createTempSync('yt_library_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/library.db';

      final first = await LibraryRepository.open(path: path);
      await first.rememberPlayedYoutube(_track());
      await first.close();

      final second = await LibraryRepository.open(path: path);
      addTearDown(second.close);
      final restored = await second.tracksByIds([_track().id]);
      expect([for (final t in restored) t.id], [_track().id]);
      expect(await second.tracks(const LibraryQuery()), isEmpty);
    });

    test('joins the library when it is added, and keeps its row', () async {
      await repo.rememberPlayedYoutube(_track());

      await repo.addYoutubeToLibrary(_track());

      expect(await listed(), [_track().id]);
      expect(await repo.groups(GroupField.artist), hasLength(1));
    });

    test('a later played-row write never hides a library song', () async {
      await repo.addYoutubeToLibrary(_track());

      await repo.rememberPlayedYoutube(_track());

      expect(await listed(), [_track().id]);
    });
  });

  group('YouTube Music off', () {
    test(
      'hides YouTube songs from the lists, Home, playlists and the queue',
      () async {
        await repo.addYoutubeToLibrary(_track());
        final playlist = await PlaylistDao(repo).create('Mix');
        await PlaylistDao(repo).addTracks(playlist.id, [_track().id]);
        await repo.recordPlay(
          PlayEvent(
            trackId: _track().id,
            playedAt: _now,
            listenedMs: 90000,
            completed: true,
          ),
        );
        final home = HomeDao(repo, now: () => _now);
        expect(await listed(), [_track().id]);

        repo.setYoutubeVisible(false);

        expect(await listed(), isEmpty, reason: 'Songs');
        expect(await repo.groups(GroupField.artist), isEmpty);
        expect(await home.recentlyPlayed(), isEmpty, reason: 'Home');
        expect(await home.recentlyAdded(), isEmpty, reason: 'Home');
        expect(
          (await PlaylistDao(repo).tracks(playlist.id)),
          isEmpty,
          reason: 'playlist',
        );
        expect(await repo.tracksByIds([_track().id]), isEmpty, reason: 'queue');

        repo.setYoutubeVisible(true);
        expect(await listed(), [_track().id]);
        expect(await repo.tracksByIds([_track().id]), hasLength(1));
      },
    );
  });
}
