import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/data/search_history_dao.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sort_filter_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/screens/group_detail_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/library_search.dart';

/// The copy of a widget the user can see and tap. SearchAnchor builds its
/// suggestions twice (the other copy is offstage), so finders must skip it.
Finder _key(String k) => find.byKey(ValueKey(k)).hitTestable();
Finder _chip(String label) =>
    find.widgetWithText(ChoiceChip, label).hitTestable();
Finder _text(String t) => find.text(t).hitTestable();
Finder _textContaining(String t) => find.textContaining(t).hitTestable();

class _FakePlayer extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();
}

/// In-memory history. The real DAO writes in a database transaction, which
/// does not complete under the widget tester's fake clock.
class _FakeHistory extends Fake implements SearchHistoryDao {
  @override
  Future<List<String>> recent({int limit = 8}) async => const [];

  @override
  Future<void> record(String query) async {}
}

class _YtOn extends YouTubeEnabledNotifier {
  @override
  bool build() => true;
}

Track _song(
  int messageId, {
  required String title,
  required String artist,
  required String album,
  required String genre,
}) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: messageId,
  remoteUniqueId: 'ru_$messageId',
  title: title,
  artist: artist,
  album: album,
  genre: genre,
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
);

/// Every network-facing provider, overridden to fail if anything reads it.
List<Override> _networkDown() => [
  tdClientProvider.overrideWith((ref) => throw StateError('offline')),
  tdSenderProvider.overrideWith((ref) => throw StateError('offline')),
  authServiceProvider.overrideWith((ref) => throw StateError('offline')),
  chatServiceProvider.overrideWith((ref) => throw StateError('offline')),
  chatsProvider.overrideWith((ref) => throw StateError('offline')),
  syncServiceProvider.overrideWith((ref) => throw StateError('offline')),
  downloadServiceProvider.overrideWith((ref) => throw StateError('offline')),
  thumbnailServiceProvider.overrideWith((ref) => throw StateError('offline')),
  proxyServiceProvider.overrideWith((ref) => throw StateError('offline')),
  ytApiProvider.overrideWith((ref) => throw StateError('offline')),
  ytSearchProvider.overrideWith((ref, _) => throw StateError('offline')),
  ytSuggestionsProvider.overrideWith((ref, _) => throw StateError('offline')),
];

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    await repo.upsertTracks([
      _song(
        1,
        title: 'Money',
        artist: 'Pink Floyd',
        album: 'The Dark Side',
        genre: 'Prog Rock',
      ),
      _song(
        2,
        title: 'Time',
        artist: 'Pink Floyd',
        album: 'The Dark Side',
        genre: 'Prog Rock',
      ),
      _song(
        3,
        title: 'Bohemian',
        artist: 'Queen',
        album: 'A Night',
        genre: 'Rock',
      ),
    ]);
    await PlaylistDao(repo).create('Pink Mix');
  });

  tearDown(() => repo.close());

  /// Pumps the field in a Scaffold, with the repo and the network overrides.
  Future<void> pumpField(
    WidgetTester tester, {
    List<Override> extra = const [],
    bool youtube = false,
    ThemeData? theme,
  }) async {
    // A phone: the search view is full screen (wider screens get a docked
    // view capped at a few hundred pixels).
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          searchHistoryDaoProvider.overrideWithValue(_FakeHistory()),
          playerServiceProvider.overrideWithValue(_FakePlayer()),
          playerSnapshotProvider.overrideWith(
            (ref) => Stream.value(const PlayerSnapshot()),
          ),
          downloadProgressProvider.overrideWith(
            (ref) => const Stream<DownloadProgress>.empty(),
          ),
          youTubeEnabledProvider.overrideWith(
            () => youtube ? _YtOn() : _NoYt(),
          ),
          ...extra,
        ],
        child: MaterialApp(
          theme:
              theme ??
              AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.only(top: 40),
              child: LibrarySearchField(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Opens the search view and types [text]. The search runs after the
  /// debounce, on the real database, so the test waits for it in real time.
  Future<void> search(WidgetTester tester, String text) async {
    await tester.tap(find.byType(SearchBar));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).first, text);
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Lets real async work (the database) finish, pumping between steps.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 200; i++) {
      if (finder.evaluate().isNotEmpty) {
        // Let the route and the view finish opening before anything is tapped.
        await tester.pumpAndSettle();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(finder, findsWidgets);
  }

  testWidgets('shows the sections and filter chips for a query', (
    tester,
  ) async {
    await pumpField(tester);
    await search(tester, 'pink');
    await waitFor(tester, _key('library-section-artists'));

    for (final label in [
      'All',
      'Songs',
      'Artists',
      'Albums',
      'Genres',
      'Playlists',
    ]) {
      // The chips scroll sideways, so later chips may be off screen.
      expect(
        find.widgetWithText(ChoiceChip, label),
        findsWidgets,
        reason: label,
      );
    }
    expect(_key('library-section-songs'), findsOneWidget);
    expect(_key('library-section-artists'), findsOneWidget);
    expect(_key('library-section-playlists'), findsOneWidget);
    expect(_key('artist-Pink Floyd'), findsOneWidget);
    expect(_text('Pink Mix'), findsOneWidget);
    // Genres and albums that match show too; "pink" matches no album.
    expect(_key('library-section-albums'), findsNothing);
  });

  for (final (name, theme) in [
    ('Apple', AppTheme.buildApple(Brightness.light)),
    ('One UI', AppTheme.buildOneUi(Brightness.light)),
  ]) {
    testWidgets('the same sections and chips in the $name style', (
      tester,
    ) async {
      await pumpField(tester, theme: theme);
      await search(tester, 'pink');
      await waitFor(tester, _key('library-section-artists'));
      expect(find.widgetWithText(ChoiceChip, 'Albums'), findsWidgets);
      expect(_key('artist-Pink Floyd'), findsOneWidget);
      expect(_key('library-section-playlists'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a genre query shows the genre with its song count', (
    tester,
  ) async {
    await pumpField(tester);
    await search(tester, 'prog');
    await waitFor(tester, _key('genre-Prog Rock'));
    expect(find.textContaining('2 songs'), findsWidgets);
    expect(_key('library-section-genres'), findsOneWidget);
  });

  testWidgets('a section with more than five matches offers See all', (
    tester,
  ) async {
    // Database work runs in real time, outside the fake clock.
    await tester.runAsync(
      () => repo.upsertTracks([
        for (var i = 1; i <= 6; i++)
          _song(
            100 + i,
            title: 'Tune $i',
            artist: 'Zed $i',
            album: 'Album $i',
            genre: 'Genre $i',
          ),
      ]),
    );
    await pumpField(tester);
    await search(tester, 'zed');
    await waitFor(tester, _key('library-section-artists'));
    expect(_key('library-see-all-artists'), findsOneWidget);
    expect(_key('artist-Zed 6'), findsNothing);

    await tester.tap(_key('library-see-all-artists'));
    await tester.pump();
    await waitFor(tester, _key('artist-Zed 6'));
    expect(_key('library-section-songs'), findsNothing);
    expect(find.textContaining('Zed'), findsWidgets);
  });

  testWidgets('a chip shows only its section, with all rows', (tester) async {
    await pumpField(tester);
    await search(tester, 'pink');
    await waitFor(tester, _key('library-section-artists'));

    await tester.tap(_chip('Artists'));
    await tester.pump();
    await waitFor(tester, _key('artist-Pink Floyd'));
    expect(_key('library-section-songs'), findsNothing);
    expect(_key('library-section-playlists'), findsNothing);
  });

  testWidgets('tapping an artist opens its group page', (tester) async {
    // The page's own song list is not under test; keep its query off the
    // database so no database timer outlives the test.
    await pumpField(
      tester,
      extra: [
        libraryTracksProvider.overrideWith((ref, _) => Future.value(const [])),
      ],
    );
    await search(tester, 'pink');
    await waitFor(tester, _key('artist-Pink Floyd'));

    await tester.tap(_key('artist-Pink Floyd'));
    await tester.pump();
    await waitFor(tester, find.byType(GroupDetailScreen));
    expect(find.byType(GroupDetailScreen), findsOneWidget);
    expect(
      tester.widget<GroupDetailScreen>(find.byType(GroupDetailScreen)).groupKey,
      'Pink Floyd',
    );
    // Leave the page and drain its timers before the test ends.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('search works with every network provider overridden to throw', (
    tester,
  ) async {
    await pumpField(tester, extra: _networkDown());
    await search(tester, 'pink');
    await waitFor(tester, _key('library-section-artists'));
    expect(_key('artist-Pink Floyd'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the YouTube row appears only when YouTube Music is enabled', (
    tester,
  ) async {
    await pumpField(tester);
    await search(tester, 'pink');
    await waitFor(tester, _key('artist-Pink Floyd'));
    expect(_key('library-search-youtube'), findsNothing);
    expect(_textContaining('YouTube Music'), findsNothing);
  });

  testWidgets('the YouTube row, last, when YouTube Music is on', (
    tester,
  ) async {
    await pumpField(tester, youtube: true);
    await search(tester, 'pink');
    await waitFor(tester, _key('library-search-youtube'));
    expect(_text("Search YouTube Music for 'pink'"), findsOneWidget);
  });
}

/// YouTube Music off: the default notifier, with the flag forced to false.
class _NoYt extends YouTubeEnabledNotifier {
  @override
  bool build() => false;
}
