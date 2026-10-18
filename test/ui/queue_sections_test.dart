import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';

import 'gesture_test_support.dart';

class _Player extends FakePlayer {
  final skipped = <int>[];
  final removed = <int>[];
  int cleared = 0;
  int shuffles = 0;
  int restores = 0;
  int repeats = 0;
  final movedNext = <(int, int)>[];

  @override
  Future<void> skipTo(int index) async => skipped.add(index);

  @override
  void removeFromQueue(int index) => removed.add(index);

  @override
  void shuffleUpcoming() => shuffles++;

  @override
  void restoreOriginalOrder() => restores++;

  @override
  Future<void> cycleRepeat() async => repeats++;

  @override
  void clearPlayingNext() => cleared++;

  @override
  void moveNextUp(int from, int to) => movedNext.add((from, to));
}

// Queue indices: 0 Done (played), 1 Now (playing), 2 Later, 3 Last (source
// order 0..3, shuffled play order 0,1,3,2), 4 and 5 waiting in Playing Next.
PlayerSnapshot _snapshot() => PlayerSnapshot(
  queue: [
    makeTrack('1_1', title: 'Done'),
    makeTrack('1_2', title: 'Now'),
    makeTrack('1_3', title: 'Later'),
    makeTrack('1_4', title: 'Last'),
    makeTrack('2_1', title: 'NextA'),
    makeTrack('2_2', title: 'NextB'),
  ],
  index: 1,
  shuffle: true,
  canRestoreOrder: true,
  order: const [0, 1, 3, 2],
  nextUp: const [4, 5],
  anchor: 1,
);

