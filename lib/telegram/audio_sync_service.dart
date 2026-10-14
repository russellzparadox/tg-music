import 'dart:async';

import 'package:handy_tdlib/api.dart' as td;

import '../core/models/track.dart';
import '../data/library_repository.dart';
import 'td_client.dart';

/// Progress of syncing one chat.
class SyncProgress {
  final int chatId;
  final int found; // audio messages seen so far
  final int added; // new tracks inserted so far
  final bool done;
  final String? error;
  const SyncProgress(
    this.chatId,
    this.found,
    this.added, {
    this.done = false,
    this.error,
  });
}

/// Pulls audio from picked chats into the library.
///
/// For each chat: SearchChatMessages with SearchMessagesFilterAudio, paged
/// by from_message_id (limit 100) until empty. Also SearchMessagesFilterDocument
/// and keeps documents whose mime_type starts with "audio/" or whose file name
/// ends in a known audio extension (mp3, m4a, flac, ogg, opus, wav, aac).
/// Maps MessageAudio(title, performer, duration, file_name, mime_type, audio file)
/// to [Track]; when title is empty falls back to file name without extension;
/// when performer is empty uses Track.unknownArtist. Genre/album come later
/// from file tags (see DownloadService).
class AudioSyncService {
  AudioSyncService(this.client, this.repo);
  final TdClient client;
  final LibraryRepository repo;

  static const _pageSize = 100;
  static const _audioExtensions = {
    'mp3',
    'm4a',
    'flac',
    'ogg',
    'opus',
    'wav',
    'aac',
  };

  final _progress = StreamController<SyncProgress>.broadcast();

  Stream<SyncProgress> get progress => _progress.stream;

  /// Syncs one chat fully, then sets last_synced.
  Future<void> syncChat(int chatId) async {
    var found = 0;
    var added = 0;
    _progress.add(SyncProgress(chatId, found, added));
    try {
      final filters = <td.SearchMessagesFilter>[
        const td.SearchMessagesFilterAudio(),
        const td.SearchMessagesFilterDocument(),
      ];
      for (final filter in filters) {
        var from = 0;
        while (true) {
          final res = await client.send<td.FoundChatMessages>(
            td.SearchChatMessages(
              chatId: chatId,
              query: '',
              fromMessageId: from,
              offset: 0,
              limit: _pageSize,
              filter: filter,
              messageThreadId: 0,
              savedMessagesTopicId: 0,
            ),
          );
          if (res.messages.isEmpty) break;

          final tracks = <Track>[];
          for (final message in res.messages) {
            final track = trackFromMessage(message);
            if (track != null) tracks.add(track);
          }
          found += tracks.length;
          if (tracks.isNotEmpty) added += await repo.upsertTracks(tracks);
          _progress.add(SyncProgress(chatId, found, added));

          // Results come newest first, so the last one is the next cursor.
          final last = res.messages.last.id;
          if (last == from) break;
          from = last;
        }
      }
      await repo.setLastSynced(chatId, DateTime.now());
      _progress.add(SyncProgress(chatId, found, added, done: true));
    } catch (e) {
      _progress.add(
        SyncProgress(chatId, found, added, done: true, error: e.toString()),
      );
      rethrow;
    }
  }

  /// Syncs every source chat, one after another.
  Future<void> syncAll() async {
    final chats = await repo.sourceChats();
    for (final chat in chats) {
      try {
        await syncChat(chat.chatId);
      } catch (_) {
        // Already reported through [progress]; keep going with the others.
      }
    }
  }

  /// Exposed for unit tests: convert a TDLib message to a Track (or null).
  static Track? trackFromMessage(Object message) {
    if (message is! td.Message) return null;
    final content = message.content;
    if (content is td.MessageAudio) {
      final audio = content.audio;
      return _track(
        message,
        file: audio.audio,
        title:
            _nonEmpty(audio.title) ??
            _nonEmpty(_stripExtension(audio.fileName)) ??
            _untitled,
        artist: _nonEmpty(audio.performer) ?? Track.unknownArtist,
        duration: Duration(seconds: audio.duration),
        fileName: audio.fileName,
        mimeType: audio.mimeType,
      );
    }
    if (content is td.MessageDocument) {
      final doc = content.document;
      if (!_isAudioDocument(doc.mimeType, doc.fileName)) return null;
      return _track(
        message,
        file: doc.document,
        title: _nonEmpty(_stripExtension(doc.fileName)) ?? _untitled,
        artist: Track.unknownArtist,
        duration: Duration.zero,
        fileName: doc.fileName,
        mimeType: doc.mimeType,
      );
    }
    return null;
  }

  static const _untitled = 'Untitled';

  static Track _track(
    td.Message message, {
    required td.File file,
    required String title,
    required String artist,
    required Duration duration,
    required String fileName,
    required String mimeType,
  }) => Track(
    id: Track.makeId(message.chatId, message.id),
    chatId: message.chatId,
    messageId: message.id,
    fileId: file.id,
    remoteUniqueId: file.remote.uniqueId,
    title: title,
    artist: artist,
    duration: duration,
    fileSize: file.size > 0 ? file.size : file.expectedSize,
    mimeType: mimeType,
    fileName: fileName,
    dateAdded: DateTime.fromMillisecondsSinceEpoch(message.date * 1000),
  );

  static bool _isAudioDocument(String mimeType, String fileName) {
    if (mimeType.toLowerCase().startsWith('audio/')) return true;
    return _audioExtensions.contains(_extension(fileName));
  }

  static String _extension(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  static String _stripExtension(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  static String? _nonEmpty(String? s) {
    final t = s?.trim() ?? '';
    return t.isEmpty ? null : t;
  }
}
