import 'dart:async';

import '../core/diagnostics.dart';
import 'player_service.dart';

/// What the sleep timer is waiting for (feature C).
enum SleepMode { off, duration, endOfTrack }

/// Current sleep timer state, shown in the Now Playing screen.
class SleepTimerState {
  const SleepTimerState({
    required this.mode,
    this.remaining,
    this.endsAt,
    this.fading = false,
    this.durationMinutes,
  });

  const SleepTimerState.off()
    : mode = SleepMode.off,
      remaining = null,
      endsAt = null,
      fading = false,
      durationMinutes = null;

  final SleepMode mode;

  /// Whole seconds left (rounded up, so the display never shows 0:00 early).
  final Duration? remaining;
  final DateTime? endsAt;

  /// True during the last seconds, while the volume is ramping down.
  final bool fading;

  /// Length the user picked for a duration timer, in whole minutes (null for
  /// other modes and for lengths that are not a whole number of minutes).
  final int? durationMinutes;
}

/// Length of the volume ramp before a sleep stop.
const Duration sleepFadeLength = Duration(seconds: 10);

/// Volume for [remaining] time left: full until the last 10 s, then a
/// squared curve down to 0 (smoother to the ear than a straight line).
double fadeVolume(Duration remaining) {
  const fade = sleepFadeLength;
  if (remaining >= fade) return 1.0;
  final x = (remaining.inMilliseconds / fade.inMilliseconds).clamp(0.0, 1.0);
  return x * x;
}

/// Pauses playback after a duration or at the end of the current track
/// (feature C).
///
/// The volume is ramped down over the last 10 s and restored to 1.0 whenever
/// the timer stops, so the next manual play is never silent.
class SleepTimerService {
  SleepTimerService(
    this.player, {
    DateTime Function()? now,
    this.tick = const Duration(milliseconds: 250),
  }) : _now = now ?? DateTime.now;

  final PlayerService player;

  /// How often a duration timer checks the clock. Injectable for tests.
  final Duration tick;
  final DateTime Function() _now;

  final StreamController<SleepTimerState> _controller =
      StreamController<SleepTimerState>.broadcast();
  SleepTimerState _state = const SleepTimerState.off();
  Timer? _timer;
  StreamSubscription<PlayerSnapshot>? _snapshotSub;
  double _volume = 1.0; // last volume this service set on the player
  int _shownSeconds = -1;
  bool _disposed = false;

  SleepTimerState get state => _state;
  Stream<SleepTimerState> get states => _controller.stream;

  /// Stops playback when [d] has passed. Replaces any timer already running.
  void startDuration(Duration d) {
    cancel();
    Diagnostics.log('sleep', 'timer set for ${d.inSeconds} s');
    _timer = Timer.periodic(tick, (_) => _onTick());
    _state = SleepTimerState(
      mode: SleepMode.duration,
      endsAt: _now().add(d),
      durationMinutes: d.inSeconds % 60 == 0 ? d.inMinutes : null,
    );
    _onTick();
  }

  /// Stops after the track that is playing now. Replaces any timer running.
  void startEndOfTrack() {
    cancel();
    Diagnostics.log('sleep', 'timer set for end of track');
    player.stopAfterCurrentTrack = true;
    _snapshotSub = player.snapshots.listen(_onSnapshot);
    _emit(const SleepTimerState(mode: SleepMode.endOfTrack));
  }

  /// Turns the timer off and restores full volume.
  void cancel() {
    _stopWatching();
    player.stopAfterCurrentTrack = false;
    _shownSeconds = -1;
    _setVolume(1.0);
    if (_state.mode != SleepMode.off) _emit(const SleepTimerState.off());
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancel();
    unawaited(_controller.close());
  }

  // ---- internals ----

  void _onTick() {
    if (_state.mode != SleepMode.duration) return;
    final endsAt = _state.endsAt;
    if (endsAt == null) return;
    final left = endsAt.difference(_now());
    if (left <= Duration.zero) {
      unawaited(_fire());
      return;
    }
    final fading = left <= sleepFadeLength;
    _setVolume(fadeVolume(left));
    final seconds = (left.inMilliseconds + 999) ~/ 1000;
    if (seconds != _shownSeconds || fading != _state.fading) {
      _shownSeconds = seconds;
      _emit(
        SleepTimerState(
          mode: SleepMode.duration,
          remaining: Duration(seconds: seconds),
          endsAt: endsAt,
          fading: fading,
          durationMinutes: _state.durationMinutes,
        ),
      );
    }
  }

  /// The duration ran out: pause (if still playing) and reset.
  Future<void> _fire() async {
    _stopWatching();
    _emit(const SleepTimerState.off());
    Diagnostics.log('sleep', 'timer fired, pausing playback');
    if (player.snapshot.playing) await player.pause();
    _setVolume(1.0);
  }

  /// Fade for end-of-track mode: follows the current track's end, so a seek
  /// or a skip is handled on the next snapshot. The flag clears when the
  /// player pauses at the end of the track, which is the stop signal.
  void _onSnapshot(PlayerSnapshot snap) {
    if (_state.mode != SleepMode.endOfTrack) return;
    if (!player.stopAfterCurrentTrack && !snap.playing) {
      Diagnostics.log('sleep', 'end of track reached, playback paused');
      _stopWatching();
      _emit(const SleepTimerState.off());
      _setVolume(1.0);
      return;
    }
    final left = snap.duration > Duration.zero
        ? snap.duration - snap.position
        : null;
    final fading = left != null && left <= sleepFadeLength;
    _setVolume(left == null ? 1.0 : fadeVolume(left));
    if (fading != _state.fading) {
      _emit(SleepTimerState(mode: SleepMode.endOfTrack, fading: fading));
    }
  }

  void _emit(SleepTimerState state) {
    _state = state;
    if (!_controller.isClosed) _controller.add(state);
  }

  void _stopWatching() {
    _timer?.cancel();
    _timer = null;
    final sub = _snapshotSub;
    _snapshotSub = null;
    if (sub != null) unawaited(sub.cancel());
  }

  /// Sets the player volume, skipping calls that change nothing.
  void _setVolume(double v) {
    if (v == _volume) return;
    _volume = v;
    unawaited(_applyToPlayer(v));
  }

  Future<void> _applyToPlayer(double v) async {
    try {
      await player.setVolume(v);
    } catch (e) {
      Diagnostics.log('sleep', 'setVolume($v) failed: $e');
    }
  }
}
