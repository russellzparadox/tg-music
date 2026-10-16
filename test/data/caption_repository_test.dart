import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';

Track _track(int messageId, {String? caption}) => Track(
      id: Track.makeId(1, messageId),
      chatId: 1,
      messageId: messageId,
      fileId: messageId,
      remoteUniqueId: 'ru_$messageId',
      title: 'Song $messageId',
      duration: const Duration(minutes: 3),
      fileSize: 1000,
      mimeType: 'audio/mpeg',
      fileName: 'song.mp3',
      dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * messageId),
      caption: caption,
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
  });
  tearDown(() => repo.close());

  String id(int m) => Track.makeId(1, m);

  test('caption round-trips through upsert and trackById', () async {
    await repo.upsertTracks([_track(1, caption: 'hello')]);
    expect((await repo.trackById(id(1)))!.caption, 'hello');
  });

  test('setCaption stores the text and notifies', () async {
    await repo.upsertTracks([_track(1)]);
    expect((await repo.trackById(id(1)))!.caption, isNull);

    final events = <void>[];
    final sub = repo.changes.listen(events.add);
    await repo.setCaption(id(1), 'lyrics here');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect((await repo.trackById(id(1)))!.caption, 'lyrics here');
    expect(events, isNotEmpty);
  });

  test('setCaption with empty string means checked, no text', () async {
    await repo.upsertTracks([_track(2)]);
    await repo.setCaption(id(2), '');
    expect((await repo.trackById(id(2)))!.caption, '');
  });

  test('re-sync overwrites a stored caption with the synced value', () async {
    await repo.upsertTracks([_track(3, caption: 'old')]);
    await repo.upsertTracks([_track(3, caption: 'new')]);
    expect((await repo.trackById(id(3)))!.caption, 'new');
  });

  test('re-sync with a null caption keeps the stored one', () async {
    await repo.upsertTracks([_track(4, caption: 'kept')]);
    await repo.upsertTracks([_track(4)]);
    expect((await repo.trackById(id(4)))!.caption, 'kept');
  });

  test('re-sync with an empty caption replaces a stored one', () async {
    await repo.upsertTracks([_track(5, caption: 'old')]);
    await repo.upsertTracks([_track(5, caption: '')]);
    expect((await repo.trackById(id(5)))!.caption, '');
  });

  test('re-sync with null keeps a caption fetched with setCaption', () async {
    await repo.upsertTracks([_track(6)]);
    await repo.setCaption(id(6), 'fetched');
    await repo.upsertTracks([_track(6)]);
    expect((await repo.trackById(id(6)))!.caption, 'fetched');
  });
}
