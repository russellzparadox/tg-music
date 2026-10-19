import '../core/diagnostics.dart';
import '../core/models/track.dart';
import 'innertube/music_api.dart';
import 'models.dart';

/// Radio for YouTube songs: "Start radio" fills the queue from `next`, and
/// "Autoplay similar songs" keeps extending a queue that ends in a YouTube
/// song. Pure logic: the queue is reached through callbacks, so tests run it
/// without a player.
class YtRadioController {
  YtRadioController({
    required this.api,
    required this.addToQueue,
    required this.playQueue,
    required this.autoplay,
  });

  final YtMusicApi api;
  final void Function(List<Track> tracks) addToQueue;
  final Future<void> Function(List<Track> tracks) playQueue;

  /// Reads the "Autoplay similar songs" setting.
  final bool Function() autoplay;

  /// Queue state of the last extension attempt, so position ticks do not
  /// trigger a new request for the same queue.
  String? _lastAttemptKey;

  /// Songs left after the current one at which the queue is extended.
  static const int refillBelow = 2;

  /// Continuation of the radio whose last song is [_tailVideoId].
  String? _continuation;
  String? _tailVideoId;
  bool _busy = false;

  /// True while a radio page is being fetched.
  bool get busy => _busy;

  /// Whether a queue with [upcomingCount] songs still to play, ending in
  /// [lastTrack], needs more songs. Pure, for tests and the snapshot hook.
  static bool needsMore({
    required int upcomingCount,
    required Track? lastTrack,
    required bool autoplay,
  }) =>
      autoplay &&
      lastTrack != null &&
      lastTrack.isYoutube &&
      upcomingCount <= refillBelow;

  /// Starts a radio from [seed]: plays the seed followed by the songs InnerTube
  /// suggests. Returns the queue it played.
  Future<List<Track>> startRadio(Track seed) async {
    _busy = true;
    try {
      final radio = await api.next(seed.youtubeVideoId);
      final songs = _tracksFrom(radio.songs, exclude: {seed.id});
      _continuation = radio.continuation;
      _tailVideoId = songs.isEmpty ? seed.youtubeVideoId : songs.last.youtubeVideoId;
      final queue = [seed, ...songs];
      await playQueue(queue);
      return queue;
    } finally {
      _busy = false;
    }
  }

  /// Adds the next songs of the radio after [last] (the queue's last song).
  /// Uses the saved continuation when it belongs to [last]; otherwise starts a
  /// fresh radio from [last]. [existingIds] are never added twice. Returns the
  /// songs added (possibly none). Errors propagate to the caller.
  Future<List<Track>> extendAfter(
    Track last, {
    Set<String> existingIds = const {},
  }) async {
    if (_busy) return const [];
    _busy = true;
    try {
      final continuation = _continuation;
      final YtRadio page;
      if (continuation != null && _tailVideoId == last.youtubeVideoId) {
        page = await api.nextContinuation(continuation);
      } else {
        page = await api.next(last.youtubeVideoId);
      }
      final songs = _tracksFrom(
        page.songs,
        exclude: {...existingIds, last.id},
      );
      _continuation = page.continuation;
      if (songs.isNotEmpty) _tailVideoId = songs.last.youtubeVideoId;
      if (songs.isNotEmpty) addToQueue(songs);
      return songs;
    } finally {
      _busy = false;
    }
  }

  /// Called on every queue snapshot. Extends the queue when it runs low (see
  /// [needsMore]). An attempt is made once per queue state, so a failed or
  /// empty answer is not repeated on every position tick.
  Future<void> onQueueChanged({
    required List<Track> queue,
    required int upcomingCount,
  }) async {
    final last = queue.isEmpty ? null : queue.last;
    if (!needsMore(
      upcomingCount: upcomingCount,
      lastTrack: last,
      autoplay: autoplay(),
    )) {
      return;
    }
    final key = '${queue.length}:${last!.id}';
    if (_busy || key == _lastAttemptKey) return;
    _lastAttemptKey = key;
    try {
      await extendAfter(last, existingIds: {for (final t in queue) t.id});
    } catch (e) {
      Diagnostics.log('yt', 'radio: could not add songs ($e)');
    }
  }

  /// Forgets the saved continuation (the queue was replaced).
  void reset() {
    _continuation = null;
    _tailVideoId = null;
  }

  static List<Track> _tracksFrom(
    List<YtSong> songs, {
    required Set<String> exclude,
  }) {
    final seen = <String>{...exclude};
    final out = <Track>[];
    for (final song in songs) {
      final track = Track.fromYtSong(song);
      if (seen.add(track.id)) out.add(track);
    }
    return out;
  }
}
