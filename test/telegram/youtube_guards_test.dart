import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/telegram/caption_service.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/telegram/message_delete_service.dart';
import 'package:tg_music/telegram/td_client.dart';
import 'package:tg_music/telegram/thumbnail_service.dart';
import 'package:tg_music/youtube/models.dart';

/// Any TDLib call fails the test: a youtube song must never reach Telegram.
class _NoTelegram implements TdClient {
  int calls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls++;
    throw StateError('Telegram was called: ${invocation.memberName}');
  }
}

/// Any repository call fails the test (the guards return before storage).
class _NoRepo implements LibraryRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('repository was called: ${invocation.memberName}');
}

Track _yt() => Track.fromYtSong(
  const YtSong(videoId: 'Kx9bT2mQe7A', title: 'Song'),
  now: DateTime.utc(2026, 10, 19),
);

void main() {
  test('thumbnails: a youtube song never asks Telegram for a cover', () async {
    final td = _NoTelegram();
    final thumbs = ThumbnailService(
      client: td,
      coversDir: () async => throw StateError('no covers dir needed'),
      saveCover: (_, _) async => throw StateError('no save needed'),
      isReady: () => true,
    );

    expect(await thumbs.ensureThumb(_yt()), isNull);
    expect(td.calls, 0);
  });

  test('captions: a youtube song has no Telegram message to read', () async {
    final td = _NoTelegram();
    final captions = CaptionService(client: td, repo: _NoRepo());

    expect(await captions.captionFor(_yt()), '');
    expect(td.calls, 0);
  });

  test('delete from chat is refused for a youtube song', () async {
    final td = _NoTelegram();
    final service = MessageDeleteService(td);

    expect(
      await service.deleteFromChat(_yt()),
      DeleteResult.notAllowed,
    );
    expect(td.calls, 0);
  });

  test('downloads: ensureLocal fails fast for a youtube song', () async {
    final td = _NoTelegram();
    final downloads = DownloadService(td, _NoRepo());

    await expectLater(
      downloads.ensureLocal(_yt()),
      throwsA(isA<StateError>()),
    );
    expect(td.calls, 0);
  });

  test('downloads: startStreaming refuses a youtube song', () async {
    final td = _NoTelegram();
    final downloads = DownloadService(td, _NoRepo());

    await expectLater(
      downloads.startStreaming(_yt(), offset: 0),
      throwsA(isA<StateError>()),
    );
    expect(td.calls, 0);
  });

  test('a telegram song still uses Telegram (the guard is youtube-only)', () async {
    final td = _NoTelegram();
    final thumbs = ThumbnailService(
      client: td,
      coversDir: () async => throw StateError('unused'),
      saveCover: (_, _) async {},
      isReady: () => true,
    );
    final telegram = Track(
      id: '1_2',
      chatId: 1,
      messageId: 2,
      fileId: 3,
      remoteUniqueId: 'r',
      title: 'T',
      duration: Duration.zero,
      fileSize: 10,
      mimeType: 'audio/mpeg',
      fileName: 'a.mp3',
      dateAdded: DateTime(2024),
    );
    // The fake throws on any Telegram call; the request reaches it (and the
    // service then gives up quietly, as it always did for telegram songs).
    expect(await thumbs.ensureThumb(telegram), isNull);
    expect(td.calls, greaterThan(0));
  });
}
