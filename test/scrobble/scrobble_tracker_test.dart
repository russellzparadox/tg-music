import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/scrobble/scrobble_models.dart';
import 'package:tg_music/scrobble/scrobble_tracker.dart';

Track _track({
  String id = '1_1',
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
  Duration duration = const Duration(minutes: 3),
}) => Track(
  id: id,
  chatId: 1,
  messageId: 1,
  fileId: 1,
  remoteUniqueId: 'r$id',
  title: title,
  artist: artist,
  album: album,
  duration: duration,
  fileSize: 1,
  mimeType: 'audio/mpeg',
  fileName: 'a.mp3',
  dateAdded: DateTime(2024),
);

final DateTime _t0 = DateTime.utc(2026, 1, 1, 12);

void main() {
  group('threshold', () {
    test('half the song for a 3 minute track', () {
      expect(
        scrobbleThreshold(const Duration(seconds: 180)),
        const Duration(seconds: 90),
      );
    });

    test('capped at 4 minutes for long tracks', () {
      expect(
        scrobbleThreshold(const Duration(minutes: 20)),
        const Duration(minutes: 4),
      );
    });

    test('just over 30 seconds plays half', () {
      expect(
        scrobbleThreshold(const Duration(seconds: 31)),
        const Duration(milliseconds: 15500),
      );
    });
  });

  group('eligibility', () {
    test('a 30 second song is skipped, 31 seconds is not', () {
      expect(
        scrobbleInfoFor(_track(duration: const Duration(seconds: 30))),
        isNull,
      );
      expect(
        scrobbleInfoFor(_track(duration: const Duration(seconds: 31))),
        isNotNull,
      );
    });

    test('unknown artist is skipped unless the title is "Artist - Title"', () {
      expect(
        scrobbleInfoFor(
          _track(artist: Track.unknownArtist, title: 'Just a title'),
        ),
        isNull,
      );
      final parsed = scrobbleInfoFor(
        _track(artist: Track.unknownArtist, title: 'Ado - Usseewa'),
      );
      expect(parsed?.artist, 'Ado');
      expect(parsed?.title, 'Usseewa');
    });

    test('unknown album is sent as no album', () {
      expect(scrobbleInfoFor(_track(album: Track.unknownAlbum))?.album, isNull);
    });
  });

  group('ScrobbleTracker', () {
    test(
      'announces once and scrobbles at half, stamped with the start time',
      () {
        final tracker = ScrobbleTracker();
        final track = _track(); // 180 s, threshold 90 s
        final actions = <ScrobbleAction>[];
        for (var s = 0; s <= 90; s += 10) {
          actions.addAll(
            tracker.update(
              track: track,
              playing: true,
              position: Duration(seconds: s),
              now: _t0.add(Duration(seconds: s)),
            ),
          );
        }
        expect(actions.whereType<NowPlayingAction>(), hasLength(1));
        final submits = actions.whereType<SubmitScrobbleAction>().toList();
        expect(submits, hasLength(1));
        expect(submits.single.scrobble.artist, 'Artist');
        expect(submits.single.scrobble.title, 'Song');
        expect(
          submits.single.scrobble.timestamp,
          _t0.millisecondsSinceEpoch ~/ 1000,
        );
      },
    );

    test('a forward seek does not count as listening', () {
      final tracker = ScrobbleTracker();
      final track = _track();
      tracker.update(
        track: track,
        playing: true,
        position: Duration.zero,
        now: _t0,
      );
      tracker.update(
        track: track,
        playing: true,
        position: const Duration(seconds: 10),
        now: _t0.add(const Duration(seconds: 10)),
      );
      // Jump to 2:20 in one second: must not add 130 s.
      final jumped = tracker.update(
        track: track,
        playing: true,
        position: const Duration(seconds: 140),
        now: _t0.add(const Duration(seconds: 11)),
      );
      expect(jumped.whereType<SubmitScrobbleAction>(), isEmpty);
      // 10 s + 70 more real seconds reaches 80 s: still short of 90 s.
      var t = 11;
      var pos = 140;
      List<ScrobbleAction> last = const [];
      for (var i = 0; i < 7; i++) {
        t += 10;
        pos += 10;
        last = tracker.update(
          track: track,
          playing: true,
          position: Duration(seconds: pos),
          now: _t0.add(Duration(seconds: t)),
        );
      }
      expect(last.whereType<SubmitScrobbleAction>(), isEmpty);
      // Ten more real seconds reach 90 s.
      final done = tracker.update(
        track: track,
        playing: true,
        position: const Duration(seconds: 220),
        now: _t0.add(const Duration(seconds: 91)),
      );
      expect(done.whereType<SubmitScrobbleAction>(), hasLength(1));
    });

    test('paused time does not count', () {
      final tracker = ScrobbleTracker();
      final track = _track();
      tracker.update(
        track: track,
        playing: true,
        position: Duration.zero,
        now: _t0,
      );
      tracker.update(
        track: track,
        playing: false,
        position: const Duration(seconds: 30),
        now: _t0.add(const Duration(seconds: 30)),
      );
      // Paused for ten minutes, then resumed at the same place.
      final resumed = tracker.update(
        track: track,
        playing: true,
        position: const Duration(seconds: 30),
        now: _t0.add(const Duration(minutes: 40)),
      );
      expect(resumed.whereType<SubmitScrobbleAction>(), isEmpty);
      final later = tracker.update(
        track: track,
        playing: true,
        position: const Duration(seconds: 90),
        now: _t0.add(const Duration(minutes: 41)),
      );
      expect(later.whereType<SubmitScrobbleAction>(), hasLength(1));
    });

    test('a repeat from the end starts a new listen', () {
      final tracker = ScrobbleTracker();
      final track = _track(duration: const Duration(seconds: 60));
      tracker.update(
        track: track,
        playing: true,
        position: Duration.zero,
        now: _t0,
      );
      tracker.update(
        track: track,
        playing: true,
        position: const Duration(seconds: 58),
        now: _t0.add(const Duration(seconds: 58)),
      );
      final again = tracker.update(
        track: track,
        playing: true,
        position: Duration.zero,
        now: _t0.add(const Duration(seconds: 59)),
      );
      expect(again.whereType<NowPlayingAction>(), hasLength(1));
    });

    test('unknown-artist songs produce no actions', () {
      final tracker = ScrobbleTracker();
      final actions = tracker.update(
        track: _track(artist: Track.unknownArtist, title: 'No dash here'),
        playing: true,
        position: Duration.zero,
        now: _t0,
      );
      expect(actions, isEmpty);
    });
  });
}
