import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/data/recycle_bin_dao.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/recycle_bin_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/storage/cache_manager.dart';
import 'package:tg_music/telegram/message_delete_service.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/ui/screens/recycle_bin_screen.dart';
import 'package:tg_music/ui/widgets/recycle_bin_actions.dart';

Track _track(String id, {int chatId = 1, int messageId = 1}) => Track(
  id: id,
  chatId: chatId,
  messageId: messageId,
  fileId: 1,
  remoteUniqueId: 'ru_$id',
  title: 'Song $id',
  duration: const Duration(minutes: 3),
  fileSize: 1,
  mimeType: 'audio/mpeg',
  fileName: '$id.mp3',
  dateAdded: DateTime(2024),
);

td.MessageProperties _props({bool all = false, bool self = false}) =>
    td.MessageProperties(
      canBeCopiedToSecretChat: false,
      canBeDeletedOnlyForSelf: self,
      canBeDeletedForAllUsers: all,
      canBeEdited: false,
      canBeForwarded: false,
      canBePaid: false,
      canBePinned: false,
      canBeReplied: false,
      canBeRepliedInAnotherChat: false,
      canBeSaved: false,
      canBeSharedInStory: false,
      canEditSchedulingState: false,
      canGetEmbeddingCode: false,
      canGetLink: false,
      canGetMediaTimestampLinks: false,
      canGetMessageThread: false,
      canGetReadDate: false,
      canGetStatistics: false,
      canGetViewers: false,
      canRecognizeSpeech: false,
      canReportChat: false,
      canReportReactions: false,
      canReportSupergroupSpam: false,
      canSetFactCheck: false,
      needShowStatistics: false,
    );

/// Answers GetMessage/GetMessageProperties from [props] (by message id) and
/// records DeleteMessages calls.
class _FakeTd extends Fake implements TdClient {
  _FakeTd(this.props);
  final Map<int, td.MessageProperties> props;
  final deletes = <td.DeleteMessages>[];
  bool fail = false;

  @override
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (fail) throw TdException(400, 'MESSAGE_NOT_FOUND');
    if (fn is td.GetMessage) return const td.Ok() as T;
    if (fn is td.GetMessageProperties) return props[fn.messageId]! as T;
    if (fn is td.DeleteMessages) {
      deletes.add(fn);
      return const td.Ok() as T;
    }
    throw UnimplementedError('$fn');
  }
}

/// A queue that behaves like PlayerService.removeFromQueue for indexes.
class _FakePlayer extends Fake implements PlayerService {
  _FakePlayer(this.queue, this.index);
  final List<Track> queue;
  int? index;
  final removed = <String>[];

  @override
  PlayerSnapshot get snapshot =>
      PlayerSnapshot(queue: List.of(queue), index: index);

  @override
  void removeFromQueue(int i) {
    removed.add(queue[i].id);
    queue.removeAt(i);
    final cur = index;
    if (cur == null) return;
    if (queue.isEmpty) {
      index = null;
    } else if (i < cur) {
      index = cur - 1;
    } else if (i == cur) {
      index = cur < queue.length ? cur : null;
    }
  }
}

class _FakeCache extends Fake implements CacheManager {
  final cleared = <String>[];

  @override
  Future<int> clearTrack(Track t) async {
    cleared.add(t.id);
    return 0;
  }
}

class _FakeDao extends Fake implements RecycleBinDao {
  final hidden = <String>[];
  final restored = <String>[];
  final removedRows = <String>[];
  final purged = <String>[];

  @override
  Future<void> hide(List<String> trackIds) async => hidden.addAll(trackIds);

  @override
  Future<void> restore(List<String> trackIds) async =>
      restored.addAll(trackIds);

  @override
  Future<void> removeRows(List<String> trackIds) async =>
      removedRows.addAll(trackIds);

