import 'package:flutter/material.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';

import '../support/telegram_fixtures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/tg_chat.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/state/songs_chat_filter_provider.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/screens/songs_tab.dart';

Track _track(int chatId, int messageId, String title) => Track(
  id: Track.makeId(chatId, messageId),
  chatId: chatId,
  messageId: messageId,
  fileId: messageId,
  remoteUniqueId: 'ru_${chatId}_$messageId',
  title: title,
  artist: 'Artist',
  album: 'Album',
  genre: 'Rock',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
);

class _FakePlayer extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();
}

final _library = [_track(1, 1, 'Alpha Song'), _track(2, 2, 'Beta Song')];

final _chats = [
  const SourceChat(chatId: 1, title: 'Alpha', trackCount: 1),
  const SourceChat(chatId: 2, title: 'Beta', trackCount: 3),
];

/// Pumps the Songs tab over [chats] and returns the container driving it.
Future<ProviderContainer> _pumpSongs(
  WidgetTester tester,
  SharedPreferences prefs, {
  required List<SourceChat> chats,
  List<Track> tracks = const [],
  List<LibraryQuery>? queries,
}) async {
  final container = ProviderContainer(
    overrides: [
      telegramEnabledProvider.overrideWith(TelegramOn.new),
      telegramConnectionProvider.overrideWith(TelegramConnected.new),
      sharedPreferencesProvider.overrideWithValue(prefs),
      sourceChatsProvider.overrideWith((ref) async => chats),
      libraryTracksProvider.overrideWith((ref, query) {
        queries?.add(query);
        return Future.value([
          for (final t in tracks)
            if (query.chatIds.isEmpty || query.chatIds.contains(t.chatId)) t,
        ]);
      }),
      downloadProgressProvider.overrideWith(
        (ref) => const Stream<DownloadProgress>.empty(),
      ),
      playerServiceProvider.overrideWithValue(_FakePlayer()),
      playerSnapshotProvider.overrideWith(
        (ref) => Stream.value(const PlayerSnapshot()),
      ),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SongsTab())),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('chat-filter-chip')));
  await tester.pumpAndSettle();
  expect(find.text('Filter by chat'), findsOneWidget);
}

void main() {
  void useTallView(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('chip shows All chats and opens the sheet', (tester) async {
    useTallView(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await _pumpSongs(tester, prefs, chats: _chats, tracks: _library);

    expect(find.text('All chats'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsNothing);
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);

    await _openSheet(tester);
    // Most songs first when nothing is selected.
    final rows = tester
        .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
        .map((t) => (t.title as Text).data)
        .toList();
    expect(rows, ['Beta', 'Alpha']);
    expect(find.text('3 songs'), findsOneWidget);
    expect(find.text('1 song'), findsOneWidget);
  });

  testWidgets('checking a chat filters songs, persists, and the chip clears', (
    tester,
  ) async {
    useTallView(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final queries = <LibraryQuery>[];
    final container = await _pumpSongs(
      tester,
      prefs,
      chats: _chats,
      tracks: _library,
      queries: queries,
    );

    await _openSheet(tester);
    await tester.tap(find.byKey(const ValueKey('chat-sheet-1')));
    await tester.pumpAndSettle();

    // Live: the list behind the sheet already reflects the change.
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsNothing);
    expect(container.read(songsChatFilterProvider), {1});
    expect(prefs.getStringList(songsChatFilterPrefKey), ['1']);
    expect(queries.last.chatIds, {1});

    // Dismiss the sheet by tapping the barrier above it.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('Filter by chat'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('chat-filter-chip')),
        matching: find.text('Alpha'),
      ),
      findsOneWidget,
    );

    // The inline x clears the filter.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Beta Song'), findsOneWidget);
    expect(container.read(songsChatFilterProvider), isEmpty);
    expect(prefs.getStringList(songsChatFilterPrefKey), isEmpty);
    expect(queries.last.chatIds, isEmpty);
  });

  testWidgets('Select all shows the count, Clear in the sheet resets it', (
    tester,
  ) async {
    useTallView(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = await _pumpSongs(
      tester,
      prefs,
      chats: _chats,
      tracks: _library,
    );

    await _openSheet(tester);
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(container.read(songsChatFilterProvider), {1, 2});
    expect(prefs.getStringList(songsChatFilterPrefKey)?.toSet(), {'1', '2'});
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('chat-filter-chip')),
        matching: find.text('2 chats'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(container.read(songsChatFilterProvider), isEmpty);
    expect(prefs.getStringList(songsChatFilterPrefKey), isEmpty);
    expect(find.text('Beta Song'), findsOneWidget);
    expect(find.text('Alpha Song'), findsOneWidget);
  });

  testWidgets('search narrows the list, case-insensitively and for Persian', (
    tester,
  ) async {
    useTallView(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await _pumpSongs(
      tester,
      prefs,
      chats: [
        ..._chats,
        const SourceChat(chatId: 3, title: 'کانال موسیقی', trackCount: 5),
      ],
    );

    await _openSheet(tester);
    expect(find.byType(CheckboxListTile), findsNWidgets(3));

    await tester.enterText(find.byType(TextField), 'BET');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-sheet-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-sheet-1')), findsNothing);
    expect(find.byKey(const ValueKey('chat-sheet-3')), findsNothing);

    // Arabic keyboard letters match Persian titles.
    await tester.enterText(find.byType(TextField), 'كانال');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-sheet-3')), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nothing like this');
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.textContaining('No chats match'), findsOneWidget);
  });

  testWidgets('Select all with a search active selects only matches, '
      'keeping already-selected chats', (tester) async {
    useTallView(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = await _pumpSongs(
      tester,
      prefs,
      chats: [
        ..._chats,
        const SourceChat(chatId: 3, title: 'Gamma', trackCount: 5),
      ],
    );

    await _openSheet(tester);
    // Chat 3 is selected before searching; it does not match "BET".
    await tester.tap(find.byKey(const ValueKey('chat-sheet-3')));
    await tester.pumpAndSettle();
    expect(container.read(songsChatFilterProvider), {3});

    await tester.enterText(find.byType(TextField), 'BET');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(container.read(songsChatFilterProvider), {2, 3});
    expect(prefs.getStringList(songsChatFilterPrefKey)?.toSet(), {'2', '3'});
    expect(find.byKey(const ValueKey('chat-sheet-1')), findsNothing);
  });

  testWidgets('150 chats render lazily without errors', (tester) async {
    useTallView(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await _pumpSongs(
      tester,
      prefs,
      chats: [
        for (var i = 1; i <= 150; i++)
          SourceChat(chatId: i, title: 'Chat $i', trackCount: i),
      ],
    );

    await _openSheet(tester);
    expect(tester.takeException(), isNull);
    // Only the rows near the viewport are built.
    expect(find.byType(CheckboxListTile).evaluate().length, lessThan(40));
    expect(find.byKey(const ValueKey('chat-sheet-150')), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Chat 149');
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
