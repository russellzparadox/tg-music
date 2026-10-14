import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

import 'gesture_test_support.dart';

/// Opens the queue sheet from a plain page, with three tracks queued.
Future<void> _openQueue(WidgetTester tester) async {
  final queue = [
    makeTrack('1_1', title: 'One'),
    makeTrack('1_2', title: 'Two'),
    makeTrack('1_3', title: 'Three'),
  ];
  await tester.pumpWidget(
    ProviderScope(
      overrides: playerOverrides(FakePlayer(), queue: queue),
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showQueueSheet(context),
                child: const Text('Open queue'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open queue'));
  await tester.pumpAndSettle();
  expect(find.byType(QueueSheet), findsOneWidget);
}

void main() {
  testWidgets('dragging the queue header down closes the queue', (
    tester,
  ) async {
    await _openQueue(tester);

    await tester.drag(find.text('Up next'), const Offset(0, 600));
    await tester.pumpAndSettle();

    expect(find.byType(QueueSheet), findsNothing);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('pulling the top of the list down closes the queue', (
    tester,
  ) async {
    await _openQueue(tester);

    await tester.drag(find.byType(TrackTile).first, const Offset(0, 600));
    await tester.pumpAndSettle();

    expect(find.byType(QueueSheet), findsNothing);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a short downward drag keeps the queue open', (tester) async {
    await _openQueue(tester);

    await tester.drag(find.text('Up next'), const Offset(0, 40));
    await tester.pumpAndSettle();

    expect(find.byType(QueueSheet), findsOneWidget);
    // Let the stereo pan's trailing throttle timer fire.
    await tester.pump(const Duration(milliseconds: 100));
  });
}