  @override
  Future<void> purge(List<String> ids) async => purged.addAll(ids);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('database', () {
    late LibraryRepository repo;
    late RecycleBinDao dao;

    setUp(() async {
      repo = await LibraryRepository.open(path: inMemoryDatabasePath);
      dao = RecycleBinDao(repo);
      await repo.upsertTracks([_track('1_1'), _track('1_2', messageId: 2)]);
    });
    tearDown(() => repo.close());

    test('hide + undo (restore) brings the track back', () async {
      final player = _FakePlayer([], null);
      await recycleTracks(dao, player, ['1_1']);
      expect((await dao.hiddenTracks()).map((t) => t.id), ['1_1']);
      expect((await repo.tracksByIds(['1_1', '1_2'])).map((t) => t.id), [
        '1_2',
      ]);

      await dao.restore(['1_1']);
      expect(await dao.hiddenTracks(), isEmpty);
      expect((await repo.tracksByIds(['1_1'])).map((t) => t.id), ['1_1']);
    });

    test('hidden tracks leave playlist content and counts', () async {
      final playlists = PlaylistDao(repo);
      final p = await playlists.create('Mix');
      await playlists.addTracks(p.id, ['1_1', '1_2']);
      await dao.hide(['1_1']);
      expect((await playlists.tracks(p.id)).map((t) => t.id), ['1_2']);
      expect((await playlists.playlists()).single.trackCount, 1);
      await dao.restore(['1_1']);
      expect((await playlists.tracks(p.id)).map((t) => t.id), ['1_1', '1_2']);
    });

    test(
      'removeRows after a deleted result; notAllowed keeps the row',
      () async {
        await dao.hide(['1_1', '1_2']);
        final client = _FakeTd({1: _props(all: true), 2: _props()});
        final cleared = <String>[];
        final summary = await runChatDelete(
          tracks: await dao.hiddenTracks(),
          service: MessageDeleteService(client),
          dao: dao,
          clearFile: (t) async => cleared.add(t.id),
        );
        expect(summary.deleted, 1);
        expect(summary.notAllowed, 1);
        expect(cleared, ['1_1']);
        expect((await dao.hiddenTracks()).map((t) => t.id), ['1_2']);
        expect(
          summary.message,
          "Deleted 1. 1 couldn't be deleted (no permission)",
        );
      },
    );
  });

  group('queue', () {
    test('recycled tracks leave the queue, current one last', () async {
      final q = [_track('a'), _track('b'), _track('c'), _track('d')];
      final player = _FakePlayer(q, 1);
      final dao = _FakeDao();
      await recycleTracks(dao, player, ['b', 'd']);
      expect(dao.hidden, ['b', 'd']);
      expect(player.removed, ['d', 'b']);
      expect(player.queue.map((t) => t.id), ['a', 'c']);
      expect(player.index, 1); // continues with c
    });
  });

  group('MessageDeleteService', () {
    test('deletable for everyone: revoke true', () async {
      final client = _FakeTd({1: _props(all: true, self: true)});
      final r = await MessageDeleteService(client)
          .deleteFromChat(_track('1_1'));
      expect(r, DeleteResult.deleted);
      expect(client.deletes.single.revoke, isTrue);
      expect(client.deletes.single.messageIds, [1]);
    });

    test('only for self: asks, then revoke false', () async {
      final client = _FakeTd({1: _props(self: true)});
      var asked = 0;
      final r = await MessageDeleteService(client).deleteFromChat(
        _track('1_1'),
        confirmSelfOnly: () async {
          asked++;
          return true;
        },
      );
      expect(r, DeleteResult.deleted);
      expect(asked, 1);
      expect(client.deletes.single.revoke, isFalse);
    });

    test('only for self, declined: notAllowed and nothing deleted', () async {
      final client = _FakeTd({1: _props(self: true)});
      final r = await MessageDeleteService(client)
          .deleteFromChat(_track('1_1'), confirmSelfOnly: () async => false);
      expect(r, DeleteResult.notAllowed);
      expect(client.deletes, isEmpty);
    });

    test('no permission: notAllowed', () async {
      final client = _FakeTd({1: _props()});
      final r = await MessageDeleteService(client)
          .deleteFromChat(_track('1_1'));
      expect(r, DeleteResult.notAllowed);
      expect(client.deletes, isEmpty);
    });

    test('TDLib error or no client: failed', () async {
      final client = _FakeTd({})..fail = true;
      expect(
        await MessageDeleteService(client).deleteFromChat(_track('1_1')),
        DeleteResult.failed,
      );
      expect(
        await MessageDeleteService().deleteFromChat(_track('1_1')),
        DeleteResult.failed,
      );
    });

    test(
      'runChatDelete asks the self-only question through the callback',
      () async {
        final client = _FakeTd({1: _props(self: true), 2: _props(self: true)});
        final dao = _FakeDao();
        var asked = 0;
        bool? answer;
        final summary = await runChatDelete(
          tracks: [_track('1_1'), _track('1_2', messageId: 2)],
          service: MessageDeleteService(client),
          dao: dao,
          clearFile: (_) async {},
          confirmSelfOnly: () async {
            if (answer != null) return answer!;
            asked++;
            return answer = true;
          },
        );
        expect(asked, 1);
        expect(summary.deleted, 2);
        expect(dao.removedRows, ['1_1', '1_2']);
      },
    );
  });

