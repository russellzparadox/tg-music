import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/home_dao.dart';
import 'package:tg_music/data/library_repository.dart';

Track _tg(int id, {String? localPath}) => Track(
  id: Track.makeId(1, id),
  chatId: 1,
  messageId: id,
  fileId: id,
  remoteUniqueId: 'ru_$id',
  title: 'Telegram $id',
  artist: 'Artist',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'tg$id.mp3',
  localPath: localPath,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * id),
);

Track _device(int id) => Track(
  id: 'dev:$id',
  chatId: 0,
  messageId: id,
  fileId: id,
  remoteUniqueId: 'dev:$id',
  title: 'Device $id',
  artist: 'Artist',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'dev$id.mp3',
  localPath: '/music/dev$id.mp3',
  source: Track.sourceDevice,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * id),
);

Track _yt(String videoId) => Track(
  id: 'yt:$videoId',
  chatId: 0,
  messageId: 0,
  fileId: 0,
  remoteUniqueId: 'yt:$videoId',
  title: 'YouTube $videoId',
  artist: 'Artist',
  duration: const Duration(minutes: 3),
  fileSize: 0,
  mimeType: 'audio/mp4',
  fileName: '',
  source: Track.sourceYoutube,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000),
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    await repo.upsertTracks([
      _tg(1, localPath: '/files/tg1.mp3'), // downloaded Telegram
      _tg(2), // not downloaded
      _device(3), // device song
      _yt('cachedAA'), // YouTube, stream cached
      _yt('nothing1'), // YouTube, nothing on the phone
      _yt('downloaded'), // YouTube, downloaded
    ]);
    await repo.addYoutubeToLibrary(_yt('cachedAA'));
    await repo.addYoutubeToLibrary(_yt('nothing1'));
    await repo.addYoutubeToLibrary(_yt('downloaded'));
    await repo.markYoutubeDownloaded(
      'yt:downloaded',
      localPath: '/files/dl.m4a',
      fileSize: 10,
    );
  });
  tearDown(() => repo.close());

  Set<String> titles(List<Track> tracks) => {for (final t in tracks) t.title};

  test('the downloaded filter keeps songs that play with no network', () async {
    final playable = await repo.tracks(
      const LibraryQuery(
        downloadedOnly: true,
        cachedYoutubeIds: {'cachedAA'},
      ),
    );
    expect(titles(playable), {
      'Telegram 1',
      'Device 3',
      'YouTube cachedAA',
      'YouTube downloaded',
    });
  });

  test('without a cached id, a YouTube song is not playable offline', () async {
    final playable = await repo.tracks(const LibraryQuery(downloadedOnly: true));
    expect(titles(playable), {'Telegram 1', 'Device 3', 'YouTube downloaded'});
  });

  test('a cached id that is not a video id never reaches the SQL', () async {
    final playable = await repo.tracks(
      const LibraryQuery(
        downloadedOnly: true,
        cachedYoutubeIds: {"x') OR 1=1 --", 'cachedAA'},
      ),
    );
    expect(titles(playable), {
      'Telegram 1',
      'Device 3',
      'YouTube cachedAA',
      'YouTube downloaded',
    });
  });

  test('the filter is off by default', () async {
    final all = await repo.tracks(const LibraryQuery());
    expect(all.length, 6);
  });

  test('Home sections honour the downloaded filter', () async {
    final now = DateTime(2026, 10, 19);
    final plain = HomeDao(repo, now: () => now);
    final offline = HomeDao(
      repo,
      now: () => now,
      downloadedOnly: true,
      cachedYoutubeIds: const {'cachedAA'},
    );
    expect(titles(await plain.recentlyAdded()).length, 6);
    expect(titles(await offline.recentlyAdded()), {
      'Telegram 1',
      'Device 3',
      'YouTube cachedAA',
      'YouTube downloaded',
    });
  });
}
