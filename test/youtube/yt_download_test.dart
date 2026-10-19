import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/models.dart';
import 'package:tg_music/youtube/stream_resolver.dart';
import 'package:tg_music/youtube/yt_playback.dart';

class _Player implements YtPlayerSource {
  @override
  Future<YtPlayerResult> player(String videoId) async => YtStreamInfo(
    clientName: 'ANDROID_VR',
    format: YtAudioFormat(
      itag: 251,
      mimeType: 'audio/webm; codecs="opus"',
      contentLength: 6,
      url: 'https://rr1.googlevideo.com/videoplayback?v=$videoId',
      expiresAt: DateTime.now().add(const Duration(hours: 5)),
    ),
  );
}

class _NoExplode implements YtDecipherFallback {
  @override
  Future<YtResolvedStream?> audioStream(String videoId) async => null;
}

Track _song() => Track.fromYtSong(
  const YtSong(
    videoId: 'Kx9bT2mQe7A',
    title: 'Downloaded song',
    thumbnail: 'https://lh3.example/c.jpg',
  ),
  now: DateTime.utc(2026, 10, 19),
);

void main() {
  late Directory root;
  late LibraryRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    Diagnostics.clear();
    root = Directory.systemTemp.createTempSync('yt_download_test');
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await repo.close();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  YtDirs dirs() => YtDirs(
    streams: () async =>
        Directory('${root.path}/streams')..createSync(recursive: true),
    downloads: () async =>
        Directory('${root.path}/downloads')..createSync(recursive: true),
    covers: () async =>
        Directory('${root.path}/covers')..createSync(recursive: true),
  );

  YtPlayback playback(
    http.Client client, {
    void Function(String, int, int, {bool completed})? onProgress,
  }) => YtPlayback(
    resolver: YtStreamResolver(player: _Player(), fallback: _NoExplode()),
    repo: repo,
    dirs: dirs(),
    httpClient: client,
    onProgress: onProgress,
  );

  test(
    'download saves the stream, marks the song downloaded and reports progress',
    () async {
      final events = <String>[];
      final client = MockClient.streaming((request, _) async {
        expect(request.headers['User-Agent'], isNotEmpty);
        final body = Stream<List<int>>.fromIterable([
          Uint8List.fromList([1, 2, 3]),
          Uint8List.fromList([4, 5, 6]),
        ]);
        return http.StreamedResponse(body, 200, contentLength: 6);
      });
      final yt = playback(
        client,
        onProgress: (id, done, total, {completed = false}) =>
            events.add('$id $done/$total${completed ? ' done' : ''}'),
      );
      final track = _song();

      final downloaded = await yt.download(track);

      final path = downloaded.localPath!;
      expect(path, endsWith('Kx9bT2mQe7A.webm'));
      expect(File(path).readAsBytesSync(), [1, 2, 3, 4, 5, 6]);
      expect(events.first, 'yt_Kx9bT2mQe7A 0/6');
      expect(events, contains('yt_Kx9bT2mQe7A 6/6'));
      expect(events.last, 'yt_Kx9bT2mQe7A 6/6 done');

      final stored = await repo.trackById(track.id);
      expect(stored!.isDownloaded, isTrue);
      expect(
        stored.fileSize,
        6,
        reason: 'the real size is kept for storage totals',
      );
      expect(await yt.cachedPath(stored), path);
    },
  );

  test('two downloads at once report their own progress by track id', () async {
    final events = <String>[];
    final client = MockClient.streaming((request, _) async {
      final videoId = request.url.queryParameters['v'] ?? '';
      final bytes = videoId.codeUnits;
      final body = Stream<List<int>>.fromIterable([
        Uint8List.fromList(bytes.take(3).toList()),
        Uint8List.fromList(bytes.skip(3).toList()),
      ]);
      return http.StreamedResponse(body, 200, contentLength: bytes.length);
    });
    final yt = playback(
      client,
      onProgress: (id, done, total, {completed = false}) =>
          events.add('$id $done/$total${completed ? ' done' : ''}'),
    );
    final a = _song();
    final b = Track.fromYtSong(
      const YtSong(videoId: 'p3Lw8QzVn0E', title: 'Second song'),
      now: DateTime.utc(2026, 10, 19),
    );

    final results = await Future.wait([yt.download(a), yt.download(b)]);

    expect(results[0].localPath, endsWith('Kx9bT2mQe7A.webm'));
    expect(results[1].localPath, endsWith('p3Lw8QzVn0E.webm'));
    // Both songs report under their own track id, from the start to the end.
    expect(events, containsAll(['yt_Kx9bT2mQe7A 0/11', 'yt_p3Lw8QzVn0E 0/11']));
    expect(
      events,
      containsAll(['yt_Kx9bT2mQe7A 11/11 done', 'yt_p3Lw8QzVn0E 11/11 done']),
    );
  });

  test('a refused download (403) asks for a fresh stream once', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (calls == 1) return http.Response('', 403);
      return http.Response.bytes([9, 9], 200);
    });
    final yt = playback(client);

    final downloaded = await yt.download(_song());

    expect(calls, 2);
    expect(File(downloaded.localPath!).readAsBytesSync(), [9, 9]);
  });

  test(
    'a second failure is thrown with a friendly message and no file is left',
    () async {
      final client = MockClient((request) async => http.Response('', 403));
      final yt = playback(client);

      await expectLater(
        yt.download(_song()),
        throwsA(isA<YtException>().having((e) => e.statusCode, 'status', 403)),
      );
      final dir = Directory('${root.path}/downloads');
      final leftovers = dir.existsSync()
          ? dir.listSync().where((f) => f.path.endsWith('.part'))
          : const <FileSystemEntity>[];
      expect(leftovers, isEmpty);
      final stored = await repo.trackById(_song().id);
      expect(stored!.isDownloaded, isFalse);
    },
  );

  test('the cover is fetched once into the covers dir and stored', () async {
    var fetches = 0;
    final client = MockClient((request) async {
      fetches++;
      return http.Response.bytes([0xff, 0xd8, 0xff], 200);
    });
    final yt = playback(client);
    final track = _song();
    await repo.upsertTracks([track]);

    final first = await yt.ensureCover(track);
    final second = await yt.ensureCover(track);

    expect(first, endsWith('yt_Kx9bT2mQe7A.jpg'));
    expect(second, first);
    expect(fetches, 1);
    expect(File(first!).readAsBytesSync(), [0xff, 0xd8, 0xff]);
    expect((await repo.trackById(track.id))!.coverPath, first);
  });

  test('a cover that cannot be fetched gives null and no error', () async {
    final client = MockClient((request) async => http.Response('', 500));
    final yt = playback(client);
    expect(await yt.ensureCover(_song()), isNull);
  });

  test('clearStreamCache removes played songs and keeps downloads', () async {
    final streams = Directory('${root.path}/streams')
      ..createSync(recursive: true);
    final downloads = Directory('${root.path}/downloads')
      ..createSync(recursive: true);
    File('${streams.path}/a.webm').writeAsBytesSync([1]);
    File('${streams.path}/b.m4a').writeAsBytesSync([2]);
    File('${downloads.path}/keep.webm').writeAsBytesSync([3]);
    final yt = playback(MockClient((_) async => http.Response('', 404)));

    final removed = await yt.clearStreamCache();

    expect(removed, 2);
    expect(streams.listSync(), isEmpty);
    expect(File('${downloads.path}/keep.webm').existsSync(), isTrue);
  });

  test('extensionFor maps the mime types', () {
    expect(YtPlayback.extensionFor('audio/webm; codecs="opus"'), 'webm');
    expect(YtPlayback.extensionFor('audio/mp4'), 'm4a');
    expect(YtPlayback.extensionFor(null), 'm4a');
  });
}
