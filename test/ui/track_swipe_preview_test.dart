import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';
import 'package:tg_music/ui/widgets/swipe_previews.dart';
import 'package:tg_music/ui/widgets/track_swipe.dart';

import 'gesture_test_support.dart';

final _queue = [
  makeTrack('0_1', title: 'Song Zero'),
  makeTrack('1_2', title: 'Song One'),
  makeTrack('2_3', title: 'Song Two'),
];

Future<FakePlayer> _pumpMini(WidgetTester tester, {int index = 1}) async {
  final player = FakePlayer();
  await tester.pumpWidget(
    ProviderScope(
      overrides: playerOverrides(player, queue: _queue, index: index),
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
  testWidgets('dragging left brings the next track in beside the current one', (
    tester,
  ) async {
    await _pumpMini(tester);
    expect(find.byType(MiniPlayerNeighbor), findsNothing);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    await gesture.moveBy(const Offset(-60, 0));
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();

    expect(find.text('Song One'), findsOneWidget);
    expect(find.text('Song Two'), findsOneWidget);
    expect(find.text('Song Zero'), findsNothing);
    final current = tester.getCenter(find.text('Song One')).dx;
    final next = tester.getCenter(find.text('Song Two')).dx;
    expect(next, greaterThan(current));
    // Both are on screen at once, like a pager.
    final screen =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(tester.getTopLeft(find.text('Song Two')).dx, lessThan(screen));

    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('dragging right brings the previous track in from the left', (
    tester,
  ) async {
    await _pumpMini(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    await gesture.moveBy(const Offset(60, 0));
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();

    expect(find.text('Song Zero'), findsOneWidget);
    expect(find.text('Song Two'), findsNothing);
    expect(
      tester.getCenter(find.text('Song Zero')).dx,
      lessThan(tester.getCenter(find.text('Song One')).dx),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('no previous track: rubber band, never skips', (tester) async {
    final player = await _pumpMini(tester, index: 0);
    final card = find.text('Song Zero'); // the content slides, not the frame
    final restX = tester.getTopLeft(card).dx;

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Song Zero')),
    );
    await gesture.moveBy(const Offset(60, 0));
    await gesture.moveBy(const Offset(200, 0));
    await tester.pump();
    final moved = tester.getTopLeft(card).dx - restX;
    expect(moved, greaterThan(0));
    expect(moved, lessThan(200 * 0.6)); // resisted
    expect(find.byType(MiniPlayerNeighbor), findsNothing);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(player.previouses, 0);
    expect(player.previewCommits, 0);
    expect(tester.getTopLeft(card).dx, closeTo(restX, 0.5));
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('fling skips; the host is told to commit and then settle', (
    tester,
  ) async {
    final player = await _pumpMini(tester);
    final width = tester.getSize(find.byType(MiniPlayer)).width;
    await tester.fling(find.text('Song One'), Offset(-width * 0.6, 0), 1200);
    await tester.pumpAndSettle();

    expect(player.nexts, 1);
    expect(player.previewCommits, 1);
    expect(player.previewEnds, greaterThanOrEqualTo(1));
    // This fake never swaps the content, so the skip holds the neighbour in
    // place until its safety timeout (1.5 s) and then springs back to rest.
    expect(player.previewUpdates.last.abs(), closeTo(1, 0.01));
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    // The offset reports ended at rest.
    expect(player.previewUpdates.last.abs(), lessThan(0.01));
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('spring-back restores the host and removes the neighbour', (
    tester,
  ) async {
    final player = await _pumpMini(tester);
    await tester.drag(find.text('Song One'), const Offset(-60, 0));
    await tester.pumpAndSettle();

    expect(player.nexts, 0);
    expect(player.previewCommits, 0);
    expect(player.previewEnds, greaterThanOrEqualTo(1));
    expect(player.previewUpdates.last.abs(), lessThan(0.01));
    expect(find.byType(MiniPlayerNeighbor), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('disposing mid-drag reports a neutral offset and settles', (
    tester,
  ) async {
    final player = await _pumpMini(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    await gesture.moveBy(const Offset(-60, 0));
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();
    expect(player.previewUpdates.last, lessThan(0));

    await tester.pumpWidget(const SizedBox.shrink());
    expect(player.previewUpdates.last, 0);
    expect(player.previewEnds, greaterThanOrEqualTo(1));
    await gesture.cancel();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('drag cancel springs back and settles', (tester) async {
    final player = await _pumpMini(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Song One')),
    );
    await gesture.moveBy(const Offset(-60, 0));
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(player.nexts, 0);
    expect(player.previewEnds, greaterThanOrEqualTo(1));
    expect(player.previewUpdates.last.abs(), lessThan(0.01));
    await tester.pump(const Duration(milliseconds: 100));
  });

  group('TrackSwipe pager', () {
    // A host whose onNext swaps the content straight away, like the player
    // service emitting the new current track.
    Widget harness(ValueNotifier<int> index) => MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder<int>(
          valueListenable: index,
          builder: (_, i, _) => TrackSwipe(
            contentKey: i,
            nextPreview: i < 2 ? _page('Page ${i + 1}') : null,
            previousPreview: i > 0 ? _page('Page ${i - 1}') : null,
            onNext: () async => index.value = i + 1,
            onPrevious: () async => index.value = i - 1,
            child: _page('Page $i'),
          ),
        ),
      ),
    );

    testWidgets('commit lands on the neighbour with no flash', (tester) async {
      final index = ValueNotifier(0);
      await tester.pumpWidget(harness(index));
      final centerX = tester.getCenter(find.text('Page 0')).dx;

      await tester.fling(find.text('Page 0'), const Offset(-500, 0), 1500);
      // Every frame from here on: exactly one page is on screen, and once the
      // new page is current it is already at rest (nothing slides in again).
      var swapped = false; // the frame after the swap has been built
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (swapped) {
          expect(find.text('Page 1'), findsOneWidget);
          expect(
            tester.getCenter(find.text('Page 1')).dx,
            closeTo(centerX, 0.5),
          );
        }
        swapped = index.value == 1;
      }
      expect(index.value, 1);
      expect(find.text('Page 0'), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('previous at the first page does not skip', (tester) async {
      final index = ValueNotifier(0);
      await tester.pumpWidget(harness(index));
      await tester.fling(find.text('Page 0'), const Offset(500, 0), 1500);
      await tester.pumpAndSettle();
      expect(index.value, 0);
    });
  });

  testWidgets('precacheNeighborCover ignores a track without a cover', (
    tester,
  ) async {
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          precacheNeighborCover(context, makeTrack('9_9'), 96);
          precacheNeighborCover(context, null, 96);
          return const SizedBox.shrink();
        },
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}

Widget _page(String label) =>
    SizedBox(height: 80, child: Center(child: Text(label)));
