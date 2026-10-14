import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/download_ahead_provider.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/telegram_audio_source.dart';

/// Fake AudioPlayer: records calls, emits no events. Unused members throw.
class FakeAudioPlayer implements AudioPlayer {
  int setSourceCalls = 0;
  int playCalls = 0;
  AudioSource? lastSource;
  bool _playing = false;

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
      const Stream<Duration>.empty();

  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => ProcessingState.ready;
  @override
  Duration get position => Duration.zero;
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
  Future<void> seek(Duration? position, {int? index}) async {}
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
  int streamStarts = 0;
  int ensureLocalCalls = 0;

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
    audioFile = File('${Directory.systemTemp.path}/tg_music_test_${DateTime.now().microsecondsSinceEpoch}.mp3')
      ..writeAsBytesSync(List<int>.filled(64, 0));
  });

  tearDownAll(() {
    if (audioFile.existsSync()) audioFile.deleteSync();
  });

  test('playback starts at once while the track is still downloading', () async {
    final downloads = FakeDownloads();
    final player = FakeAudioPlayer();
    final service = PlayerService(downloads, FakeRepo(), player: player);

    await service.playQueue([_track('1_1')]);

    expect(downloads.streamStarts, 1);
    expect(player.setSourceCalls, 1);
    expect(player.lastSource, isA<TelegramAudioSource>());
    expect(player.playCalls, 1, reason: 'playback must start without a second tap');
    expect(service.snapshot.buffering, isFalse);
    expect(service.snapshot.lastError, isNull);

    await service.dispose();
  });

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

  test('a pause while the stream starts keeps the track loaded but idle', () async {
    final gate = Completer<void>();
    final player = FakeAudioPlayer();
    final service = PlayerService(FakeDownloads(startGate: gate.future), FakeRepo(),
        player: player);

    final load = service.playQueue([_track('1_1')]);
    await pumpEventQueue();
    expect(service.snapshot.buffering, isTrue);
    await service.pause();

    gate.complete();
    await load;

    expect(player.setSourceCalls, 1);
    expect(player.playCalls, 0);

    await service.dispose();
  });

  test('stops after 3 consecutive failures and keeps the failing track selected',
      () async {
    final tracks = [for (var i = 1; i <= 5; i++) _track('1_$i')];
    final downloads = FakeDownloads(
      failIds: {for (final t in tracks) t.id},
    );
    final service =
        PlayerService(downloads, FakeRepo(), player: FakeAudioPlayer());

    await service.playQueue(tracks);

    expect(downloads.streamStarts, 3, reason: 'playback must not march through the queue');
    expect(service.snapshot.index, 2, reason: 'the third failing track stays selected');
    expect(service.snapshot.lastError, startsWith("Couldn't download:"));
    expect(service.snapshot.buffering, isFalse);

    await service.dispose();
  });
  test('sleep stop: the flag pauses at the end of the track and clears itself',
      () async {
    final states = StreamController<ProcessingState>.broadcast();
    addTearDown(states.close);
    final player = CompletingAudioPlayer(states.stream);
    final service = PlayerService(FakeDownloads(), FakeRepo(), player: player);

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
  });

  group('download ahead', () {
    List<Track> fiveTracks({String? onDiskId}) => [
          for (var i = 1; i <= 5; i++)
            _track('1_$i',
                localPath: '1_$i' == onDiskId ? audioFile.path : null),
        ];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
    });

    test('prefetches the next N tracks in order, one at a time', () async {
      await DownloadAheadPrefs.set(3);
      final downloads = RecordingDownloads();
      final service =
          PlayerService(downloads, FakeRepo(), player: FakeAudioPlayer());

      await service.playQueue(fiveTracks());
      await _settle(downloads, 3);

      expect(downloads.ensured, ['1_2', '1_3', '1_4']);
      await service.dispose();
    });

    test('follows the play order with shuffle on', () async {
      await DownloadAheadPrefs.set(3);
      final downloads = RecordingDownloads();
      final service =
          PlayerService(downloads, FakeRepo(), player: FakeAudioPlayer());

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
      final service =
          PlayerService(downloads, FakeRepo(), player: FakeAudioPlayer());

      await service.playQueue(fiveTracks(onDiskId: '1_2'));
      await _settle(downloads, 2);

      expect(downloads.ensured, ['1_3', '1_4']);
      await service.dispose();
    });

    test('restarts the chain when the current track changes', () async {
      await DownloadAheadPrefs.set(2);
      final downloads = RecordingDownloads();
      final service =
          PlayerService(downloads, FakeRepo(), player: FakeAudioPlayer());

      await service.playQueue(fiveTracks());
      await _settle(downloads, 2);
      expect(downloads.ensured, ['1_2', '1_3']);

      downloads.ensured.clear();
      await service.skipTo(2);
      await _settle(downloads, 2);

      expect(downloads.ensured, ['1_4', '1_5']);
      await service.dispose();
    });

    test('a failed prefetch is logged and the chain goes on', () async {
      await DownloadAheadPrefs.set(3);
      final downloads = RecordingDownloads(failIds: {'1_2'});
      final service =
          PlayerService(downloads, FakeRepo(), player: FakeAudioPlayer());

      await service.playQueue(fiveTracks());
      await _settle(downloads, 3);

      expect(downloads.ensured, ['1_2', '1_3', '1_4']);
      expect(service.snapshot.lastError, isNull);
      await service.dispose();
    });

    test('off prefetches nothing', () async {
      await DownloadAheadPrefs.set(0);
      final downloads = RecordingDownloads();
      final service =
          PlayerService(downloads, FakeRepo(), player: FakeAudioPlayer());

      await service.playQueue(fiveTracks());
      await _settle(downloads, 0);

      expect(downloads.ensured, isEmpty);
      await service.dispose();
    });
  });
}
