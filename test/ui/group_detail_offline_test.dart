import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/ui/screens/group_detail_screen.dart';

Track _song(int id, String title) => Track(
  id: Track.makeId(1, id),
  chatId: 1,
  messageId: id,
  fileId: id,
  remoteUniqueId: 'ru_$id',
  title: title,
  artist: 'Local Artist',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * id),
);

/// Every network call fails: TDLib is unreachable.
class _DownTd extends Fake implements TdSender {
  @override
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    throw Exception('no network');
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets('an artist page lists the songs on the phone with Telegram down',
      (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // The database is real I/O: it runs outside the fake clock.
    final repo = await tester.runAsync(() async {
      final r = await LibraryRepository.open(path: inMemoryDatabasePath);
      await r.upsertTracks([_song(1, 'First Local'), _song(2, 'Second Local')]);
      return r;
    });
    addTearDown(() => tester.runAsync(() => repo!.close()));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo!),
          tdSenderProvider.overrideWithValue(_DownTd()),
          playerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
          playerServiceProvider.overrideWithValue(_NoPlayer()),
        ],
        child: const MaterialApp(
          home: GroupDetailScreen(
            field: GroupField.artist,
            groupKey: 'Local Artist',
            label: 'Local Artist',
          ),
        ),
      ),
    );
    // Let the query finish on real time, then draw the result.
    for (var i = 0; i < 5 && find.text('First Local').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }

    expect(find.text('First Local'), findsOneWidget);
    expect(find.text('Second Local'), findsOneWidget);
    expect(find.textContaining('Could'), findsNothing);
  });
}

class _NoPlayer extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();
}
