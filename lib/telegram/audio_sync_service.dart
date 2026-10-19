import 'dart:async';

import '../core/diagnostics.dart';
import '../core/text.dart';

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
  /// [updates] is a test seam: when given, live sync listens to it instead
  /// of `client.updates`.
  AudioSyncService(this.client, this.repo, {Stream<td.TdObject>? updates})
    : _updatesOverride = updates;
  final TdClient client;
  final LibraryRepository repo;
  final Stream<td.TdObject>? _updatesOverride;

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
  final _running = <int>{};
  bool _syncingAll = false;

  Stream<SyncProgress> get progress => _progress.stream;

  // ---- live sync (feature F) ----

  StreamSubscription<td.TdObject>? _liveSub;
  StreamSubscription<void>? _chatsSub;
  Set<int> _sourceIds = {};
  final _livePending = <Track>[];
  Timer? _liveFlush;
  bool _syncingNew = false;

  /// Starts reacting to new audio posted to a source chat while the app is
  /// open. Bursts (forwarded albums) are batched for 500 ms into one upsert.
  void startLive() {
    if (_liveSub != null) return;
    unawaited(_reloadSources());
    // Source chats can change while live; keep the id set current.
    _chatsSub = repo.changes.listen((_) => _reloadSources());
    _liveSub = (_updatesOverride ?? client.updates).listen(_onUpdate);
  }

  void stopLive() {
    _liveSub?.cancel();
    _chatsSub?.cancel();
    _liveFlush?.cancel();
    _liveSub = _chatsSub = null;
    _liveFlush = null;
    // Dropped batches are not lost: syncNew picks them up on the next start,
    // because they are newer than the stored maximum message id.
    _livePending.clear();
  }

  Future<void> _reloadSources() async {
    try {
      _sourceIds = (await repo.sourceChats()).map((c) => c.chatId).toSet();
    } catch (e) {
      Diagnostics.log('sync', 'live: source reload failed: $e');
    }
  }

  void _onUpdate(td.TdObject update) {
    if (update is td.UpdateNewMessage) {
      final msg = update.message;
      if (!_sourceIds.contains(msg.chatId)) return;
      // Same filter as the full sync: audio messages and audio documents.
      final track = trackFromMessage(msg);
      if (track == null) return;
      _livePending.add(track);
      _liveFlush ??= Timer(const Duration(milliseconds: 500), _flushPending);
    } else if (update is td.UpdateDeleteMessages) {
      if (!update.isPermanent || update.fromCache) return;
      if (!_sourceIds.contains(update.chatId)) return;
      unawaited(_deleteMessages(update.chatId, update.messageIds));
    }
  }

  Future<void> _flushPending() async {
    final batch = List.of(_livePending);
    _livePending.clear();
    _liveFlush = null;
    try {
      final added = await repo.upsertTracks(batch);
      if (added > 0) Diagnostics.log('sync', 'live: +$added');
    } catch (e) {
      Diagnostics.log('sync', 'live upsert failed: $e');
    }
  }

  /// Removes tracks whose messages were permanently deleted in a source chat.
  /// Like removeSourceChat, it also drops their lyrics, export records and
  /// playlist memberships, in one transaction.
  Future<void> _deleteMessages(int chatId, List<int> messageIds) async {
    if (messageIds.isEmpty) return;
    try {
      final marks = List.filled(messageIds.length, '?').join(',');
      final args = [chatId, ...messageIds];
      final inTracks =
          'IN (SELECT id FROM tracks WHERE chat_id = ? AND message_id IN ($marks))';
      await repo.database.transaction((txn) async {
        await txn.rawDelete(
          'DELETE FROM lyrics WHERE track_id $inTracks',
          args,
        );
        await txn.rawDelete(
          'DELETE FROM track_exports WHERE track_id $inTracks',
          args,
        );
        await txn.rawDelete(
          'DELETE FROM playlist_tracks WHERE track_id $inTracks',
          args,
        );
        await txn.rawDelete(
          // Device songs are never removed by a Telegram sync.
          "DELETE FROM tracks WHERE chat_id = ? AND message_id IN ($marks) "
          "AND source = 'telegram'",
          args,
        );
      });
      repo.notifyChanged();
      Diagnostics.log('sync', 'live: deleted ${messageIds.length} message(s)');
    } catch (e) {
      Diagnostics.log('sync', 'live delete failed: $e');
    }
  }

  // ---- incremental sync on start (feature F) ----

  /// Pulls messages newer than the stored ones for every source chat that has
  /// been synced before. Silent: no progress events, so the banner stays
  /// hidden. Never-synced chats are skipped (the user runs a full sync).
  Future<void> syncNew() async {
    if (_syncingNew) return;
    _syncingNew = true;
    try {
      final chats = await repo.sourceChats();
      for (final chat in chats) {
        // A chat under a full sync is handled by that sync.
        if (_running.contains(chat.chatId)) continue;
        try {
          await _syncNewChat(chat.chatId);
        } catch (e) {
          Diagnostics.log('sync', 'incremental sync ${chat.chatId}: $e');
        }
      }
    } catch (e) {
      Diagnostics.log('sync', 'incremental sync failed: $e');
    } finally {
      _syncingNew = false;
    }
  }

  Future<void> _syncNewChat(int chatId) async {
    final since = await repo.maxMessageId(chatId);
    if (since == 0) return;
    try {
      // The chat may not be loaded in this TDLib session (e.g. after a restart).
      await client.send<td.Chat>(td.GetChat(chatId: chatId));
    } catch (e) {
      // Best effort: if the chat really is unusable, the search below fails
      // and reports it.
      Diagnostics.log('sync', 'incremental GetChat $chatId: $e');
    }
    var added = 0;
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
        // Newest first: the first message at or below [since] ends the scan.
        final fresh = <Track>[];
        var reachedKnown = false;
        for (final message in res.messages) {
          if (message.id <= since) {
            reachedKnown = true;
            break;
          }
          final track = trackFromMessage(message);
          if (track != null) fresh.add(track);
        }
        if (fresh.isNotEmpty) added += await repo.upsertTracks(fresh);
        if (reachedKnown) break;
        if (res.nextFromMessageId == 0 || res.nextFromMessageId == from) break;
        from = res.nextFromMessageId;
      }
    }
    await repo.setLastSynced(chatId, DateTime.now());
    if (added > 0) Diagnostics.log('sync', 'incremental $chatId: +$added');
  }

  /// True while any chat is being synced.
  bool get isBusy => _running.isNotEmpty;

  /// Syncs one chat fully, then sets last_synced. A chat that is already
  /// syncing is not started a second time. [last] controls whether a
  /// successful run emits the final `done` event that hides the banner.
  Future<void> syncChat(int chatId, {bool last = true}) async {
    if (!_running.add(chatId)) return;
    try {
      await _syncChat(chatId, last: last);
    } finally {
      _running.remove(chatId);
    }
  }

  Future<void> _syncChat(int chatId, {required bool last}) async {
    var found = 0;
    var added = 0;
    _progress.add(SyncProgress(chatId, found, added));
    try {
      // The chat may not be loaded in this TDLib session (e.g. after a restart).
      await client.send<td.Chat>(td.GetChat(chatId: chatId));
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
          if (res.messages.isEmpty && res.nextFromMessageId == 0) break;

          final tracks = <Track>[];
          for (final message in res.messages) {
            final track = trackFromMessage(message);
            if (track != null) tracks.add(track);
          }
          found += tracks.length;
          if (tracks.isNotEmpty) added += await repo.upsertTracks(tracks);
          _progress.add(SyncProgress(chatId, found, added));

          // TDLib may return fewer than [_pageSize] messages, or none while
          // more pages remain; 0 is the only reliable end marker.
          if (res.nextFromMessageId == 0 || res.nextFromMessageId == from) {
            break;
          }
          from = res.nextFromMessageId;
        }
      }
      await repo.setLastSynced(chatId, DateTime.now());
      if (last) {
        _progress.add(SyncProgress(chatId, found, added, done: true));
      }
    } catch (e) {
      _progress.add(
        SyncProgress(chatId, found, added, done: true, error: e.toString()),
      );
      rethrow;
    }
  }

  /// Syncs only the given chats, one after another (for newly added sources).
  Future<void> syncChats(Iterable<int> ids) async {
    final list = ids.toList();
    for (var i = 0; i < list.length; i++) {
      try {
        await syncChat(list[i], last: i == list.length - 1);
      } catch (_) {
        // Already reported through [progress]; keep going with the others.
      }
    }
  }

  /// Syncs every source chat, one after another. Returns at once if a
  /// sync-all is already running.
  Future<void> syncAll() async {
    if (_syncingAll) return;
    _syncingAll = true;
    try {
      final chats = await repo.sourceChats();
      for (final chat in chats) {
        try {
          await syncChat(chat.chatId, last: chat == chats.last);
        } catch (_) {
          // Already reported through [progress]; keep going with the others.
        }
      }
    } finally {
      _syncingAll = false;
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
        fileName: sanitizeUtf16(audio.fileName),
        mimeType: audio.mimeType,
        caption: _caption(content.caption),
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
        fileName: sanitizeUtf16(doc.fileName),
        mimeType: doc.mimeType,
        caption: _caption(content.caption),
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
    required String caption,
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
    caption: caption,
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

  /// The message text; '' when there is none (known, not null).
  static String _caption(td.FormattedText caption) =>
      sanitizeUtf16(caption.text).trim();

  static String? _nonEmpty(String? s) {
    final t = sanitizeUtf16(s ?? '').trim();
    return t.isEmpty ? null : t;
  }
}
