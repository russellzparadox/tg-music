import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:just_audio/just_audio.dart';

import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/telegram/download_service.dart';

/// Minimal fake player: records source and play calls, the position is set by
/// the test.
class _Player implements AudioPlayer {
  int setSourceCalls = 0;
  int playCalls = 0;
  bool _playing = false;
  Duration positionValue = Duration.zero;
  final _positions = StreamController<Duration>.broadcast();

  @override
  double volume = 1.0;
  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();
  @override
  Stream<ProcessingState> get processingStateStream =>
      const Stream<ProcessingState>.empty();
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
  }) =>
      _positions.stream;
  @override
  double get speed => 1.0;
  @override
  double get pitch => 1.0;
  @override
  bool get skipSilenceEnabled => false;
  @override
  Future<void> setSpeed(double value) async {}
  @override
  Future<void> setPitch(double value) async {}
  @override
  Future<void> setSkipSilenceEnabled(bool enabled) async {}
  @override
  Future<void> setVolume(double value) async => volume = value;
  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => ProcessingState.ready;
  @override
  Duration get position => positionValue;
  @override
  Duration? get duration => null;
  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    setSourceCalls++;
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

class _Downloads implements DownloadService {
  @override
  Future<td.File> startStreaming(Track track, {required int offset}) async =>
      throw UnimplementedError();

