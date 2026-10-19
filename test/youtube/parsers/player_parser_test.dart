import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/innertube/parsers/player_parser.dart';
import 'package:tg_music/youtube/models.dart';

import '../fixture_loader.dart';

void main() {
  group('parsePlayerResponse', () {
    test('direct audio URLs: picks itag 251, parses fields and expiry', () {
      final result = parsePlayerResponse(
        loadYtFixture('player_android_vr.json'),
        clientName: 'ANDROID_VR',
      );

      expect(result, isA<YtStreamInfo>());
      final info = result as YtStreamInfo;
      expect(info.clientName, 'ANDROID_VR');

      final format = info.format;
      expect(format.itag, 251);
      expect(format.mimeType, 'audio/webm; codecs="opus"');
      expect(format.codec, 'opus');
      expect(format.container, 'webm');
      expect(format.bitrate, 131072);
      expect(format.contentLength, 3584216);
      expect(format.approxDurationMs, 225000);
      expect(format.url, contains('itag=251'));
      expect(
        format.expiresAt,
        DateTime.fromMillisecondsSinceEpoch(1792000000 * 1000, isUtc: true),
      );
    });

    test('pickAudioFormat: 251 then 140, then the highest bitrate', () {
      YtAudioFormat f(int itag, int bitrate) => YtAudioFormat(
        itag: itag,
        mimeType: 'audio/mp4; codecs="mp4a.40.2"',
        bitrate: bitrate,
        url: 'https://x/$itag',
      );

      expect(pickAudioFormat([f(250, 70000), f(140, 129000)]).itag, 140);
      expect(pickAudioFormat([f(139, 48000), f(250, 70000)]).itag, 250);
      expect(pickAudioFormat([f(251, 1), f(140, 9)]).itag, 251);
    });

    test('ciphered-only audio gives YtNeedsDecipher with the itags', () {
      final result = parsePlayerResponse(
        loadYtFixture('player_ios_cipher.json'),
        clientName: 'IOS',
      );
      expect(result, isA<YtNeedsDecipher>());
      final cipher = result as YtNeedsDecipher;
      expect(cipher.clientName, 'IOS');
      expect(cipher.itags, [251, 140]);
    });

    test('login required gives YtUnavailable without retry', () {
      final result = parsePlayerResponse(
        loadYtFixture('player_unplayable.json'),
        clientName: 'ANDROID_VR',
      );
      expect(result, isA<YtUnavailable>());
      final unavailable = result as YtUnavailable;
      expect(unavailable.reason, 'Sign in to confirm your age');
      expect(unavailable.retryable, isFalse);
    });

    test('ERROR status is retryable', () {
      final result = parsePlayerResponse(
        loadYtFixture('player_error.json'),
        clientName: 'IOS',
      );
      expect(result, isA<YtUnavailable>());
      expect((result as YtUnavailable).retryable, isTrue);
      expect(result.reason, 'This video is temporarily unavailable');
    });

    test('degraded formats: bad rows skipped, string itag, no expiry', () {
      final result = parsePlayerResponse(
        loadYtFixture('player_degraded.json'),
        clientName: 'ANDROID_VR',
      );
      expect(result, isA<YtStreamInfo>());
      final format = (result as YtStreamInfo).format;

      // The 140 row has no itag, so it is dropped; the string "251" counts.
      expect(format.itag, 251);
      expect(format.contentLength, 3400000);
      expect(format.expiresAt, isNull);
      expect(format.approxDurationMs, isNull);
    });

    test('missing or odd roots never throw', () {
      for (final json in <Object?>[
        null,
        'text',
        <String, dynamic>{},
        {'streamingData': 'nope'},
        {
          'streamingData': {'adaptiveFormats': 'nope'},
        },
      ]) {
        expect(
          () => parsePlayerResponse(json, clientName: 'IOS'),
          returnsNormally,
        );
      }
      final empty = parsePlayerResponse({
        'streamingData': {'adaptiveFormats': []},
      }, clientName: 'IOS');
      expect(empty, isA<YtUnavailable>());
    });
  });

  group('expiryOfUrl', () {
    test('reads the expire parameter as UTC', () {
      expect(
        expiryOfUrl(
          'https://x.googlevideo.com/videoplayback?itag=251&expire=1700000000',
        ),
        DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000, isUtc: true),
      );
    });

    test('null without a numeric expire parameter', () {
      expect(expiryOfUrl('https://x/videoplayback?itag=251'), isNull);
      expect(expiryOfUrl('https://x/videoplayback?expire=soon'), isNull);
      expect(expiryOfUrl('::not a url::'), isNull);
    });
  });
}
