import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/telegram/audio_sync_service.dart';
import 'package:tg_music/telegram/td_client.dart';

const _chatId = -1001234567890;
const _otherChatId = -1009999999999;

/// Lets the fire-and-forget source reload inside startLive finish.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

/// Longer than the 500 ms live flush delay.
Future<void> _pastFlush() =>
    Future<void>.delayed(const Duration(milliseconds: 700));

td.File _file(int id) => td.File(
  id: id,
  size: 5000,
  expectedSize: 5000,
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
    id: 'remote-$id',
    uniqueId: 'uniq-$id',
    isUploadingActive: false,
    isUploadingCompleted: false,
    uploadedSize: 0,
  ),
);

td.Message _message({
  required int chatId,
  required int id,
  required td.MessageContent content,
}) => td.Message(
  id: id,
  senderId: td.MessageSenderUser(userId: 1),
  chatId: chatId,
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

td.MessageContent _audio(String title) => td.MessageAudio(
  audio: td.Audio(
    duration: 200,
    title: title,
    performer: 'Artist',
    fileName: '$title.mp3',
    mimeType: 'audio/mpeg',
    externalAlbumCovers: const [],
    audio: _file(7),
  ),
  caption: td.FormattedText(text: '', entities: const []),
);

td.MessageContent _pdf() => td.MessageDocument(
  document: td.Document(
    fileName: 'notes.pdf',
    mimeType: 'application/pdf',
    document: _file(9),
  ),
  caption: td.FormattedText(text: '', entities: const []),
);

td.FoundChatMessages _found(List<td.Message> messages, {int next = 0}) =>
    td.FoundChatMessages(
      totalCount: messages.length,
      messages: messages,
      nextFromMessageId: next,
    );

/// Fake TDLib client. Only `send` and `updates` are used by the service.
/// GetChat is answered with an error: building a real td.Chat is noisy and
/// the service treats that call as best effort.
class _FakeTd implements TdClient {
  _FakeTd(this.onSearch);

  final td.FoundChatMessages Function(td.SearchChatMessages req) onSearch;
  final sent = <td.TdFunction>[];

  @override
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    sent.add(fn);
    if (fn is td.SearchChatMessages) {
      return onSearch(fn) as T;
    }
    throw StateError('unsupported in test: ${fn.runtimeType}');
  }

  @override
  Stream<td.TdObject> get updates => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late StreamController<td.TdObject> updates;
  late AudioSyncService sync;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    updates = StreamController<td.TdObject>.broadcast();
    await repo.addSourceChat(_chatId, 'Source');
    sync = AudioSyncService(
      _FakeTd((_) => _found(const [])),
      repo,
      updates: updates.stream,
    );
  });

  tearDown(() async {
    sync.stopLive();
    await updates.close();
    await repo.close();
  });

  test('new audio in a source chat appears after the flush delay', () async {
    sync.startLive();
    await _settle();

    updates.add(
      td.UpdateNewMessage(
        message: _message(chatId: _chatId, id: 42, content: _audio('New')),
      ),
    );
    await _pastFlush();

    final track = await repo.trackById(Track.makeId(_chatId, 42));
    expect(track, isNotNull);
    expect(track!.title, 'New');
  });

  test('new audio in a non-source chat is ignored', () async {
    sync.startLive();
    await _settle();

    updates.add(
      td.UpdateNewMessage(
        message: _message(chatId: _otherChatId, id: 42, content: _audio('X')),
      ),
    );
    await _pastFlush();

    expect(await repo.trackById(Track.makeId(_otherChatId, 42)), isNull);
  });

  test('non-audio message in a source chat is ignored', () async {
    sync.startLive();
    await _settle();

    updates.add(
      td.UpdateNewMessage(
        message: _message(chatId: _chatId, id: 43, content: _pdf()),
      ),
    );
    await _pastFlush();

    expect(await repo.trackById(Track.makeId(_chatId, 43)), isNull);
  });

  test('a burst of five messages is written in one upsert', () async {
    sync.startLive();
    await _settle();

    // Count repository change notifications: one upsert notifies once.
    var notifications = 0;
    final sub = repo.changes.listen((_) => notifications++);

    for (var i = 1; i <= 5; i++) {
      updates.add(
        td.UpdateNewMessage(
          message: _message(
            chatId: _chatId,
            id: 100 + i,
            content: _audio('Burst $i'),
          ),
        ),
      );
    }
    await _pastFlush();
    await sub.cancel();

    for (var i = 1; i <= 5; i++) {
      expect(await repo.trackById(Track.makeId(_chatId, 100 + i)), isNotNull);
    }
    expect(notifications, 1);
  });

  test('stopLive stops reacting to updates', () async {
    sync.startLive();
    await _settle();
    sync.stopLive();

    updates.add(
      td.UpdateNewMessage(
        message: _message(chatId: _chatId, id: 50, content: _audio('Late')),
      ),
    );
    await _pastFlush();

    expect(await repo.trackById(Track.makeId(_chatId, 50)), isNull);
  });

  test('permanent delete removes the track', () async {
    await repo.upsertTracks([
      AudioSyncService.trackFromMessage(
        _message(chatId: _chatId, id: 60, content: _audio('Gone')),
      )!,
    ]);
    sync.startLive();
    await _settle();

    updates.add(
      td.UpdateDeleteMessages(
        chatId: _chatId,
        messageIds: const [60],
        isPermanent: true,
        fromCache: false,
      ),
    );
    await _settle();

    expect(await repo.trackById(Track.makeId(_chatId, 60)), isNull);
  });

  group('syncNew', () {
    test('stops at the known message id and inserts only newer ones', () async {
      await repo.upsertTracks([
        AudioSyncService.trackFromMessage(
          _message(chatId: _chatId, id: 10, content: _audio('Old')),
        )!,
      ]);
      final requests = <td.SearchChatMessages>[];
      final fake = _FakeTd((req) {
        requests.add(req);
        if (req.filter is td.SearchMessagesFilterAudio) {
          // Newest first, as TDLib returns them.
          return _found([
            _message(chatId: _chatId, id: 30, content: _audio('Third')),
            _message(chatId: _chatId, id: 20, content: _audio('Second')),
            _message(chatId: _chatId, id: 10, content: _audio('Old')),
            _message(chatId: _chatId, id: 5, content: _audio('Older')),
          ]);
        }
        return _found(const []);
      });
      sync = AudioSyncService(fake, repo, updates: updates.stream);

      await sync.syncNew();

      expect(await repo.trackById(Track.makeId(_chatId, 30)), isNotNull);
      expect(await repo.trackById(Track.makeId(_chatId, 20)), isNotNull);
      expect(await repo.trackById(Track.makeId(_chatId, 5)), isNull);
      // Stopped at id 10: one audio request, one document request, no paging.
      expect(requests.length, 2);
    });

    test('skips chats that were never synced', () async {
      await repo.addSourceChat(_otherChatId, 'Never synced');
      final fake = _FakeTd((_) => _found(const []));
      sync = AudioSyncService(fake, repo, updates: updates.stream);

      await sync.syncNew();

      expect(fake.sent.whereType<td.SearchChatMessages>(), isEmpty);
    });
  });
}
