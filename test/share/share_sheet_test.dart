import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/share/clip_tab.dart';
import 'package:tg_music/share/share_card.dart';
import 'package:tg_music/share/share_sheet.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/share/share_service.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/youtube/models.dart';

import '../lyrics/lyrics_fixtures.dart';

void main() {
  group('shareCaption', () {
    test('title, artist and the app link', () {
      expect(
        shareCaption(lyricsTrack(title: 'Song', artist: 'Band')),
        'Song - Band\n$appShareUrl',
      );
    });

    test('leaves out an empty artist', () {
      expect(
        shareCaption(lyricsTrack(title: 'Song', artist: ' ')),
        'Song\n$appShareUrl',
      );
    });

    test('is only the link when there is no title or artist', () {
      expect(shareCaption(lyricsTrack(title: ' ', artist: '')), appShareUrl);
    });

    test('adds the YouTube Music link for a YouTube song', () {
      final track = Track.fromYtSong(
        const YtSong(
          videoId: 'abc123',
          title: 'Song',
          artists: [YtRef(name: 'Band')],
        ),
      );
      expect(
        shareCaption(track),
        'Song - Band\nhttps://music.youtube.com/watch?v=abc123\n$appShareUrl',
      );
    });
  });

  Future<void> openSheet(
    WidgetTester tester, {
    List<String> lyricLines = const [],
    Track? givenTrack,
  }) async {
    final track = givenTrack ?? lyricsTrack(title: 'Song', artist: 'Band');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shareServiceProvider.overrideWithValue(
            ShareService(tempDirPath: () async => '/tmp/unused-share-test'),
          ),
          playerStateProvider.overrideWith((ref) => const PlayerSnapshot()),
          lyricsProvider.overrideWith((ref, request) async => null),
          lyricsLocalProvider.overrideWith((ref, id) async => null),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showShareSheet(
                    context,
                    ref,
                    track,
                    lyricLines: lyricLines,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'shows the Image and Clip tabs, the preview and the Share button',
    (tester) async {
      await openSheet(tester);

      expect(find.text('Image'), findsOneWidget);
      expect(find.text('Clip'), findsOneWidget);
      expect(find.text('Story'), findsOneWidget);
      expect(find.text('Square'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
      expect(find.byType(ShareCard), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Square switches the preview to the square layout', (
    tester,
  ) async {
    await openSheet(tester);

    await tester.tap(find.text('Square'));
    await tester.pumpAndSettle();

    final card = tester.widget<ShareCard>(find.byType(ShareCard));
    expect(card.format, ShareCardFormat.square);
  });

  testWidgets('the Clip tab of a downloaded song shows the clip controls', (
    tester,
  ) async {
    await openSheet(
      tester,
      givenTrack: lyricsTrack(
        title: 'Song',
        artist: 'Band',
        localPath: '/songs/song.mp3',
      ),
    );

    await tester.tap(find.text('Clip'));
    await tester.pumpAndSettle();

    expect(find.byType(ClipTab), findsOneWidget);
    expect(find.text('Create clip'), findsOneWidget);
    expect(find.text('15 s'), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a song without a local file offers a Download action', (
    tester,
  ) async {
    await openSheet(tester);

    await tester.tap(find.text('Clip'));
    await tester.pumpAndSettle();

    expect(find.text(clipNeedsDownloadText), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(find.byType(ClipTab), findsNothing);
  });

  testWidgets('a YouTube song that is not downloaded says clips need it', (
    tester,
  ) async {
    final track = Track.fromYtSong(
      const YtSong(
        videoId: 'abc123',
        title: 'Song',
        artists: [YtRef(name: 'Band')],
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shareServiceProvider.overrideWithValue(
            ShareService(tempDirPath: () async => '/tmp/unused-share-test'),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showShareSheet(context, ref, track),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clip'));
    await tester.pumpAndSettle();

    expect(find.text(clipNeedsDownloadText), findsOneWidget);
    expect(find.text('Download'), findsNothing);
    expect(find.byType(ClipTab), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lyric lines given to the sheet show on the card', (
    tester,
  ) async {
    await openSheet(tester, lyricLines: const ['chosen line']);

    expect(find.text('chosen line'), findsOneWidget);
  });
}
