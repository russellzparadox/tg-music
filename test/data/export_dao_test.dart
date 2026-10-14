import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/export_dao.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(int messageId, {int chatId = 1}) => Track(
      id: Track.makeId(chatId, messageId),
      chatId: chatId,
      messageId: messageId,
      fileId: messageId,
      remoteUniqueId: 'r$messageId',
      title: 'Song $messageId',
      duration: const Duration(minutes: 3),
      fileSize: 10,
      mimeType: 'audio/mpeg',
      fileName: 'f$messageId.mp3',
      dateAdded: DateTime(2024),
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late ExportDao dao;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    dao = ExportDao(repo);
  });

  tearDown(() async {
    await repo.close();
  });

  test('put, isExported and exportedUris round trip', () async {
    expect(await dao.isExported('1_1'), isFalse);
    await dao.put('1_1', 'content://media/1', 'Music/TG Music/A/S.mp3');
    await dao.put('1_2', 'content://media/2', 'Music/TG Music/A/T.mp3');

    expect(await dao.isExported('1_1'), isTrue);
    expect(await dao.exportedUris(['1_1', '1_2', '1_3']), {
      '1_1': 'content://media/1',
      '1_2': 'content://media/2',
    });
    expect(await dao.exportedUris(const []), isEmpty);
  });

  test('put replaces an existing row for the same track', () async {
    await dao.put('1_1', 'content://media/1', 'Music/TG Music/A/S.mp3');
    await dao.put('1_1', 'content://media/9', 'Music/TG Music/A/S.mp3');
    expect(await dao.exportedUris(['1_1']), {'1_1': 'content://media/9'});
  });

  test('relativePathTakenByOther ignores the track itself', () async {
    await dao.put('1_1', 'content://media/1', 'Music/TG Music/A/S.mp3');
    expect(
      await dao.relativePathTakenByOther('Music/TG Music/A/S.mp3', '1_2'),
      isTrue,
    );
    expect(
      await dao.relativePathTakenByOther('Music/TG Music/A/S.mp3', '1_1'),
      isFalse,
    );
    expect(
      await dao.relativePathTakenByOther('Music/TG Music/A/X.mp3', '1_2'),
      isFalse,
    );
  });

  test('exportedUris handles more ids than one SQL chunk', () async {
    await repo.upsertTracks([_track(1)]);
    await dao.put('1_1', 'content://media/1', 'Music/TG Music/A/S.mp3');
    final ids = [for (var i = 0; i < 1200; i++) '9_$i', '1_1'];
    expect((await dao.exportedUris(ids)).keys, ['1_1']);
  });

  test('removing the source chat clears its export rows', () async {
    await repo.addSourceChat(1, 'Chat one');
    await repo.addSourceChat(2, 'Chat two');
    await repo.upsertTracks([_track(1), _track(2, chatId: 2)]);
    await dao.put('1_1', 'content://media/1', 'Music/TG Music/A/S.mp3');
    await dao.put('2_2', 'content://media/2', 'Music/TG Music/A/T.mp3');

    await repo.removeSourceChat(1);

    expect(await dao.isExported('1_1'), isFalse);
    expect(await dao.isExported('2_2'), isTrue);
  });
}
