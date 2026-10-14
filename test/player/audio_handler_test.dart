import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/audio_handler.dart';

Track _track({
  Duration duration = const Duration(minutes: 3, seconds: 5),
  String? coverPath,
}) => Track(
  id: '1_2',
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-1',
  title: 'Fake Song',
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: duration,
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'fake.mp3',
  coverPath: coverPath,
  dateAdded: DateTime(2024),
);

void main() {
  group('mediaItemFromTrack', () {
    test('maps the track fields', () {
      final item = mediaItemFromTrack(_track(coverPath: '/data/cover.jpg'));

      expect(item.id, '1_2');
      expect(item.title, 'Fake Song');
      expect(item.artist, 'Fake Artist');
      expect(item.album, 'Fake Album');
      expect(item.duration, const Duration(minutes: 3, seconds: 5));
      expect(item.artUri, Uri.file('/data/cover.jpg'));
    });

    test('leaves duration and artUri unset when unknown', () {
      final item = mediaItemFromTrack(_track(duration: Duration.zero));

      expect(item.duration, isNull);
      expect(item.artUri, isNull);
    });
  });
}
