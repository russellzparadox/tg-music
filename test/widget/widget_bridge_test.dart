import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/widget/widget_bridge.dart';

Track _track({String id = '1_2', String? coverPath, bool favorite = false}) =>
    Track(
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
      favorite: favorite,
      dateAdded: DateTime(2024),
    );

class _FakeSink extends WidgetData {
  final pushes = <Map<String, Object>>[];
  bool fail = false;

  @override
  Future<void> save(Map<String, Object> values) async {
    if (fail) throw StateError('no widget placed');
    pushes.add(Map.of(values));
  }
}

class _FakePlayer extends Fake implements PlayerService {
  final controller = StreamController<PlayerSnapshot>(sync: true);

  @override
  Stream<PlayerSnapshot> get snapshots => controller.stream;
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

PlayerSnapshot _snap(
  List<Track> q, {
  int index = 0,
  bool playing = true,
  int posMs = 0,
  bool shuffle = false,
  RepeatMode repeat = RepeatMode.off,
}) => PlayerSnapshot(
  queue: q,
  index: index,
  playing: playing,
  position: Duration(milliseconds: posMs),
  duration: const Duration(minutes: 3),
  shuffle: shuffle,
  repeat: repeat,
);

void main() {
  late _FakePlayer player;
  late _FakeSink sink;
  late WidgetBridge bridge;
  var clock = DateTime.utc(2025, 1, 1, 12);
  final favs = <String, bool>{};
  final changes = StreamController<void>.broadcast();

  void advance(Duration d) => clock = clock.add(d);

  setUp(() async {
    clock = DateTime.utc(2025, 1, 1, 12);
    favs.clear();
    player = _FakePlayer();
    sink = _FakeSink();
    bridge = WidgetBridge(
      player,
      sink: sink,
      enabled: true,
      now: () => clock,
      favoriteLookup: (id) async => favs[id] ?? false,
      libraryChanges: changes.stream,
    );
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

  test('a track writes every key the native side reads', () async {
    player.controller.add(
      _snap(
        [_track(coverPath: '/c.jpg'), _track(id: '5_5'), _track(id: '6_6')],
        posMs: 42000,
        shuffle: true,
        repeat: RepeatMode.all,
      ),
    );
    await _settle();
    expect(sink.pushes, hasLength(1));
    expect(sink.pushes.single, {
      'title': 'Song 1_2',
      'artist': 'Artist 1_2',
      'cover': '/c.jpg',
      'trackId': '1_2',
      'playing': true,
      'pos': 42000,
      'dur': 180000,
      'stamp': clock.millisecondsSinceEpoch,
      'fav': false,
      'shuffle': true,
      'repeat': 1,
      'style': 'apple',
      'theme': 'system',
      'accent_light': 0,
      'accent_dark': 0,
      'up_n': 2,
      'up_title_0': 'Song 5_5',
      'up_artist_0': 'Artist 5_5',
      'up_id_0': '5_5',
      'up_title_1': 'Song 6_6',
      'up_artist_1': 'Artist 6_6',
      'up_id_1': '6_6',
    });
  });

  test('up next is capped at three songs', () async {
    final q = [for (var i = 0; i < 8; i++) _track(id: '1_$i')];
    player.controller.add(_snap(q));
    await _settle();
    expect(sink.pushes.single['up_n'], 3);
    expect(sink.pushes.single.containsKey('up_title_3'), isFalse);
  });

  test('position ticks with the same state do not write', () async {
    final q = [_track()];
    player.controller.add(_snap(q));
    for (var i = 1; i <= 20; i++) {
      advance(const Duration(milliseconds: 200));
      player.controller.add(_snap(q, posMs: i * 200));
    }
    await _settle();
    expect(sink.pushes, hasLength(1));
  });

  test('while playing the position is re-written about every 20 s', () async {
    final q = [_track()];
    player.controller.add(_snap(q));
    var pos = 0;
    // Two minutes of 200 ms ticks.
    for (var i = 0; i < 600; i++) {
      advance(const Duration(milliseconds: 200));
      pos += 200;
      player.controller.add(_snap(q, posMs: pos));
    }
    await _settle();
    // One initial write plus a heartbeat every 20 s: 120 s -> 6.
    expect(sink.pushes, hasLength(7));
    expect(sink.pushes.last['pos'], 120000);
  });

  test('a paused player is not re-written by the heartbeat', () async {
    final q = [_track()];
    player.controller.add(_snap(q, playing: false, posMs: 5000));
    for (var i = 0; i < 300; i++) {
      advance(const Duration(milliseconds: 200));
      player.controller.add(_snap(q, playing: false, posMs: 5000));
    }
    await _settle();
    expect(sink.pushes, hasLength(1));
  });

  test('a seek writes the new position', () async {
    final q = [_track()];
    player.controller.add(_snap(q, posMs: 1000));
    advance(const Duration(seconds: 2));
    player.controller.add(_snap(q, posMs: 3000)); // normal progress
    advance(const Duration(seconds: 2));
    player.controller.add(_snap(q, posMs: 90000)); // seek
    await _settle();
    expect(sink.pushes, hasLength(2));
    expect(sink.pushes.last['pos'], 90000);
  });

  test('scrubbing does not write more than once a second', () async {
    final q = [_track()];
    player.controller.add(_snap(q, posMs: 1000));
    for (var i = 0; i < 10; i++) {
      advance(const Duration(milliseconds: 100));
      player.controller.add(_snap(q, posMs: 20000 + i * 5000));
    }
    await _settle();
    expect(sink.pushes, hasLength(2));
  });

  test('a change of playing state writes again with the position', () async {
    final q = [_track()];
    player.controller.add(_snap(q));
    advance(const Duration(seconds: 4));
    player.controller.add(_snap(q, playing: false, posMs: 4000));
    await _settle();
    expect(sink.pushes.map((p) => p['playing']), [true, false]);
    expect(sink.pushes.last['pos'], 4000);
    expect(sink.pushes.last['stamp'], clock.millisecondsSinceEpoch);
  });

  test('a change of track writes again', () async {
    player.controller.add(_snap([_track()]));
    player.controller.add(_snap([_track(), _track(id: '9_9')], index: 1));
    await _settle();
    expect(sink.pushes, hasLength(2));
    expect(sink.pushes.last['title'], 'Song 9_9');
  });

  test('shuffle and repeat changes write', () async {
    final q = [_track()];
    player.controller.add(_snap(q));
    player.controller.add(_snap(q, shuffle: true));
    player.controller.add(_snap(q, shuffle: true, repeat: RepeatMode.one));
    await _settle();
    expect(sink.pushes, hasLength(3));
    expect(sink.pushes.last['shuffle'], true);
    expect(sink.pushes.last['repeat'], 2);
  });

  test(
    'the stored favourite flag wins over the queue copy and follows changes',
    () async {
      favs['1_2'] = true;
      player.controller.add(_snap([_track()]));
      await _settle();
      expect(sink.pushes.first['fav'], false);
      expect(sink.pushes.last['fav'], true);

      favs['1_2'] = false;
      changes.add(null);
      await _settle();
      expect(sink.pushes.last['fav'], false);
    },
  );

  test('appearance changes are written, also before any track', () async {
    bridge.setAppearance(style: 'material', theme: 'dark');
    await _settle();
    expect(sink.pushes.single, {
      'style': 'material',
      'theme': 'dark',
      'accent_light': 0,
      'accent_dark': 0,
    });

    player.controller.add(_snap([_track()]));
    await _settle();
    expect(sink.pushes.last['style'], 'material');
    expect(sink.pushes.last['theme'], 'dark');

    bridge.setAppearance(style: 'apple', theme: 'dark');
    await _settle();
    expect(sink.pushes.last['style'], 'apple');
  });

  test('going idle after a track shows the placeholder', () async {
    player.controller.add(_snap([_track()]));
    player.controller.add(const PlayerSnapshot());
    await _settle();
    final last = sink.pushes.last;
    expect(last['title'], 'TG Music');
    expect(last['artist'], 'Nothing playing');
    expect(last['cover'], '');
    expect(last['trackId'], '');
    expect(last['playing'], false);
    expect(last['up_n'], 0);
  });

  test('sink errors are swallowed and later updates still write', () async {
    sink.fail = true;
    player.controller.add(_snap([_track()]));
    await _settle();
    expect(sink.pushes, isEmpty);

    sink.fail = false;
    player.controller.add(_snap([_track()], playing: false));
    await _settle();
    expect(sink.pushes, hasLength(1));
  });

  test('disabled bridge (not Android) never listens or writes', () async {
    final off = _FakePlayer();
    final offSink = _FakeSink();
    final disabled = WidgetBridge(off, sink: offSink, enabled: false);
    await disabled.start();
    disabled.setAppearance(style: 'material', theme: 'dark');
    off.controller.add(_snap([_track()]));
    await _settle();
    expect(offSink.pushes, isEmpty);
    await disabled.dispose();
    unawaited(off.controller.close());
  });
}
