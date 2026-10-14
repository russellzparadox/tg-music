import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/player/player_service.dart';

void main() {
  double f({
    required int pos,
    required int dur,
    required int fade,
    bool fadeIn = false,
    bool fadeOut = true,
  }) =>
      crossfadeFactor(
        position: Duration(milliseconds: pos),
        duration: Duration(milliseconds: dur),
        fadeSeconds: fade,
        fadeIn: fadeIn,
        fadeOut: fadeOut,
      );

  group('fade off', () {
    test('is always full volume', () {
      expect(f(pos: 0, dur: 200000, fade: 0, fadeIn: true), 1.0);
      expect(f(pos: 199000, dur: 200000, fade: 0), 1.0);
    });
  });

  group('track too short', () {
    test('2 s fade needs at least 6 s of track', () {
      // 5.9 s is shorter than 3 * 2 s: never faded.
      expect(f(pos: 5000, dur: 5900, fade: 2, fadeIn: true), 1.0);
      expect(f(pos: 5800, dur: 5900, fade: 2), 1.0);
      // Exactly 6 s is long enough: the fade-out starts at 4 s.
      expect(f(pos: 5000, dur: 6000, fade: 2), closeTo(0.5, 1e-9));
    });

    test('8 s fade needs at least 24 s of track', () {
      expect(f(pos: 0, dur: 23999, fade: 8, fadeIn: true), 1.0);
      expect(f(pos: 0, dur: 24000, fade: 8, fadeIn: true), 0.0);
    });

    test('zero duration is never faded', () {
      expect(f(pos: 0, dur: 0, fade: 4, fadeIn: true), 1.0);
    });
  });

  group('fade out', () {
    test('full volume before the last N seconds', () {
      expect(f(pos: 0, dur: 200000, fade: 4), 1.0);
      expect(f(pos: 195999, dur: 200000, fade: 4), 1.0);
    });

    test('ramps linearly from 1 to 0 over the last N seconds', () {
      // 4 s fade on a 200 s track: the ramp starts at 196 s.
      expect(f(pos: 196000, dur: 200000, fade: 4), closeTo(1.0, 1e-9));
      expect(f(pos: 198000, dur: 200000, fade: 4), closeTo(0.5, 1e-9));
      expect(f(pos: 199000, dur: 200000, fade: 4), closeTo(0.25, 1e-9));
      expect(f(pos: 200000, dur: 200000, fade: 4), 0.0);
    });

    test('is 1 when there is no next track to fade into', () {
      expect(f(pos: 199000, dur: 200000, fade: 4, fadeOut: false), 1.0);
    });

    test('never goes below 0 past the end', () {
      expect(f(pos: 210000, dur: 200000, fade: 4), 0.0);
    });
  });

  group('fade in', () {
    test('starts silent and ramps to 1 over N/2 seconds', () {
      // 4 s fade: the ramp-in lasts 2 s.
      expect(f(pos: 0, dur: 200000, fade: 4, fadeIn: true), 0.0);
      expect(f(pos: 500, dur: 200000, fade: 4, fadeIn: true),
          closeTo(0.25, 1e-9));
      expect(f(pos: 1000, dur: 200000, fade: 4, fadeIn: true),
          closeTo(0.5, 1e-9));
      expect(f(pos: 2000, dur: 200000, fade: 4, fadeIn: true), 1.0);
      expect(f(pos: 10000, dur: 200000, fade: 4, fadeIn: true), 1.0);
    });

    test('is 1 without the fade-in flag (manual skip)', () {
      expect(f(pos: 0, dur: 200000, fade: 4), 1.0);
      expect(f(pos: 500, dur: 200000, fade: 4), 1.0);
    });
  });

  test('fade in and fade out do not interact on a long track', () {
    expect(
      f(pos: 1000, dur: 200000, fade: 2, fadeIn: true, fadeOut: true),
      closeTo(1.0, 1e-9),
    );
  });
}
