import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/models.dart';
import 'package:tg_music/youtube/stream_resolver.dart';

/// Scripted player: each call takes the next answer (or throws it).
class _FakePlayer implements YtPlayerSource {
  _FakePlayer(this.answers);

  final List<Object> answers;
  final calls = <String>[];

  /// When set, calls wait on this before answering (for concurrency tests).
  Completer<void>? gate;

  @override
  Future<YtPlayerResult> player(String videoId) async {
    calls.add(videoId);
    if (gate != null) await gate!.future;
    final next = answers.length == 1 ? answers.first : answers.removeAt(0);
    if (next is Exception) throw next;
    return next as YtPlayerResult;
  }
}

class _FakeFallback implements YtDecipherFallback {
  _FakeFallback({this.result, this.error});

  final YtResolvedStream? result;
  final Object? error;
  final calls = <String>[];

  @override
  Future<YtResolvedStream?> audioStream(String videoId) async {
    calls.add(videoId);
    if (error != null) throw error!;
    return result;
  }
}

YtStreamInfo _direct({
  DateTime? expiresAt,
  int itag = 251,
  String client = 'ANDROID_VR',
}) => YtStreamInfo(
  clientName: client,
  format: YtAudioFormat(
    itag: itag,
    mimeType: 'audio/webm; codecs="opus"',
    bitrate: 131072,
    url: 'https://rr1.googlevideo.com/videoplayback?itag=$itag',
    expiresAt: expiresAt,
  ),
);

