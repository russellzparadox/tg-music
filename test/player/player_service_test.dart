import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/download_ahead_provider.dart';
import 'package:tg_music/state/fade_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/telegram_audio_source.dart';

/// Fake AudioPlayer: records calls, emits no events. Unused members throw.
class FakeAudioPlayer implements AudioPlayer {
  int setSourceCalls = 0;
  int playCalls = 0;
  AudioSource? lastSource;
  bool _playing = false;
  @override
  double volume = 1.0; // last value sent by setVolume
  double speedValue = 1.0;
  double pitchValue = 1.0;
  bool skipSilenceValue = false;
  Duration? lastSeek;
  // Tests drive positions and processing states through these.
  final positions = StreamController<Duration>.broadcast();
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
  }) => positions.stream;

  @override
  double get speed => speedValue;
  @override
  double get pitch => pitchValue;
  @override
  bool get skipSilenceEnabled => skipSilenceValue;

  @override
  Future<void> setSpeed(double value) async => speedValue = value;
  @override
  Future<void> setPitch(double value) async => pitchValue = value;
  @override
  Future<void> setSkipSilenceEnabled(bool enabled) async =>
      skipSilenceValue = enabled;
  @override
  Future<void> setVolume(double value) async => volume = value;

  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => ProcessingState.ready;
  @override
  Duration get position => positionValue;
  Duration positionValue = Duration.zero;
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
  Future<void> seek(Duration? position, {int? index}) async {
    lastSeek = position;
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Fake DownloadService. startStreaming completes after [startGate] (if
/// given) and fails for ids in [failIds]. ensureLocal returns [gate] or the
/// track itself.
class FakeDownloads implements DownloadService {
  FakeDownloads({this.startGate, this.gate, this.failIds = const {}});

  final Future<void>? startGate;
  final Future<Track>? gate;
  final Set<String> failIds;
  /// Track ids whose TDLib stream is still running; empty means none.
  final Set<String> streaming = {};
  int streamStarts = 0;
  int ensureLocalCalls = 0;

  @override
  bool isStreaming(String trackId) => streaming.contains(trackId);

  @override
  Future<td.File> startStreaming(Track track, {required int offset}) async {
    streamStarts++;
    if (startGate != null) await startGate;
    if (failIds.contains(track.id)) {
      throw StateError('no network for ${track.id}');
    }
    return td.File(
      id: track.fileId,
      size: track.fileSize,
      expectedSize: track.fileSize,
      local: const td.LocalFile(
        path: '',
        canBeDownloaded: true,
        canBeDeleted: false,
        isDownloadingActive: true,
        isDownloadingCompleted: false,
        downloadOffset: 0,
        downloadedPrefixSize: 0,
        downloadedSize: 0,
      ),
      remote: const td.RemoteFile(
        id: '',
        uniqueId: '',
        isUploadingActive: false,
        isUploadingCompleted: false,
        uploadedSize: 0,
      ),
    );
  }

  @override
  Future<Track> ensureLocal(Track track, {int priority = 32}) async {
    ensureLocalCalls++;
    if (failIds.contains(track.id)) {
      throw StateError('no network for ${track.id}');
    }
    return gate ?? track;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeRepo implements LibraryRepository {
  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<void> markPlayed(String trackId) async {}

  final List<String> clearedPaths = [];

  @override
  Future<void> clearLocalPaths(Iterable<String> trackIds) async {
    clearedPaths.addAll(trackIds);
  }

  /// Recorded plays: the play row ids handed out, and the updates received.
  final List<PlayEvent> recorded = [];
  final List<(int, int, bool)> updates = [];

  @override
  Future<int> recordPlay(PlayEvent e) async {
    recorded.add(e);
    return recorded.length;
  }

  @override
  Future<void> updatePlay(
    int playId, {
    required int listenedMs,
    required bool completed,
  }) async {
    updates.add((playId, listenedMs, completed));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// FakeAudioPlayer whose processing state the test drives, to simulate a
/// track finishing on its own.
class CompletingAudioPlayer extends FakeAudioPlayer {
  CompletingAudioPlayer(this._states);
  final Stream<ProcessingState> _states;

  @override
  Stream<ProcessingState> get processingStateStream => _states;
}

/// FakeDownloads that records the ids of ensureLocal calls, in order.
class RecordingDownloads extends FakeDownloads {
  RecordingDownloads({super.failIds});

  final List<String> ensured = [];

  @override
  Future<Track> ensureLocal(Track track, {int priority = 32}) async {
    ensured.add(track.id);
    if (failIds.contains(track.id)) {
      throw StateError('no network for ${track.id}');
    }
    return track;
  }
}

/// Waits until [count] ensureLocal calls were recorded, then a little longer
/// so that no extra call shows up after the expected ones.
Future<void> _settle(RecordingDownloads downloads, int count) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (downloads.ensured.length < count &&
      DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

Track _track(String id, {String? localPath}) => Track(
  id: id,
  chatId: 1,
  messageId: int.parse(id.split('_').last),
  fileId: 7,
  remoteUniqueId: 'remote-$id',
  title: 'Song $id',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: '$id.mp3',
  localPath: localPath,
  dateAdded: DateTime(2024),
);

void main() {
  late File audioFile;

  setUpAll(() {
    audioFile = File(
      '${Directory.systemTemp.path}/tg_music_test_${DateTime.now().microsecondsSinceEpoch}.mp3',
    )..writeAsBytesSync(List<int>.filled(1024, 0));
  });

  tearDownAll(() {
    if (audioFile.existsSync()) audioFile.deleteSync();
  });

  test(
    'playback starts at once while the track is still downloading',
    () async {
      final downloads = FakeDownloads();
      final player = FakeAudioPlayer();
      final service = PlayerService(downloads, FakeRepo(), player: player);

      await service.playQueue([_track('1_1')]);

      expect(downloads.streamStarts, 1);
      expect(player.setSourceCalls, 1);
      expect(player.lastSource, isA<TelegramAudioSource>());
      expect(
        player.playCalls,
        1,
        reason: 'playback must start without a second tap',
      );
      expect(service.snapshot.buffering, isFalse);
      expect(service.snapshot.lastError, isNull);

      await service.dispose();
    },
  );

  test('a track already on disk plays from the file', () async {
    final downloads = FakeDownloads();
    final player = FakeAudioPlayer();
    final service = PlayerService(downloads, FakeRepo(), player: player);

    await service.playQueue([_track('1_1', localPath: audioFile.path)]);

    expect(downloads.streamStarts, 0);
    expect(player.lastSource, isNot(isA<TelegramAudioSource>()));
    expect(player.playCalls, 1);

    await service.dispose();
  });

  test('a jpg or tiny local file is not played; the track streams', () async {
    final tiny = File(
      '${Directory.systemTemp.path}/tg_music_tiny_${DateTime.now().microsecondsSinceEpoch}.mp3',
    )..writeAsBytesSync(List<int>.filled(100, 0));
    final photoDir = Directory.systemTemp.createTempSync('tdlib');
    final photo = File('${photoDir.path}/profile_photos/1_1.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(4096, 0));
    try {
      for (final bad in [tiny.path, photo.path]) {
        final downloads = FakeDownloads();
        final player = FakeAudioPlayer();
        final repo = FakeRepo();
        final service = PlayerService(downloads, repo, player: player);

        await service.playQueue([_track('1_1', localPath: bad)]);

        expect(downloads.streamStarts, 1, reason: bad);
        expect(player.lastSource, isA<TelegramAudioSource>());
        expect(repo.clearedPaths, ['1_1']);

        await service.dispose();
      }
    } finally {
      tiny.deleteSync();
      photoDir.deleteSync(recursive: true);
    }
  });

  test(
    'a pause while the stream starts keeps the track loaded but idle',
    () async {
      final gate = Completer<void>();
      final player = FakeAudioPlayer();
      final service = PlayerService(
        FakeDownloads(startGate: gate.future),
        FakeRepo(),
        player: player,
      );

      final load = service.playQueue([_track('1_1')]);
      await pumpEventQueue();
      expect(service.snapshot.buffering, isTrue);
      await service.pause();

      gate.complete();
      await load;

      expect(player.setSourceCalls, 1);
      expect(player.playCalls, 0);

      await service.dispose();
    },
  );

  test(
    'a track the user picks that fails stays selected instead of skipping',
    () async {
      final tracks = [for (var i = 1; i <= 5; i++) _track('1_$i')];
      final downloads = FakeDownloads(failIds: {for (final t in tracks) t.id});
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(tracks);

      expect(
        downloads.streamStarts,
        1,
        reason: 'no skipping past a chosen track',
      );
      expect(service.snapshot.index, 0);
      expect(service.snapshot.lastError, startsWith("Couldn't download:"));
      expect(service.snapshot.buffering, isFalse);

      await service.dispose();
    },
  );

  test(
    'an automatic advance skips broken tracks and stops after 3 failures',
    () async {
      final states = StreamController<ProcessingState>.broadcast();
      addTearDown(states.close);
      final player = CompletingAudioPlayer(states.stream);
      final tracks = [
        _track('1_1', localPath: audioFile.path),
        for (var i = 2; i <= 6; i++) _track('1_$i'),
      ];
      final downloads = FakeDownloads(
        failIds: {for (final t in tracks.skip(1)) t.id},
      );
      final service = PlayerService(downloads, FakeRepo(), player: player);

      await service.playQueue(tracks);
      states.add(ProcessingState.completed);
      await pumpEventQueue();

      expect(
        downloads.streamStarts,
        3,
        reason: 'playback must not march through the queue',
      );
      expect(
        service.snapshot.index,
        3,
        reason: 'the third failing track stays selected',
      );
      expect(service.snapshot.lastError, startsWith("Couldn't download:"));
      expect(service.snapshot.buffering, isFalse);

      await service.dispose();
    },
  );

  test(
    'sleep stop: the flag pauses at the end of the track and clears itself',
    () async {
      final states = StreamController<ProcessingState>.broadcast();
      addTearDown(states.close);
      final player = CompletingAudioPlayer(states.stream);
      final service = PlayerService(
        FakeDownloads(),
        FakeRepo(),
        player: player,
      );

      await service.playQueue([
        _track('1_1', localPath: audioFile.path),
        _track('1_2', localPath: audioFile.path),
      ]);
      expect(player.playCalls, 1);

      service.stopAfterCurrentTrack = true;
      states.add(ProcessingState.completed);
      await pumpEventQueue();

      expect(service.stopAfterCurrentTrack, isFalse);
      expect(service.snapshot.playing, isFalse);
      expect(service.snapshot.index, 1, reason: 'the next track is loaded');
      expect(player.setSourceCalls, 2);
      expect(player.playCalls, 1, reason: 'the next track must not start');

      await service.dispose();
    },
  );

  group('download ahead', () {
    List<Track> fiveTracks({String? onDiskId}) => [
      for (var i = 1; i <= 5; i++)
        _track('1_$i', localPath: '1_$i' == onDiskId ? audioFile.path : null),
    ];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
    });

    test('prefetches the next N tracks in order, one at a time', () async {
      await DownloadAheadPrefs.set(3);
      final downloads = RecordingDownloads();
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(fiveTracks());
      await _settle(downloads, 3);

      expect(downloads.ensured, ['1_2', '1_3', '1_4']);
      await service.dispose();
    });

    test('follows the play order with shuffle on', () async {
      await DownloadAheadPrefs.set(3);
      final downloads = RecordingDownloads();
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(fiveTracks());
      service.setShuffle(true);
      await _settle(downloads, 3);
      final prefetched = List<String>.of(downloads.ensured);

      // next() walks the play order; the prefetch must match it exactly.
      final walked = <String>[];
      for (var i = 0; i < 3; i++) {
        await service.next();
        walked.add(service.snapshot.current!.id);
      }
      expect(prefetched, walked);
      await service.dispose();
    });

    test('skips tracks already on disk', () async {
      await DownloadAheadPrefs.set(3);
      final downloads = RecordingDownloads();
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(fiveTracks(onDiskId: '1_2'));
      await _settle(downloads, 2);

      expect(downloads.ensured, ['1_3', '1_4']);
      await service.dispose();
    });

    test('restarts the chain when the current track changes', () async {
      await DownloadAheadPrefs.set(2);
      final downloads = RecordingDownloads();
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(fiveTracks());
      await _settle(downloads, 2);
      expect(downloads.ensured, ['1_2', '1_3']);

      downloads.ensured.clear();
      await service.skipTo(2);
      await _settle(downloads, 2);

      // 1_3 moved up behind the current song; 1_2 and 1_4 still follow it.
      expect(downloads.ensured, ['1_2', '1_4']);
      await service.dispose();
    });

    test('a failed prefetch is logged and the chain goes on', () async {
      await DownloadAheadPrefs.set(3);
      final downloads = RecordingDownloads(failIds: {'1_2'});
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(fiveTracks());
      await _settle(downloads, 3);

      expect(downloads.ensured, ['1_2', '1_3', '1_4']);
      expect(service.snapshot.lastError, isNull);
      await service.dispose();
    });

    test('off prefetches nothing', () async {
      await FadePrefs.set(FadeLength.off);
      await DownloadAheadPrefs.set(0);
      final downloads = RecordingDownloads();
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(fiveTracks());
      await _settle(downloads, 0);

      expect(downloads.ensured, isEmpty);
      await service.dispose();
    });

    test('AutoMix keeps the next song downloading even at 0', () async {
      await FadePrefs.set(FadeLength.automix);
      await DownloadAheadPrefs.set(0);
      final downloads = RecordingDownloads();
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(fiveTracks());
      await _settle(downloads, 1);

      expect(downloads.ensured, hasLength(1));
      await FadePrefs.set(FadeLength.off);
      await service.dispose();
    });

    test('a restored queue downloads nothing until it is played', () async {
      await DownloadAheadPrefs.set(3);
      final downloads = RecordingDownloads();
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.restoreQueue(fiveTracks(), index: 0);
      await _settle(downloads, 0);
      expect(downloads.ensured, isEmpty, reason: 'paused and unloaded');

      // A change to the setting re-runs the window: still nothing while unloaded.
      await DownloadAheadPrefs.set(2);
      await _settle(downloads, 0);
      expect(downloads.ensured, isEmpty);

      await service.play();
      await _settle(downloads, 2);
      expect(downloads.ensured, [
        '1_2',
        '1_3',
      ], reason: 'prefetch starts on the first play');
      await service.dispose();
    });

    test('prefetch waits while the current song is streaming', () async {
      await DownloadAheadPrefs.set(2);
      final downloads = RecordingDownloads()..streaming.add('1_1');
      final service = PlayerService(
        downloads,
        FakeRepo(),
        player: FakeAudioPlayer(),
      );

      await service.playQueue(fiveTracks());
      await _settle(downloads, 0);
      expect(downloads.ensured, isEmpty, reason: 'current song still streams');

      downloads.streaming.remove('1_1');
      await _settle(downloads, 2);
      expect(downloads.ensured, ['1_2', '1_3']);
      await service.dispose();
    });
  });

  group('phase 3 hooks', () {
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 30));

    test(
      'a play past the threshold is recorded once; completion updates it',
      () async {
        final player = FakeAudioPlayer();
        final repo = FakeRepo();
        final service = PlayerService(FakeDownloads(), repo, player: player);
        final events = <PlayEvent>[];
        service.playEvents.listen(events.add);

        await service.playQueue([_track('1_1')]);
        // 35 s of listening in 0.5 s steps.
        for (var ms = 0; ms <= 35000; ms += 500) {
          player.positions.add(Duration(milliseconds: ms));
        }
        await settle();
        expect(events, hasLength(1));
        expect(repo.recorded, hasLength(1));
        expect(repo.recorded.single.trackId, '1_1');

        player.processing.add(ProcessingState.completed);
        await settle();
        await service.playQueue([]); // stops: the open play is written
        await settle();
        expect(repo.updates, hasLength(1));
        final (playId, listenedMs, completed) = repo.updates.single;
        expect(playId, 1);
        expect(listenedMs, greaterThanOrEqualTo(30000));
        expect(completed, isTrue);
        await service.dispose();
      },
    );

    test('a replay after the end of the queue records a new play', () async {
      final player = FakeAudioPlayer();
      final repo = FakeRepo();
      final service = PlayerService(FakeDownloads(), repo, player: player);

      Future<void> listenPastThreshold() async {
        // 35 s of listening in 0.5 s steps, from the start of the track.
        for (var ms = 0; ms <= 35000; ms += 500) {
          player.positions.add(Duration(milliseconds: ms));
        }
        await settle();
      }

      await service.playQueue([_track('1_1')]);
      await listenPastThreshold();
      expect(repo.recorded, hasLength(1));

      // The track ends and the queue runs out: the first play is closed.
      player.processing.add(ProcessingState.completed);
      await settle();
      expect(service.snapshot.playing, isFalse);
      expect(repo.updates, hasLength(1));

      await service.play();
      await listenPastThreshold();
      expect(repo.recorded, hasLength(2));
      expect(repo.recorded.last.trackId, '1_1');
      await service.dispose();
    });

    test(
      'setSpeed, setPitch and setSkipSilence clamp and pass through',
      () async {
        final player = FakeAudioPlayer();
        final service = PlayerService(
          FakeDownloads(),
          FakeRepo(),
          player: player,
        );

        await service.setSpeed(3);
        expect(player.speedValue, 2.0);
        expect(service.speed, 2.0);
        await service.setPitch(0.1);
        expect(player.pitchValue, 0.5);
        await service.setSkipSilence(true);
        expect(service.skipSilence, isTrue);
        await service.dispose();
      },
    );

    Future<List<String>> playOut(PlayerService service) async {
      final played = <String>[service.snapshot.current!.id];
      while (service.snapshot.nextTrack != null) {
        await service.next();
        played.add(service.snapshot.current!.id);
      }
      return played;
    }

    List<String> section(PlayerService service, List<int> idx) => [
      for (final i in idx) service.snapshot.queue[i].id,
    ];

    PlayerService newService() =>
        PlayerService(FakeDownloads(), FakeRepo(), player: FakeAudioPlayer());

    Future<PlayerService> five({int start = 0}) async {
      final service = newService();
      await service.playQueue([
        for (var i = 1; i <= 5; i++) _track('1_$i'),
      ], startIndex: start);
      return service;
    }

    group('shuffle', () {
      test(
        'keeps played songs behind the current one, shuffles the rest',
        () async {
          final service = await five();
          await service.next();
          await service.next(); // playing 1_3; 1_1 and 1_2 are played
          service.setShuffle(true);

          final s = service.snapshot;
          expect(s.current!.id, '1_3');
          final sec = s.sections;
          expect(section(service, sec.history), ['1_1', '1_2']);
          expect(section(service, sec.continuing).toSet(), {'1_4', '1_5'});
          // Whatever the shuffle did, next() walks exactly that order.
          expect(await playOut(service), [
            '1_3',
            ...section(service, sec.continuing),
          ]);
          await service.dispose();
        },
      );

      test('upcoming songs are really shuffled', () async {
        final service = newService();
        await service.playQueue([for (var i = 1; i <= 40; i++) _track('1_$i')]);
        service.setShuffle(true);
        final sec = service.snapshot.sections;
        expect(sec.continuing.length, 39);
        expect(
          sec.continuing,
          isNot(orderedEquals(sec.continuing.toList()..sort())),
        );
        await service.dispose();
      });

      test('off restores source order after the current song', () async {
        final service = await five();
        await service.next(); // 1_2
        service.setShuffle(true);
        await service.next();
        await service.next(); // two shuffled songs played
        final playedBefore = section(
          service,
          service.snapshot.sections.history,
        );
        final current = service.snapshot.current!.id;
        final pos = service.snapshot.position;

        service.setShuffle(false);
        final sec = service.snapshot.sections;
        expect(service.snapshot.current!.id, current);
        expect(service.snapshot.position, pos);
        expect(section(service, sec.history), playedBefore);
        final rest = section(service, sec.continuing);
        final source = ['1_1', '1_2', '1_3', '1_4', '1_5'];
        expect(rest, [
          for (final id in source)
            if (rest.contains(id)) id,
        ]);
        expect({...playedBefore, current, ...rest}, source.toSet());
        await service.dispose();
      });

      test('toggling never changes the current song', () async {
        final service = await five(start: 2);
        service.setShuffle(true);
        expect(service.snapshot.current!.id, '1_3');
        service.setShuffle(false);
        expect(service.snapshot.current!.id, '1_3');
        expect(section(service, service.snapshot.sections.history), [
          '1_1',
          '1_2',
        ]);
        expect(section(service, service.snapshot.sections.continuing), [
          '1_4',
          '1_5',
        ]);
        await service.dispose();
      });
    });

    group('shuffle and original order', () {
      test('shuffleUpcoming keeps played + current and Playing Next', () async {
        final service = await five();
        await service.next();
        await service.next(); // 1_3 playing
        service.playNextAll([_track('2_1'), _track('2_2')]);
        service.shuffleUpcoming();
        final s = service.snapshot;
        expect(s.shuffle, isTrue);
        expect(s.current!.id, '1_3');
        expect(section(service, s.sections.history), ['1_1', '1_2']);
        expect(section(service, s.sections.playingNext), ['2_1', '2_2']);
        expect(section(service, s.sections.continuing).toSet(), {'1_4', '1_5'});
        await service.dispose();
      });

      test('each call reshuffles', () async {
        final service = newService();
        await service.playQueue([for (var i = 1; i <= 40; i++) _track('1_$i')]);
        service.shuffleUpcoming();
        final a = List.of(service.snapshot.sections.continuing);
        service.shuffleUpcoming();
        final b = List.of(service.snapshot.sections.continuing);
        expect(a, isNot(orderedEquals(b)));
        expect(service.snapshot.shuffle, isTrue);
        await service.dispose();
      });

      test(
        'restoreOriginalOrder puts upcoming back after the current',
        () async {
          final service = await five();
          await service.next(); // 1_2
          expect(service.snapshot.canRestoreOrder, isFalse);
          service.shuffleUpcoming();
          service.restoreOriginalOrder();
          final s = service.snapshot;
          expect(s.shuffle, isFalse);
          expect(s.canRestoreOrder, isFalse);
          expect(s.current!.id, '1_2');
          expect(section(service, s.sections.history), ['1_1']);
          expect(section(service, s.sections.continuing), [
            '1_3',
            '1_4',
            '1_5',
          ]);
          await service.dispose();
        },
      );

      test('canRestoreOrder is true after a reorder under shuffle', () async {
        final service = newService();
        await service.playQueue([for (var i = 1; i <= 40; i++) _track('1_$i')]);
        service.shuffleUpcoming();
        expect(service.snapshot.canRestoreOrder, isTrue);
        await service.dispose();
      });

      test('setShuffle maps on -> shuffle, off -> original order', () async {
        final service = await five();
        service.setShuffle(true);
        expect(service.snapshot.shuffle, isTrue);
        service.setShuffle(false);
        expect(service.snapshot.shuffle, isFalse);
        expect(section(service, service.snapshot.sections.continuing), [
          '1_2',
          '1_3',
          '1_4',
          '1_5',
        ]);
        await service.dispose();
      });
    });

    test('shuffled order survives a restore round trip', () async {
      final a = newService();
      await a.playQueue([for (var i = 1; i <= 30; i++) _track('1_$i')]);
      await a.next();
      a.shuffleUpcoming();
      final s = a.snapshot;
      final b = newService();
      await b.restoreQueue(
        List.of(s.queue),
        index: s.index!,
        shuffle: s.shuffle,
        order: s.order,
        nextUp: s.nextUp,
        anchor: s.anchor,
      );
      final r = b.snapshot;
      expect(r.shuffle, isTrue);
      expect(r.order, s.order);
      expect(r.canRestoreOrder, isTrue);
      b.restoreOriginalOrder();
      expect(section(b, b.snapshot.sections.continuing).first, '1_3');
      await a.dispose();
      await b.dispose();
    });

    group('jumping in the queue', () {
      test('keeps the songs in between upcoming, right after it', () async {
        final service = await five();
        final i4 = service.snapshot.queue.indexWhere((t) => t.id == '1_4');
        await service.skipTo(i4);
        final s = service.snapshot;
        expect(s.current!.id, '1_4');
        expect(section(service, s.sections.history), ['1_1']);
        expect(section(service, s.sections.continuing), ['1_2', '1_3', '1_5']);
        expect(s.canRestoreOrder, isFalse);
        await service.dispose();
      });

      test('a history row just plays it', () async {
        final service = await five(start: 3);
        await service.skipTo(0);
        final s = service.snapshot;
        expect(s.current!.id, '1_1');
        expect(section(service, s.sections.history), isEmpty);
        expect(section(service, s.sections.continuing), [
          '1_2',
          '1_3',
          '1_4',
          '1_5',
        ]);
        await service.dispose();
      });

      test('under shuffle the passed songs stay upcoming too', () async {
        final service = await five();
        service.shuffleUpcoming();
        final before = section(service, service.snapshot.sections.continuing);
        final target = service.snapshot.queue.indexWhere(
          (t) => t.id == before[2],
        );
        await service.skipTo(target);
        final s = service.snapshot;
        expect(section(service, s.sections.history), ['1_1']);
        expect(section(service, s.sections.continuing), [
          before[0],
          before[1],
          before[3],
        ]);
        await service.dispose();
      });

      test('a Playing Next jump keeps the other Playing Next rows', () async {
        final service = await five();
        service.playNextAll([_track('2_1'), _track('2_2'), _track('2_3')]);
        final i = service.snapshot.queue.indexWhere((t) => t.id == '2_2');
        await service.skipTo(i);
        final s = service.snapshot;
        expect(s.current!.id, '2_2');
        expect(section(service, s.sections.playingNext), ['2_1', '2_3']);
        expect(section(service, s.sections.history), ['1_1']);
        await service.dispose();
      });
    });

    group('previous', () {
      test(
        'button restarts after 5 s, swipe goes to the previous song',
        () async {
          final player = FakeAudioPlayer();
          final service = PlayerService(
            FakeDownloads(),
            FakeRepo(),
            player: player,
          );
          await service.playQueue([
            for (var i = 1; i <= 3; i++) _track('1_$i'),
          ]);
          await service.next(); // 1_2
          player.positionValue = const Duration(seconds: 5);
          player.lastSeek = null;
          await service.previous();
          expect(service.snapshot.current!.id, '1_2');
          expect(player.lastSeek, Duration.zero);
          await service.skipToPrevious();
          expect(service.snapshot.current!.id, '1_1');
          await service.dispose();
        },
      );

      test(
        'button before 3 s goes back; from Playing Next to the anchor',
        () async {
          final service = await five();
          await service.next(); // 1_2
          service.playNext(_track('2_1'));
          await service.next(); // 2_1
          await service.skipToPrevious();
          expect(service.snapshot.current!.id, '1_2');
          await service.previous();
          expect(service.snapshot.current!.id, '1_1');
          // Nothing before the first song: it restarts.
          await service.skipToPrevious();
          expect(service.snapshot.current!.id, '1_1');
          await service.dispose();
        },
      );
    });

    group('Playing Next', () {
      test(
        'plays before the source queue, which resumes where it left off',
        () async {
          final service = await five();
          await service.next(); // 1_2
          service.playNextAll([_track('2_1'), _track('2_2')]);
          service.addAllToQueue([_track('3_1')]);
          expect(await playOut(service), [
            '1_2',
            '2_1',
            '2_2',
            '3_1',
            '1_3',
            '1_4',
            '1_5',
          ]);
          await service.dispose();
        },
      );

      test(
        'the latest Play Next goes first, a block keeps its order',
        () async {
          final service = await five();
          service.playNext(_track('2_1'));
          service.playNext(_track('2_2'));
          service.playNextAll([_track('2_3'), _track('2_4')]);
          final sec = service.snapshot.sections;
          expect(section(service, sec.playingNext), [
            '2_3',
            '2_4',
            '2_2',
            '2_1',
          ]);
          expect(section(service, sec.continuing), [
            '1_2',
            '1_3',
            '1_4',
            '1_5',
          ]);
          await service.dispose();
        },
      );

      test('songs leave the list when they start', () async {
        final service = await five();
        service.playNextAll([_track('2_1'), _track('2_2')]);
        await service.next();
        expect(service.snapshot.current!.id, '2_1');
        expect(section(service, service.snapshot.sections.playingNext), [
          '2_2',
        ]);
        await service.next();
        await service.next();
        expect(service.snapshot.current!.id, '1_2');
        expect(service.snapshot.sections.playingNext, isEmpty);
        await service.dispose();
      });

      test('shuffle and repeat-all neither reorder nor repeat them', () async {
        final service = await five();
        service.setShuffle(true);
        service.playNextAll([_track('2_1'), _track('2_2')]);
        service.cycleRepeat(); // all
        final order = <String>[];
        for (var i = 0; i < 9; i++) {
          await service.next();
          order.add(service.snapshot.current!.id);
        }
        expect(order.take(2), ['2_1', '2_2']);
        expect(order.where((id) => id.startsWith('2_')), hasLength(2));
        await service.dispose();
      });

      test(
        'previous from a Playing Next song returns to the resume point',
        () async {
          final service = await five();
          await service.next(); // 1_2
          service.playNext(_track('2_1'));
          await service.next();
          expect(service.snapshot.current!.id, '2_1');
          expect(service.snapshot.previousTrack!.id, '1_2');
          await service.previous();
          expect(service.snapshot.current!.id, '1_2');
          await service.dispose();
        },
      );

      test('jumps, remove and reorder work in both sections', () async {
        final service = await five();
        service.playNextAll([_track('2_1'), _track('2_2'), _track('2_3')]);
        service.moveNextUp(0, 2);
        expect(section(service, service.snapshot.sections.playingNext), [
          '2_2',
          '2_3',
          '2_1',
        ]);
        service.moveUpcoming(0, 1);
        expect(section(service, service.snapshot.sections.continuing), [
          '1_3',
          '1_2',
          '1_4',
          '1_5',
        ]);

        final sec = service.snapshot.sections;
        service.removeFromQueue(sec.playingNext[1]); // 2_3
        expect(section(service, service.snapshot.sections.playingNext), [
          '2_2',
          '2_1',
        ]);

        // Tapping the second Playing Next row keeps the one above it.
        await service.skipTo(service.snapshot.sections.playingNext[1]);
        expect(service.snapshot.current!.id, '2_1');
        expect(section(service, service.snapshot.sections.playingNext), [
          '2_2',
        ]);

        // Tapping a Continue Playing row jumps there.
        await service.skipTo(service.snapshot.sections.continuing[2]);
        expect(service.snapshot.current!.id, '1_4');
        expect(section(service, service.snapshot.sections.continuing), [
          '1_3',
          '1_2',
          '1_5',
        ]);
        expect(section(service, service.snapshot.sections.history), ['1_1']);
        expect(section(service, service.snapshot.sections.playingNext), [
          '2_2',
        ]);
        await service.dispose();
      });

      test('removing the playing song continues with Playing Next', () async {
        final service = await five();
        service.playNext(_track('2_1'));
        service.removeFromQueue(service.snapshot.index!);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(service.snapshot.current!.id, '2_1');
        expect(service.snapshot.nextTrack!.id, '1_2');
        await service.dispose();
      });

      test('clearPlayingNext empties the list only', () async {
        final service = await five();
        service.playNextAll([_track('2_1'), _track('2_2')]);
        service.clearPlayingNext();
        expect(service.snapshot.sections.playingNext, isEmpty);
        expect(service.snapshot.nextTrack!.id, '1_2');
        await service.dispose();
      });

      test('with nothing playing Play Next starts a queue', () async {
        final service = newService();
        service.playNext(_track('2_1'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(service.snapshot.current!.id, '2_1');
        await service.dispose();
      });
    });

    test('restoreQueue brings back the order and Playing Next', () async {
      final service = newService();
      final tracks = [for (var i = 1; i <= 5; i++) _track('1_$i')];
      await service.restoreQueue(
        tracks,
        index: 2,
        shuffle: true,
        order: [0, 1, 2, 4, 3],
        nextUp: [3, 1].where((i) => i != 1).toList(),
      );
      final sec = service.snapshot.sections;
      expect(section(service, sec.history), ['1_1', '1_2']);
      expect(section(service, sec.playingNext), ['1_4']);
      expect(section(service, sec.continuing), ['1_5']);
      expect(service.snapshot.current!.id, '1_3');
      await service.dispose();
    });

    test('restoreQueue without an order is plain (old saves)', () async {
      final service = newService();
      await service.restoreQueue([
        for (var i = 1; i <= 3; i++) _track('1_$i'),
      ], index: 1);
      final sec = service.snapshot.sections;
      expect(section(service, sec.history), ['1_1']);
      expect(section(service, sec.continuing), ['1_3']);
      await service.dispose();
    });

    test(
      'restoreQueue stays paused and resumes at the saved position',
      () async {
        final player = FakeAudioPlayer();
        final service = PlayerService(
          FakeDownloads(),
          FakeRepo(),
          player: player,
        );
        await service.restoreQueue(
          [_track('1_1'), _track('1_2')],
          index: 1,
          position: const Duration(seconds: 42),
        );
        expect(service.snapshot.playing, isFalse);
        expect(service.snapshot.index, 1);
        expect(service.snapshot.position, const Duration(seconds: 42));
        expect(player.setSourceCalls, 0);

        await service.play();
        expect(service.snapshot.current!.id, '1_2');
        expect(player.setSourceCalls, 1);
        expect(player.lastSeek, const Duration(seconds: 42));
        await service.dispose();
      },
    );

    test('next after a restore does not apply the old position', () async {
      final player = FakeAudioPlayer();
      final service = PlayerService(
        FakeDownloads(),
        FakeRepo(),
        player: player,
      );
      await service.restoreQueue(
        [_track('1_1'), _track('1_2')],
        index: 0,
        position: const Duration(seconds: 42),
      );
      await service.next();
      expect(service.snapshot.current!.id, '1_2');
      expect(player.lastSeek, isNull);
      await service.dispose();
    });

    test('normalization attenuates by the gain and never boosts', () async {
      final player = FakeAudioPlayer();
      final service = PlayerService(
        FakeDownloads(),
        FakeRepo(),
        player: player,
      );
      service.gainResolver = (t) async => t.id == '1_1' ? -6.0 : 3.0;
      await service.setNormalize(true);

      await service.playQueue([_track('1_1')]);
      await settle();
      expect(player.volume, closeTo(0.501, 0.005));

      await service.playQueue([_track('1_2')]);
      await settle();
      expect(player.volume, 1.0, reason: '+3 dB must not boost');
      await service.dispose();
    });
  });

  group('offline playback', () {
    test('a downloaded song plays with no TDLib call, even offline', () async {
      final downloads = FakeDownloads();
      final player = FakeAudioPlayer();
      final service = PlayerService(downloads, FakeRepo(), player: player);
      service.isOffline = () => true;

      await service.playQueue([_track('1_1', localPath: audioFile.path)]);

      expect(downloads.streamStarts, 0);
      expect(downloads.ensureLocalCalls, 0);
      expect(player.lastSource, isNot(isA<TelegramAudioSource>()));
      expect(player.playCalls, 1);
      await service.dispose();
    });

    test(
      'offline, a song that is not on the phone shows the message',
      () async {
        final downloads = FakeDownloads();
        final service = PlayerService(
          downloads,
          FakeRepo(),
          player: FakeAudioPlayer(),
        );
        service.isOffline = () => true;

        await service.playQueue([_track('1_1')]);
        for (var i = 0; i < 50 && service.snapshot.lastError == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        expect(
          service.snapshot.lastError,
          "Not downloaded, and you're offline",
        );
        expect(downloads.streamStarts, 0);
        await service.dispose();
      },
    );

    test(
      'offline, autoplay skips a song that is not downloaded, with the message',
      () async {
        final downloads = FakeDownloads();
        final player = FakeAudioPlayer();
        final service = PlayerService(downloads, FakeRepo(), player: player);
        service.isOffline = () => true;

        await service.playQueue([
          _track('1_1', localPath: audioFile.path),
          _track('1_2'),
          _track('1_3', localPath: audioFile.path),
        ]);
        // The first song ends: autoplay moves to the one that is not on the
        // phone, which fails at once, and on to the next downloaded song.
        player.processing.add(ProcessingState.completed);
        for (var i = 0; i < 50 && service.snapshot.index != 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        expect(downloads.streamStarts, 0, reason: 'no TDLib download offline');
        expect(service.snapshot.index, 2, reason: 'autoplay skipped 1_2');
        expect(player.lastSource, isNot(isA<TelegramAudioSource>()));
        expect(
          service.snapshot.lastError,
          isNull,
          reason: 'the next song loaded: no error is left showing',
        );
        await service.dispose();
      },
    );
  });
}
