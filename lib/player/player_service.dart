import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import '../core/models/track.dart';
import '../data/library_repository.dart';
import '../telegram/download_service.dart';

enum RepeatMode { off, all, one }

/// Snapshot of what the player is doing, for the UI.
class PlayerSnapshot {
  final List<Track> queue;
  final int? index;
  final bool playing;
  final bool buffering; // includes "downloading from Telegram"
  final Duration position;
  final Duration duration;
  final bool shuffle;
  final RepeatMode repeat;
  const PlayerSnapshot({
    this.queue = const [],
    this.index,
    this.playing = false,
    this.buffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
  });
  Track? get current =>
      index != null && index! < queue.length ? queue[index!] : null;
}

/// Playback with a queue, built on just_audio + just_audio_background
/// (lock screen / notification controls via MediaItem tags, artUri from
/// coverPath).
///
/// Tracks may not be downloaded yet: before a track plays, call
/// DownloadService.ensureLocal and swap in an AudioSource.file. Keep it
/// simple and robust: hold the logical queue in Dart, and give just_audio
/// one source at a time (current track), prefetching the next track's
/// download while the current one plays. Shuffle/repeat are handled here,
/// not by just_audio. Calls repo.markPlayed when a track starts.
class PlayerService {
  PlayerService(this.downloads, this.repo, {AudioPlayer? player})
      : _player = player ?? AudioPlayer() {
    _subs = [
      _player.playingStream.listen((_) => _emit()),
      _player.processingStateStream.listen(_onProcessingState),
      _player.durationStream.listen((_) => _emit()),
      // Position updates throttled to ~200ms.
      _player
          .createPositionStream(
            steps: 200,
            minPeriod: const Duration(milliseconds: 200),
            maxPeriod: const Duration(milliseconds: 200),
          )
          .listen((_) => _emit()),
      _player.errorStream.listen(_onPlayerError),
    ];
  }

  final DownloadService downloads;
  final LibraryRepository repo;
  final AudioPlayer _player;

  late final List<StreamSubscription<dynamic>> _subs;
  final _snapshotController = StreamController<PlayerSnapshot>.broadcast();
  final _rng = Random();

  /// Logical queue, in the order the user sees it.
  final List<Track> _queue = [];
  // A live read-only view: O(1) per snapshot, and it reflects later edits.
  late final List<Track> _queueView = UnmodifiableListView(_queue);

  /// Play order as indices into [_queue]. Identity order unless shuffled;
  /// when shuffled, the current track is first and the rest are shuffled.
  List<int> _order = [];

  int? _current; // index into _queue
  String? _loadedId; // id of the track set on the AudioPlayer, if any
  bool _loading = false; // resolving download / setting the source
  bool _playRequested = false;
  int _loadToken = 0; // bumped whenever a newer load supersedes an older one
  String? _prefetchId;
  final Set<String> _failed = {}; // ids that failed during this navigation

  bool _shuffle = false;
  RepeatMode _repeat = RepeatMode.off;

  /// Emits a snapshot immediately on listen, then on every change.
  Stream<PlayerSnapshot> get snapshots => Stream.multi((controller) {
        controller.add(snapshot);
        final sub = _snapshotController.stream.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
        controller.onCancel = sub.cancel;
      });

  PlayerSnapshot get snapshot {
    final current = _current;
    final processing = _player.processingState;
    return PlayerSnapshot(
      queue: _queueView,
      index: current != null && current < _queue.length ? current : null,
      playing: _player.playing,
      buffering: _loading ||
          processing == ProcessingState.loading ||
          processing == ProcessingState.buffering,
      position: _player.position,
      duration: _player.duration ??
          (current != null && current < _queue.length
              ? _queue[current].duration
              : Duration.zero),
      shuffle: _shuffle,
      repeat: _repeat,
    );
  }

  void _emit() {
    if (!_snapshotController.isClosed) {
      _snapshotController.add(snapshot);
    }
  }

  // ---- public controls ----

  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async {
    _failed.clear();
    _queue
      ..clear()
      ..addAll(tracks);
    if (_queue.isEmpty) {
      _current = null;
      _order = [];
      await _stopPlayback();
      _emit();
      return;
    }
    _current = startIndex.clamp(0, _queue.length - 1);
    _buildOrder();
    await _loadCurrent(autoPlay: true);
  }

  Future<void> play() async {
    _playRequested = true;
    final current = _current;
    if (current == null) return;
    if (_loading) return; // the pending load starts playback when it is ready
    if (_loadedId != _queue[current].id) {
      await _loadCurrent(autoPlay: true);
      return;
    }
    _startPlayback();
  }