Future<_Player> _open(
  WidgetTester tester,
  ThemeData theme, {
  PlayerSnapshot? snapshot,
}) async {
  tester.view.physicalSize = const Size(360 * 3, 1100 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final player = _Player();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerServiceProvider.overrideWithValue(player),
        playerStateProvider.overrideWithValue(snapshot ?? _snapshot()),
      ],
      child: MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showQueueSheet(context),
              child: const Text('Open queue'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open queue'));
  await tester.pumpAndSettle();
  return player;
}

double _y(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

void _expectTwoSections(WidgetTester tester) {
  // History, the current song, then Playing Next, then Continue Playing in
  // the shuffled play order (Last before Later).
  final order = [
    'Done',
    'Now',
    'Playing Next',
    'NextA',
    'NextB',
    'Continue Playing',
    'Last',
    'Later',
  ];
  final ys = [for (final t in order) _y(tester, t)];
  expect(ys, orderedEquals([...ys]..sort()));
}

void main() {
  final material = AppTheme.build(AppTheme.fallbackScheme(Brightness.light));
  final apple = AppTheme.buildApple(Brightness.dark);

  for (final entry in {'Material': material, 'Apple': apple}.entries) {
    group(entry.key, () {
      testWidgets('shows Playing Next and Continue Playing', (tester) async {
        await _open(tester, entry.value);
        _expectTwoSections(tester);
      });

      testWidgets('Clear empties Playing Next only', (tester) async {
        final player = await _open(tester, entry.value);
        await tester.tap(find.text('Clear'));
        expect(player.cleared, 1);
      });

      testWidgets('tapping a row in either section jumps to it', (
        tester,
      ) async {
        final player = await _open(tester, entry.value);
        await tester.tap(find.text('NextB'));
        await tester.tap(find.text('Last'));
        expect(player.skipped, [5, 3]);
      });

      testWidgets('the remove button removes that row', (tester) async {
        final player = await _open(tester, entry.value);
        await tester.tap(
          find
              .descendant(
                of: find.byKey(const ValueKey('q4')),
                matching: find.byTooltip('Remove'),
              )
              .first,
        );
        expect(player.removed, [4]);
      });

      testWidgets('Shuffle and Original order are two separate actions', (
        tester,
      ) async {
        final player = await _open(tester, entry.value);
        await tester.tap(find.text('Shuffle'));
        await tester.tap(find.text('Shuffle'));
        expect(player.shuffles, 2); // not a toggle: every tap reshuffles
        expect(player.restores, 0);
        await tester.tap(find.text('Original order'));
        expect(player.restores, 1);
        expect(player.shuffles, 2);
      });

      testWidgets('Repeat is present, reflects its mode and cycles', (
        tester,
      ) async {
        final s = _snapshot();
        for (final (mode, tip, icon) in [
          (RepeatMode.off, 'Repeat off', Icons.repeat_rounded),
          (RepeatMode.all, 'Repeat all', Icons.repeat_rounded),
          (RepeatMode.one, 'Repeat one', Icons.repeat_one_rounded),
        ]) {
          final player = await _open(
            tester,
            entry.value,
            snapshot: PlayerSnapshot(
              queue: s.queue,
              index: 1,
              order: s.order,
              nextUp: s.nextUp,
              anchor: 1,
              repeat: mode,
            ),
          );
          expect(find.byTooltip(tip), findsOneWidget);
          expect(find.byIcon(icon), findsOneWidget);
          await tester.tap(find.byTooltip(tip));
          expect(player.repeats, 1);
          await tester.tapAt(const Offset(180, 20)); // dismiss the sheet
          await tester.pumpAndSettle();
        }
      });

      testWidgets('Original order is disabled while already in order', (
        tester,
      ) async {
        final s = _snapshot();
        final player = await _open(
          tester,
          entry.value,
          snapshot: PlayerSnapshot(
            queue: s.queue,
            index: 1,
            order: const [0, 1, 2, 3],
            nextUp: s.nextUp,
            anchor: 1,
          ),
        );
        await tester.tap(find.text('Original order'));
        expect(player.restores, 0);
        await tester.tap(find.text('Shuffle'));
        expect(player.shuffles, 1);
      });

      testWidgets('no Playing Next section when it is empty', (tester) async {
        final s = _snapshot();
        await _open(
          tester,
          entry.value,
          snapshot: PlayerSnapshot(
            queue: s.queue.take(4).toList(),
            index: 1,
            order: s.order,
            anchor: 1,
          ),
        );
        expect(find.text('Playing Next'), findsNothing);
        expect(find.text('Clear'), findsNothing);
        expect(find.text('Continue Playing'), findsOneWidget);
      });
    });
  }

  for (final entry in {'Material': material, 'Apple': apple}.entries) {
    testWidgets('${entry.key} queue opens with the playing song centered', (
      tester,
    ) async {
      final tracks = [
        for (var i = 0; i < 40; i++) makeTrack('1_$i', title: 'Song $i'),
      ];
      final player = await _open(
        tester,
        entry.value,
        snapshot: PlayerSnapshot(
          queue: tracks,
          index: 20,
          order: [for (var i = 0; i < 40; i++) i],
          anchor: 20,
        ),
      );
      expect(player, isNotNull);
      final sheet = tester.getRect(find.byType(QueueSheet));
      final row = tester.getRect(find.text('Song 20'));
      expect((row.center.dy - sheet.center.dy).abs(), lessThan(60));
      // History above it is still there to scroll to.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(find.text('Song 15'), findsOneWidget);
    });
  }

  for (final entry in {'Material': material, 'Apple': apple}.entries) {
    testWidgets(
      '${entry.key}: dragging a Playing Next row reorders inside the section',
      (tester) async {
        final player = await _open(tester, entry.value);
        final handle = find.descendant(
          of: find.byKey(const ValueKey('q4')),
          matching: find.byIcon(Icons.drag_handle_rounded),
        );
        final g = await tester.startGesture(tester.getCenter(handle.first));
        await tester.pump(const Duration(milliseconds: 100));
        for (var i = 0; i < 10; i++) {
          await g.moveBy(const Offset(0, 12));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await g.up();
        await tester.pumpAndSettle();
        expect(player.movedNext, [(0, 1)]);
      },
    );
  }
}
