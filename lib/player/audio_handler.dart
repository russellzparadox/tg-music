import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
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

/// Names of the custom media-session actions (notification / lock screen).
const likeAction = 'tg_like';
const shuffleAction = 'tg_shuffle';
const repeatAction = 'tg_repeat';

/// What the handler needs from the app. [TgAudioHandler.new] builds it from a
/// [PlayerService] (likes go through the library repository, the same path as
/// the in-app heart); tests pass their own.
class HandlerPort {
  const HandlerPort({
    required this.snapshots,
    required this.snapshot,
    required this.play,
    required this.pause,
    required this.seek,
    required this.next,
    required this.previous,
    required this.skipTo,
    required this.setShuffle,
    required this.cycleRepeat,
    required this.isLiked,
    required this.setLiked,
    required this.likeChanges,
  });

  factory HandlerPort.fromPlayer(PlayerService p) => HandlerPort(
    snapshots: p.snapshots,
    snapshot: () => p.snapshot,
    play: p.play,
    pause: p.pause,
    seek: p.seek,
    next: p.next,
    previous: p.previous,
    skipTo: p.skipTo,
    setShuffle: p.setShuffle,
    cycleRepeat: p.cycleRepeat,
    // Null means the song cannot be liked (no library row). A YouTube song
    // enters the library when it is liked, so it always can.
    isLiked: (t) async {
      final row = await p.repo.trackById(t.id);
      return row?.favorite ?? (t.isYoutube ? false : null);
    },
    setLiked: (t, liked) async {
      if (t.isYoutube) await p.repo.addYoutubeToLibrary(t);
      await p.repo.setFavorite(t.id, liked);
    },
    likeChanges: p.repo.favoriteChanges,
  );

  final Stream<PlayerSnapshot> snapshots;
  final PlayerSnapshot Function() snapshot;
  final Future<void> Function() play;
  final Future<void> Function() pause;
  final Future<void> Function(Duration) seek;
  final Future<void> Function() next;
  final Future<void> Function() previous;
  final Future<void> Function(int) skipTo;
  final void Function(bool) setShuffle;
  final void Function() cycleRepeat;
  final Future<bool?> Function(Track) isLiked;
  final Future<void> Function(Track, bool) setLiked;
  final Stream<void> likeChanges;
}

/// The notification buttons for a state. Previous / play-pause / next come
/// first (compact view shows exactly those, see [compactActionIndices]),
/// then like (hidden when [liked] is null), shuffle and repeat.
///
/// Note: Android shows at most 5 buttons in the expanded notification, so
/// with all of them present the last one (repeat) can be clipped on old
/// notification styles; Android 13+ media controls read the same list as
/// PlaybackState custom actions.
List<MediaControl> buildControls({
  required bool playing,
  required bool? liked,
  required bool shuffle,
  required RepeatMode repeat,
}) => [
  MediaControl.skipToPrevious,
  playing ? MediaControl.pause : MediaControl.play,
  MediaControl.skipToNext,
  if (liked != null)
    MediaControl.custom(
      androidIcon: liked ? 'drawable/notif_like_on' : 'drawable/notif_like_off',
      label: liked ? 'Unlike' : 'Like',
      name: likeAction,
    ),
  MediaControl.custom(
    androidIcon: shuffle
        ? 'drawable/notif_shuffle_on'
        : 'drawable/notif_shuffle_off',
    label: shuffle ? 'Shuffle on' : 'Shuffle off',
    name: shuffleAction,
  ),
  MediaControl.custom(
    androidIcon: switch (repeat) {
      RepeatMode.off => 'drawable/notif_repeat_off',
      RepeatMode.all => 'drawable/notif_repeat_all',
      RepeatMode.one => 'drawable/notif_repeat_one',
    },
    label: switch (repeat) {
      RepeatMode.off => 'Repeat off',
      RepeatMode.all => 'Repeat all',
      RepeatMode.one => 'Repeat one',
    },
    name: repeatAction,
  ),
];

