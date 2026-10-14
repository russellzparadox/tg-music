import 'package:tg_music/core/models/track.dart';

/// A track for lyrics tests. Defaults: "Artist - Song", 3:05 long.
Track lyricsTrack({
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
  Duration duration = const Duration(minutes: 3, seconds: 5),
  String fileName = 'song.mp3',
  String? localPath,
  int messageId = 2,
}) =>
    Track(
      id: '1_$messageId',
      chatId: 1,
      messageId: messageId,
      fileId: 3,
      remoteUniqueId: 'remote-1',
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      fileSize: 1024,
      mimeType: 'audio/mpeg',
      fileName: fileName,
      localPath: localPath,
      dateAdded: DateTime(2024),
    );
