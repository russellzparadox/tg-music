import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/ui/util/format.dart';

Track _track({String title = 'Song', String artist = 'Artist', String album = Track.unknownAlbum}) =>
    Track(
      id: '1_1',
      chatId: 1,
      messageId: 1,
      fileId: 1,
      remoteUniqueId: 'u',
      title: title,
      artist: artist,
      album: album,
      duration: const Duration(minutes: 3),
      fileSize: 1,
      mimeType: 'audio/mpeg',
      fileName: 'song.mp3',
      dateAdded: DateTime(2024),
    );

void main() {
  test('trackSubtitle drops an album equal to the title and the unknown album', () {
    expect(trackSubtitle(_track(album: Track.unknownAlbum)), 'Artist');
    expect(trackSubtitle(_track(title: 'Naaji', album: 'naaji ')), 'Artist');
    expect(trackSubtitle(_track(album: 'Real Album')), 'Artist · Real Album');
  });
}
