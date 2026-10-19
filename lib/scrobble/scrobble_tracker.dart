import '../core/models/track.dart';
import 'scrobble_models.dart';

/// Something the scrobbler should send to Last.fm.
sealed class ScrobbleAction {
  const ScrobbleAction();
}

class NowPlayingAction extends ScrobbleAction {
  const NowPlayingAction(this.info);
  final ScrobbleInfo info;
}

class SubmitScrobbleAction extends ScrobbleAction {
  const SubmitScrobbleAction(this.scrobble);
  final PendingScrobble scrobble;
}

/// Follows the player's snapshots and decides when a listen starts and counts.
///
/// Only time that really played counts: the position must move forward by
/// about the wall-clock time that passed. Seeks and pauses add nothing.
class ScrobbleTracker {
  /// Slack for snapshot timing when comparing position and wall clock.
  static const Duration _slack = Duration(seconds: 1);

  String? _trackId;
  ScrobbleInfo? _info;
  Duration _length = Duration.zero;
  Duration _listened = Duration.zero;
  Duration _lastPosition = Duration.zero;
  DateTime? _lastAt;
  bool _lastPlaying = false;
  DateTime? _startedAt;
  bool _announced = false;
  bool _submitted = false;

  /// Feeds the current player state and returns the actions it caused.
  List<ScrobbleAction> update({
    required Track? track,
    required bool playing,
    required Duration position,
    required DateTime now,
  }) {
    if (track == null) {
      _trackId = null;
      _info = null;
      return const [];
    }
    if (track.id != _trackId || _repeatedSinceLast(track, position)) {
      _trackId = track.id;
      _info = scrobbleInfoFor(track);
      _length = track.duration;
      _listened = Duration.zero;
      _startedAt = null;
      _announced = false;
      _submitted = false;
      _lastPlaying = false;
    } else {
      _accumulate(position, now);
    }
    _lastPosition = position;
    _lastAt = now;
    _lastPlaying = playing;
    if (playing) _startedAt ??= now;

    final info = _info;
    if (info == null) return const [];
    final actions = <ScrobbleAction>[];
    if (playing && !_announced) {
      _announced = true;
      actions.add(NowPlayingAction(info));
    }
    final startedAt = _startedAt;
    if (!_submitted &&
        startedAt != null &&
        _listened >= scrobbleThreshold(_length)) {
      _submitted = true;
      actions.add(
        SubmitScrobbleAction(
          PendingScrobble(
            artist: info.artist,
            title: info.title,
            album: info.album,
            timestamp: startedAt.millisecondsSinceEpoch ~/ 1000,
            duration: _length.inSeconds,
          ),
        ),
      );
    }
    return actions;
  }

  void _accumulate(Duration position, DateTime now) {
    final lastAt = _lastAt;
    if (!_lastPlaying || lastAt == null) return;
    final moved = position - _lastPosition;
    final wall = now.difference(lastAt);
    // Jumped back, or jumped further than the clock allows: a seek.
    if (moved < Duration.zero || moved > wall + _slack) return;
    _listened += moved;
  }

  /// The same song went back to the start from its end (repeat one).
  bool _repeatedSinceLast(Track track, Duration position) {
    if (track.id != _trackId) return false;
    return _lastPosition >= track.duration - const Duration(seconds: 3) &&
        position < const Duration(seconds: 1);
  }
}