  Future<void> pause() async {
    _playRequested = false;
    await _player.pause();
  }

  Future<void> togglePlay() => _player.playing ? pause() : play();

  Future<void> next() async {
    _failed.clear();
    final index = _candidate(1, wrap: _repeat == RepeatMode.all);
    if (index == null) {
      await _endOfQueue();
      return;
    }
    _current = index;
    await _loadCurrent(autoPlay: true);
  }

  /// Restarts the current track if more than 3 seconds in, otherwise goes to
  /// the previous track in play order.
  Future<void> previous() async {
    if (_player.position > const Duration(seconds: 3)) {
      await seek(Duration.zero);
      return;
    }
    _failed.clear();
    final index = _candidate(-1, wrap: _repeat == RepeatMode.all);
    if (index == null) {
      await seek(Duration.zero);
      return;
    }
    _current = index;
    await _loadCurrent(autoPlay: true);
  }

  Future<void> seek(Duration position) async {
    if (_loadedId == null) return;
    await _player.seek(position);
  }

  Future<void> skipTo(int index) async {
    if (index < 0 || index >= _queue.length) return;
    _failed.clear();
    if (index == _current && _loadedId == _queue[index].id) {
      await seek(Duration.zero);
      _playRequested = true;
      _startPlayback();
      return;
    }
    _current = index;
    await _loadCurrent(autoPlay: true);
  }

  void setShuffle(bool on) {
    _shuffle = on;
    _buildOrder();
    _prefetchNext();
    _emit();
  }

  void cycleRepeat() {
    _repeat = RepeatMode.values[(_repeat.index + 1) % RepeatMode.values.length];
    _prefetchNext();
    _emit();
  }

  void playNext(Track track) {
    final current = _current;
    if (current == null) {
      unawaited(playQueue([track]));
      return;
    }
    final insertAt = current + 1;
    _queue.insert(insertAt, track);
    _order = [
      for (final v in _order) v >= insertAt ? v + 1 : v,
    ];
    _order.insert(_order.indexOf(current) + 1, insertAt);
    _prefetchNext();
    _emit();
  }

  void addToQueue(Track track) {
    if (_current == null) {
      unawaited(playQueue([track]));
      return;
    }
    _queue.add(track);
    _order.add(_queue.length - 1);
    _prefetchNext();
    _emit();
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= _queue.length) return;
    final wasPlaying = _player.playing;
    final current = _current ?? -1;

    final removedPos = _order.indexOf(index);
    _queue.removeAt(index);
    _order.removeAt(removedPos);
    _order = [for (final v in _order) v > index ? v - 1 : v];

    if (_queue.isEmpty) {
      _current = null;
      _order = [];
      unawaited(_stopPlayback().then((_) => _emit()));
      return;
    }

    if (index != current) {
      if (index < current) _current = current - 1;
      _prefetchNext();
      _emit();
      return;
    }

