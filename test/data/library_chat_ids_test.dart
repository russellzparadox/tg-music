import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(int chatId, int messageId, {String? title}) => Track(
      id: Track.makeId(chatId, messageId),
      chatId: chatId,
      messageId: messageId,
      fileId: messageId * 10,
      remoteUniqueId: 'ru_${chatId}_$messageId',
      title: title ?? 'Song $chatId-$messageId',
      artist: 'Artist',
      album: 'Album',
      genre: 'Rock',
      duration: const Duration(minutes: 3),
      fileSize: 1000,
      mimeType: 'audio/mpeg',
      fileName: 'x.mp3',
      dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
    );

Set<String> _ids(List<Track> tracks) => {for (final t in tracks) t.id};

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    await repo.upsertTracks([
      _track(1, 1),
      _track(1, 2),
      _track(2, 3),
      _track(3, 4),
    ]);
  });

  tearDown(() async {
    await repo.close();
  });

  test('chatIds keeps only tracks from any listed chat', () async {
    final tracks = await repo.tracks(const LibraryQuery(chatIds: {1, 3}));
    expect(_ids(tracks), {'1_1', '1_2', '3_4'});
  });

  test('empty chatIds applies no chat filter', () async {
    final tracks = await repo.tracks(const LibraryQuery());
    expect(tracks, hasLength(4));
  });

  test('a chat id outside the library matches nothing', () async {
    final tracks = await repo.tracks(const LibraryQuery(chatIds: {99}));
    expect(tracks, isEmpty);
  });

  test('legacy chatId still filters on its own', () async {
    final tracks = await repo.tracks(const LibraryQuery(chatId: 2));
    expect(_ids(tracks), {'2_3'});
  });

  test('chatId and chatIds combine as a union', () async {
    final tracks =
        await repo.tracks(const LibraryQuery(chatId: 2, chatIds: {3}));
    expect(_ids(tracks), {'2_3', '3_4'});
  });

  test('chatIds is ANDed with the other filters', () async {
    final tracks = await repo.tracks(
        const LibraryQuery(chatIds: {1, 2}, search: 'Song 2-3'));
    expect(_ids(tracks), {'2_3'});
  });

  test('chat filter applies before the one-row-per-song collapse', () async {
    // The same song posted in chats 1 and 2 collapses to one row, and the
    // chat filter still shows it when only chat 2 is selected.
    await repo.upsertTracks([
      _track(1, 5, title: 'Shared'),
      _track(2, 6, title: 'Shared'),
    ]);
    final only2 = await repo.tracks(const LibraryQuery(chatIds: {2}));
    expect(only2.where((t) => t.title == 'Shared'), hasLength(1));
    expect(only2.firstWhere((t) => t.title == 'Shared').chatId, 2);
  });

  test('queries differing only in chatIds are not equal', () {
    expect(const LibraryQuery(chatIds: {1, 2}),
        equals(const LibraryQuery(chatIds: {2, 1})));
    expect(const LibraryQuery(chatIds: {1}),
        isNot(equals(const LibraryQuery(chatIds: {1, 2}))));
    expect(const LibraryQuery(chatIds: {1}).hashCode,
        const LibraryQuery(chatIds: {1}).hashCode);
  });
}
