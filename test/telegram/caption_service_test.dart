import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/state/caption_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/telegram/caption_service.dart';
import 'package:tg_music/telegram/td_client.dart';

const _chatId = 1;

Track _track(int messageId, {String? caption}) => Track(
      id: Track.makeId(_chatId, messageId),
      chatId: _chatId,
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

td.Message _msg(int id, td.MessageContent content) => td.Message(
      id: id,
      senderId: td.MessageSenderUser(userId: 1),
      chatId: _chatId,
      isOutgoing: false,
      isPinned: false,
      isFromOffline: false,
      canBeSaved: false,
      hasTimestampedMedia: false,
      isChannelPost: true,
      isTopicMessage: false,
      containsUnreadMention: false,
      date: 1700000000,
      editDate: 0,
      unreadReactions: const [],
      messageThreadId: 0,
      savedMessagesTopicId: 0,
      selfDestructIn: 0.0,
      autoDeleteIn: 0.0,
      viaBotUserId: 0,
      senderBusinessBotUserId: 0,
      senderBoostCount: 0,
      authorSignature: '',
      mediaAlbumId: 0,
      effectId: 0,
      hasSensitiveContent: false,
      restrictionReason: '',
      content: content,
    );

td.FormattedText _text(String s) => td.FormattedText(text: s, entities: const []);

td.MessageAudio _audio(String caption) => td.MessageAudio(
      audio: td.Audio(
        duration: 1,
        title: 't',
        performer: 'p',
        fileName: 'a.mp3',
        mimeType: 'audio/mpeg',
        externalAlbumCovers: const [],
        audio: td.File(
          id: 1,
          size: 1,
          expectedSize: 1,
          local: td.LocalFile(
            path: '',
            canBeDownloaded: true,
            canBeDeleted: false,
            isDownloadingActive: false,
            isDownloadingCompleted: false,
            downloadOffset: 0,
            downloadedPrefixSize: 0,
            downloadedSize: 0,
          ),
          remote: td.RemoteFile(
            id: 'r',
            uniqueId: 'u',
            isUploadingActive: false,
            isUploadingCompleted: false,
            uploadedSize: 0,
          ),
        ),
      ),
      caption: _text(caption),
    );

class _FakeClient extends Fake implements TdClient {
  final getMessages = <int>[];
  final content = <int, td.MessageContent>{};
  final failIds = <int>{};
  final gate = <Future<void>>[];

  @override
  Future<T> send<T extends td.TdObject>(td.TdFunction fn,
      {Duration timeout = const Duration(seconds: 60)}) async {
    if (fn is td.GetMessage) {
      getMessages.add(fn.messageId);
      for (final g in gate) {
        await g;
      }
      if (failIds.contains(fn.messageId)) throw TdException(404, 'gone');
      return _msg(fn.messageId, content[fn.messageId]!) as T;
    }
    throw UnimplementedError('${fn.runtimeType}');
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late _FakeClient client;
  late CaptionService service;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    client = _FakeClient();
    service = CaptionService(client: client, repo: repo);
  });
  tearDown(() => repo.close());

  test('a stored caption is returned without fetching', () async {
    final t = _track(1, caption: 'stored');
    expect(await service.captionFor(t), 'stored');
    expect(client.getMessages, isEmpty);
  });

  test('a missing caption is fetched, saved and returned trimmed', () async {
    await repo.upsertTracks([_track(2)]);
    client.content[2] = _audio('  Hello there \n');

    expect(await service.captionFor(_track(2)), 'Hello there');
    expect(client.getMessages, [2]);
    expect((await repo.trackById(Track.makeId(_chatId, 2)))!.caption,
        'Hello there');

    // Saved: a second call reads the stored value, no new request.
    final again = (await repo.trackById(Track.makeId(_chatId, 2)))!;
    expect(await service.captionFor(again), 'Hello there');
    expect(client.getMessages, [2]);
  });

  test('a message without text saves an empty caption', () async {
    await repo.upsertTracks([_track(3)]);
    client.content[3] = _audio('');

    expect(await service.captionFor(_track(3)), '');
    expect((await repo.trackById(Track.makeId(_chatId, 3)))!.caption, '');
  });

  test('a non-audio message content yields an empty caption', () async {
    await repo.upsertTracks([_track(4)]);
    client.content[4] = td.MessageText(
      text: _text('chat text'),
      linkPreview: null,
      linkPreviewOptions: null,
    );

    expect(await service.captionFor(_track(4)), '');
  });

  test('a failed fetch returns null and saves nothing', () async {
    await repo.upsertTracks([_track(5)]);
    client.content[5] = _audio('x');
    client.failIds.add(5);

    expect(await service.captionFor(_track(5)), isNull);
    expect((await repo.trackById(Track.makeId(_chatId, 5)))!.caption, isNull);
  });

  test('concurrent requests for one track share a single fetch', () async {
    await repo.upsertTracks([_track(6)]);
    client.content[6] = _audio('shared');
    final release = Completer<void>();
    client.gate.add(release.future);

    final a = service.captionFor(_track(6));
    final b = service.captionFor(_track(6));
    release.complete();

    expect(await Future.wait([a, b]), ['shared', 'shared']);
    expect(client.getMessages, [6]);
  });

  test('trackCaptionProvider resolves through the service', () async {
    await repo.upsertTracks([_track(7)]);
    client.content[7] = _audio('via provider');
    final container = ProviderContainer(overrides: [
      tdClientProvider.overrideWithValue(client),
      repositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(container.dispose);

    expect(
      await container.read(trackCaptionProvider(_track(7)).future),
      'via provider',
    );
  });
}
