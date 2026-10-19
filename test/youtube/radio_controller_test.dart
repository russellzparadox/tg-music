import 'package:flutter_test/flutter_test.dart';

import '../support/fake_yt_api.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';
import 'package:tg_music/youtube/radio_controller.dart';

/// InnerTube fake: radio pages are scripted per call.
class _Api extends YtMusicApi {
  _Api({this.first = const YtRadio(), this.pages = const []})
    : super(client: offlineInnertubeClient());

  final YtRadio first;
  final List<YtRadio> pages;
  final nextCalls = <String>[];
  final continuationCalls = <String>[];

  @override
  Future<YtRadio> next(String videoId, {String? playlistId}) async {
    nextCalls.add(videoId);
    return first;
  }

  @override
  Future<YtRadio> nextContinuation(String continuation) async {
    continuationCalls.add(continuation);
    return pages.isEmpty ? const YtRadio() : pages.removeAt(0);
  }
}

YtSong _s(String id) => YtSong(videoId: id, title: 'Song $id');

Track _yt(String id) => Track.fromYtSong(_s(id));

Track _telegram(String id) => Track(
  id: '1_$id',
  chatId: 1,
  messageId: 1,
  fileId: 1,
  remoteUniqueId: 'r$id',
  title: 'T',
  duration: Duration.zero,
  fileSize: 10,
  mimeType: 'audio/mpeg',
  fileName: 'a.mp3',
  dateAdded: DateTime(2024),
);