void main() {
  late DateTime now;
  DateTime clock() => now;

  setUp(() {
    now = DateTime.utc(2026, 10, 19, 12);
  });

  group('caching', () {
    test('a direct stream is returned with its expiry and origin', () async {
      final expiry = now.add(const Duration(hours: 6));
      final player = _FakePlayer([_direct(expiresAt: expiry)]);
      final resolver = YtStreamResolver(player: player, clock: clock);

      final stream = await resolver.resolve('Kx9bT2mQe7A');

      expect(stream.url, contains('itag=251'));
      expect(stream.expiresAt, expiry);
      expect(stream.origin, YtStreamOrigin.androidVr);
      expect(stream.itag, 251);
      expect(stream.bitrate, 131072);
      expect(player.calls, ['Kx9bT2mQe7A']);
    });

    test('second resolve uses the cache', () async {
      final player = _FakePlayer([
        _direct(expiresAt: now.add(const Duration(hours: 6))),
      ]);
      final resolver = YtStreamResolver(player: player, clock: clock);

      final first = await resolver.resolve('Kx9bT2mQe7A');
      final second = await resolver.resolve('Kx9bT2mQe7A');

      expect(identical(first, second), isTrue);
      expect(player.calls, hasLength(1));
    });

    test('still cached just outside the 10-minute margin', () async {
      final expiry = now.add(const Duration(hours: 6));
      final player = _FakePlayer([
        _direct(expiresAt: expiry),
        _direct(expiresAt: expiry.add(const Duration(hours: 6))),
      ]);
      final resolver = YtStreamResolver(player: player, clock: clock);
      await resolver.resolve('Kx9bT2mQe7A');

      now = expiry.subtract(const Duration(minutes: 11));
      await resolver.resolve('Kx9bT2mQe7A');

      expect(player.calls, hasLength(1));
    });

    test('re-resolves within 10 minutes of expiry', () async {
      final expiry = now.add(const Duration(hours: 6));
      final player = _FakePlayer([
        _direct(expiresAt: expiry),
        _direct(expiresAt: expiry.add(const Duration(hours: 6)), itag: 140),
      ]);
      final resolver = YtStreamResolver(player: player, clock: clock);
      await resolver.resolve('Kx9bT2mQe7A');

      now = expiry.subtract(const Duration(minutes: 5));
      final fresh = await resolver.resolve('Kx9bT2mQe7A');

      expect(player.calls, hasLength(2));
      expect(fresh.itag, 140);
    });

    test(
      'invalidate drops the URL so the next resolve asks again (403 path)',
      () async {
        final player = _FakePlayer([
          _direct(expiresAt: now.add(const Duration(hours: 6))),
          _direct(expiresAt: now.add(const Duration(hours: 6)), itag: 140),
        ]);
        final resolver = YtStreamResolver(player: player, clock: clock);
        await resolver.resolve('Kx9bT2mQe7A');

        resolver.invalidate('Kx9bT2mQe7A');
        final after = await resolver.resolve('Kx9bT2mQe7A');

        expect(player.calls, hasLength(2));
        expect(after.itag, 140);
      },
    );

    test('invalidate only affects the given video', () async {
      final player = _FakePlayer([
        _direct(expiresAt: now.add(const Duration(hours: 6))),
        _direct(expiresAt: now.add(const Duration(hours: 6))),
      ]);
      final resolver = YtStreamResolver(player: player, clock: clock);
      await resolver.resolve('Kx9bT2mQe7A');
      await resolver.resolve('p3Lw8QzVn0E');

      resolver.invalidate('Kx9bT2mQe7A');
      await resolver.resolve('p3Lw8QzVn0E');

      expect(player.calls, ['Kx9bT2mQe7A', 'p3Lw8QzVn0E']);
    });

    test('forceRefresh asks again even when cached', () async {
      final player = _FakePlayer([
        _direct(expiresAt: now.add(const Duration(hours: 6))),
        _direct(expiresAt: now.add(const Duration(hours: 6)), itag: 140),
      ]);
      final resolver = YtStreamResolver(player: player, clock: clock);
      await resolver.resolve('Kx9bT2mQe7A');

      final forced = await resolver.resolve('Kx9bT2mQe7A', forceRefresh: true);
      expect(player.calls, hasLength(2));
      expect(forced.itag, 140);
    });

    test('a URL without expire is kept for the unknown-expiry TTL', () async {
      final player = _FakePlayer([_direct(), _direct(itag: 140)]);
      final resolver = YtStreamResolver(
        player: player,
        clock: clock,
        unknownExpiryTtl: const Duration(minutes: 30),
      );

      final first = await resolver.resolve('Kx9bT2mQe7A');
      expect(first.expiresAt, now.add(const Duration(minutes: 30)));

      // 30 min life minus the 10 min margin: usable at +15, not at +21.
      now = now.add(const Duration(minutes: 15));
      await resolver.resolve('Kx9bT2mQe7A');
      expect(player.calls, hasLength(1));

      now = now.add(const Duration(minutes: 6));
      await resolver.resolve('Kx9bT2mQe7A');
      expect(player.calls, hasLength(2));
    });

    test('concurrent resolves for one video share one player call', () async {
      final gate = Completer<void>();
      final player = _FakePlayer([
        _direct(expiresAt: now.add(const Duration(hours: 6))),
      ])..gate = gate;
      final resolver = YtStreamResolver(player: player, clock: clock);

      final a = resolver.resolve('Kx9bT2mQe7A');
      final b = resolver.resolve('Kx9bT2mQe7A');
      gate.complete();
      final results = await Future.wait([a, b]);

      expect(player.calls, hasLength(1));
      expect(identical(results[0], results[1]), isTrue);
    });

    test('a failed resolve is not cached', () async {
      final player = _FakePlayer([
        const YtException(YtMessages.offline, network: true, retryable: true),
        _direct(expiresAt: now.add(const Duration(hours: 6))),
      ]);
      final resolver = YtStreamResolver(player: player, clock: clock);

      await expectLater(
        resolver.resolve('Kx9bT2mQe7A'),
        throwsA(isA<YtException>()),
      );
      final stream = await resolver.resolve('Kx9bT2mQe7A');
      expect(stream.url, isNotEmpty);
      expect(player.calls, hasLength(2));
    });
  });

  group('fallback order', () {
    test(
      'direct URL from InnerTube: the decipher fallback is never used',
      () async {
        final fallback = _FakeFallback();
        final resolver = YtStreamResolver(
          player: _FakePlayer([
            _direct(expiresAt: now.add(const Duration(hours: 1))),
          ]),
          fallback: fallback,
          clock: clock,
        );
        await resolver.resolve('Kx9bT2mQe7A');
        expect(fallback.calls, isEmpty);
      },
    );

    test('ciphered-only from InnerTube: the fallback is used once, origin deciphered', () async {
      final expiry = now.add(const Duration(hours: 2));
      final player = _FakePlayer([
        const YtNeedsDecipher(clientName: 'IOS', itags: [251]),
      ]);
      final fallback = _FakeFallback(
        result: YtResolvedStream(
          videoId: 'Kx9bT2mQe7A',
          url: 'https://deciphered/x',
          origin: YtStreamOrigin.deciphered,
          expiresAt: expiry,
        ),
      );
      final resolver = YtStreamResolver(
        player: player,
        fallback: fallback,
        clock: clock,
      );

      final stream = await resolver.resolve('Kx9bT2mQe7A');

      expect(stream.origin, YtStreamOrigin.deciphered);
      expect(stream.url, 'https://deciphered/x');
      expect(fallback.calls, ['Kx9bT2mQe7A']);
      expect(player.calls, hasLength(1));

      // The deciphered stream is cached like any other.
      await resolver.resolve('Kx9bT2mQe7A');
      expect(fallback.calls, hasLength(1));
    });

    test(
      'ciphered with no fallback configured gives a friendly error',
      () async {
        final resolver = YtStreamResolver(
          player: _FakePlayer([const YtNeedsDecipher(clientName: 'IOS')]),
          clock: clock,
        );
        await expectLater(
          resolver.resolve('Kx9bT2mQe7A'),
          throwsA(
            isA<YtException>().having((e) => e.retryable, 'retryable', isTrue),
          ),
        );
      },
    );

    test('fallback finds nothing: friendly error', () async {
      final resolver = YtStreamResolver(
        player: _FakePlayer([const YtNeedsDecipher(clientName: 'IOS')]),
        fallback: _FakeFallback(),
        clock: clock,
      );
      await expectLater(
        resolver.resolve('Kx9bT2mQe7A'),
        throwsA(isA<YtException>()),
      );
    });

    test(
      'fallback throws: the error is logged and becomes a friendly error',
      () async {
        final resolver = YtStreamResolver(
          player: _FakePlayer([const YtNeedsDecipher(clientName: 'IOS')]),
          fallback: _FakeFallback(error: StateError('signature changed')),
          clock: clock,
        );
        await expectLater(
          resolver.resolve('Kx9bT2mQe7A'),
          throwsA(
            isA<YtException>().having(
              (e) => e.message,
              'message',
              'This song could not be loaded right now.',
            ),
          ),
        );
      },
    );

    test('unavailable song is not sent to the fallback', () async {
      final fallback = _FakeFallback();
      final resolver = YtStreamResolver(
        player: _FakePlayer([
          const YtUnavailable(reason: 'This song cannot be played.'),
        ]),
        fallback: fallback,
        clock: clock,
      );
      await expectLater(
        resolver.resolve('Kx9bT2mQe7A'),
        throwsA(
          isA<YtException>()
              .having(
                (e) => e.message,
                'message',
                'This song cannot be played.',
              )
              .having((e) => e.retryable, 'retryable', isFalse),
        ),
      );
      expect(fallback.calls, isEmpty);
    });

    test('a player exception passes through unchanged', () async {
      final resolver = YtStreamResolver(
        player: _FakePlayer([
          const YtException(YtMessages.timeout, network: true, retryable: true),
        ]),
        clock: clock,
      );
      await expectLater(
        resolver.resolve('Kx9bT2mQe7A'),
        throwsA(
          isA<YtException>().having(
            (e) => e.message,
            'message',
            YtMessages.timeout,
          ),
        ),
      );
    });
  });
}
