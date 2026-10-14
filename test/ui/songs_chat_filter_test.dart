import 'package:flutter/material.dart';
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

final _library = [
  _track(1, 1, 'Alpha Song'),
  _track(2, 2, 'Beta Song'),
];

void main() {
  testWidgets('chat chips filter the Songs list and persist the selection',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    final queries = <LibraryQuery>[];
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      sourceChatsProvider.overrideWith((ref) async => const [
            SourceChat(chatId: 1, title: 'Alpha', trackCount: 1),
            SourceChat(chatId: 2, title: 'Beta', trackCount: 1),
          ]),
      libraryTracksProvider.overrideWith((ref, query) {
        queries.add(query);
        return Future.value([
          for (final t in _library)
            if (query.chatIds.isEmpty || query.chatIds.contains(t.chatId)) t,
        ]);
      }),
      downloadProgressProvider
          .overrideWith((ref) => const Stream<DownloadProgress>.empty()),
      playerServiceProvider.overrideWithValue(_FakePlayer()),
      playerSnapshotProvider
          .overrideWith((ref) => Stream.value(const PlayerSnapshot())),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SongsTab())),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);
    expect(find.text('Alpha · 1'), findsOneWidget);

    await tester.tap(find.text('Alpha · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsNothing);
    expect(container.read(songsChatFilterProvider), {1});
    expect(prefs.getStringList(songsChatFilterPrefKey), ['1']);

    await tester.tap(find.text('All chats'));
    await tester.pumpAndSettle();
    expect(find.text('Beta Song'), findsOneWidget);
    expect(container.read(songsChatFilterProvider), isEmpty);
    expect(prefs.getStringList(songsChatFilterPrefKey), isEmpty);
    expect(queries.last.chatIds, isEmpty);
  });
}
