import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/youtube/models.dart';

const _song = YtSong(
  videoId: 'Kx9bT2mQe7A',
  title: '  Midnight Drive  ',
  artists: [
    YtRef(name: 'Nova'),
    YtRef(name: 'Lune'),
  ],
  album: YtRef(name: 'Night Lines', browseId: 'MPREb_x'),
  durationMs: 215000,
  thumbnail: 'https://lh3.example/cover.jpg',
);

void main() {
  final now = DateTime.utc(2026, 10, 19, 12);

  group('Track.fromYtSong', () {
    test('maps the song to a youtube track with zero Telegram fields', () {
      final t = Track.fromYtSong(_song, now: now);

      expect(t.id, 'yt_Kx9bT2mQe7A');
      expect(t.chatId, 0);
      expect(t.messageId, 0);
      expect(t.fileId, 0);
      expect(t.remoteUniqueId, 'yt:Kx9bT2mQe7A');
      expect(t.source, Track.sourceYoutube);
      expect(t.isYoutube, isTrue);
      expect(t.isDevice, isFalse);
      expect(t.youtubeVideoId, 'Kx9bT2mQe7A');
      expect(t.dateAdded, now);
    });

    test('keeps the metadata and trims the title', () {
      final t = Track.fromYtSong(_song, now: now);

      expect(t.title, 'Midnight Drive');
      expect(t.artist, 'Nova, Lune');
      expect(t.album, 'Night Lines');
      expect(t.duration, const Duration(minutes: 3, seconds: 35));
      expect(t.tagsRead, isTrue, reason: 'no file tags to read');
    });

    test('stores the cover URL and no local cover yet', () {
      final t = Track.fromYtSong(_song, now: now);

      expect(t.coverUrl, 'https://lh3.example/cover.jpg');
      expect(t.coverPath, isNull);
    });

    test('expectedLocalSize is 0 for youtube songs', () {
      final t = Track.fromYtSong(_song, now: now);
      expect(t.expectedLocalSize, 0);
      expect(t.fileSize, 0);
    });

    test('unknown artist and album fall back to the app defaults', () {
      final t = Track.fromYtSong(
        const YtSong(videoId: 'p3Lw8QzVn0E', title: ''),
        now: now,
      );
      expect(t.artist, Track.unknownArtist);
      expect(t.album, Track.unknownAlbum);
      expect(t.duration, Duration.zero);
      expect(t.title, 'p3Lw8QzVn0E', reason: 'an empty title shows the id');
    });

    test('a telegram track is not youtube', () {
      final t = Track(
        id: '1_2',
        chatId: 1,
        messageId: 2,
        fileId: 3,
        remoteUniqueId: 'r',
        title: 'T',
        duration: Duration.zero,
        fileSize: 100,
        mimeType: 'audio/mpeg',
        fileName: 'a.mp3',
        dateAdded: now,
      );
      expect(t.isYoutube, isFalse);
      expect(t.expectedLocalSize, 100);
    });

    test('copyWith keeps the source and the cover URL', () {
      final t = Track.fromYtSong(
        _song,
        now: now,
      ).copyWith(localPath: '/x/a.webm', coverPath: '/x/c.jpg');
      expect(t.source, Track.sourceYoutube);
      expect(t.coverUrl, 'https://lh3.example/cover.jpg');
      expect(t.isDownloaded, isTrue);
    });

    test('toMap and fromMap round-trip the youtube fields', () {
      final t = Track.fromYtSong(_song, now: now);
      final back = Track.fromMap(t.toMap());

      expect(back.id, t.id);
      expect(back.source, Track.sourceYoutube);
      expect(back.coverUrl, t.coverUrl);
      expect(back.remoteUniqueId, 'yt:Kx9bT2mQe7A');
    });
  });

  group('library repository with youtube songs', () {
    late LibraryRepository repo;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    });

    tearDown(() async {
      await repo.close();
    });

    test('a youtube song is stored with its cover URL', () async {
      final t = Track.fromYtSong(_song, now: now);
      await repo.upsertTracks([t]);

      final stored = await repo.trackById(t.id);
      expect(stored!.isYoutube, isTrue);
      expect(stored.coverUrl, 'https://lh3.example/cover.jpg');
    });

    test('a re-add keeps the downloaded size and local path', () async {
      final t = Track.fromYtSong(_song, now: now);
      await repo.upsertTracks([t]);
      await repo.markYoutubeDownloaded(
        t.id,
        localPath: '/app/downloads/youtube/Kx9bT2mQe7A.webm',
        fileSize: 4321,
      );

      await repo.upsertTracks([Track.fromYtSong(_song, now: now)]);

      final stored = await repo.trackById(t.id);
      expect(stored!.fileSize, 4321);
      expect(stored.localPath, '/app/downloads/youtube/Kx9bT2mQe7A.webm');
    });

    test(
      'the chat filter for "On this device" (0) skips youtube songs',
      () async {
        final yt = Track.fromYtSong(_song, now: now);
        final device = Track(
          id: Track.makeDeviceId(7),
          chatId: 0,
          messageId: 0,
          fileId: 0,
          remoteUniqueId: 'dev:7',
          title: 'Device song',
          duration: const Duration(minutes: 2),
          fileSize: 0,
          mimeType: 'audio/mpeg',
          fileName: 'd.mp3',
          dateAdded: now,
          source: Track.sourceDevice,
        );
        await repo.upsertTracks([yt, device]);

        final onDevice = await repo.tracks(
          LibraryQuery(chatIds: {LibraryRepository.deviceChatId}),
        );
        expect(onDevice.map((t) => t.id), [device.id]);
      },
    );

    test('hiding YouTube removes its songs from the library lists', () async {
      final yt = Track.fromYtSong(_song, now: now);
      await repo.upsertTracks([yt]);
      expect((await repo.tracks(LibraryQuery())).length, 1);

      repo.setYoutubeVisible(false);
      expect(await repo.tracks(LibraryQuery()), isEmpty);
      expect(await repo.likedTracks(), isEmpty);

      repo.setYoutubeVisible(true);
      expect((await repo.tracks(LibraryQuery())).length, 1);
    });

    test('youtube downloads are app-owned: LRU eviction lists them', () async {
      final t = Track.fromYtSong(_song, now: now);
      await repo.upsertTracks([t]);
      await repo.markYoutubeDownloaded(
        t.id,
        localPath: '/app/downloads/youtube/Kx9bT2mQe7A.webm',
        fileSize: 1000,
      );

      final lru = await repo.downloadedTracksLru();
      expect(lru.map((e) => e.id), [t.id]);
      expect(await repo.downloadedBytes(), 1000);
    });

    test('youtube songs never enter the cover bulk loader', () async {
      await repo.upsertTracks([Track.fromYtSong(_song, now: now)]);
      expect(await repo.tracksWithoutCover(), isEmpty);
    });

    test(
      'the schema is version 14 with the cover_url and in_library columns',
      () async {
        final cols = await repo.database.rawQuery('PRAGMA table_info(tracks)');
        expect(cols.any((c) => c['name'] == 'cover_url'), isTrue);
        expect(cols.any((c) => c['name'] == 'in_library'), isTrue);
        expect(await repo.database.getVersion(), 15);
      },
    );
  });
}
