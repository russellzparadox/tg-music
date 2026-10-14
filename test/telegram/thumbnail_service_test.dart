import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/telegram/thumbnail_service.dart';

td.File _f(int id, {String path = '', bool done = false}) => td.File(
      id: id,
      size: 10,
      expectedSize: 10,
      local: td.LocalFile(
        path: path,
        canBeDownloaded: true,
        canBeDeleted: false,
        isDownloadingActive: false,
        isDownloadingCompleted: done,
        downloadOffset: 0,
        downloadedPrefixSize: 0,
        downloadedSize: 0,
      ),
      remote: const td.RemoteFile(
        id: 'r',
        uniqueId: 'u',
        isUploadingActive: false,
        isUploadingCompleted: false,
        uploadedSize: 0,
      ),
    );

td.Message _msg(int id, {bool thumb = true}) => td.Message(
      id: id,
      senderId: td.MessageSenderUser(userId: 1),
      chatId: 1,
      isOutgoing: false,
      isPinned: false,
      isFromOffline: false,
      canBeSaved: false,
      hasTimestampedMedia: false,
      isChannelPost: true,
      isTopicMessage: false,
      containsUnreadMention: false,
      date: 1,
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
      content: td.MessageAudio(
        audio: td.Audio(
          duration: 1,
          title: 't',
          performer: 'p',
          fileName: 'a.mp3',
          mimeType: 'audio/mpeg',
          albumCoverThumbnail: thumb
              ? td.Thumbnail(
                  format: td.ThumbnailFormatJpeg(),
                  width: 90,
                  height: 90,
                  file: _f(1000 + id),
                )
              : null,
          externalAlbumCovers: const [],
          audio: _f(id),
        ),
        caption: td.FormattedText(text: '', entities: const []),
      ),
    );

Track _track(int id) => Track(
      id: '1_$id',
      chatId: 1,
      messageId: id,
      fileId: id,
      remoteUniqueId: 'ru$id',
      title: 'S$id',
      duration: const Duration(minutes: 1),
      fileSize: 1,
      mimeType: 'audio/mpeg',
      fileName: 'a.mp3',
      dateAdded: DateTime(2020),
    );

class _Fake extends Fake implements TdClient {
  _Fake(this.src);
  final String src;
  final getMessages = <int>[];
  final downloads = <int>[];
  var active = 0;
  var maxActive = 0;
  final gate = Completer<void>();
  final failIds = <int>{};

  @override
  Future<T> send<T extends td.TdObject>(td.TdFunction fn,
      {Duration timeout = const Duration(seconds: 60)}) async {
    if (fn is td.GetMessage) {
      getMessages.add(fn.messageId);
      active++;
      if (active > maxActive) maxActive = active;
      await gate.future;
      active--;
      if (failIds.contains(fn.messageId)) throw TdException(404, 'nope');
      return _msg(fn.messageId) as T;
    }
    if (fn is td.DownloadFile) {
      downloads.add(fn.fileId);
      expect(fn.priority, 1);
      expect(fn.synchronous, true);
      return _f(fn.fileId, path: src, done: true) as T;
    }
    throw UnimplementedError('${fn.runtimeType}');
  }
}

void main() {
  priorityTests();
  late Directory tmp;
  late _Fake client;
  late Map<String, String> saved;
  var ready = true;

  ThumbnailService make() => ThumbnailService(
        client: client,
        coversDir: () async => Directory('${tmp.path}/covers'),
        saveCover: (id, path) async => saved[id] = path,
        isReady: () => ready,
      );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('thumb');
    final src = File('${tmp.path}/src.jpg')..writeAsBytesSync([1, 2, 3]);
    client = _Fake(src.path);
    saved = {};
    ready = true;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('dedupes per track, limits to 3 in flight, saves cover', () async {
    final s = make();
    final a1 = s.ensureThumb(_track(1));
    final a2 = s.ensureThumb(_track(1));
    final rest = [for (var i = 2; i <= 6; i++) s.ensureThumb(_track(i))];
    await Future<void>.delayed(Duration.zero);
    expect(client.getMessages.length, 3);
    client.gate.complete();
    final results = await Future.wait([a1, a2, ...rest]);
    expect(results.every((r) => r != null && File(r).existsSync()), isTrue);
    expect(client.maxActive, lessThanOrEqualTo(3));
    expect(client.getMessages.where((m) => m == 1).length, 1);
    expect(saved.length, 6);
    // Existing cover short-circuits.
    final again = await s.ensureThumb(_track(1).copyWith(coverPath: results[0]));
    expect(again, results[0]);
    expect(client.getMessages.length, 6);
  });

  test('remembers failures and skips when not ready', () async {
    client.gate.complete();
    client.failIds.add(7);
    final s = make();
    expect(await s.ensureThumb(_track(7)), isNull);
    expect(await s.ensureThumb(_track(7)), isNull);
    expect(client.getMessages.where((m) => m == 7).length, 1);
    ready = false;
    expect(await s.ensureThumb(_track(8)), isNull);
    expect(client.getMessages.contains(8), isFalse);
    ready = true;
    expect(await s.ensureThumb(_track(8)), isNotNull);
  });

  test('cancel drops a queued request without marking failure', () async {
    final s = make();
    for (var i = 1; i <= 3; i++) {
      s.ensureThumb(_track(i));
    }
    final queued = s.ensureThumb(_track(4));
    s.cancel('1_4');
    expect(await queued, isNull);
    client.gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(client.getMessages.contains(4), isFalse);
    expect(await s.ensureThumb(_track(4)), isNotNull);
  });
}

void priorityTests() {
  test('urgent request bypasses the in-flight limit and promotes queued', () async {
    final tmp = Directory.systemTemp.createTempSync('thumbp');
    final src = File('${tmp.path}/s.jpg')..writeAsBytesSync([1]);
    final c = _Fake(src.path);
    final s = ThumbnailService(
      client: c,
      coversDir: () async => Directory('${tmp.path}/covers'),
      saveCover: (_, _) async {},
      isReady: () => true,
      maxInFlight: 1,
    );
    s.ensureThumb(_track(1));
    s.ensureThumb(_track(2));
    final urgent = s.ensureThumb(_track(3), priority: ThumbnailService.urgentPriority);
    final promoted = s.ensureThumb(_track(2), priority: ThumbnailService.urgentPriority);
    await Future<void>.delayed(Duration.zero);
    expect(c.getMessages.toSet(), {1, 2, 3});
    c.gate.complete();
    expect(await urgent, isNotNull);
    expect(await promoted, isNotNull);
    tmp.deleteSync(recursive: true);
  });
}
