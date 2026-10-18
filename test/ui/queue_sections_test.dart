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
  final movedNext = <(int, int)>[];

  @override
  Future<void> skipTo(int index) async => skipped.add(index);

  @override
  void removeFromQueue(int index) => removed.add(index);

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
  order: const [0, 1, 3, 2],
  nextUp: const [4, 5],
  anchor: 1,
);

Future<_Player> _open(
  WidgetTester tester,
  ThemeData theme, {
  PlayerSnapshot? snapshot,
}) async {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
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

  testWidgets('dragging a Playing Next row reorders inside the section', (
    tester,
  ) async {
    final player = await _open(tester, material);
    final handle = find.descendant(
      of: find.byKey(const ValueKey('q4')),
      matching: find.byIcon(Icons.drag_handle),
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
  });
}
