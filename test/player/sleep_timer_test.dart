import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/sleep_timer.dart';

/// Fake PlayerService: records volume and pause calls, and mimics the
/// end-of-track behaviour of the real service through [finishTrack].
/// Unused members throw.
class FakePlayer implements PlayerService {
  final StreamController<PlayerSnapshot> _events =
      StreamController<PlayerSnapshot>.broadcast();
  PlayerSnapshot _snap = const PlayerSnapshot(
    playing: true,
    duration: Duration(seconds: 100),
  );

  @override
  bool stopAfterCurrentTrack = false;
  @override
  double volume = 1.0;
  final List<double> volumeCalls = [];
  int pauses = 0;

  @override
  Stream<PlayerSnapshot> get snapshots => Stream.multi((controller) {
    controller.add(_snap);
    final sub = _events.stream.listen(controller.add);
    controller.onCancel = sub.cancel;
  });

  @override
  PlayerSnapshot get snapshot => _snap;

  @override
  Future<void> setVolume(double v) async {
    volume = v;
    volumeCalls.add(v);
  }

  @override
  Future<void> pause() async {
    pauses++;
    _publish(playing: false);
  }

  /// Sets the position (and playing state) and tells the listeners.
  void setPosition(Duration position) => _publish(position: position);

  /// The end of the track: the real service clears the flag and pauses.
  void finishTrack() {
    if (!stopAfterCurrentTrack) return;
    stopAfterCurrentTrack = false;
    _publish(playing: false, position: _snap.duration);
  }