/// Compact notification view: previous, play/pause, next.
const compactActionIndices = [0, 1, 2];

/// Bridges [PlayerService] to the system media session (audio_service).
///
/// Transport commands are forwarded to [PlayerService]; everything the system
/// shows is derived from its snapshots. The queue is published as well, so
/// the notification and headset next/previous buttons work across the whole
/// queue, not just the track that is loaded.
class TgAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  TgAudioHandler(PlayerService player)
    : this.withPort(HandlerPort.fromPlayer(player));

  @visibleForTesting
  TgAudioHandler.withPort(this._player) {
    _player.snapshots.listen(_publish);
    _player.likeChanges.listen((_) {
      final id = _lastSnapshot?.current?.id;
      if (id != null) unawaited(_refreshLike(id));
    });
  }

  final HandlerPort _player;

  PlayerSnapshot? _lastSnapshot;

  /// Liked state of the current song as the notification shows it. Null with
  /// [_likeId] set means the song cannot be liked (button hidden).
  String? _likeId;
  bool? _liked;

  /// Last queue sent to the system. PlayerService keeps Track objects by
  /// identity (a changed track is a new object), so identity is enough to
  /// tell whether the queue needs to be sent again.
  List<Track> _lastQueue = const [];

  void _publish(PlayerSnapshot s) {
    _lastSnapshot = s;
    final current = s.current;
    final item = current == null ? null : mediaItemFromTrack(current);
    if (!sameShownItem(item, mediaItem.value)) {
      mediaItem.add(item);
    }

    if (!_sameTracks(s.queue, _lastQueue)) {
      _lastQueue = List.of(s.queue);
      queue.add([for (final t in _lastQueue) mediaItemFromTrack(t)]);
    }

    // New song: start from the flag the snapshot's track carries, then ask
    // the library for the real one.
    if (current != null && current.id != _likeId) {
      _likeId = current.id;
      _liked = current.favorite;
      unawaited(_refreshLike(current.id));
    }
    _emitState(s);
  }

  void _emitState(PlayerSnapshot s) {
    playbackState.add(
      PlaybackState(
        processingState: _processingState(s),
        playing: s.playing,
        controls: buildControls(
          playing: s.playing,
          liked: s.current == null ? null : _liked,
          shuffle: s.shuffle,
          repeat: s.repeat,
        ),
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: compactActionIndices,
        updatePosition: s.position,
        // Lock-screen progress advances at the real speed (AM-23).
        speed: s.speed,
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

  Future<void> _refreshLike(String id) async {
    final track = _lastSnapshot?.current;
    if (track == null || track.id != id) return;
    bool? liked;
    try {
      liked = await _player.isLiked(track);
    } catch (_) {
      return;
    }
    // The song may have changed while the library was asked.
    if (_lastSnapshot?.current?.id != id) return;
    if (liked == _liked && _likeId == id) return;
    _likeId = id;
    _liked = liked;
    _emitState(_lastSnapshot!);
  }

  Future<void> _toggleLike() async {
    final s = _lastSnapshot ?? _player.snapshot();
    final track = s.current;
    if (track == null) return;
    final before = _liked ?? track.favorite;
    final target = !before;
    _likeId = track.id;
    _liked = target;
    _emitState(s);
    try {
      await _player.setLiked(track, target);
    } catch (_) {
      if (_likeId == track.id) {
        _liked = before;
        _emitState(_lastSnapshot ?? s);
      }
      return;
    }
    await _refreshLike(track.id);
  }

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case likeAction:
        await _toggleLike();
      case shuffleAction:
        _player.setShuffle(!_player.snapshot().shuffle);
      case repeatAction:
        // RepeatMode order is off -> all -> one -> off, the in-app cycle.
        _player.cycleRepeat();
      default:
        return super.customAction(name, extras);
    }
    return null;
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
      i < RepeatMode.values.length && _player.snapshot().repeat != target;
      i++
    ) {
      _player.cycleRepeat();
    }
  }
}
