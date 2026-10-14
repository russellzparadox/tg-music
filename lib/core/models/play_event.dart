/// One qualifying play of a track: emitted by PlayRecorder when the listen
/// crosses the threshold, and stored as a row of the `plays` table.
class PlayEvent {
  final String trackId;

  /// Moment the play qualified (ms epoch in the database).
  final DateTime playedAt;

  /// Media time actually listened, in milliseconds.
  final int listenedMs;

  /// True when the track reached its end naturally.
  final bool completed;

  const PlayEvent({
    required this.trackId,
    required this.playedAt,
    required this.listenedMs,
    required this.completed,
  });

  PlayEvent copyWith({int? listenedMs, bool? completed}) => PlayEvent(
    trackId: trackId,
    playedAt: playedAt,
    listenedMs: listenedMs ?? this.listenedMs,
    completed: completed ?? this.completed,
  );
}
