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
  const SyncProgress(this.chatId, this.found, this.added,
      {this.done = false, this.error});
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

  Stream<SyncProgress> get progress => throw UnimplementedError();

  /// Syncs one chat fully, then sets last_synced.
  Future<void> syncChat(int chatId) => throw UnimplementedError();

  /// Syncs every source chat, one after another.
  Future<void> syncAll() => throw UnimplementedError();

  /// Exposed for unit tests: convert a TDLib message to a Track (or null).
  static Track? trackFromMessage(Object message) => throw UnimplementedError();
}
