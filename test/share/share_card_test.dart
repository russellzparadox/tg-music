import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/share/share_card.dart';
import 'package:tg_music/share/share_service.dart';

import '../lyrics/lyrics_fixtures.dart';

void main() {
  group('normalizeLyricLines', () {
    test('trims, drops blank lines and keeps order', () {
      expect(normalizeLyricLines(['  one ', '', '   ', 'two']), ['one', 'two']);
    });

    test('keeps at most four lines', () {
      expect(normalizeLyricLines(['a', 'b', 'c', 'd', 'e', 'f']), [
        'a',
        'b',
        'c',
        'd',
      ]);
    });

    test('an empty list stays empty', () {
      expect(normalizeLyricLines(const []), isEmpty);
    });
  });

  group('ShareCardFormat', () {
    test('story is 1080 by 1920 and square is 1080 by 1080', () {
      expect(ShareCardFormat.story.width, 1080);
      expect(ShareCardFormat.story.height, 1920);
      expect(ShareCardFormat.square.width, 1080);
      expect(ShareCardFormat.square.height, 1080);
    });
  });

  group('shareCoverProvider', () {
    test('no cover and no remote cover gives no image', () {
      expect(shareCoverProvider(lyricsTrack()), isNull);
    });

    test('a cover file gives a file image', () {
      final withCover = lyricsTrack().copyWith(coverPath: '/cache/c.jpg');
      expect(shareCoverProvider(withCover), isA<ResizeImage>());
    });
  });

  for (final format in ShareCardFormat.values) {
    testWidgets('${format.label} card lays out with no overflow', (
      tester,
    ) async {
      tester.view.physicalSize = Size(format.width, format.height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: FittedBox(
                child: ShareCard(
                  track: lyricsTrack(
                    title: 'A very long song title that wraps onto lines',
                    artist: 'Some Artist',
                    album: 'Album',
                  ),
                  format: format,
                  lyricLines: const [
                    'first lyric line',
                    'سلام دنیا، این یک خط فارسی است',
                    'third',
                    'fourth',
                    'dropped',
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('first lyric line'), findsOneWidget);
      expect(find.text('fourth'), findsOneWidget);
      expect(find.text('dropped'), findsNothing);
      expect(find.text('TG Music'), findsOneWidget);
      expect(find.text(appShareUrl), findsOneWidget);
    });
  }

  testWidgets('a card without lyrics shows only the track text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FittedBox(
            child: ShareCard(track: lyricsTrack(title: 'Solo')),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Solo'), findsOneWidget);
    expect(find.text('Artist'), findsOneWidget);
  });
}
