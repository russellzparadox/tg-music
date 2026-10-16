import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/telegram/audio_sync_service.dart';

const _chatId = -1001234567890;
const _messageId = 42 * 1048576;

td.File _file({int id = 7, String uniqueId = 'uniq-7', int size = 5000}) =>
    td.File(
      id: id,
      size: size,
      expectedSize: size,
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
        uniqueId: uniqueId,
        isUploadingActive: false,
        isUploadingCompleted: false,
        uploadedSize: 0,
      ),
    );

td.Message _message(td.MessageContent content, {int date = 1700000000}) =>
    td.Message(
      id: _messageId,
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
      date: date,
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

td.MessageAudio _audioContent({
  required String title,
  required String performer,
  required String fileName,
  String mimeType = 'audio/mpeg',
  int duration = 215,
  String caption = '',
}) => td.MessageAudio(
  audio: td.Audio(
    duration: duration,
    title: title,
    performer: performer,
    fileName: fileName,
    mimeType: mimeType,
    externalAlbumCovers: const [],
    audio: _file(),
  ),
  caption: td.FormattedText(text: caption, entities: const []),
);

td.MessageDocument _documentContent({
  required String fileName,
  required String mimeType,
  String caption = '',
}) => td.MessageDocument(
  document: td.Document(
    fileName: fileName,
    mimeType: mimeType,
    document: _file(),
  ),
  caption: td.FormattedText(text: caption, entities: const []),
);

void main() {
  group('AudioSyncService.trackFromMessage', () {
    test('audio with title and performer maps to a track', () {
      final track = AudioSyncService.trackFromMessage(
        _message(
          _audioContent(
            title: 'Song Title',
            performer: 'Some Artist',
            fileName: 'song.mp3',
          ),
        ),
      );

      expect(track, isNotNull);
      expect(track!.id, Track.makeId(_chatId, _messageId));
      expect(track.chatId, _chatId);
      expect(track.messageId, _messageId);
      expect(track.fileId, 7);
      expect(track.remoteUniqueId, 'uniq-7');
      expect(track.title, 'Song Title');
      expect(track.artist, 'Some Artist');
      expect(track.duration, const Duration(seconds: 215));
      expect(track.fileSize, 5000);
      expect(track.mimeType, 'audio/mpeg');
      expect(track.fileName, 'song.mp3');
      expect(
        track.dateAdded,
        DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000),
      );
      expect(track.tagsRead, isFalse);
    });

    test(
      'audio with empty title falls back to file name without extension',
      () {
        final track = AudioSyncService.trackFromMessage(
          _message(
            _audioContent(
              title: '   ',
              performer: '',
              fileName: 'my.best.track.flac',
              mimeType: 'audio/flac',
            ),
          ),
        );

        expect(track, isNotNull);
        expect(track!.title, 'my.best.track');
        expect(track.artist, Track.unknownArtist);
      },
    );

    test('audio document is kept when mime type starts with audio/', () {
      final track = AudioSyncService.trackFromMessage(
        _message(
          _documentContent(fileName: 'recording', mimeType: 'audio/ogg'),
        ),
      );

      expect(track, isNotNull);
      expect(track!.title, 'recording');
      expect(track.artist, Track.unknownArtist);
      expect(track.mimeType, 'audio/ogg');
      expect(track.fileName, 'recording');
    });

    test(
      'audio document is kept by known extension when mime type is generic',
      () {
        final track = AudioSyncService.trackFromMessage(
          _message(
            _documentContent(
              fileName: 'Live Set.opus',
              mimeType: 'application/octet-stream',
            ),
          ),
        );

        expect(track, isNotNull);
        expect(track!.title, 'Live Set');
      },
    );

    test('non-audio document returns null', () {
      final track = AudioSyncService.trackFromMessage(
        _message(
          _documentContent(fileName: 'notes.pdf', mimeType: 'application/pdf'),
        ),
      );

      expect(track, isNull);
    });

    test('audio caption is stored trimmed', () {
      final track = AudioSyncService.trackFromMessage(
        _message(
          _audioContent(
            title: 'Song',
            performer: 'Artist',
            fileName: 'song.mp3',
            caption: '  Live at the hall \n',
          ),
        ),
      );

      expect(track!.caption, 'Live at the hall');
    });

    test('audio without caption text stores an empty caption', () {
      final track = AudioSyncService.trackFromMessage(
        _message(
          _audioContent(title: 'Song', performer: 'Artist', fileName: 'a.mp3'),
        ),
      );

      expect(track!.caption, '');
    });

    test('document caption is stored', () {
      final track = AudioSyncService.trackFromMessage(
        _message(
          _documentContent(
            fileName: 'recording.ogg',
            mimeType: 'audio/ogg',
            caption: 'Demo take',
          ),
        ),
      );

      expect(track!.caption, 'Demo take');
    });

    test('caption with an unpaired surrogate is sanitized', () {
      final track = AudioSyncService.trackFromMessage(
        _message(
          _audioContent(
            title: 'Song',
            performer: 'Artist',
            fileName: 'a.mp3',
            caption: 'bad\uD800',
          ),
        ),
      );

      expect(track!.caption, 'bad\uFFFD');
    });

    test('non-message object returns null', () {
      expect(AudioSyncService.trackFromMessage('not a message'), isNull);
    });
  });
}
