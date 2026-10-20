import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/tg_chat.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/state/caption_providers.dart';
import 'package:tg_music/state/playlist_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/ui/screens/playlist_detail_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/group_tile.dart';
import 'package:tg_music/ui/widgets/library_search.dart';
import 'package:tg_music/ui/widgets/sort_filter_bar.dart';
import 'package:tg_music/ui/widgets/track_actions.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

import '../support/telegram_fixtures.dart';
import 'gesture_test_support.dart';

/// The three visual styles, each in light brightness.
final _themes = <String, ThemeData>{
  'apple': AppTheme.buildApple(Brightness.light),
  'material': AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
  'oneUi': AppTheme.buildOneUi(Brightness.light),
};

Track _track(String id, String title) => makeTrack(id, title: title);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _themed(
  ThemeData theme,
  Widget home, {
  List<Override> overrides = const [],
}) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(
    theme: theme,
    home: Scaffold(body: home),
  ),
);

/// Dims only the cover and title: the title sits under an Opacity below 1,
/// the "Not available offline" label under none.
void main() {
  group('unavailable track row', () {
    for (final entry in _themes.entries) {
      testWidgets(
        '${entry.key}: cover and title dim, the label keeps full contrast',
        (tester) async {
          _phone(tester);
          await tester.pumpWidget(
            _themed(
              entry.value,
              ProviderScope(
                child: TrackTile(
                  track: _track('1_2', 'Dim Song'),
                  unavailable: true,
                  trailing: const Text('Not available offline'),
                ),
              ),
            ),
          );
          await tester.pump();

          final title = find.text('Dim Song');
          final dimmed = tester.widget<Opacity>(
            find.ancestor(of: title, matching: find.byType(Opacity)).first,
          );
          expect(dimmed.opacity, closeTo(0.4, 0.001));

          final label = find.text('Not available offline');
          expect(label, findsOneWidget);
          expect(
            find.ancestor(of: label, matching: find.byType(Opacity)),
            findsNothing,
            reason: 'the label must not be dimmed',
          );
        },
      );

      testWidgets('${entry.key}: an available row is not dimmed', (
        tester,
      ) async {
        _phone(tester);
        await tester.pumpWidget(
          _themed(
            entry.value,
            ProviderScope(
              child: TrackTile(track: _track('1_3', 'Bright Song')),
            ),
          ),
        );
        await tester.pump();
        expect(
          find.ancestor(
            of: find.text('Bright Song'),
            matching: find.byType(Opacity),
          ),
          findsNothing,
        );
      });
    }
  });

  group('library search hint', () {
    for (final entry in _themes.entries) {
      testWidgets('${entry.key}: reads "Search library"', (tester) async {
        _phone(tester);
        await tester.pumpWidget(
          _themed(
            entry.value,
            const ProviderScope(child: LibrarySearchField()),
          ),
        );
        await tester.pump();
        expect(find.text('Search library'), findsOneWidget);
        expect(find.text('Search'), findsNothing);
      });
    }
  });

  group('group totals', () {
    const group = LibraryGroup(
      field: GroupField.artist,
      key: 'Band',
      label: 'Band',
      trackCount: 4,
      totalDuration: Duration(minutes: 15, seconds: 25),
    );
    for (final entry in _themes.entries) {
      testWidgets('${entry.key}: total runtime is in words', (tester) async {
        _phone(tester);
        await tester.pumpWidget(
          _themed(entry.value, GroupListTile(group: group, onTap: () {})),
        );
        await tester.pump();
        expect(find.text('4 songs · 15 min 25 s'), findsOneWidget);
        expect(find.text('4 songs · 15:25'), findsNothing);
      });
    }
  });

  group('chat chip in the Favorites row', () {
    testWidgets('the chat chip sits in the same row as Favorites', (
      tester,
    ) async {
      _phone(tester);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        _themed(
          AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          const SortFilterBar(scope: 'songs', chatFilter: true),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            filterChatsProvider.overrideWithValue(
              const AsyncData([
                SourceChat(chatId: 1, title: 'Alpha', trackCount: 1),
              ]),
            ),
            sourceFilterIdsProvider.overrideWithValue(const <int>{}),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final chip = find.byKey(const ValueKey('chat-filter-chip'));
      expect(chip, findsOneWidget);
      expect(find.text('All chats'), findsOneWidget);
      expect(
        tester.getCenter(chip).dy,
        closeTo(tester.getCenter(find.text('Favorites')).dy, 2),
        reason: 'one row, not a second one below',
      );
    });

    testWidgets('no chat chip outside the Songs tab', (tester) async {
      _phone(tester);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        _themed(
          AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          const SortFilterBar(scope: 'group:album'),
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-filter-chip')), findsNothing);
    });
  });

  group('track actions: Remove from playlist', () {
    Future<void> openSheet(
      WidgetTester tester, {
      VoidCallback? onRemove,
    }) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            telegramEnabledProvider.overrideWith(TelegramOn.new),
            telegramConnectionProvider.overrideWith(TelegramConnected.new),
            playerServiceProvider.overrideWithValue(_Player()),
            playlistDaoProvider.overrideWithValue(_NoPlaylists()),
            libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
            trackCaptionProvider.overrideWith((ref, t) async => ''),
          ],
          child: MaterialApp(
            theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: TextButton(
                    onPressed: () => showTrackActions(
                      context,
                      ref,
                      sampleTrack,
                      onRemove: onRemove,
                    ),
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

    testWidgets('absent outside a playlist', (tester) async {
      await openSheet(tester);
      expect(find.text('Remove from playlist'), findsNothing);
    });

    testWidgets('in a playlist it removes the song through the callback', (
      tester,
    ) async {
      var removed = 0;
      await openSheet(tester, onRemove: () => removed++);
      expect(find.text('Remove from playlist'), findsOneWidget);
      await tester.ensureVisible(find.text('Remove from playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from playlist'));
      await tester.pumpAndSettle();
      expect(removed, 1);
      expect(
        find.text('Remove from playlist'),
        findsNothing,
        reason: 'sheet closed',
      );
    });
  });

  group('playlist rows: move semantics', () {
    testWidgets('Move up and Move down reorder the playlist', (tester) async {
      _phone(tester);
      final handle = tester.ensureSemantics();
      final dao = _RecordingDao();
      final tracks = [
        _track('1_1', 'Song A'),
        _track('1_2', 'Song B'),
        _track('1_3', 'Song C'),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playlistTracksProvider.overrideWith((ref, id) async => tracks),
            playlistDaoProvider.overrideWithValue(dao),
            telegramEnabledProvider.overrideWith(TelegramOn.new),
            telegramConnectionProvider.overrideWith(TelegramConnected.new),
            playerServiceProvider.overrideWithValue(_Player()),
            libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
            trackCaptionProvider.overrideWith((ref, t) async => ''),
            playerSnapshotProvider.overrideWith(
              (ref) => Stream.value(const PlayerSnapshot()),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
            home: const PlaylistDetailScreen(playlistId: 1, name: 'Mix'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The row's Semantics node carries the custom actions; call them the way
      // an assistive tech would, by their labels.
      Map<String?, VoidCallback> actionsOf(String title) {
        final node = tester.widget<Semantics>(
          find
              .ancestor(
                of: find.text(title),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is Semantics &&
                      (w.properties.customSemanticsActions?.isNotEmpty ??
                          false),
                ),
              )
              .first,
        );
        return {
          for (final e in node.properties.customSemanticsActions!.entries)
            e.key.label: e.value,
        };
      }

      expect(actionsOf('Song B').keys, containsAll(['Move up', 'Move down']));
      actionsOf('Song B')['Move up']!();
      await tester.pumpAndSettle();
      expect(dao.calls, [(1, 1, 0)]);

      // Song B is now the first row: no Move up, only Move down.
      expect(actionsOf('Song B').keys, ['Move down']);
      handle.dispose();
    });
  });
}

class _Player extends FakePlayer {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();
}

class _NoPlaylists extends Fake implements PlaylistDao {
  @override
  Future<List<Playlist>> playlists() async => const [];

  @override
  Future<Set<int>> playlistsContaining(String trackId) async => {};
}

/// Records each reorder as (playlist, old index, DAO new index).
class _RecordingDao extends Fake implements PlaylistDao {
  final List<(int, int, int)> calls = [];

  @override
  Future<void> reorder(int playlistId, int oldIndex, int newIndex) async {
    calls.add((playlistId, oldIndex, newIndex));
  }
}
