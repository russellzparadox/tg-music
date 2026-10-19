// LockCachingAudioSource is experimental in just_audio; the tests assert on it.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:tg_music/core/diagnostics.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/youtube/models.dart';
import 'package:tg_music/youtube/stream_resolver.dart';
import 'package:tg_music/youtube/yt_playback.dart';

/// Player fake: records sources and play calls. [failSetSource] makes the
/// first N setAudioSource calls throw, like a refused (403) stream.
class _Player implements AudioPlayer {
  int failSetSource = 0;
  int setSourceCalls = 0;
  int playCalls = 0;
  AudioSource? lastSource;
  bool _playing = false;
  final processing = StreamController<ProcessingState>.broadcast();

  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();
  @override
  Stream<ProcessingState> get processingStateStream => processing.stream;
  @override
  Stream<Duration?> get durationStream => const Stream<Duration?>.empty();
  @override
  Stream<PlayerException> get errorStream =>
      const Stream<PlayerException>.empty();
  @override
  Stream<PlaybackEvent> get playbackEventStream =>
      const Stream<PlaybackEvent>.empty();
  @override
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 200),
    Duration maxPeriod = const Duration(milliseconds: 200),
  }) => const Stream<Duration>.empty();

  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => ProcessingState.ready;
  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => null;
  @override
  double get volume => 1.0;
  @override
  double get speed => 1.0;
  @override
  double get pitch => 1.0;
  @override
  bool get skipSilenceEnabled => false;

  @override
  Future<void> setVolume(double value) async {}
  @override
  Future<void> setSpeed(double value) async {}
  @override
  Future<void> setPitch(double value) async {}
  @override
  Future<void> setSkipSilenceEnabled(bool enabled) async {}

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    setSourceCalls++;
    if (failSetSource > 0) {
      failSetSource--;
      throw PlayerException(403, 'HTTP 403 from the stream', 0);
    }
    lastSource = audioSource;
    return null;
  }

  @override
  Future<void> play() async {
    playCalls++;
    _playing = true;
  }

  @override
  Future<void> pause() async => _playing = false;
  @override
  Future<void> stop() async => _playing = false;
  @override
  Future<void> seek(Duration? position, {int? index}) async {}
  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repo implements LibraryRepository {
  @override
  Stream<void> get changes => const Stream<void>.empty();
  @override
  Future<void> clearLocalPaths(Iterable<String> trackIds) async {}
  @override
  Future<void> markPlayed(String trackId) async {}
  @override
  Future<int> recordPlay(PlayEvent e) async => 1;
  @override
  Future<void> updatePlay(
    int playId, {
    required int listenedMs,
    required bool completed,
  }) async {}
  @override
  Future<void> setCoverPathIfEmpty(String trackId, String path) async {}
  @override
  Future<void> rememberPlayedYoutube(Track track) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Downloads implements DownloadService {
  final ensured = <String>[];

  @override
  Future<Track> ensureLocal(Track track, {int priority = 32}) async {
    ensured.add(track.id);
    return track;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Scripted InnerTube player: each answer is a stream with its own URL.
class _InnertubePlayer implements YtPlayerSource {
  int calls = 0;

  @override
  Future<YtPlayerResult> player(String videoId) async {
    calls++;
    return YtStreamInfo(
      clientName: 'ANDROID_VR',
      format: YtAudioFormat(
        itag: calls == 1 ? 251 : 140,
        mimeType: calls == 1 ? 'audio/webm; codecs="opus"' : 'audio/mp4',
        url: 'https://rr1.googlevideo.com/videoplayback?v=$videoId&n=$calls',
        expiresAt: DateTime.now().add(const Duration(hours: 5)),
      ),
    );
  }
}

class _NoFallback implements YtDecipherFallback {
  @override
  Future<YtResolvedStream?> audioStream(String videoId) async => null;
}

Track _yt(String videoId) => Track.fromYtSong(
  YtSong(videoId: videoId, title: 'Song $videoId', durationMs: 180000),
  now: DateTime.utc(2026, 10, 19),
);

void main() {
  late Directory root;
  late Directory streams;
  late YtDirs dirs;
  late _InnertubePlayer innertube;
  late YtPlayback yt;

  setUp(() {
    Diagnostics.clear();
    root = Directory.systemTemp.createTempSync('yt_playback_test');
    streams = Directory('${root.path}/streams')..createSync();
    dirs = YtDirs(
      streams: () async => streams,
      downloads: () async => Directory('${root.path}/downloads')..createSync(),
      covers: () async => Directory('${root.path}/covers')..createSync(),
    );
    innertube = _InnertubePlayer();
    yt = YtPlayback(
      resolver: YtStreamResolver(player: innertube, fallback: _NoFallback()),
      repo: _Repo(),
      dirs: dirs,
    );
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  PlayerService service(_Player player, {_Downloads? downloads}) =>
      PlayerService(
        downloads ?? _Downloads(),
        _Repo(),
        player: player,
        youtube: yt,
      );

  group('playing a youtube song', () {
    test(
      'resolves the stream and plays its URL through a caching source',
      () async {
        final player = _Player();
        final s = service(player);

        await s.playQueue([_yt('Kx9bT2mQe7A')]);

        expect(innertube.calls, 1);
        expect(player.lastSource, isA<LockCachingAudioSource>());
        final source = player.lastSource! as LockCachingAudioSource;
        expect(
          source.uri.toString(),
          'https://rr1.googlevideo.com/videoplayback?v=Kx9bT2mQe7A&n=1',
        );
        expect(player.playCalls, 1);
        expect(s.snapshot.lastError, isNull);
        await s.dispose();
      },
    );

    test('the stream path and the resolved itag are logged', () async {
      final player = _Player();
      final s = service(player);

      await s.playQueue([_yt('Kx9bT2mQe7A')]);

      final log = Diagnostics.lines.join('\n');
      expect(log, contains('[yt] Kx9bT2mQe7A: innertube OK (androidVr'));
      await s.dispose();
    });

    test(
      'a played song is cached and plays from the cache next time',
      () async {
        final cached = File('${streams.path}/Kx9bT2mQe7A.webm')
          ..writeAsBytesSync(List<int>.filled(64, 1));
        final player = _Player();
        final s = service(player);

        await s.playQueue([_yt('Kx9bT2mQe7A')]);

        expect(innertube.calls, 0, reason: 'no network when cached');
        expect(player.lastSource, isA<UriAudioSource>());
        expect((player.lastSource! as UriAudioSource).uri, cached.uri);
        await s.dispose();
      },
    );

    test('a refused stream (403) is fetched again once and plays', () async {
      final player = _Player()..failSetSource = 1;
      final s = service(player);

      await s.playQueue([_yt('Kx9bT2mQe7A')]);

      expect(player.setSourceCalls, 2, reason: 'one failure, one retry');
      expect(innertube.calls, 2, reason: 'the URL was asked for again');
      final source = player.lastSource! as LockCachingAudioSource;
      expect(source.uri.toString(), endsWith('&n=2'));
      expect(player.playCalls, 1);
      expect(s.snapshot.lastError, isNull);
      expect(Diagnostics.lines.join('\n'), contains('fresh stream, one retry'));
      await s.dispose();
    });

    test(
      'a second refusal is not retried again: the failure is shown',
      () async {
        final player = _Player()..failSetSource = 5;
        final s = service(player);

        await s.playQueue([_yt('Kx9bT2mQe7A')]);

        expect(player.setSourceCalls, 2, reason: 'exactly one retry');
        expect(s.snapshot.lastError, contains('YouTube Music'));
        await s.dispose();
      },
    );

    test('a stream that cannot be resolved shows a YouTube error', () async {
      final failing = YtPlayback(
        resolver: YtStreamResolver(
          player: _FailingPlayer(),
          fallback: _NoFallback(),
        ),
        repo: _Repo(),
        dirs: dirs,
      );
      final player = _Player();
      final s = PlayerService(
        _Downloads(),
        _Repo(),
        player: player,
        youtube: failing,
      );

      await s.playQueue([_yt('Kx9bT2mQe7A')]);

      expect(player.setSourceCalls, 0);
      expect(
        s.snapshot.lastError,
        startsWith("Couldn't play from YouTube Music"),
      );
      await s.dispose();
    });

    test('auto-advance plays the next youtube song', () async {
      final player = _Player();
      final s = service(player);

      await s.playQueue([_yt('Kx9bT2mQe7A'), _yt('p3Lw8QzVn0E')]);
      player.processing.add(ProcessingState.completed);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(s.snapshot.current?.id, 'yt_p3Lw8QzVn0E');
      expect(
        (player.lastSource! as LockCachingAudioSource).uri.toString(),
        contains('v=p3Lw8QzVn0E'),
      );
      await s.dispose();
    });

    test(
      'youtube songs are never prefetched through Telegram downloads',
      () async {
        final downloads = _Downloads();
        final player = _Player();
        final s = service(player, downloads: downloads);

        await s.playQueue([_yt('Kx9bT2mQe7A'), _yt('p3Lw8QzVn0E')]);
        await Future<void>.delayed(const Duration(milliseconds: 400));

        expect(downloads.ensured, isEmpty);
        await s.dispose();
      },
    );

    test('covers of youtube songs come from the YouTube playback', () async {
      final fake = _FakeYtCovers();
      final player = _Player();
      final s = PlayerService(
        _Downloads(),
        _Repo(),
        player: player,
        youtube: fake,
      );
      final track = Track.fromYtSong(
        const YtSong(
          videoId: 'Kx9bT2mQe7A',
          title: 'Cover song',
          thumbnail: 'https://lh3.example/c.jpg',
        ),
      );

      await s.playQueue([track]);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(fake.covered, ['yt_Kx9bT2mQe7A']);
      await s.dispose();
    });

    test(
      'a song played without being in the library keeps a hidden row',
      () async {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
        final repo = await LibraryRepository.open(path: inMemoryDatabasePath);
        addTearDown(repo.close);
        final realYt = YtPlayback(
          resolver: YtStreamResolver(
            player: innertube,
            fallback: _NoFallback(),
          ),
          repo: repo,
          dirs: dirs,
        );
        final s = PlayerService(
          _Downloads(),
          repo,
          player: _Player(),
          youtube: realYt,
        );
        final track = _yt('Kx9bT2mQe7A');

        await s.playQueue([track]);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final row = await repo.trackById(track.id);
        expect(row, isNotNull, reason: 'plays and the queue need the row');
        expect(
          await repo.tracks(const LibraryQuery()),
          isEmpty,
          reason: 'not in the library, so no list shows it',
        );
        await s.dispose();
      },
    );
  });
}

class _FailingPlayer implements YtPlayerSource {
  @override
  Future<YtPlayerResult> player(String videoId) async =>
      const YtUnavailable(reason: 'This song cannot be played.');
}

class _FakeYtCovers implements YoutubePlaybackApi {
  final covered = <String>[];

  @override
  Future<AudioSource> sourceFor(Track track) async =>
      AudioSource.uri(Uri.parse('https://example.invalid/${track.id}'));

  @override
  Future<String?> cachedPath(Track track) async => null;

  @override
  Future<void> invalidate(Track track) async {}

  @override
  Future<String?> ensureCover(Track track) async {
    covered.add(track.id);
    return null;
  }

  @override
  Future<void> rememberPlayed(Track track) async {}
}