  group('widgets', () {
    testWidgets('enable dialog: Turn on is disabled until the box is ticked', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () async =>
                      result = await confirmEnableChatDelete(context, ref),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Delete songs from Telegram?'), findsOneWidget);
      FilledButton turnOn() => tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Turn on'),
      );
      expect(turnOn().onPressed, isNull);

      await tester.tap(find.text('I understand this is permanent'));
      await tester.pump();
      expect(turnOn().onPressed, isNotNull);

      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(result, isTrue);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    });

    testWidgets('move to recycle bin shows Undo that restores', (tester) async {
      final dao = _FakeDao();
      final player = _FakePlayer([_track('a')], 0);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recycleBinDaoProvider.overrideWithValue(dao),
            playerServiceProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => moveToRecycleBin(context, ref, [
                    _track('a'),
                    _track('b'),
                  ]),
                  child: const Text('recycle'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('recycle'));
      await tester.pumpAndSettle();
      expect(dao.hidden, ['a', 'b']);
      expect(player.removed, ['a']);
      expect(find.text('2 songs moved to recycle bin'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(dao.restored, ['a', 'b']);
    });

    Widget screen(
      List<Track> tracks,
      _FakeDao dao, {
      bool allow = false,
      _FakeCache? cache,
    }) =>
        ProviderScope(
          overrides: [
            hiddenTracksProvider.overrideWith((ref) async => tracks),
            recycleBinDaoProvider.overrideWithValue(dao),
            cacheManagerProvider.overrideWithValue(cache ?? _FakeCache()),
            thumbProvider.overrideWith((ref, id) async => null),
            allowChatDeleteProvider.overrideWith(() => _AllowNotifier(allow)),
          ],
          child: const MaterialApp(home: RecycleBinScreen()),
        );

    testWidgets('empty state', (tester) async {
      await tester.pumpWidget(screen(const [], _FakeDao()));
      await tester.pumpAndSettle();
      expect(find.text('Nothing here'), findsOneWidget);
      expect(
        find.text(
          'Songs you remove from your library show up here and can '
          'be restored.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('restore button and multi-select actions', (tester) async {
      final dao = _FakeDao();
      await tester.pumpWidget(
        screen([_track('a'), _track('b')], dao, allow: false),
      );
      await tester.pumpAndSettle();
      expect(find.text('Song a'), findsOneWidget);

      await tester.tap(find.byTooltip('Restore').first);
      await tester.pumpAndSettle();
      expect(dao.restored, ['a']);

      await tester.longPress(find.text('Song b'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byTooltip('Delete from chat'), findsNothing);
      await tester.tap(find.byTooltip('Restore'));
      await tester.pumpAndSettle();
      expect(dao.restored, ['a', 'b']);
      expect(find.text('Recycle bin'), findsOneWidget);
    });

    testWidgets('delete from chat appears only when allowed', (tester) async {
      await tester.pumpWidget(screen([_track('a')], _FakeDao(), allow: true));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Song a'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Delete from chat'), findsOneWidget);
    });

    testWidgets('empty recycle bin confirms, clears downloads, then purges', (
      tester,
    ) async {
      final dao = _FakeDao();
      final cache = _FakeCache();
      await tester.pumpWidget(
        screen(
          [_track('a').copyWith(localPath: '/music/a.mp3'), _track('b')],
          dao,
          cache: cache,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Empty recycle bin'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Nothing is deleted from Telegram'),
        findsOneWidget,
      );
      await tester.tap(find.text('Empty'));
      await tester.pumpAndSettle();
      expect(cache.cleared, ['a']);
      expect(dao.purged, ['a', 'b']);
      expect(dao.removedRows, isEmpty);
    });
  });
}

class _AllowNotifier extends AllowChatDeleteNotifier {
  _AllowNotifier(this.value);
  final bool value;
  @override
  bool build() => value;
}
