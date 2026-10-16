import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:path/path.dart' as p;

import '../core/models/track.dart';
import 'player_service.dart';

/// Authority of CoverProvider.kt (applicationId + ".covers").
const coverAuthority = 'com.amirhosin.tg_music.covers';

/// The URI the system gets for a cover. On Android, covers in the app's
/// covers folder go out as content:// URIs served by CoverProvider: Android
/// Auto, car displays and Bluetooth read artwork from their own process and
/// cannot open a file:// path into this app's private storage.
Uri coverUri(String path, {bool? android}) {
  final useProvider = android ?? Platform.isAndroid;
  if (useProvider && p.basename(p.dirname(path)) == 'covers') {
    return Uri(
      scheme: 'content',
      host: coverAuthority,
      pathSegments: [p.basename(path)],
    );
  }
  return Uri.file(path);
}

/// The lock-screen / notification / headset / car view of a [Track].
MediaItem mediaItemFromTrack(Track track, {bool? android}) => MediaItem(
  id: track.id,
  title: track.title,
  artist: track.artist,
  album: track.album,
  duration: track.duration == Duration.zero ? null : track.duration,
  artUri: track.coverPath == null
      ? null
      : coverUri(track.coverPath!, android: android),
);

/// audio_service compares MediaItems by id only, so a cover (or title,
/// duration) found after the track started would never reach the
/// notification. Compare what the system shows instead.
bool sameShownItem(MediaItem? a, MediaItem? b) {
  if (a == null || b == null) return a == b;
  return a.id == b.id &&
      a.title == b.title &&
      a.artist == b.artist &&
      a.album == b.album &&
      a.duration == b.duration &&
      a.artUri == b.artUri;
}

/// Bridges [PlayerService] to the system media session (audio_service).
///
/// Transport commands are forwarded to [PlayerService]; everything the system
/// shows is derived from its snapshots. The queue is published as well, so
/// the notification and headset next/previous buttons work across the whole
/// queue, not just the track that is loaded.
class TgAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  TgAudioHandler(this._player) {
    _player.snapshots.listen(_publish);
  }

  final PlayerService _player;

  /// Last queue sent to the system. PlayerService keeps Track objects by
  /// identity (a changed track is a new object), so identity is enough to
  /// tell whether the queue needs to be sent again.
  List<Track> _lastQueue = const [];

  void _publish(PlayerSnapshot s) {
    final current = s.current;
    final item = current == null ? null : mediaItemFromTrack(current);
    if (!sameShownItem(item, mediaItem.value)) {
      mediaItem.add(item);
    }

    if (!_sameTracks(s.queue, _lastQueue)) {
      _lastQueue = List.of(s.queue);
      queue.add([for (final t in _lastQueue) mediaItemFromTrack(t)]);
    }

    playbackState.add(
      PlaybackState(
        processingState: _processingState(s),
        playing: s.playing,
        controls: [
          MediaControl.skipToPrevious,
          s.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        updatePosition: s.position,
        queueIndex: s.index,
        shuffleMode: s.shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        repeatMode: switch (s.repeat) {
          RepeatMode.off => AudioServiceRepeatMode.none,
          RepeatMode.one => AudioServiceRepeatMode.one,
          RepeatMode.all => AudioServiceRepeatMode.all,
        },
      ),
    );
  }

  static AudioProcessingState _processingState(PlayerSnapshot s) {
    if (s.current == null) return AudioProcessingState.idle;
    // PlayerSnapshot.buffering covers both loading and buffering, including
    // a download from Telegram.
    return s.buffering
        ? AudioProcessingState.buffering
        : AudioProcessingState.ready;
  }

  static bool _sameTracks(List<Track> a, List<Track> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.pause();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext() => _player.next();

  @override
  Future<void> skipToPrevious() => _player.previous();

  @override
  Future<void> skipToQueueItem(int index) => _player.skipTo(index);

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    _player.setShuffle(shuffleMode != AudioServiceShuffleMode.none);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final target = switch (repeatMode) {
      AudioServiceRepeatMode.none => RepeatMode.off,
      AudioServiceRepeatMode.one => RepeatMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => RepeatMode.all,
    };
    // PlayerService only exposes a cycle, so step until the target is reached.
    for (
      var i = 0;
      i < RepeatMode.values.length && _player.snapshot.repeat != target;
      i++
    ) {
      _player.cycleRepeat();
    }
  }
}