    // The playing track was removed: continue with what followed it.
    int? replacement;
    if (removedPos < _order.length) {
      replacement = _order[removedPos];
    } else if (_repeat == RepeatMode.all) {
      replacement = _order.first;
    }
    if (replacement == null) {
      _current = null;
      _loadToken++; // drop any in-flight load
      unawaited(_stopPlayback().then((_) => _emit()));
      return;
    }
    _current = replacement;
    unawaited(_loadCurrent(autoPlay: wasPlaying));
  }

  void moveInQueue(int from, int to) {
    if (from < 0 ||
        from >= _queue.length ||
        to < 0 ||
        to >= _queue.length ||
        from == to) {
      return;
    }
    final item = _queue.removeAt(from);
    _queue.insert(to, item);

    int remap(int v) {
      if (v == from) return to;
      if (from < to && v > from && v <= to) return v - 1;
      if (from > to && v >= to && v < from) return v + 1;
      return v;
    }

    _order = [for (final v in _order) remap(v)];
    final current = _current;
    if (current != null) _current = remap(current);
    _prefetchNext();
    _emit();
  }

  Future<void> dispose() async {
    _loadToken++;
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _player.dispose();
    await _snapshotController.close();
  }

  // ---- internals ----

  void _buildOrder() {
    final n = _queue.length;
    final all = List<int>.generate(n, (i) => i);
    if (!_shuffle) {
      _order = all;
      return;
    }
    final current = _current;
    if (current == null) {
      all.shuffle(_rng);
      _order = all;
      return;
    }
    all.remove(current);
    all.shuffle(_rng);
    _order = [current, ...all];
  }

  /// The queue index [step] places away from the current track in play
  /// order, or null when there is none. Tracks in [_failed] are skipped when
  /// [skipFailed] is set.
  int? _candidate(int step, {required bool wrap, bool skipFailed = false}) {
    final current = _current;
    final n = _order.length;
    if (current == null || n == 0) return null;
    final pos = _order.indexOf(current);
    if (pos < 0) return null;
    var p = pos;
    for (var i = 0; i < n; i++) {
      p += step;
      if (p < 0 || p >= n) {
        if (!wrap) return null;
        p = ((p % n) + n) % n;
      }
      final index = _order[p];
      if (skipFailed && _failed.contains(_queue[index].id)) continue;
      return index;
    }
    return null;
  }

  void _startPlayback() {
    _playRequested = true;
    // play() completes when playback pauses or ends, so do not await it.
    // Playback errors arrive on errorStream.
    unawaited(_player.play().catchError((Object _) {}));
  }

  /// Stops at the end of the queue: pauses and rewinds the current track.
  Future<void> _endOfQueue() async {
    _playRequested = false;
    if (_loadedId == null) return;
    await _player.pause();
    await _player.seek(Duration.zero);
    _emit();
  }

  Future<void> _stopPlayback() async {
    _playRequested = false;
    _loadedId = null;
    _prefetchId = null;
    await _player.stop();
  }

  Future<void> _loadCurrent({required bool autoPlay}) async {
    final index = _current;
    if (index == null || index >= _queue.length) return;
    final token = ++_loadToken;
    final id = _queue[index].id;
    _playRequested = autoPlay;
    _loading = true;
    _emit();
    try {
      final ready = await downloads.ensureLocal(_queue[index]);
      if (token != _loadToken) return;
      _replaceTrack(ready);
      final path = ready.localPath;
      if (path == null || path.isEmpty) {
        throw StateError('no local file for ${ready.id}');
      }
      await _player.setAudioSource(
        AudioSource.file(path, tag: _mediaItem(ready)),
      );
      if (token != _loadToken) return;
      _loadedId = ready.id;
      _loading = false;
      // Play-count bookkeeping must not interrupt playback on a DB error.
      unawaited(repo.markPlayed(ready.id).catchError((Object _) {}));
      if (_playRequested) _startPlayback();
      _prefetchNext();
      _emit();
    } catch (_) {
      if (token != _loadToken) return;
      _loading = false;
      _loadedId = null;
      _failed.add(id);
      _emit();
      await _skipAfterFailure();
    }
  }

  /// Moves on after the current track could not be downloaded or played.
  Future<void> _skipAfterFailure() async {
    final index = _candidate(1,
        wrap: _repeat == RepeatMode.all, skipFailed: true);
    if (index == null) {
      await _stopPlayback();
      _emit();
      return;
    }
    _current = index;
    await _loadCurrent(autoPlay: true);
  }

  void _onProcessingState(ProcessingState state) {
    if (state == ProcessingState.completed && !_loading && _loadedId != null) {
      unawaited(_onTrackCompleted());
    }
    _emit();
  }

  Future<void> _onTrackCompleted() async {
    if (_repeat == RepeatMode.one) {
      await _player.seek(Duration.zero);
      _playRequested = true;
      _startPlayback();
      return;
    }
    final index = _candidate(1, wrap: _repeat == RepeatMode.all);
    if (index == null) {
      await _endOfQueue();
      return;
    }
    _current = index;
    await _loadCurrent(autoPlay: true);
  }

  void _onPlayerError(PlayerException error) {
    // Errors during a load are handled by _loadCurrent.
    if (_loading || _loadedId == null) return;
    final id = _loadedId!;
    _failed.add(id);
    _loadedId = null;
    unawaited(_skipAfterFailure());
  }

  /// Prefetches the download of the track that will play next.
  void _prefetchNext() {
    final index = _candidate(1, wrap: _repeat == RepeatMode.all);
    if (index == null || index == _current) return;
    final track = _queue[index];
    if (track.id == _prefetchId) return;
    _prefetchId = track.id;
    unawaited(downloads.ensureLocal(track).then(
      _replaceTrack,
      onError: (Object _) {},
    ));
  }

  /// Keeps the queue's copy in step with a freshly downloaded track.
  void _replaceTrack(Track track) {
    for (var i = 0; i < _queue.length; i++) {
      if (_queue[i].id == track.id) _queue[i] = track;
    }
  }

  MediaItem _mediaItem(Track track) => MediaItem(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: track.duration == Duration.zero ? null : track.duration,
        artUri: track.coverPath == null ? null : Uri.file(track.coverPath!),
      );
}
