import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/preview_player.dart';
import 'package:tg_music/player/stereo_pan.dart';

import 'player_service_test.dart'
    show FakeAudioPlayer, FakeDownloads, FakeRepo;

/// Main player fake that records volume and seeks.
class VolumeAudioPlayer extends FakeAudioPlayer {
  final List<double> volumes = [];
  final List<Duration> seeks = [];

  double get lastVolume => volumes.isEmpty ? 1.0 : volumes.last;

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (position != null) seeks.add(position);
  }

  @override
  String? get playerId => 'main-id';
}

/// A preview player that only records what it is told.
class FakeVoice implements PreviewVoice {
  FakeVoice(this.track);
  Track? track;
  Duration playedFor = Duration.zero;
  final List<double> volumes = [];
  final List<double> pans = [];
  bool released = false;
  bool started = false;

  @override
  Future<void> start(Track t) async {
    track = t;
    started = true;
  }

  @override
  Duration get position => playedFor;

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  void setPan(double balance) => pans.add(balance);

  @override
  Future<void> release() async => released = true;
}

Track _track(String id, String path) => Track(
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
  localPath: path,
  dateAdded: DateTime(2024),
);

void main() {
  late File file;
  late VolumeAudioPlayer main;
  late PlayerService service;
  late List<FakeVoice> voices;
  var created = false;

  setUpAll(() {
    file = File(
      '${Directory.systemTemp.path}/tg_swipe_preview_${DateTime.now().microsecondsSinceEpoch}.mp3',
    )..writeAsBytesSync(List<int>.filled(64, 0));
  });
  tearDownAll(() {
    if (file.existsSync()) file.deleteSync();
  });

  /// A queue of three with the middle track current.
  Future<void> start({int index = 1}) async {
    created = true;
    SharedPreferences.setMockInitialValues({});
    PreviewPrefs.enabled = true;
    StereoPan.debugReset();
    main = VolumeAudioPlayer();
    voices = [];
    service = PlayerService(
      FakeDownloads(),
      FakeRepo(),
      player: main,
      previewFactory: () {
        final v = FakeVoice(null);
        voices.add(v);
        return v;
      },
    );
    await service.playQueue([
      _track('1_1', file.path),
      _track('1_2', file.path),
      _track('1_3', file.path),
    ], startIndex: index);
    main.volumes.clear();
  }

  tearDown(() async {
    if (created) await service.dispose();
    created = false;
    PreviewPrefs.enabled = true;
    StereoPan.debugReset();
  });

  group('SwipeMix', () {
    test('main fades out while the preview fades in', () {
      expect(SwipeMix.mainVolume(0), 1.0);
      expect(SwipeMix.previewVolume(0), 0.0);
      expect(SwipeMix.mainVolume(-0.25), closeTo(0.75, 1e-9));
      expect(SwipeMix.previewVolume(-0.25), closeTo(0.25, 1e-9));
      expect(SwipeMix.mainVolume(1), 0.0);
      expect(SwipeMix.previewVolume(1), 1.0);
      // Beyond the width it stays clamped.
      expect(SwipeMix.mainVolume(1.7), 0.0);
      expect(SwipeMix.previewVolume(-1.7), 1.0);
    });

    test('volumes always sum to 1', () {
      for (final dx in [-1.0, -0.6, -0.1, 0.0, 0.3, 0.9]) {
        expect(SwipeMix.mainVolume(dx) + SwipeMix.previewVolume(dx), 1.0);
      }
    });

    test('preview pans in from the opposite side and centres at the end', () {
      // Dragging left: the preview starts on the right.
      expect(SwipeMix.previewPan(-0.1), closeTo(0.9, 1e-9));
      expect(SwipeMix.previewPan(-0.5), closeTo(0.5, 1e-9));
      expect(SwipeMix.previewPan(-1), closeTo(0, 1e-9));
      // Dragging right: from the left.
      expect(SwipeMix.previewPan(0.1), closeTo(-0.9, 1e-9));
      expect(SwipeMix.previewPan(1), closeTo(0, 1e-9));
      expect(SwipeMix.previewPan(0), 0);
    });
  });

  group('PlayerService swipe preview', () {
    test('snapshot names the neighbours; none past the ends', () async {
      await start();
      expect(service.snapshot.nextTrack?.id, '1_3');
      expect(service.snapshot.previousTrack?.id, '1_1');
      await service.skipTo(0);
      expect(service.snapshot.previousTrack, isNull);
      expect(service.snapshot.nextTrack?.id, '1_2');
    });

    test('shuffle: the neighbour is the next in play order', () async {
      await start(index: 0);
      service.setShuffle(true);
      final next = service.snapshot.nextTrack;
      expect(next, isNotNull);
      expect(service.snapshot.previousTrack, isNull);
      await service.next();
      expect(service.snapshot.current?.id, next!.id);
    });

    test('preview starts past 8% and mixes volume and pan', () async {
      await start();
      service.swipePreviewUpdate(-0.05);
      expect(voices, isEmpty);
      expect(main.lastVolume, closeTo(0.95, 1e-9));

      service.swipePreviewUpdate(-0.2);
      await pumpEventQueue();
      expect(voices, hasLength(1));
      expect(voices.single.track?.id, '1_3'); // dragging left = next
      expect(main.lastVolume, closeTo(0.8, 1e-9));
      expect(voices.single.volumes.last, closeTo(0.2, 1e-9));
      expect(voices.single.pans.last, closeTo(0.8, 1e-9));

      service.swipePreviewUpdate(-0.5);
      expect(main.lastVolume, closeTo(0.5, 1e-9));
      expect(voices.single.volumes.last, closeTo(0.5, 1e-9));
      expect(voices.single.pans.last, closeTo(0.5, 1e-9));
      expect(voices, hasLength(1));
    });

    test('dragging right previews the previous track', () async {
      await start();
      service.swipePreviewUpdate(0.3);
      await pumpEventQueue();
      expect(voices.single.track?.id, '1_1');
      expect(voices.single.pans.last, closeTo(-0.7, 1e-9));
    });

    test('flipping direction swaps the preview', () async {
      await start();
      service.swipePreviewUpdate(-0.3);
      await pumpEventQueue();
      service.swipePreviewUpdate(0.3);
      await pumpEventQueue();
      expect(voices, hasLength(2));
      expect(voices[0].released, isTrue);
      expect(voices[1].track?.id, '1_1');
    });

    test('no neighbour that way: no preview, main untouched', () async {
      await start(index: 0);
      service.swipePreviewUpdate(0.5); // no previous at index 0
      await pumpEventQueue();
      expect(voices, isEmpty);
      expect(main.lastVolume, 1.0);
    });

    test('setting off: only the visual preview, no sound change', () async {
      await start();
      PreviewPrefs.enabled = false;
      service.swipePreviewUpdate(-0.6);
      await pumpEventQueue();
      expect(voices, isEmpty);
      expect(main.lastVolume, 1.0);
    });

    test('the sleep timer volume multiplies in', () async {
      await start();
      await service.setVolume(0.5);
      service.swipePreviewUpdate(-0.4);
      await pumpEventQueue();
      expect(main.lastVolume, closeTo(0.5 * 0.6, 1e-9));
      expect(voices.single.volumes.last, closeTo(0.4 * 0.5, 1e-9));
    });

    test('spring-back (offset returns to 0) restores neutral', () async {
      await start();
      service.swipePreviewUpdate(-0.5);
      await pumpEventQueue();
      service.swipePreviewUpdate(-0.03); // below the stop threshold
      expect(voices.single.released, isTrue);
      service.swipePreviewUpdate(0);
      expect(main.lastVolume, 1.0);
      expect(service.previewing, isFalse);
      expect(voices.single.pans.last, 0);
    });

    test('cancel / dispose / route pop (swipePreviewEnd) restores neutral',
        () async {
      await start();
      service.swipePreviewUpdate(-0.7);
      await pumpEventQueue();
      expect(service.previewing, isTrue);
      service.swipePreviewEnd();
      expect(main.lastVolume, 1.0);
      expect(voices.single.released, isTrue);
      expect(voices.single.pans.last, 0);
      expect(service.previewing, isFalse);
      // Idempotent.
      service.swipePreviewEnd();
      expect(main.lastVolume, 1.0);
    });

    test('commit after a long preview continues from its position', () async {
      await start();
      service.swipePreviewUpdate(-0.4);
      await pumpEventQueue();
      voices.single.playedFor = const Duration(seconds: 2);
      service.swipePreviewUpdate(-0.9);
      service.swipePreviewCommit();
      // The preview keeps sounding until the new track is loaded.
      expect(voices.single.released, isFalse);
      // The reset to 0 after the slide must not unmute the old track.
      service.swipePreviewUpdate(0);
      expect(main.lastVolume, closeTo(0.1, 1e-9));

      await service.next();
      expect(main.seeks, contains(const Duration(seconds: 2)));
      expect(voices.single.released, isTrue);
      expect(main.lastVolume, 1.0);
      expect(service.previewing, isFalse);
      expect(service.snapshot.current?.id, '1_3');
    });

    test('commit after a short preview starts the track from the top',
        () async {
      await start();
      service.swipePreviewUpdate(-0.4);
      await pumpEventQueue();
      voices.single.playedFor = const Duration(milliseconds: 400);
      service.swipePreviewCommit();
      expect(voices.single.released, isTrue);
      await service.next();
      expect(main.seeks, isEmpty);
      expect(main.lastVolume, 1.0);
      expect(service.previewing, isFalse);
    });

    test('a commit that skips nothing is undone by swipePreviewEnd',
        () async {
      await start();
      service.swipePreviewUpdate(-0.5);
      await pumpEventQueue();
      service.swipePreviewCommit();
      service.swipePreviewUpdate(-1);
      expect(main.lastVolume, 0.0);
      service.swipePreviewEnd();
      expect(main.lastVolume, 1.0);
      expect(voices.single.released, isTrue);
    });

    test('a failing preview is dropped without touching the main player',
        () async {
      await start();
      service.dispose();
      main = VolumeAudioPlayer();
      service = PlayerService(
        FakeDownloads(),
        FakeRepo(),
        player: main,
        previewFactory: () => throw StateError('no preview player'),
      );
      await service.playQueue([
        _track('1_1', file.path),
        _track('1_2', file.path),
      ]);
      service.swipePreviewUpdate(-0.5);
      await pumpEventQueue();
      expect(service.snapshot.current?.id, '1_1');
    });
  });
}
