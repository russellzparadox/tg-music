import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/telegram/download_service.dart';

/// Fake AudioPlayer: records calls, emits no events. Unused members throw.
class FakeAudioPlayer implements AudioPlayer {
  int setSourceCalls = 0;
  int playCalls = 0;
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

/// Fake DownloadService: ensureLocal completes when [gate] is completed, or
/// fails for ids in [failIds].
class FakeDownloads implements DownloadService {
  FakeDownloads({this.gate, this.failIds = const {}});

  final Future<Track>? gate;
  final Set<String> failIds;
  int calls = 0;

  @override
  Future<Track> ensureLocal(Track track, {int priority = 32}) async {
    calls++;
    if (failIds.contains(track.id)) {
      throw StateError('no network for ${track.id}');
    }
    return gate!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeRepo implements LibraryRepository {
  @override
  Future<void> markPlayed(String trackId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

  test('playback starts after a download that finishes later', () async {
    final gate = Completer<Track>();
    final downloads = FakeDownloads(gate: gate.future);
    final player = FakeAudioPlayer();
    final service = PlayerService(downloads, FakeRepo(), player: player);

    final load = service.playQueue([_track('1_1')]);
    await pumpEventQueue();

    // Still downloading: nothing is set on the player and the UI is buffering.
    expect(player.setSourceCalls, 0);
    expect(player.playCalls, 0);
    expect(service.snapshot.buffering, isTrue);

    gate.complete(_track('1_1', localPath: audioFile.path));
    await load;

    expect(player.setSourceCalls, 1);
    expect(player.playCalls, 1, reason: 'playback must start without a second tap');
    expect(service.snapshot.buffering, isFalse);
    expect(service.snapshot.lastError, isNull);

    await service.dispose();
  });

  test('a pause during the download keeps the track loaded but idle', () async {
    final gate = Completer<Track>();
    final player = FakeAudioPlayer();
    final service = PlayerService(FakeDownloads(gate: gate.future), FakeRepo(),
        player: player);

    final load = service.playQueue([_track('1_1')]);
    await pumpEventQueue();
    await service.pause();

    gate.complete(_track('1_1', localPath: audioFile.path));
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

    expect(downloads.calls, 3, reason: 'playback must not march through the queue');
    expect(service.snapshot.index, 2, reason: 'the third failing track stays selected');
    expect(service.snapshot.lastError, startsWith("Couldn't download:"));
    expect(service.snapshot.buffering, isFalse);

    await service.dispose();
  });
}
