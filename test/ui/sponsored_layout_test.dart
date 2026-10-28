import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ads/sponsored.dart';
import 'package:tg_music/ads/sponsored_card_view.dart';
import 'package:tg_music/ads/sponsored_providers.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/sleep_timer.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/sleep_providers.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/track_swipe.dart';

import 'gesture_test_support.dart';

final _queue = [
  makeTrack('0_1', title: 'Song Zero'),
  makeTrack('1_2', title: 'Song One'),
  makeTrack('2_3', title: 'Song Two'),
];

PlayerSnapshot _snap(int i) => PlayerSnapshot(
  queue: _queue,
  index: i,
  duration: _queue[i].duration,
  position: const Duration(seconds: 42),
  nextTrack: i + 1 < _queue.length ? _queue[i + 1] : null,
  previousTrack: i > 0 ? _queue[i - 1] : null,
);

class _Index extends Notifier<int> {
  @override
  int build() => 0;
  void set(int v) => state = v;
}

final _indexProvider = NotifierProvider<_Index, int>(_Index.new);

SponsoredCard _card() => SponsoredCard.tryParse({
  'id': 'layout',
  'title': 'Layout card',
  'text': 'Shown on the second song only.',
  'sponsorName': 'Sponsor',
  'url': 'https://example.com/x',
  'buttonLabel': 'Visit the offer',
})!;

Future<void> _pumpAt(
  WidgetTester tester, {
  required Size size,
  required List<SponsoredCard> pool,
  int index = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  late ProviderContainer container;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerServiceProvider.overrideWithValue(FakePlayer()),
        playerStateProvider.overrideWith(
          (ref) => _snap(ref.watch(_indexProvider)),
        ),
        trackByIdProvider.overrideWith(
          (ref, id) async => _queue.firstWhere((t) => t.id == id),
        ),
        sleepTimerStateProvider.overrideWith(
          (ref) => Stream.value(const SleepTimerState.off()),
        ),
        sponsoredPoolProvider.overrideWithValue(pool),
        sponsoredPickerProvider.overrideWithValue(
          SponsoredPicker(
            now: () => DateTime(2026, 5, 1),
            random: math.Random(3),
          ),
        ),
      ],
      child: Builder(
        builder: (context) {
          container = ProviderScope.containerOf(context);
          return MaterialApp(
            theme: AppTheme.buildApple(Brightness.dark),
            home: const NowPlayingScreen(),
          );
        },
      ),
    ),
  );
  await tester.pump();
  if (index != 0) {
    container.read(_indexProvider.notifier).set(index);
  }
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('no card, no reserved space: the controls are where they were without a pool', (tester) async {
    await _pumpAt(tester, size: const Size(360, 800), pool: const []);
    final queueButton = find.byIcon(Icons.queue_music_rounded);
    final without = tester.getTopLeft(queueButton);
    expect(find.byType(SponsoredCardView), findsNothing);

    await _pumpAt(tester, size: const Size(360, 800), pool: [_card()]);
    // First song: the pool has a card but the first song never gets one.
    expect(find.byType(SponsoredCardView), findsNothing);
    expect(tester.getTopLeft(queueButton), without);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a card on the next song never moves the controls', (tester) async {
    await _pumpAt(tester, size: const Size(360, 800), pool: [_card()]);
    final queueButton = find.byIcon(Icons.queue_music_rounded);
    final before = tester.getTopLeft(queueButton);
    final artBefore = tester.getSize(find.byType(TrackSwipe));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(NowPlayingScreen)),
    );
    container.read(_indexProvider.notifier).set(1);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // At 360 dp the artwork is 304 px, so the full card (150 px) does not
    // fit its third (106 px): the compact card is shown instead.
    expect(find.byType(SponsoredCardView), findsOneWidget);
    expect(tester.widget<SponsoredCardView>(find.byType(SponsoredCardView)).compact, isTrue);
    expect(find.byTooltip('Visit the offer'), findsOneWidget);
    // Covers at most a third of the square artwork (304 px here).
    final art = tester.getSize(find.byType(TrackSwipe));
    expect(
      tester.getRect(find.byType(SponsoredCardView)).height,
      lessThanOrEqualTo(art.height * kSponsoredMaxOverlap + 0.5),
    );
    expect(tester.getTopLeft(queueButton), before);
    expect(tester.getSize(find.byType(TrackSwipe)).height, lessThanOrEqualTo(artBefore.height));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide artwork area gets the full card, with its body text', (tester) async {
    await _pumpAt(tester, size: const Size(700, 1000), pool: [_card()], index: 1);
    expect(find.byType(SponsoredCardView), findsOneWidget);
    expect(tester.widget<SponsoredCardView>(find.byType(SponsoredCardView)).compact, isFalse);
    expect(find.text('Shown on the second song only.'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an artwork area below the compact height skips the card', (tester) async {
    // 260 dp wide: a 204 px square, a third of which is 71 px (< 72 px).
    await _pumpAt(tester, size: const Size(260, 800), pool: [_card()], index: 1);
    expect(find.byType(SponsoredCardView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(360, 640), Size(360, 740)]) {
    testWidgets('short phone ${size.width.toInt()}x${size.height.toInt()}: no overflow with a card on screen', (tester) async {
      await _pumpAt(tester, size: size, pool: [_card()], index: 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('with no pool the slot is not shown at all', (tester) async {
    await _pumpAt(tester, size: const Size(360, 800), pool: const [], index: 1);
    expect(find.byType(SponsoredCardView), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
