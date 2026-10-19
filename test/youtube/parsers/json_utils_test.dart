import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/innertube/parsers/json_utils.dart';

void main() {
  group('parseDurationMs', () {
    test('minutes:seconds and hours:minutes:seconds', () {
      expect(parseDurationMs('3:45'), 225000);
      expect(parseDurationMs('0:05'), 5000);
      expect(parseDurationMs('1:12:09'), 4329000);
    });

    test('anything else is null', () {
      expect(parseDurationMs(null), isNull);
      expect(parseDurationMs('LIVE'), isNull);
      expect(parseDurationMs('1.2M plays'), isNull);
      expect(parseDurationMs('3:4'), isNull);
    });
  });

  group('thumbnailOf', () {
    test('picks the largest by area, through wrapper renderers', () {
      final node = {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {'url': 'small', 'width': 60, 'height': 60},
              {'url': 'big', 'width': 544, 'height': 544},
              {'url': 'mid', 'width': 226, 'height': 226},
            ],
          },
        },
      };
      expect(thumbnailOf(node), 'big');
    });

    test('a thumbnail without a url is ignored; none gives null', () {
      expect(
        thumbnailOf({
          'thumbnails': [
            {'width': 900},
            {'url': 'ok', 'width': 10, 'height': 10},
          ],
        }),
        'ok',
      );
      expect(thumbnailOf({'thumbnails': []}), isNull);
      expect(thumbnailOf('nope'), isNull);
    });
  });

  test('songCountIn and yearIn', () {
    expect(songCountIn('48 songs'), 48);
    expect(songCountIn('1,234 tracks'), 1234);
    expect(songCountIn('2.1M subscribers'), isNull);
    expect(yearIn('Album • 2024'), '2024');
    expect(yearIn('no year'), isNull);
  });

  test('asInt accepts numbers and numeric strings only', () {
    expect(asInt(5), 5);
    expect(asInt('42'), 42);
    expect(asInt('4x'), isNull);
    expect(asInt(null), isNull);
  });

  test('dig and continuationTokenIn tolerate broken shapes', () {
    expect(
      dig(
        {
          'a': [1, 2],
        },
        const ['a', 1],
      ),
      2,
    );
    expect(
      dig(
        {
          'a': [1],
        },
        const ['a', 9],
      ),
      isNull,
    );
    expect(dig({'a': 'x'}, const ['a', 'b']), isNull);
    expect(
      continuationTokenIn([
        null,
        1,
        {'x': {}},
      ]),
      isNull,
    );
    expect(
      continuationTokenIn({
        'x': {
          'continuationCommand': {'token': 'T1'},
        },
      }),
      'T1',
    );
  });
}
