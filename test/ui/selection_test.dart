import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/selection_providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/selection_bar.dart';

import 'gesture_test_support.dart';

/// Records the bulk calls the selection bar makes.
class _RecordingPlayer extends FakePlayer {
  List<Track>? played;
  int? startIndex;
  List<Track>? playedNext;
  List<Track>? queued;

  @override
  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async {
    played = tracks;
    this.startIndex = startIndex;
  }

  @override
  void playNextAll(List<Track> tracks) => playedNext = tracks;

  @override
  void addAllToQueue(List<Track> tracks) => queued = tracks;
}

final _songs = [
  makeTrack('a', title: 'Alpha'),
  makeTrack('b', title: 'Bravo'),
  makeTrack('c', title: 'Charlie'),
];

Future<ProviderContainer> _pump(
  WidgetTester tester,
  PlayerService player, {
  double width = 400,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [playerServiceProvider.overrideWithValue(player)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.build(
          ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4)),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Consumer(
          builder: (context, ref, _) {
            final active = ref.watch(selectionProvider.select((s) => s.active));
            return Scaffold(
              appBar: active ? const SelectionTopBar() : null,
              body: const SizedBox.expand(),
            );
          },
        ),
      ),
    ),
  );
  return container;
}

/// Selects Charlie first, then Alpha: tap order differs from display order.
Future<void> _selectCThenA(WidgetTester tester, ProviderContainer c) async {
  c.read(selectionProvider.notifier)
    ..start('songs', _songs, 'c')
    ..toggle('a');
  await tester.pumpAndSettle();
}

Future<void> _overflow(WidgetTester tester, String item) async {
  await tester.tap(find.byTooltip('More'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('bar shows the count; select all toggles its label', (
    tester,
  ) async {
    final c = await _pump(tester, _RecordingPlayer());
    await _selectCThenA(tester, c);
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.byTooltip('Select all'), findsOneWidget);

    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);
    expect(c.read(selectionProvider).ids, {'a', 'b', 'c'});
    expect(find.byTooltip('Deselect all'), findsOneWidget);

    // Deselect all unticks everything but stays in selection mode.
    await tester.tap(find.byTooltip('Deselect all'));
    await tester.pumpAndSettle();
    expect(c.read(selectionProvider).active, isTrue);
    expect(c.read(selectionProvider).ids, isEmpty);
    expect(find.byTooltip('Select all'), findsOneWidget);
  });

  testWidgets('Play passes tracks in display order and clears', (tester) async {
    final player = _RecordingPlayer();
    final c = await _pump(tester, player);
    await _selectCThenA(tester, c);
    await tester.tap(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    expect(player.played!.map((t) => t.id), ['a', 'c']);
    expect(player.startIndex, 0);
    expect(c.read(selectionProvider).active, isFalse);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Play next calls the bulk method with the right snackbar', (
    tester,
  ) async {
    final player = _RecordingPlayer();
    final c = await _pump(tester, player);
    await _selectCThenA(tester, c);
    await _overflow(tester, 'Play next');
    expect(player.playedNext!.map((t) => t.id), ['a', 'c']);
    expect(find.text('Will play 2 songs next'), findsOneWidget);
    expect(c.read(selectionProvider).active, isFalse);
  });

  testWidgets('Play next with one song uses the singular text', (tester) async {
    final player = _RecordingPlayer();
    final c = await _pump(tester, player);
    c.read(selectionProvider.notifier).start('songs', _songs, 'b');
    await tester.pumpAndSettle();
    await _overflow(tester, 'Play next');
    expect(player.playedNext!.map((t) => t.id), ['b']);
    expect(find.text('Will play next'), findsOneWidget);
  });

  testWidgets('Add to queue calls the bulk method with the right snackbar', (
    tester,
  ) async {
    final player = _RecordingPlayer();
    final c = await _pump(tester, player);
    await _selectCThenA(tester, c);
    await _overflow(tester, 'Add to queue');
    expect(player.queued!.map((t) => t.id), ['a', 'c']);
    expect(find.text('Added 2 songs to the queue'), findsOneWidget);
    expect(c.read(selectionProvider).active, isFalse);
  });

  testWidgets('close clears the selection', (tester) async {
    final c = await _pump(tester, _RecordingPlayer());
    await _selectCThenA(tester, c);
    await tester.tap(find.byTooltip('Cancel selection'));
    await tester.pumpAndSettle();
    expect(c.read(selectionProvider).active, isFalse);
    expect(find.byType(SelectionTopBar), findsNothing);
  });

  testWidgets('bar fits at 360 dp and text scale 1.3', (tester) async {
    final c = await _pump(
      tester,
      _RecordingPlayer(),
      width: 360,
      textScale: 1.3,
    );
    c.read(selectionProvider.notifier)
      ..start('songs', _songs, 'a')
      ..selectAll();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('3 selected'), findsOneWidget);
    for (final tip in [
      'Cancel selection',
      'Deselect all',
      'Play',
      'Add to playlist',
      'More',
    ]) {
      expect(find.byTooltip(tip), findsOneWidget, reason: tip);
    }
    // The count sits left of the buttons and ellipsizes instead of pushing.
    expect(
      tester.getTopRight(find.text('3 selected')).dx,
      lessThanOrEqualTo(tester.getTopLeft(find.byTooltip('Deselect all')).dx),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  });
}
