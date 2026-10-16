import 'package:audio_service/audio_service.dart';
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

  group('sameShownItem', () {
    test(
      'a cover found later counts as a change (MediaItem == is id only)',
      () {
        const a = MediaItem(id: 't1', title: 'Song');
        final b = MediaItem(
          id: 't1',
          title: 'Song',
          artUri: Uri.file('/covers/t1.jpg'),
        );
        expect(a == b, isTrue); // audio_service's own equality misses it
        expect(sameShownItem(a, b), isFalse);
        expect(sameShownItem(b, b.copyWith()), isTrue);
        expect(sameShownItem(null, null), isTrue);
        expect(sameShownItem(a, null), isFalse);
      },
    );
  });

  group('coverUri', () {
    test('Android: covers go out through the content provider', () {
      expect(
        coverUri(
          '/data/user/0/x/files/covers/abc_12.jpg',
          android: true,
        ).toString(),
        'content://$coverAuthority/abc_12.jpg',
      );
      final item = mediaItemFromTrack(
        _track(coverPath: '/data/files/covers/c.jpg'),
        android: true,
      );
      expect(item.artUri.toString(), 'content://$coverAuthority/c.jpg');
    });

    test('other folders and platforms keep the file path', () {
      expect(
        coverUri('/data/other/c.jpg', android: true),
        Uri.file('/data/other/c.jpg'),
      );
      expect(
        coverUri('/data/covers/c.jpg', android: false),
        Uri.file('/data/covers/c.jpg'),
      );
    });
  });
}
