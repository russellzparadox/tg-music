import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';

import 'gesture_test_support.dart';

Future<FakePlayer> _pump(WidgetTester tester) async {
  final player = FakePlayer();
  await tester.pumpWidget(
    ProviderScope(
      // Current track in the middle, so both swipe directions have a neighbour.
      overrides: playerOverrides(
        player,
        queue: [makeTrack('0_1'), sampleTrack, makeTrack('2_3')],
        index: 1,
      ),
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: const Scaffold(
          body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()),
        ),
      ),
    ),
  );
  await tester.pump();
  return player;
}

/// The page itself: NowPlayingScreen's own box does not move with the page.
final _page = find.descendant(
  of: find.byType(NowPlayingScreen),
  matching: find.byType(Scaffold),
);

void main() {
  testWidgets('swipe left skips to next track', (tester) async {
    final player = await _pump(tester);
    final width = tester.getSize(find.byType(MiniPlayer)).width;

    await tester.fling(find.text('Fake Song'), Offset(-width * 0.6, 0), 1200);
    await tester.pumpAndSettle();

    expect(player.nexts, 1);
    expect(player.previouses, 0);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('swipe right goes to previous track', (tester) async {
    final player = await _pump(tester);
    final width = tester.getSize(find.byType(MiniPlayer)).width;

    await tester.fling(find.text('Fake Song'), Offset(width * 0.6, 0), 1200);
    await tester.pumpAndSettle();

    expect(player.previouses, 1);
    expect(player.swipePreviouses, 1); // a swipe never restarts the song
    expect(player.nexts, 0);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('short slow drag springs back without skipping', (tester) async {
    final player = await _pump(tester);
    final card = find.byType(InkWell).first;
    final restX = tester.getTopLeft(card).dx;

    await tester.drag(find.text('Fake Song'), const Offset(-40, 0));
    await tester.pumpAndSettle();

    expect(player.nexts, 0);
    expect(player.previouses, 0);
    expect(tester.getTopLeft(card).dx, closeTo(restX, 0.5));
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('next button still works and does not count as a swipe', (
    tester,
  ) async {
    final player = await _pump(tester);

    await tester.tap(find.byIcon(Icons.skip_next_rounded));
    await tester.pumpAndSettle();

    expect(player.nexts, 1);
    expect(player.previouses, 0);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('swipe up follows the finger, opens past the threshold', (
    tester,
  ) async {
    await _pump(tester);
    final height =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Fake Song')),
    );
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -200));
    await tester.pump();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    final top1 = tester.getTopLeft(_page).dy;
    await gesture.moveBy(const Offset(0, -100));
    await tester.pump();
    final top2 = tester.getTopLeft(_page).dy;
    // 1:1 with the finger.
    expect(top1 - top2, closeTo(100, 0.5));

    // Released slowly past 25% of the height: carries on to fully open.
    expect(height - top2, greaterThan(height * 0.25));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(tester.getTopLeft(_page).dy, closeTo(0, 0.5));
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('fast fling up opens Now Playing', (tester) async {
    await _pump(tester);

    await tester.fling(find.text('Fake Song'), const Offset(0, -100), 1500);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(tester.getTopLeft(_page).dy, closeTo(0, 0.5));
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('short swipe up springs back and leaves no player', (
    tester,
  ) async {
    await _pump(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Fake Song')),
    );
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -80));
    await tester.pump();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.byType(NowPlayingScreen), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('cancelled swipe up springs back and leaves no player', (
    tester,
  ) async {
    await _pump(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Fake Song')),
    );
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -100));
    await tester.pump();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await gesture.cancel();
    await tester.pumpAndSettle();

    expect(find.byType(NowPlayingScreen), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('tap opens Now Playing with the normal transition', (
    tester,
  ) async {
    await _pump(tester);

    await tester.tap(find.text('Fake Song'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(tester.getTopLeft(_page).dy, greaterThan(0));

    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_page).dy, closeTo(0, 0.5));
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('opened by drag, swiping down closes it', (tester) async {
    await _pump(tester);
    await tester.fling(find.text('Fake Song'), const Offset(0, -100), 1500);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    await tester.drag(find.text('Fake Song').last, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
  });
}