  @override
  Future<Track> ensureLocal(Track track, {int priority = 32}) async => track;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repo implements LibraryRepository {
  @override
  Stream<void> get changes => const Stream<void>.empty();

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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track _track(String id, {String? localPath, int? year, int? trackNumber}) =>
    Track(
      id: id,
      chatId: 1,
      messageId: int.parse(id.split('_').last),
      fileId: 7,
      remoteUniqueId: 'remote-$id',
      title: 'Old $id',
      artist: 'Old artist',
      album: 'Old album',
      duration: const Duration(minutes: 3),
      fileSize: 1024,
      mimeType: 'audio/mpeg',
      fileName: '$id.mp3',
      localPath: localPath,
      year: year,
      trackNumber: trackNumber,
      coverPath: null,
      dateAdded: DateTime(2024),
    );

void main() {
  late File audioFile;

  setUpAll(() {
    audioFile = File(
      '${Directory.systemTemp.path}/tg_refresh_${DateTime.now().microsecondsSinceEpoch}.mp3',
    )..writeAsBytesSync(List<int>.filled(1024, 0));
  });

  tearDownAll(() {
    if (audioFile.existsSync()) audioFile.deleteSync();
  });

  test(
    'editing the playing track updates its title and artist at once, '
    'without skipping or restarting playback',
    () async {
      final player = _Player();
      final service = PlayerService(_Downloads(), _Repo(), player: player);
      await service.playQueue(
        [_track('1_1'), _track('1_2'), _track('1_3')],
        startIndex: 1,
      );
      player.positionValue = const Duration(seconds: 42);

      final before = service.snapshot;
      expect(before.current?.title, 'Old 1_2');
      final sourcesBefore = player.setSourceCalls;
      final playsBefore = player.playCalls;

      final emitted = <PlayerSnapshot>[];
      final sub = service.snapshots.listen(emitted.add);
      await Future<void>.delayed(Duration.zero);
      emitted.clear();

      final fresh = _track('1_2').copyWith(
        title: 'New title',
        artist: 'New artist',
        album: 'New album',
      );
      await service.refreshTrackInfo(fresh);
      await Future<void>.delayed(Duration.zero);

      final after = service.snapshot;
      expect(after.current?.title, 'New title');
      expect(after.current?.artist, 'New artist');
      expect(after.current?.album, 'New album');
      expect(after.index, before.index);
      expect(after.position, const Duration(seconds: 42));
      expect(after.playing, before.playing);
      expect(player.setSourceCalls, sourcesBefore, reason: 'no reload');
      expect(player.playCalls, playsBefore, reason: 'no restart');
      expect(emitted, isNotEmpty, reason: 'a new snapshot is pushed');
      expect(emitted.last.current?.title, 'New title');

      await sub.cancel();
      await service.dispose();
    },
  );

  test('every queued copy with the same id is replaced, others kept', () async {
    final service = PlayerService(_Downloads(), _Repo(), player: _Player());
    await service.playQueue([_track('1_1'), _track('1_2'), _track('1_3')]);

    await service.refreshTrackInfo(_track('1_2').copyWith(title: 'Fixed'));

    final titles = [for (final t in service.snapshot.queue) t.title];
    expect(titles, ['Old 1_1', 'Fixed', 'Old 1_3']);
    await service.dispose();
  });

  test('keeps the local file and download fields of the queued copy', () async {
    final service = PlayerService(_Downloads(), _Repo(), player: _Player());
    final queued = _track('1_1', localPath: audioFile.path);
    await service.playQueue([queued]);

    // The library row has no local path (for example, read before the
    // download finished). The queued copy's download fields must survive.
    await service.refreshTrackInfo(
      _track('1_1').copyWith(title: 'Fixed', coverPath: '/covers/custom/c.jpg'),
    );

    final t = service.snapshot.queue.single;
    expect(t.title, 'Fixed');
    expect(t.localPath, audioFile.path);
    expect(t.fileSize, queued.fileSize);
    expect(t.coverPath, '/covers/custom/c.jpg');
    await service.dispose();
  });

  test('a cleared year and track number are cleared in the queue', () async {
    final service = PlayerService(_Downloads(), _Repo(), player: _Player());
    await service.playQueue([_track('1_1', year: 1999, trackNumber: 4)]);

    await service.refreshTrackInfo(_track('1_1'));

    final t = service.snapshot.queue.single;
    expect(t.year, isNull);
    expect(t.trackNumber, isNull);
    await service.dispose();
  });

  test('a track not in the queue is ignored and emits nothing', () async {
    final service = PlayerService(_Downloads(), _Repo(), player: _Player());
    await service.playQueue([_track('1_1')]);
    final emitted = <PlayerSnapshot>[];
    final sub = service.snapshots.listen(emitted.add);
    await Future<void>.delayed(Duration.zero);
    emitted.clear();

    await service.refreshTrackInfo(_track('9_9').copyWith(title: 'Other'));
    await Future<void>.delayed(Duration.zero);

    expect(emitted, isEmpty);
    expect(service.snapshot.queue.single.title, 'Old 1_1');
    await sub.cancel();
    await service.dispose();
  });

  test('same remote unique id: sibling copies get their own fresh rows',
      () async {
    final service = PlayerService(_Downloads(), _Repo(), player: _Player());
    // 1_1 and 2_1 are the same song posted in two chats.
    final a = _track('1_1');
    final b = Track(
      id: '2_1',
      chatId: 2,
      messageId: 1,
      fileId: 9,
      remoteUniqueId: a.remoteUniqueId,
      title: 'Old 2_1',
      duration: const Duration(minutes: 3),
      fileSize: 1024,
      mimeType: 'audio/mpeg',
      fileName: '2_1.mp3',
      dateAdded: DateTime(2024),
    );
    final other = _track('3_1'); // different remote unique id
    await service.playQueue([a, b, other]);

    final loaded = <String>[];
    final rows = await service.refreshTrackInfo(
      a.copyWith(title: 'Fixed'),
      load: (id) async {
        loaded.add(id);
        // The sibling row keeps its own album (saveMetaEdit skips edited rows).
        return b.copyWith(title: 'Fixed', album: 'Sibling album');
      },
    );

    expect(loaded, ['2_1']);
    expect(rows.map((t) => t.id), ['1_1', '2_1']);
    final q = service.snapshot.queue;
    expect(q[0].title, 'Fixed');
    expect(q[1].title, 'Fixed');
    expect(q[1].album, 'Sibling album');
    expect(q[1].localPath, b.localPath);
    expect(q[2].title, 'Old 3_1', reason: 'unrelated song untouched');
    await service.dispose();
  });
}
