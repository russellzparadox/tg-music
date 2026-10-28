import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/state/caption_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/screens/group_detail_screen.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/message_text.dart';

import 'gesture_test_support.dart';

final _material = AppTheme.build(AppTheme.fallbackScheme(Brightness.light));
final _apple = AppTheme.buildApple(Brightness.dark);

/// Opens Now Playing. [loading] keeps the caption request pending forever.
Future<void> _openPlayer(
  WidgetTester tester,
  Track track, {
  String? fetched,
  bool loading = false,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...playerOverrides(FakePlayer(), queue: [track]),
        trackCaptionProvider.overrideWith(
          (ref, t) =>
              loading ? Completer<String?>().future : Future.value(fetched),
        ),
        libraryTracksProvider.overrideWith((ref, q) async => <Track>[]),
      ],
      child: MaterialApp(
        theme: theme ?? _material,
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
}

void main() {
  // The slot's height, for each state and theme. It must never change.
  double slotHeight(WidgetTester tester) =>
      tester.getSize(find.byKey(const ValueKey('message-text-slot'))).height;

  final states = <String, ({String? caption, String? fetched, bool loading})>{
    'no text': (caption: null, fetched: null, loading: false),
    'loading': (caption: null, fetched: null, loading: true),
    'with text': (caption: 'Hello\nhttps://x.y', fetched: null, loading: false),
  };
  for (final theme in <String, ThemeData>{
    'material': _material,
    'apple': _apple,
  }.entries) {
    for (final state in states.entries) {
      testWidgets(
        'message slot keeps one height: ${state.key} (${theme.key})',
        (tester) async {
          final s = state.value;
          await _openPlayer(
            tester,
            makeTrack('1_2').copyWith(caption: s.caption),
            fetched: s.fetched,
            loading: s.loading,
            theme: theme.value,
          );
          expect(slotHeight(tester), kMessageTextSlotHeight);
          await tester.pump(const Duration(milliseconds: 100));
        },
      );
    }
  }

  testWidgets('tapping the preview opens the full text in a sheet', (
    tester,
  ) async {
    await _openPlayer(
      tester,
      makeTrack('1_2').copyWith(caption: 'Hello\nhttps://x.y'),
    );
    expect(find.byType(MessageTextCard), findsOneWidget);
    // Collapsed: no inline expansion and no sheet.
    expect(find.byType(SelectableText), findsNothing);
    await tester.tap(find.byType(MessageTextCard));
    await tester.pumpAndSettle();
    final full = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(full.textSpan!.toPlainText(), 'Hello\nhttps://x.y');
    expect(find.text('Message'), findsOneWidget);
    // The card itself stays one line tall.
    expect(slotHeight(tester), kMessageTextSlotHeight);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('the load-status slot is always laid out at a fixed size', (
    tester,
  ) async {
    // The download status now takes the message card's slot (one 48 dp slot),
    // so the fixed-size slot is the shared one.
    await _openPlayer(tester, makeTrack('1_2'));
    final slot = find.byKey(const ValueKey('message-text-slot'));
    expect(slot, findsOneWidget);
    expect(tester.getSize(slot).height, kMessageTextSlotHeight);
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('fetched text appears; empty or unknown text shows nothing', (
    tester,
  ) async {
    await _openPlayer(tester, makeTrack('1_2'), fetched: 'From Telegram');
    expect(find.text('From Telegram'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
  });

  for (final fetched in <String?>['', null]) {
    testWidgets('no card for ${fetched == null ? 'null' : 'empty'} text', (
      tester,
    ) async {
      await _openPlayer(tester, makeTrack('1_2'), fetched: fetched);
      expect(find.byType(Card), findsNothing);
      expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
    });
  }

  testWidgets('tapping the artist or album opens that group', (tester) async {
    await _openPlayer(tester, makeTrack('1_2'));
    await tester.tap(find.text('Fake Artist'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupDetailScreen), findsOneWidget);
    expect(
      tester.widget<GroupDetailScreen>(find.byType(GroupDetailScreen)).groupKey,
      'Fake Artist',
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    await tester.tap(find.text('Fake Album'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<GroupDetailScreen>(find.byType(GroupDetailScreen)).groupKey,
      'Fake Album',
    );
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('unknown artist and album are not tappable', (tester) async {
    final t = makeTrack('1_2')
        .copyWith(artist: Track.unknownArtist, album: Track.unknownAlbum);
    await _openPlayer(tester, t);
    await tester.tap(find.text(Track.unknownArtist));
    await tester.pumpAndSettle();
    expect(find.byType(GroupDetailScreen), findsNothing);
    expect(find.text(Track.unknownAlbum), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
  });
}
