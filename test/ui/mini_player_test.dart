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

  testWidgets('swipe up opens Now Playing, rising from the bottom', (
    tester,
  ) async {
    await _pump(tester);

    await tester.fling(find.text('Fake Song'), const Offset(0, -300), 1200);
    // The push lands on the frame after the fling. Early in the route
    // transition the page is still below the top edge.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, greaterThan(0));

    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, closeTo(0, 0.5));
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });
}
