import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/audio_handler.dart';
import 'package:tg_music/player/player_service.dart';

Track _track({
  Duration duration = const Duration(minutes: 3, seconds: 5),
  String? coverPath,
}) => Track(
  id: '1_2',
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-1',
  title: 'Fake Song',
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: duration,
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'fake.mp3',
  coverPath: coverPath,
  dateAdded: DateTime(2024),
);

void main() {
  group('mediaItemFromTrack', () {
    test('maps the track fields', () {
      final item = mediaItemFromTrack(_track(coverPath: '/data/cover.jpg'));

      expect(item.id, '1_2');
      expect(item.title, 'Fake Song');
      expect(item.artist, 'Fake Artist');
      expect(item.album, 'Fake Album');
      expect(item.duration, const Duration(minutes: 3, seconds: 5));
      expect(item.artUri, Uri.file('/data/cover.jpg'));
    });

    test('leaves duration and artUri unset when unknown', () {
      final item = mediaItemFromTrack(_track(duration: Duration.zero));

      expect(item.duration, isNull);
      expect(item.artUri, isNull);
    });
  });

  group('sameShownItem', () {
    test(
      'a cover found later counts as a change (MediaItem == is id only)',
      () {
        const a = MediaItem(id: 't1', title: 'Song');
        final b = MediaItem(
          id: 't1',
          title: 'Song',
          artUri: Uri.file('/covers/t1.jpg'),
        );
        expect(a == b, isTrue); // audio_service's own equality misses it
        expect(sameShownItem(a, b), isFalse);
        expect(sameShownItem(b, b.copyWith()), isTrue);
        expect(sameShownItem(null, null), isTrue);
        expect(sameShownItem(a, null), isFalse);
      },
    );
  });

  group('coverUri', () {
    test('Android: covers go out through the content provider', () {
      expect(
        coverUri(
          '/data/user/0/x/files/covers/abc_12.jpg',
          android: true,
        ).toString(),
        'content://$coverAuthority/abc_12.jpg',
      );
      final item = mediaItemFromTrack(
        _track(coverPath: '/data/files/covers/c.jpg'),
        android: true,
      );
      expect(item.artUri.toString(), 'content://$coverAuthority/c.jpg');
    });

    test('other folders and platforms keep the file path', () {
      expect(
        coverUri('/data/other/c.jpg', android: true),
        Uri.file('/data/other/c.jpg'),
      );
      expect(
        coverUri('/data/covers/c.jpg', android: false),
        Uri.file('/data/covers/c.jpg'),
      );
    });
  });

  group('buildControls', () {
    List<String?> names(List<MediaControl> c) => [
      for (final x in c) x.customAction?.name ?? x.label,
    ];

    test('transport first, then like, shuffle, repeat', () {
      final c = buildControls(
        playing: true,
        liked: false,
        shuffle: false,
        repeat: RepeatMode.off,
      );
      expect(c.take(3).toList(), [
        MediaControl.skipToPrevious,
        MediaControl.pause,
        MediaControl.skipToNext,
      ]);
      expect(names(c).skip(3), [likeAction, shuffleAction, repeatAction]);
      expect(compactActionIndices, [0, 1, 2]);
    });

    test('icons follow like, shuffle and repeat state', () {
      String icon(List<MediaControl> c, String n) =>
          c.firstWhere((x) => x.customAction?.name == n).androidIcon;
      var c = buildControls(
        playing: false,
        liked: true,
        shuffle: true,
        repeat: RepeatMode.all,
      );
      expect(c[1], MediaControl.play);
      expect(icon(c, likeAction), 'drawable/notif_like_on');
      expect(icon(c, shuffleAction), 'drawable/notif_shuffle_on');
      expect(icon(c, repeatAction), 'drawable/notif_repeat_all');
      c = buildControls(
        playing: false,
        liked: false,
        shuffle: false,
        repeat: RepeatMode.one,
      );
      expect(icon(c, likeAction), 'drawable/notif_like_off');
      expect(icon(c, shuffleAction), 'drawable/notif_shuffle_off');
      expect(icon(c, repeatAction), 'drawable/notif_repeat_one');
      c = buildControls(
        playing: false,
        liked: false,
        shuffle: false,
        repeat: RepeatMode.off,
      );
      expect(icon(c, repeatAction), 'drawable/notif_repeat_off');
    });

    test('like is hidden when the song cannot be liked', () {
      final c = buildControls(
        playing: true,
        liked: null,
        shuffle: false,
        repeat: RepeatMode.off,
      );
      expect(c.where((x) => x.customAction?.name == likeAction), isEmpty);
      expect(c, hasLength(5));
    });
  });

  group('TgAudioHandler custom actions', () {
    late StreamController<PlayerSnapshot> snaps;
    late StreamController<void> likes;
    late PlayerSnapshot snap;
    late bool? stored;
    var shuffleCalls = <bool>[];
    var cycles = 0;
    var setLikedCalls = <bool>[];
    late TgAudioHandler handler;

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    void push(PlayerSnapshot s) {
      snap = s;
      snaps.add(s);
    }

    PlayerSnapshot snapOf(Track t, {bool shuffle = false, RepeatMode? r}) =>
        PlayerSnapshot(
          queue: [t],
          index: 0,
          shuffle: shuffle,
          repeat: r ?? RepeatMode.off,
        );

    List<String> custom() => [
      for (final c in handler.playbackState.value.controls)
        if (c.customAction != null) c.androidIcon,
    ];

    setUp(() {
      snaps = StreamController<PlayerSnapshot>.broadcast();
      likes = StreamController<void>.broadcast();
      snap = const PlayerSnapshot();
      stored = false;
      shuffleCalls = [];
      cycles = 0;
      setLikedCalls = [];
      Future<void> noop() async {}
      handler = TgAudioHandler.withPort(
        HandlerPort(
          snapshots: snaps.stream,
          snapshot: () => snap,
          play: noop,
          pause: noop,
          seek: (_) async {},
          next: noop,
          previous: noop,
          skipTo: (_) async {},
          setShuffle: shuffleCalls.add,
          cycleRepeat: () {
            cycles++;
            snap = PlayerSnapshot(
              queue: snap.queue,
              index: snap.index,
              shuffle: snap.shuffle,
              repeat: RepeatMode.values[(snap.repeat.index + 1) % 3],
            );
            snaps.add(snap);
          },
          isLiked: (_) async => stored,
          setLiked: (_, v) async {
            setLikedCalls.add(v);
            stored = v;
          },
          likeChanges: likes.stream,
        ),
      );
    });

    test('the lock-screen state carries the main speed (AM-23)', () async {
      push(const PlayerSnapshot(speed: 1.25));
      await settle();
      expect(handler.playbackState.value.speed, 1.25);
    });

    test('like toggles through the library and refreshes the icon', () async {
      push(snapOf(_track()));
      await settle();
      expect(custom().first, 'drawable/notif_like_off');

      await handler.customAction(likeAction);
      expect(setLikedCalls, [true]);
      expect(custom().first, 'drawable/notif_like_on');

      await handler.customAction(likeAction);
      expect(setLikedCalls, [true, false]);
      expect(custom().first, 'drawable/notif_like_off');
    });

    test('a like made in the app refreshes the notification', () async {
      push(snapOf(_track()));
      await settle();
      stored = true;
      likes.add(null);
      await settle();
      expect(custom().first, 'drawable/notif_like_on');
    });

    test('like is hidden for a song that cannot be liked', () async {
      stored = null;
      push(snapOf(_track()));
      await settle();
      expect(custom().where((i) => i.contains('like')), isEmpty);
      expect(custom(), hasLength(2));
    });

    test('shuffle and repeat actions drive the player', () async {
      push(snapOf(_track()));
      await settle();
      await handler.customAction(shuffleAction);
      expect(shuffleCalls, [true]);
      push(snapOf(_track(), shuffle: true));
      await handler.customAction(shuffleAction);
      expect(shuffleCalls, [true, false]);

      await handler.customAction(repeatAction);
      expect(custom().last, 'drawable/notif_repeat_all');
      await handler.customAction(repeatAction);
      expect(custom().last, 'drawable/notif_repeat_one');
      await handler.customAction(repeatAction);
      expect(custom().last, 'drawable/notif_repeat_off');
      expect(cycles, 3);
    });
  });
}
