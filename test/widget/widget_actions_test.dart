import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/widget/widget_actions.dart';

Track _track(String id) => Track(
  id: id,
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-$id',
  title: 'Song $id',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'song.mp3',
  dateAdded: DateTime(2024),
);

class _FakePlayer extends Fake implements PlayerService {
  PlayerSnapshot snap = const PlayerSnapshot();
  final calls = <String>[];

  @override
  PlayerSnapshot get snapshot => snap;

  @override
  void setShuffle(bool on) => calls.add('shuffle:$on');

  @override
  void cycleRepeat() => calls.add('repeat');

  @override
  Future<void> skipTo(int index) async => calls.add('skip:$index');
}

void main() {
  late _FakePlayer player;
  late List<String> liked;
  late WidgetActions actions;

  setUp(() {
    player = _FakePlayer()
      ..snap = PlayerSnapshot(
        queue: [_track('a'), _track('b'), _track('c')],
        index: 0,
        playing: true,
      );
    liked = [];
    actions = WidgetActions(
      player,
      toggleFavorite: (t) async => liked.add(t.id),
      enabled: true,
    );
  });

  test('favorite toggles the current song', () async {
    expect(await actions.handle('favorite'), isTrue);
    expect(liked, ['a']);
  });

  test('shuffle flips and repeat cycles', () async {
    expect(await actions.handle('shuffle'), isTrue);
    expect(await actions.handle('repeat'), isTrue);
    expect(player.calls, ['shuffle:true', 'repeat']);
  });

  test('jump goes by track id, not by a stale index', () async {
    expect(await actions.handle('jump', trackId: 'c'), isTrue);
    expect(player.calls, ['skip:2']);
    expect(await actions.handle('jump', trackId: 'gone'), isFalse);
    expect(await actions.handle('jump'), isFalse);
  });

  test('nothing playing and unknown actions do nothing', () async {
    player.snap = const PlayerSnapshot();
    expect(await actions.handle('favorite'), isFalse);
    expect(await actions.handle('shuffle'), isFalse);
    expect(await actions.handle('bogus'), isFalse);
    expect(liked, isEmpty);
    expect(player.calls, isEmpty);
  });
}