void main() {
  late List<Track> played;
  late List<Track> added;
  late bool autoplay;

  YtRadioController controller(YtMusicApi api) => YtRadioController(
    api: api,
    addToQueue: added.addAll,
    playQueue: (tracks) async => played = tracks,
    autoplay: () => autoplay,
  );

  setUp(() {
    played = [];
    added = [];
    autoplay = true;
  });

  group('start radio', () {
    test('fills the queue with the seed followed by the radio songs', () async {
      final api = _Api(
        first: YtRadio(
          songs: [_s('a1'), _s('a2'), _s('a1')],
          continuation: 'c1',
        ),
      );
      final radio = controller(api);

      final queue = await radio.startRadio(_yt('seed1'));

      expect(api.nextCalls, ['seed1']);
      expect(queue.map((t) => t.id), ['yt_seed1', 'yt_a1', 'yt_a2']);
      expect(played.map((t) => t.id), queue.map((t) => t.id));
    });

    test('an empty radio plays the seed alone', () async {
      final radio = controller(_Api());
      final queue = await radio.startRadio(_yt('seed1'));
      expect(queue.map((t) => t.id), ['yt_seed1']);
    });

    test(
      'a failed radio request propagates and leaves the queue alone',
      () async {
        final api = _ThrowingApi();
        final radio = controller(api);

        await expectLater(
          radio.startRadio(_yt('seed1')),
          throwsA(isA<YtException>()),
        );
        expect(played, isEmpty);
        expect(radio.busy, isFalse);
      },
    );
  });

  group('extend when the queue runs low', () {
    test('within two songs of the end, the next page is added', () async {
      final api = _Api(
        first: YtRadio(songs: [_s('a1')], continuation: 'c1'),
        pages: [
          YtRadio(songs: [_s('b1'), _s('b2')], continuation: 'c2'),
        ],
      );
      final radio = controller(api);
      final queue = await radio.startRadio(_yt('seed1'));

      await radio.onQueueChanged(queue: queue, upcomingCount: 1);

      expect(api.continuationCalls, ['c1']);
      expect(added.map((t) => t.id), ['yt_b1', 'yt_b2']);
    });

    test(
      'the continuation chains: each page asks with the last token',
      () async {
        final api = _Api(
          first: YtRadio(songs: [_s('a1')], continuation: 'c1'),
          pages: [
            YtRadio(songs: [_s('b1')], continuation: 'c2'),
            YtRadio(songs: [_s('c1x')], continuation: 'c3'),
          ],
        );
        final radio = controller(api);
        var queue = await radio.startRadio(_yt('seed1'));

        await radio.onQueueChanged(queue: queue, upcomingCount: 0);
        queue = [...queue, ...added];
        added.clear();
        await radio.onQueueChanged(queue: queue, upcomingCount: 0);

        expect(api.continuationCalls, ['c1', 'c2']);
        expect(added.map((t) => t.id), ['yt_c1x']);
      },
    );

    test('more than two songs left: nothing is requested', () async {
      final api = _Api(
        first: YtRadio(songs: [_s('a1')], continuation: 'c1'),
      );
      final radio = controller(api);
      final queue = await radio.startRadio(_yt('seed1'));

      await radio.onQueueChanged(queue: queue, upcomingCount: 3);

      expect(api.continuationCalls, isEmpty);
      expect(api.nextCalls, ['seed1'], reason: 'only the start call');
    });

    test('a queue that ends in a telegram song is not extended', () async {
      final api = _Api(
        first: YtRadio(songs: [_s('a1')], continuation: 'c1'),
      );
      final radio = controller(api);

      await radio.onQueueChanged(
        queue: [_yt('x1'), _telegram('2')],
        upcomingCount: 0,
      );

      expect(api.nextCalls, isEmpty);
      expect(api.continuationCalls, isEmpty);
    });

    test('autoplay off: nothing is requested', () async {
      autoplay = false;
      final api = _Api(
        first: YtRadio(songs: [_s('a1')], continuation: 'c1'),
      );
      final radio = controller(api);

      await radio.onQueueChanged(queue: [_yt('x1')], upcomingCount: 0);

      expect(api.nextCalls, isEmpty);
    });

    test(
      'a queue state is tried once: position ticks do not repeat it',
      () async {
        final api = _Api(first: const YtRadio());
        final radio = controller(api);
        final queue = [_yt('x1')];

        await radio.onQueueChanged(queue: queue, upcomingCount: 0);
        await radio.onQueueChanged(queue: queue, upcomingCount: 0);
        await radio.onQueueChanged(queue: queue, upcomingCount: 0);

        expect(api.nextCalls, ['x1'], reason: 'one attempt for this queue');
      },
    );

    test(
      'without a saved continuation, a fresh radio starts from the last song',
      () async {
        final api = _Api(first: YtRadio(songs: [_s('n1')]));
        final radio = controller(api);

        await radio.onQueueChanged(queue: [_yt('x1')], upcomingCount: 0);

        expect(api.nextCalls, ['x1']);
        expect(added.map((t) => t.id), ['yt_n1']);
      },
    );

    test('songs already in the queue are not added twice', () async {
      final api = _Api(first: YtRadio(songs: [_s('x1'), _s('n1')]));
      final radio = controller(api);

      await radio.onQueueChanged(
        queue: [_yt('x1'), _yt('y2')],
        upcomingCount: 0,
      );

      expect(added.map((t) => t.id), ['yt_n1']);
    });

    test('needsMore is pure and follows the rules', () {
      expect(
        YtRadioController.needsMore(
          upcomingCount: 2,
          lastTrack: _yt('a'),
          autoplay: true,
        ),
        isTrue,
      );
      expect(
        YtRadioController.needsMore(
          upcomingCount: 3,
          lastTrack: _yt('a'),
          autoplay: true,
        ),
        isFalse,
      );
      expect(
        YtRadioController.needsMore(
          upcomingCount: 0,
          lastTrack: _telegram('1'),
          autoplay: true,
        ),
        isFalse,
      );
      expect(
        YtRadioController.needsMore(
          upcomingCount: 0,
          lastTrack: _yt('a'),
          autoplay: false,
        ),
        isFalse,
      );
    });
  });
}

class _ThrowingApi extends YtMusicApi {
  _ThrowingApi() : super(client: offlineInnertubeClient());

  @override
  Future<YtRadio> next(String videoId, {String? playlistId}) async =>
      throw YtException(YtMessages.offline, network: true, retryable: true);
}
