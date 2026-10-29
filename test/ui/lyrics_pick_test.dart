import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/data/lyrics_dao.dart';
import 'package:tg_music/lyrics/lrc_parser.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/ui/screens/lyrics_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../lyrics/lyrics_fixtures.dart';

class _Player extends Fake implements PlayerService {
  _Player(this._controller);

  final StreamController<PlayerSnapshot> _controller;

  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();

  @override
  Stream<PlayerSnapshot> get snapshots => _controller.stream;
}

class _Dao extends Fake implements LyricsDao {
  @override
  Future<int> offsetMs(String trackId) async => 0;
}

final _track = lyricsTrack();

Lyrics _lyrics(int count) => Lyrics(
  source: 'lrclib',
  lines: parseLrc(
    [
      for (var i = 0; i < count; i++)
        '[00:${(i + 1).toString().padLeft(2, '0')}.00]line ${i + 1}',
    ].join('\n'),
  ),
);

Future<void> _pump(WidgetTester tester, Lyrics lyrics) async {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final controller = StreamController<PlayerSnapshot>.broadcast();
  addTearDown(controller.close);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerServiceProvider.overrideWithValue(_Player(controller)),
        playerSnapshotProvider.overrideWith((ref) => controller.stream),
        lyricsDaoProvider.overrideWithValue(_Dao()),
        lyricsLocalProvider.overrideWith((ref, _) async => lyrics),
        lyricsProvider.overrideWith((ref, req) async => lyrics),
      ],
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: LyricsScreen(track: _track),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('a long press picks a line and shows the selection bar', (
    tester,
  ) async {
    await _pump(tester, _lyrics(3));
    expect(find.text('Share lyrics'), findsNothing);

    await tester.longPress(find.text('line 2'));
    await tester.pump();

    expect(find.text('Share lyrics'), findsOneWidget);
    expect(find.text('1 of 4 lines'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  testWidgets('tapping lines toggles them while picking', (tester) async {
    await _pump(tester, _lyrics(3));
    await tester.longPress(find.text('line 2'));
    await tester.pump();

    await tester.tap(find.text('line 1'));
    await tester.pump();
    expect(find.text('2 of 4 lines'), findsOneWidget);

    await tester.tap(find.text('line 2'));
    await tester.pump();
    expect(find.text('1 of 4 lines'), findsOneWidget);
  });

  testWidgets('no more than four lines can be picked', (tester) async {
    await _pump(tester, _lyrics(6));
    await tester.longPress(find.text('line 1'));
    await tester.pump();
    for (final n in [2, 3, 4]) {
      await tester.tap(find.text('line $n'));
      await tester.pump();
    }
    expect(find.text('4 of 4 lines'), findsOneWidget);

    await tester.tap(find.text('line 5'));
    await tester.pump();

    expect(find.text('4 of 4 lines'), findsOneWidget);
    expect(find.text('Up to 4 lines'), findsOneWidget);
  });

  testWidgets('Cancel leaves the selection', (tester) async {
    await _pump(tester, _lyrics(3));
    await tester.longPress(find.text('line 1'));
    await tester.pump();

    await tester.tap(find.text('Cancel'));
    await tester.pump();

    expect(find.text('Share lyrics'), findsNothing);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
  });

  testWidgets('Share lyrics opens the share sheet with the picked lines', (
    tester,
  ) async {
    await _pump(tester, _lyrics(3));
    await tester.longPress(find.text('line 3'));
    await tester.pump();

    await tester.tap(find.text('Share lyrics'));
    await tester.pumpAndSettle();

    expect(find.text('Clip'), findsOneWidget);
    expect(find.text('line 3'), findsWidgets);
  });
}
