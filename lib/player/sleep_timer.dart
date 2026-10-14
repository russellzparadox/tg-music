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
  });

  const SleepTimerState.off()
    : mode = SleepMode.off,
      remaining = null,
      endsAt = null,
      fading = false;

  final SleepMode mode;
  final Duration? remaining;
  final DateTime? endsAt;

  /// True during the last seconds, while the volume is ramping down.
  final bool fading;
}

/// Pauses playback after a duration or at the end of the current track
/// (feature C). Skeleton: the Wave 2 owner replaces the bodies.
class SleepTimerService {
  SleepTimerService(this.player);
  final PlayerService player;

  SleepTimerState get state => const SleepTimerState.off();
  Stream<SleepTimerState> get states => const Stream.empty();
  void startDuration(Duration d) {}
  void startEndOfTrack() {}
  void cancel() {}
  void dispose() {}
}
