import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/widget/widget_bridge.dart';

Track _track({String id = '1_2', String? coverPath}) => Track(
  id: id,
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-$id',
  title: 'Song $id',
  artist: 'Artist $id',
  album: 'Album',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'song.mp3',
  coverPath: coverPath,
  dateAdded: DateTime(2024),
);

class _FakeSink extends WidgetData {
  final pushes = <Map<String, Object>>[];
  bool fail = false;

  @override
  Future<void> save({
    required String title,
    required String artist,
    required String cover,
    required bool playing,
  }) async {
    if (fail) throw StateError('no widget placed');
    pushes.add({
      'title': title,
      'artist': artist,
      'cover': cover,
      'playing': playing,
    });
  }
}

class _FakePlayer extends Fake implements PlayerService {
  final controller = StreamController<PlayerSnapshot>();

  @override
  Stream<PlayerSnapshot> get snapshots => controller.stream;
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late _FakePlayer player;
  late _FakeSink sink;
  late WidgetBridge bridge;

  setUp(() async {
    player = _FakePlayer();
    sink = _FakeSink();
    bridge = WidgetBridge(player, sink: sink, enabled: true);
    await bridge.start();
  });

  tearDown(() async {
    await bridge.dispose();
    unawaited(player.controller.close());
  });

  test('idle snapshots before any track write nothing', () async {
    player.controller.add(const PlayerSnapshot());
    await _settle();
    expect(sink.pushes, isEmpty);
  });

  test('a track writes its title, artist, cover and playing state', () async {
    player.controller.add(
      PlayerSnapshot(queue: [_track(coverPath: '/c.jpg')], index: 0, playing: true),
    );
    await _settle();
    expect(sink.pushes, hasLength(1));
    expect(sink.pushes.single, {
      'title': 'Song 1_2',
      'artist': 'Artist 1_2',
      'cover': '/c.jpg',
      'playing': true,
    });
  });

  test('position ticks with the same track and state do not write', () async {
    final s = PlayerSnapshot(queue: [_track()], index: 0, playing: true);
    player.controller.add(s);
    player.controller.add(
      PlayerSnapshot(
        queue: s.queue,
        index: 0,
        playing: true,
        position: const Duration(seconds: 5),
      ),
    );
    await _settle();
    expect(sink.pushes, hasLength(1));
  });

  test('a change of playing state writes again', () async {
    final q = [_track()];
    player.controller.add(PlayerSnapshot(queue: q, index: 0, playing: true));
    player.controller.add(PlayerSnapshot(queue: q, index: 0, playing: false));
    await _settle();
    expect(sink.pushes.map((p) => p['playing']), [true, false]);
  });

  test('a change of track writes again', () async {
    player.controller.add(PlayerSnapshot(queue: [_track()], index: 0, playing: true));
    player.controller.add(
      PlayerSnapshot(queue: [_track(), _track(id: '9_9')], index: 1, playing: true),
    );
    await _settle();
    expect(sink.pushes, hasLength(2));
    expect(sink.pushes.last['title'], 'Song 9_9');
  });

  test('going idle after a track shows the placeholder', () async {
    player.controller.add(PlayerSnapshot(queue: [_track()], index: 0, playing: true));
    player.controller.add(const PlayerSnapshot());
    await _settle();
    expect(sink.pushes.last, {
      'title': 'TG Music',
      'artist': 'Nothing playing',
      'cover': '',
      'playing': false,
    });
  });

  test('sink errors are swallowed and later updates still write', () async {
    sink.fail = true;
    player.controller.add(PlayerSnapshot(queue: [_track()], index: 0, playing: true));
    await _settle();
    expect(sink.pushes, isEmpty);

    sink.fail = false;
    player.controller.add(PlayerSnapshot(queue: [_track()], index: 0, playing: false));
    await _settle();
    expect(sink.pushes, hasLength(1));
  });

  test('disabled bridge (not Android) never listens or writes', () async {
    final off = _FakePlayer();
    final offSink = _FakeSink();
    final disabled = WidgetBridge(off, sink: offSink, enabled: false);
    await disabled.start();
    off.controller.add(PlayerSnapshot(queue: [_track()], index: 0, playing: true));
    await _settle();
    expect(offSink.pushes, isEmpty);
    await disabled.dispose();
    unawaited(off.controller.close());
  });
}
