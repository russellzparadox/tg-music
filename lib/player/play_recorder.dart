import 'dart:async';

import '../core/models/play_event.dart';

/// Decides when a play counts and keeps its final numbers up to date.
///
/// Pure Dart (no Flutter, no database): the owner passes [insert] and
/// [update]. A play qualifies after 30 s of listening, or after half the track
/// when that comes first; a track that reaches its end qualifies after
/// [completedFloor] of listening. Seeks, pauses and buffering add no time.
class PlayRecorder {
  PlayRecorder({
    required this.insert,
    required this.update,
    DateTime Function()? now,
    this.minListen = const Duration(seconds: 30),
    this.minFraction = 0.5,
    this.completedFloor = const Duration(seconds: 5),
  }) : _now = now ?? DateTime.now;

  /// Stores a qualified play and returns its plays.id.
  final Future<int> Function(PlayEvent) insert;

  /// Writes the final numbers of a stored play.
  final Future<void> Function(int playId, int listenedMs, bool completed)
      update;

  final DateTime Function() _now;

  final Duration minListen;
  final double minFraction;
  final Duration completedFloor;

  /// Longest gap between two ticks that still counts as listening. Larger
  /// jumps are seeks.
  static const Duration _maxTickGap = Duration(seconds: 1);

  final _events = StreamController<PlayEvent>.broadcast();

  /// One event per qualifying play, emitted when it qualifies.
  Stream<PlayEvent> get events => _events.stream;

  // The active session. [_trackId] is null when there is none.
  String? _trackId;
  Duration _need = Duration.zero;
  Duration? _lastPosition;
  Duration _listened = Duration.zero;
  bool _completed = false;
  bool _qualified = false;
  // Completes with the plays.id, or null when the insert failed.
  Future<int?>? _playId;
  int _insertedListenedMs = 0;
  bool _insertedCompleted = false;

  /// Begins a new session for [trackId]; the previous one is finished first.
  void start(String trackId, Duration duration) {
    finish();
    _trackId = trackId;
    _need = _thresholdFor(duration);
    _lastPosition = null;
    _listened = Duration.zero;
    _completed = false;
    _qualified = false;
    _playId = null;
  }

  /// Called from the 200 ms position stream. Adds the media time since the
  /// previous tick while playing, and qualifies the play once it is long
  /// enough.
  void tick(Duration position, bool playing) {
    if (_trackId == null) return;
    final last = _lastPosition;
    _lastPosition = position;
    if (last != null && playing) {
      final delta = position - last;
      if (delta > Duration.zero && delta <= _maxTickGap) _listened += delta;
    }
    if (!_qualified && _listened >= _need) _qualify();
  }

  /// The track reached its end naturally.
  void completed() {
    if (_trackId == null) return;
    _completed = true;
    if (!_qualified && _listened >= completedFloor) _qualify();
  }

  /// The track switched, stopped, or the app is going away. Writes the final
  /// numbers of a qualified play when they changed since its insert.
  void finish() {
    if (_trackId == null) return;
    final playId = _playId;
    final listenedMs = _listened.inMilliseconds;
    final completed = _completed;
    final changed = listenedMs != _insertedListenedMs ||
        completed != _insertedCompleted;
    _trackId = null;
    _lastPosition = null;
    _playId = null;
    if (!_qualified || playId == null || !changed) return;
    unawaited(_writeFinal(playId, listenedMs, completed));
  }

  void dispose() {
    finish();
    _events.close();
  }

  Future<void> _writeFinal(
      Future<int?> playId, int listenedMs, bool completed) async {
    try {
      final row = await playId;
      if (row != null) await update(row, listenedMs, completed);
    } catch (_) {
      // The numbers already stored stay as they are; never surfaces.
    }
  }

  void _qualify() {
    _qualified = true;
    final event = PlayEvent(
      trackId: _trackId!,
      playedAt: _now(),
      listenedMs: _listened.inMilliseconds,
      completed: _completed,
    );
    _insertedListenedMs = event.listenedMs;
    _insertedCompleted = event.completed;
    _playId = _safeInsert(event);
    if (!_events.isClosed) _events.add(event);
  }

  /// Insert errors never reach playback: the play is kept in memory only.
  Future<int?> _safeInsert(PlayEvent event) async {
    try {
      return await insert(event);
    } catch (_) {
      return null;
    }
  }

  /// 30 s, or half the track when the track is shorter than 60 s. Unknown
  /// duration counts as 30 s.
  Duration _thresholdFor(Duration duration) {
    if (duration <= Duration.zero) return minListen;
    final half = Duration(
      microseconds: (duration.inMicroseconds * minFraction).round(),
    );
    return half < minListen ? half : minListen;
  }
}
