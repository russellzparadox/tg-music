import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/share/share_card.dart';
import 'package:tg_music/share/share_service.dart';
import 'package:tg_music/share/share_style.dart';

import '../lyrics/lyrics_fixtures.dart';

const _longLines = [
  'This is a long lyric line that keeps going and going past the width',
  'Another long lyric line with plenty of words to wrap onto two rows',
  'سلام دنیا، این یک خط بسیار طولانی فارسی است که باید درست نمایش داده شود',
  'Line four is also quite long so that the card has to shrink the block',
  'Line five continues the song with more words and more wrapping text',
  'Line six, the sixth of eight lines, has its own long wrapping content',
  'Line seven is long as well and it needs room on the square card too',
  'Line eight is the last one that should still fit inside the card now',
];

void main() {
  group('normalizeLyricLines', () {
    test('trims, drops blank lines and keeps order', () {
      expect(normalizeLyricLines(['  one ', '', '   ', 'two']), ['one', 'two']);
    });

    test('keeps at most eight lines', () {
      expect(maxShareLyricLines, 8);
      final lines = [for (var i = 1; i <= 10; i++) 'line $i'];
      expect(normalizeLyricLines(lines), [
        for (var i = 1; i <= 8; i++) 'line $i',
      ]);
    });

    test('an empty list stays empty', () {
      expect(normalizeLyricLines(const []), isEmpty);
    });
  });

  group('lyricFontSize', () {
    test('shrinks as the lines grow, and never below the smallest step', () {
      final few = lyricFontSize(
        format: ShareCardFormat.square,
        lineCount: 2,
        big: false,
      );
      final some = lyricFontSize(
        format: ShareCardFormat.square,
        lineCount: 6,
        big: false,
      );
      final most = lyricFontSize(
        format: ShareCardFormat.square,
        lineCount: 8,
        big: false,
      );
      expect(some, lessThan(few));
      expect(most, lessThan(some));
      expect(most, greaterThan(0));
    });

    test('the lyrics style starts bigger than the default', () {
      expect(
        lyricFontSize(format: ShareCardFormat.story, lineCount: 3, big: true),
        greaterThan(
          lyricFontSize(
            format: ShareCardFormat.story,
            lineCount: 3,
            big: false,
          ),
        ),
      );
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

  for (final style in ShareStyle.values) {
    for (final format in ShareCardFormat.values) {
      testWidgets(
        '${style.label} ${format.label} card with 8 long lines fits',
        (tester) async {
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
                      style: style,
                      dominant: const Color(0xFF3A7BD5),
                      lyricLines: _longLines,
                    ),
                  ),
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull);
          expect(find.text(appShareUrl), findsOneWidget);
          expect(find.text('TG Music'), findsOneWidget);
        },
      );
    }
  }

  for (final format in ShareCardFormat.values) {
    testWidgets('${format.label} card shows the first four lines and more', (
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
                    'fifth',
                    'sixth',
                    'seventh',
                    'eighth',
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
      expect(find.text('eighth'), findsOneWidget);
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
