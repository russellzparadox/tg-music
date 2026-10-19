/// One playable audio item that lives in a Telegram message.
///
/// Metadata comes first from Telegram's own audio info (title/performer),
/// and is enriched from the file's ID3/Vorbis tags after download
/// (album, genre, year, track number, cover art).
class Track {
  final String id; // "<chatId>_<messageId>"
  final int chatId;
  final int messageId;
  final int fileId; // TDLib local file id (valid per TDLib database)
  final String remoteUniqueId; // stable across sessions
  final String title;
  final String artist;
  final String album;
  final String genre;
  final int? year;
  final int? trackNumber;
  final Duration duration;
  final int fileSize;
  final String mimeType;
  final String fileName;
  final String? localPath; // set once downloaded
  final String? coverPath; // extracted cover art, if any
  final DateTime dateAdded; // Telegram message date
  final bool tagsRead; // true once file tags were parsed
  final int playCount;
  final DateTime? lastPlayed;
  final bool favorite;
  /// When the local file first appeared (ms epoch); used for LRU eviction.
  final DateTime? downloadedAt;
  /// Text posted with the song's message. null = not fetched yet; '' = known
  /// to have no text.
  final String? caption;

  /// 0 = tags/Telegram decide; 1 = edited by the user; 2 = fixed from an
  /// online match. Anything above 0 protects the text fields and a custom
  /// cover from re-sync and tag reading.
  final int metaEdited;

  /// Where the file comes from: [sourceTelegram] (downloaded from a chat) or
  /// [sourceDevice] (a song already on the phone, found through MediaStore).
  /// Device songs are never downloaded, evicted, deleted or moved by the app.
  final String source;

  const Track({
    required this.id,
    required this.chatId,
    required this.messageId,
    required this.fileId,
    required this.remoteUniqueId,
    required this.title,
    this.artist = unknownArtist,
    this.album = unknownAlbum,
    this.genre = unknownGenre,
    this.year,
    this.trackNumber,
    required this.duration,
    required this.fileSize,
    required this.mimeType,
    required this.fileName,
    this.localPath,
    this.coverPath,
    required this.dateAdded,
    this.tagsRead = false,
    this.playCount = 0,
    this.lastPlayed,
    this.favorite = false,
    this.downloadedAt,
    this.caption,
    this.metaEdited = 0,
    this.source = sourceTelegram,
  });

  static const sourceTelegram = 'telegram';
  static const sourceDevice = 'device';

  /// Id prefix of device songs (see [makeDeviceId]).
  static const devicePrefix = 'dev_';

  static const unknownArtist = 'Unknown artist';
  static const unknownAlbum = 'Unknown album';
  static const unknownGenre = 'Unknown genre';

  static String makeId(int chatId, int messageId) => '${chatId}_$messageId';

  /// Id of a song found on the device: `dev_` followed by the MediaStore id.
  static String makeDeviceId(int mediaStoreId) => '$devicePrefix$mediaStoreId';

  /// True for songs found on the device. Such a song's file belongs to the
  /// user: nothing in the app may delete, move or re-download it.
  bool get isDevice => source == sourceDevice;

  /// The size a local file must reach to count as this song's audio (see
  /// isUsableAudioFile). Device songs pass on existence alone: the file is the
  /// user's, and its size may change after the scan.
  int get expectedLocalSize => isDevice ? 0 : fileSize;

  bool get isMetaEdited => metaEdited > 0;

  bool get isDownloaded => localPath != null && localPath!.isNotEmpty;

  Track copyWith({
    int? fileId,
    String? title,
    String? artist,
    String? album,
    String? genre,
    int? year,
    int? trackNumber,
    Duration? duration,
    String? localPath,
    String? coverPath,
    bool? tagsRead,
    int? playCount,
    DateTime? lastPlayed,
    bool? favorite,
    DateTime? downloadedAt,
    String? caption,
    int? metaEdited,
  }) =>
      Track(
        id: id,
        chatId: chatId,
        messageId: messageId,
        fileId: fileId ?? this.fileId,
        remoteUniqueId: remoteUniqueId,
        title: title ?? this.title,
        artist: artist ?? this.artist,
        album: album ?? this.album,
        genre: genre ?? this.genre,
        year: year ?? this.year,
        trackNumber: trackNumber ?? this.trackNumber,
        duration: duration ?? this.duration,
        fileSize: fileSize,
        mimeType: mimeType,
        fileName: fileName,
        localPath: localPath ?? this.localPath,
        coverPath: coverPath ?? this.coverPath,
        dateAdded: dateAdded,
        tagsRead: tagsRead ?? this.tagsRead,
        playCount: playCount ?? this.playCount,
        lastPlayed: lastPlayed ?? this.lastPlayed,
        favorite: favorite ?? this.favorite,
        downloadedAt: downloadedAt ?? this.downloadedAt,
        caption: caption ?? this.caption,
        metaEdited: metaEdited ?? this.metaEdited,
        source: source,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'chat_id': chatId,
        'message_id': messageId,
        'file_id': fileId,
        'remote_unique_id': remoteUniqueId,
        'title': title,
        'artist': artist,
        'album': album,
        'genre': genre,
        'year': year,
        'track_number': trackNumber,
        'duration_ms': duration.inMilliseconds,
        'file_size': fileSize,
        'mime_type': mimeType,
        'file_name': fileName,
        'local_path': localPath,
        'cover_path': coverPath,
        'date_added': dateAdded.millisecondsSinceEpoch,
        'tags_read': tagsRead ? 1 : 0,
        'play_count': playCount,
        'last_played': lastPlayed?.millisecondsSinceEpoch,
        'favorite': favorite ? 1 : 0,
        'downloaded_at': downloadedAt?.millisecondsSinceEpoch,
        'caption': caption,
        'meta_edited': metaEdited,
        'source': source,
      };

  factory Track.fromMap(Map<String, Object?> m) => Track(
        id: m['id'] as String,
        chatId: m['chat_id'] as int,
        messageId: m['message_id'] as int,
        fileId: m['file_id'] as int,
        remoteUniqueId: m['remote_unique_id'] as String,
        title: m['title'] as String,
        artist: m['artist'] as String,
        album: m['album'] as String,
        genre: m['genre'] as String,
        year: m['year'] as int?,
        trackNumber: m['track_number'] as int?,
        duration: Duration(milliseconds: m['duration_ms'] as int),
        fileSize: m['file_size'] as int,
        mimeType: m['mime_type'] as String,
        fileName: m['file_name'] as String,
        localPath: m['local_path'] as String?,
        coverPath: m['cover_path'] as String?,
        dateAdded: DateTime.fromMillisecondsSinceEpoch(m['date_added'] as int),
        tagsRead: (m['tags_read'] as int) == 1,
        playCount: m['play_count'] as int,
        lastPlayed: m['last_played'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['last_played'] as int),
        favorite: (m['favorite'] as int) == 1,
        downloadedAt: m['downloaded_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['downloaded_at'] as int),
        caption: m['caption'] as String?,
        metaEdited: (m['meta_edited'] as int?) ?? 0,
        source: (m['source'] as String?) ?? sourceTelegram,
      );
}
