import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';

import 'gesture_test_support.dart';

Future<FakePlayer> _openPlayer(WidgetTester tester) async {
  final player = FakePlayer();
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
  return player;
}

void main() {
  testWidgets('down then up in one drag never opens the queue', (tester) async {
    await _openPlayer(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.text('Fake Song')),
    );
    await g.moveBy(const Offset(0, 40));
    await g.moveBy(const Offset(0, 40));
    await g.moveBy(const Offset(0, -160));
    await g.moveBy(const Offset(0, -60));
    await g.up();
    await tester.pumpAndSettle();

    expect(find.byType(QueueSheet), findsNothing);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('up then down in one drag never closes the player', (
    tester,
  ) async {
    await _openPlayer(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.text('Fake Song')),
    );
    await g.moveBy(const Offset(0, -30));
    await g.moveBy(const Offset(0, 500));
    await g.up();
    await tester.pumpAndSettle();

    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(find.byType(QueueSheet), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('horizontal movement after vertical slop does not skip', (
    tester,
  ) async {
    final player = await _openPlayer(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.text('Fake Song')),
    );
    await g.moveBy(const Offset(0, 30));
    await g.moveBy(const Offset(-300, 0));
    await g.up();
    await tester.pumpAndSettle();

    expect(player.nexts, 0);
    expect(player.swipePreviouses, 0);
    await tester.pump(const Duration(milliseconds: 100));
  });
}
