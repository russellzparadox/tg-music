import 'package:flutter/material.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';

import '../support/telegram_fixtures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/state/caption_providers.dart';
import 'package:tg_music/state/playlist_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/track_actions.dart';

import 'gesture_test_support.dart';

class _RecordingPlayer extends FakePlayer {
  final List<String> calls = [];

  @override
  void playNext(Track track) => calls.add('playNext:${track.id}');

  @override
  void addToQueue(Track track) => calls.add('addToQueue:${track.id}');
}

/// No playlists, so the playlist sheet opens without a database.
class _EmptyPlaylists extends Fake implements PlaylistDao {
  @override
  Future<List<Playlist>> playlists() async => const [];

  @override
  Future<Set<int>> playlistsContaining(String trackId) async => {};
}

Future<void> _openSheet(WidgetTester tester, _RecordingPlayer player) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        telegramEnabledProvider.overrideWith(TelegramOn.new),
        telegramConnectionProvider.overrideWith(TelegramConnected.new),
        playerServiceProvider.overrideWithValue(player),
        playlistDaoProvider.overrideWithValue(_EmptyPlaylists()),
        libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
        trackCaptionProvider.overrideWith((ref, t) async => ''),
      ],
      child: MaterialApp(
        theme: AppTheme.build(
          ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4)),
        ),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Center(
              child: TextButton(
                onPressed: () => showTrackActions(context, ref, sampleTrack),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('quick row has three tiles in place of the old rows', (
    tester,
  ) async {
    await _openSheet(tester, _RecordingPlayer());
    expect(find.byType(FilledButton), findsNWidgets(3));
    for (final label in ['Play next', 'Add to queue', 'Add to playlist']) {
      expect(find.bySemanticsLabel(label), findsOneWidget);
      expect(
        find.ancestor(of: find.text(label), matching: find.byType(ListTile)),
        findsNothing,
        reason: '$label is no longer a list row',
      );
      final size = tester.getSize(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(FilledButton),
        ),
      );
      expect(size.height, greaterThanOrEqualTo(72));
      expect(size.width, greaterThanOrEqualTo(48));
    }
    // The rows after the quick actions keep their order.
    final favorite = tester.getTopLeft(find.text('Add to favorites')).dy;
    final download = tester.getTopLeft(find.text('Keep offline')).dy;
    final save = tester.getTopLeft(find.text('Export to phone storage')).dy;
    final quick = tester.getTopLeft(find.text('Play next')).dy;
    expect(quick < favorite && favorite < download && download < save, isTrue);
  });

  testWidgets('Show message opens the sheet with its empty state', (
    tester,
  ) async {
    await _openSheet(tester, _RecordingPlayer());
    await tester.ensureVisible(find.text('Show message'));
    await tester.tap(find.text('Show message'));
    await tester.pumpAndSettle();
    expect(find.text('Message'), findsOneWidget);
    expect(find.text('No message text'), findsOneWidget);
  });

  testWidgets('Play next tile calls playNext', (tester) async {
    final player = _RecordingPlayer();
    await _openSheet(tester, player);
    await tester.tap(find.text('Play next'));
    await tester.pumpAndSettle();
    expect(player.calls, ['playNext:${sampleTrack.id}']);
    expect(find.text('Will play next'), findsOneWidget);
  });

  testWidgets('Add to queue tile calls addToQueue', (tester) async {
    final player = _RecordingPlayer();
    await _openSheet(tester, player);
    await tester.tap(find.text('Add to queue'));
    await tester.pumpAndSettle();
    expect(player.calls, ['addToQueue:${sampleTrack.id}']);
    expect(find.text('Added to queue'), findsOneWidget);
  });

  testWidgets('Add to playlist tile opens the playlist sheet', (tester) async {
    final player = _RecordingPlayer();
    await _openSheet(tester, player);
    await tester.tap(find.text('Add to playlist'));
    await tester.pumpAndSettle();
    expect(player.calls, isEmpty);
    // The track sheet closed and the playlist sheet opened in its place.
    expect(find.text('Add to favorites'), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
