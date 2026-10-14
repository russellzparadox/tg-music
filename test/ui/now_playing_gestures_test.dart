import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';
import 'package:tg_music/ui/widgets/wavy_seek_bar.dart';

import 'gesture_test_support.dart';

/// Pushes Now Playing from a plain home page, the way the mini player does.
Future<void> _openPlayer(WidgetTester tester, FakePlayer player) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: playerOverrides(player),
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => openNowPlaying(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  expect(find.byType(NowPlayingScreen), findsOneWidget);
}

void main() {
  testWidgets('swipe down on the body closes the big player', (tester) async {
    await _openPlayer(tester, FakePlayer());

    await tester.drag(find.text('Fake Song'), const Offset(0, 400));
    await tester.pumpAndSettle();

    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(find.text('Open'), findsOneWidget);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('short swipe down springs the big player back', (tester) async {
    await _openPlayer(tester, FakePlayer());
    final titleY = tester.getTopLeft(find.text('Fake Song')).dy;

    await tester.drag(find.text('Fake Song'), const Offset(0, 60));
    await tester.pumpAndSettle();

    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(tester.getTopLeft(find.text('Fake Song')).dy, closeTo(titleY, 0.5));
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('swipe up on the body opens the queue', (tester) async {
    await _openPlayer(tester, FakePlayer());

    await tester.fling(find.text('Fake Song'), const Offset(0, -300), 1200);
    await tester.pumpAndSettle();

    expect(find.byType(QueueSheet), findsOneWidget);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('swipe up on the seek bar does not open the queue', (
    tester,
  ) async {
    await _openPlayer(tester, FakePlayer());

    await tester.drag(find.byType(WavySeekBar), const Offset(0, -200));
    await tester.pumpAndSettle();

    expect(find.byType(QueueSheet), findsNothing);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });
}
