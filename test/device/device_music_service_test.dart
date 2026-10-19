import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/device/device_music_service.dart';
import 'package:tg_music/core/audio_path.dart';

/// Answers with a fixed list, or fails with [error] when it is set.
class _FakePlatform implements DeviceMusicPlatform {
  List<DeviceSong> songs = [];
  PlatformException? error;
  int scans = 0;

  @override
  Future<List<DeviceSong>> scan() async {
    scans++;
    final e = error;
    if (e != null) throw e;
    return songs;
  }
}

DeviceSong _song(
  int id,
  String path, {
  String? title,
  String? artist,
  String? album,
  int durationMs = 200000,
  int size = 4,
}) =>
    DeviceSong(
      id: id,
      uri: 'content://media/external/audio/media/$id',
      path: path,
      folder: path.isEmpty ? null : File(path).parent.path,
      relativePath: 'Music/',
      title: title,
      artist: artist,
      album: album,
      durationMs: durationMs,
      size: size,
      mime: 'audio/mpeg',
      displayName: path.isEmpty ? null : File(path).uri.pathSegments.last,
      dateAddedMs: 1700000000000,
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late SharedPreferences sp;
  late DeviceMusicPrefs prefs;
  late _FakePlatform platform;
  late DeviceMusicService service;
  late Directory dir;
  late Directory albums;
  late Directory podcasts;

  /// Creates the file on disk, as the phone has it, and returns its path.
  String makeFile(Directory d, String name) {
    final f = File('${d.path}/$name')..writeAsBytesSync(List.filled(4, 7));
    return f.path;
  }

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    SharedPreferences.setMockInitialValues({});
    sp = await SharedPreferences.getInstance();
    prefs = DeviceMusicPrefs(sp);
    platform = _FakePlatform();
    service = DeviceMusicService(repo: repo, platform: platform, prefs: prefs);
    dir = Directory.systemTemp.createTempSync('device_music_test');
    albums = Directory('${dir.path}/Music/Albums')..createSync(recursive: true);
    podcasts = Directory('${dir.path}/Podcasts')..createSync(recursive: true);
  });

  tearDown(() async {
    await service.dispose();
    await repo.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('a rescan adds the device songs and reports the count', () async {
    final a = makeFile(albums, 'one.mp3');
    final b = makeFile(albums, 'two.mp3');
    platform.songs = [
      _song(1, a, title: 'One', artist: 'Band', album: 'LP'),
      _song(2, b, title: '', artist: '<unknown>', album: '<unknown>'),
    ];

    final result = await service.rescan();

    expect(result.ok, isTrue);
    expect(result.songCount, 2);
    final one = await repo.trackById('dev_1');
    expect(one, isNotNull);
    expect(one!.isDevice, isTrue);
    expect(one.chatId, LibraryRepository.deviceChatId);
    expect(one.remoteUniqueId, 'dev:1');
    expect(one.localPath, a);
    expect(one.tagsRead, isFalse, reason: 'the tag reader fills the rest');
    expect(one.caption, '');
    expect(one.artist, 'Band');
    // Blank title falls back to the file name; "<unknown>" is no artist.
    final two = await repo.trackById('dev_2');
    expect(two!.title, 'two');
    expect(two.artist, Track.unknownArtist);
    expect(two.album, Track.unknownAlbum);
  });

  test('a rescan keeps the play count and likes of songs that stay', () async {
    final a = makeFile(albums, 'keep.mp3');
    platform.songs = [_song(1, a, title: 'Keep')];
    await service.rescan();
    await repo.markPlayed('dev_1');
    await repo.markPlayed('dev_1');
    await repo.setFavorite('dev_1', true);

    await service.rescan();

    final row = await repo.trackById('dev_1');
    expect(row!.playCount, 2);
    expect(row.favorite, isTrue);
  });

  test('a song that is gone loses its row, never its file', () async {
    final a = makeFile(albums, 'stays.mp3');
    final b = makeFile(albums, 'gone.mp3');
    platform.songs = [_song(1, a), _song(2, b)];
    await service.rescan();

    platform.songs = [_song(1, a)];
    final result = await service.rescan();

    expect(result.removed, 1);
    expect(await repo.trackById('dev_2'), isNull);
    expect(await repo.trackById('dev_1'), isNotNull);
    expect(File(b).existsSync(), isTrue, reason: 'the file is never removed');
    expect(File(a).existsSync(), isTrue);
  });

  test('an excluded folder leaves the library, its files stay', () async {
    final a = makeFile(albums, 'album.mp3');
    final p = makeFile(podcasts, 'talk.mp3');
    platform.songs = [_song(1, a), _song(2, p)];
    await service.rescan();
    expect(await repo.deviceTrackCount(), 2);

    await prefs.setExcludedFolders({podcasts.path});
    await service.rescan();

    expect(await repo.trackById('dev_2'), isNull);
    expect(await repo.trackById('dev_1'), isNotNull);
    expect(File(p).existsSync(), isTrue);
    expect(File(a).existsSync(), isTrue);
  });

  test('a failed scan (no permission) changes nothing', () async {
    final a = makeFile(albums, 'safe.mp3');
    platform.songs = [_song(1, a)];
    await service.rescan();

    platform.error = PlatformException(code: 'PERMISSION');
    final result = await service.rescan();

    expect(result.ok, isFalse);
    expect(result.error, 'PERMISSION');
    expect(await repo.deviceTrackCount(), 1, reason: 'no rows removed');
    expect(File(a).existsSync(), isTrue);
  });

  test('songs without a file path are left out', () async {
    platform.songs = [_song(1, ''), _song(2, makeFile(albums, 'ok.mp3'))];
    final result = await service.rescan();
    expect(result.songCount, 1);
    expect(await repo.trackById('dev_1'), isNull);
  });

  test('turning the feature off removes only the rows', () async {
    final a = makeFile(albums, 'off.mp3');
    platform.songs = [_song(1, a)];
    await service.rescan();

    final removed = await service.forgetDeviceSongs();

    expect(removed, 1);
    expect(await repo.deviceTrackCount(), 0);
    expect(File(a).existsSync(), isTrue);
  });

  test('the start-up sync does nothing while the feature is off', () async {
    await service.syncOnStart();
    expect(platform.scans, 0);

    await prefs.setEnabled(true);
    platform.songs = [];
    await service.syncOnStart();
    expect(platform.scans, 1);
  });

  test('a device song plays from its file even when the size changed', () async {
    final a = makeFile(albums, 'resized.mp3'); // 4 bytes on disk
    platform.songs = [_song(1, a, size: 1000)]; // MediaStore says 1000
    await service.rescan();
    final row = (await repo.trackById('dev_1'))!;

    expect(row.expectedLocalSize, 0);
    expect(isUsableAudioFile(row.localPath, row.expectedLocalSize), isTrue);
    // The size check that Telegram songs go through would reject it.
    expect(isUsableAudioFile(row.localPath, row.fileSize), isFalse);
  });

  test('the next rescan stores the new size of a device song', () async {
    final a = makeFile(albums, 'grown.mp3'); // 4 bytes on disk
    platform.songs = [_song(1, a, size: 1000)];
    await service.rescan();
    expect((await repo.trackById('dev_1'))!.fileSize, 1000);

    platform.songs = [_song(1, a, size: 4)];
    await service.rescan();
    expect((await repo.trackById('dev_1'))!.fileSize, 4);
  });

  test('folders lists each folder with its song count', () async {
    final a = makeFile(albums, 'a.mp3');
    final b = makeFile(albums, 'b.mp3');
    final p = makeFile(podcasts, 'p.mp3');
    platform.songs = [_song(1, a), _song(2, b), _song(3, p)];
    await service.rescan();

    final folders = await service.folders();

    expect(folders.map((f) => f.path), containsAll([albums.path, podcasts.path]));
    expect(folders.firstWhere((f) => f.path == albums.path).songCount, 2);
    expect(folders.firstWhere((f) => f.path == podcasts.path).songCount, 1);
  });
}