  void _publish({bool? playing, Duration? position}) {
    _snap = PlayerSnapshot(
      playing: playing ?? _snap.playing,
      duration: _snap.duration,
      position: position ?? _snap.position,
    );
    _events.add(_snap);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Advances the fake clock and the test's fake async zone together, in
/// steps no longer than the service's tick.
Future<void> advance(WidgetTester tester, SleepTestClock clock, Duration d) async {
  const step = Duration(milliseconds: 250);
  var left = d;
  while (left > Duration.zero) {
    final s = left < step ? left : step;
    clock.now = clock.now.add(s);
    await tester.pump(s);
    left -= s;
  }
}

class SleepTestClock {
  DateTime now = DateTime(2026, 10, 14, 22);
}

void main() {
  test('fade curve: full until 10 s, then squared down to 0', () {
    expect(fadeVolume(const Duration(seconds: 60)), 1.0);
    expect(fadeVolume(const Duration(seconds: 10)), 1.0);
    expect(fadeVolume(const Duration(seconds: 5)), closeTo(0.25, 1e-9));
    expect(fadeVolume(const Duration(seconds: 1)), closeTo(0.01, 1e-9));
    expect(fadeVolume(Duration.zero), 0.0);
    expect(fadeVolume(const Duration(seconds: -3)), 0.0);
  });

  testWidgets('duration: counts down, fades, pauses at zero and restores volume',
      (tester) async {
    final clock = SleepTestClock();
    final player = FakePlayer();
    final service = SleepTimerService(player, now: () => clock.now);
    addTearDown(service.dispose);

    service.startDuration(const Duration(minutes: 5));
    expect(service.state.mode, SleepMode.duration);
    expect(service.state.remaining, const Duration(minutes: 5));
    expect(service.state.fading, isFalse);

    await advance(tester, clock, const Duration(seconds: 295));
    expect(service.state.remaining, const Duration(seconds: 5));
    expect(service.state.fading, isTrue);
    expect(player.volume, closeTo(0.25, 1e-9));

    await advance(tester, clock, const Duration(seconds: 4));
    expect(service.state.remaining, const Duration(seconds: 1));
    expect(player.volume, closeTo(0.01, 1e-9));
    expect(player.pauses, 0);

    await advance(tester, clock, const Duration(seconds: 1));
    await tester.pump();
    expect(player.pauses, 1);
    expect(service.state.mode, SleepMode.off);
    expect(player.volume, 1.0, reason: 'the next manual play must be audible');
  });

  testWidgets('duration: an expired timer does not pause a paused player',
      (tester) async {
    final clock = SleepTestClock();
    final player = FakePlayer()..setPosition(Duration.zero);
    await player.pause();
    final service = SleepTimerService(player, now: () => clock.now);
    addTearDown(service.dispose);

    service.startDuration(const Duration(seconds: 5));
    await advance(tester, clock, const Duration(seconds: 6));
    await tester.pump();

    expect(player.pauses, 1, reason: 'only the setup pause, none from the timer');
    expect(service.state.mode, SleepMode.off);
  });

  testWidgets('cancel restores volume and clears the timer', (tester) async {
    final clock = SleepTestClock();
    final player = FakePlayer();
    final service = SleepTimerService(player, now: () => clock.now);
    addTearDown(service.dispose);

    service.startDuration(const Duration(minutes: 1));
    await advance(tester, clock, const Duration(seconds: 55));
    expect(player.volume, closeTo(0.25, 1e-9));

    service.cancel();
    await tester.pump();
    expect(player.volume, 1.0);
    expect(service.state.mode, SleepMode.off);

    await advance(tester, clock, const Duration(minutes: 2));
    await tester.pump();
    expect(player.pauses, 0, reason: 'a cancelled timer must not fire');
  });

  testWidgets('restarting replaces the old timer', (tester) async {
    final clock = SleepTestClock();
    final player = FakePlayer();
    final service = SleepTimerService(player, now: () => clock.now);
    addTearDown(service.dispose);

    service.startDuration(const Duration(minutes: 1));
    await advance(tester, clock, const Duration(seconds: 30));
    service.startDuration(const Duration(minutes: 10));
    expect(service.state.remaining, const Duration(minutes: 10));

    await advance(tester, clock, const Duration(minutes: 5));
    await tester.pump();
    expect(player.pauses, 0, reason: 'the first timer was replaced');
    expect(service.state.remaining, const Duration(minutes: 5));

    await advance(tester, clock, const Duration(minutes: 5));
    await tester.pump();
    expect(player.pauses, 1);
    expect(service.state.mode, SleepMode.off);
  });

  testWidgets('states emit only when the displayed second changes',
      (tester) async {
    final clock = SleepTestClock();
    final service = SleepTimerService(FakePlayer(), now: () => clock.now);
    addTearDown(service.dispose);
    final emitted = <SleepTimerState>[];
    final sub = service.states.listen(emitted.add);
    addTearDown(sub.cancel);

    service.startDuration(const Duration(minutes: 1));
    await advance(tester, clock, const Duration(seconds: 1));
    await tester.pump();

    // Start (60 s), then one change when the second becomes 59 s.
    expect(emitted.map((s) => s.remaining?.inSeconds), [60, 59]);
    service.cancel();
  });

  testWidgets('end of track: sets and clears the flag, fades, restores volume',
      (tester) async {
    final clock = SleepTestClock();
    final player = FakePlayer();
    final service = SleepTimerService(player, now: () => clock.now);
    addTearDown(service.dispose);

    service.startEndOfTrack();
    await tester.pump();
    expect(player.stopAfterCurrentTrack, isTrue);
    expect(service.state.mode, SleepMode.endOfTrack);
    expect(service.state.remaining, isNull);

    player.setPosition(const Duration(seconds: 95));
    await tester.pump();
    expect(service.state.fading, isTrue);
    expect(player.volume, closeTo(0.25, 1e-9));

    player.finishTrack();
    await tester.pump();
    expect(player.stopAfterCurrentTrack, isFalse);
    expect(service.state.mode, SleepMode.off);
    expect(player.volume, 1.0);
  });

  testWidgets('end of track: cancel clears the flag', (tester) async {
    final player = FakePlayer();
    final service = SleepTimerService(player, now: () => DateTime(2026));
    addTearDown(service.dispose);

    service.startEndOfTrack();
    service.cancel();
    await tester.pump();

    expect(player.stopAfterCurrentTrack, isFalse);
    expect(service.state.mode, SleepMode.off);
  });
}
