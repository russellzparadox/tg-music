import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:just_audio/just_audio.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/library_repository.dart';
import '../state/fade_providers.dart';
import '../telegram/download_service.dart';
import '../telegram/telegram_audio_source.dart';

enum RepeatMode { off, all, one }

/// Volume factor 0..1 of the "Fade between songs" crossfade at [position] in
/// a track of [duration]. [fadeSeconds] is 0 (off), 2, 4 or 8.
///
/// Linear ramp down over the last [fadeSeconds] when [fadeOut] is set, and
/// linear ramp up over the first half of that when [fadeIn] is set. Tracks
/// shorter than three times the fade length are never faded.
double crossfadeFactor({
  required Duration position,
  required Duration duration,
  required int fadeSeconds,
  bool fadeIn = false,
  bool fadeOut = true,
}) {
  if (fadeSeconds <= 0) return 1.0;
  final fadeMs = fadeSeconds * 1000;
  final durationMs = duration.inMilliseconds;
  if (durationMs < 3 * fadeMs) return 1.0;
  final posMs = position.inMilliseconds;
  var factor = 1.0;
  if (fadeIn) {
    final halfMs = fadeMs / 2;
    factor = min(factor, (posMs / halfMs).clamp(0.0, 1.0).toDouble());
  }
  if (fadeOut) {
    final leftMs = durationMs - posMs;
    factor = min(factor, (leftMs / fadeMs).clamp(0.0, 1.0).toDouble());
  }
  return factor;
}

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
  /// Human-readable reason the last load failed, e.g. "Couldn't download: ...".
  /// Null once a track has loaded successfully.
  final String? lastError;
  const PlayerSnapshot({
    this.queue = const [],
    this.index,
    this.playing = false,
    this.buffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
    this.lastError,
  });
  Track? get current =>
      index != null && index! < queue.length ? queue[index!] : null;
}

/// Which step of a load failed.
enum _LoadPhase { download, play }

/// Playback with a queue, built on just_audio. The system media session
/// (lock screen, notification, headset buttons) is driven by TgAudioHandler,
/// which listens to [snapshots].
///
/// Tracks may not be downloaded yet. A track that is on disk plays from an
/// AudioSource.file. Any other track plays at once from a TelegramAudioSource,
/// which streams the bytes TDLib has downloaded so far and waits for the rest.
/// Keep it simple and robust: hold the logical queue in Dart, and give
/// just_audio one source at a time (current track), prefetching the next
/// track's full download at low priority while the current one plays.
/// Shuffle/repeat are handled here, not by just_audio. Calls repo.markPlayed
/// when a track starts.
///
/// A failed track is skipped automatically, but after
/// [maxConsecutiveFailures] failures in a row playback stops, keeps the
/// failing track selected and sets [PlayerSnapshot.lastError].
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
      // Crossfade ramps run at 20 Hz, separate from the snapshot throttle.
      _player
          .createPositionStream(
            steps: 200,
            minPeriod: const Duration(milliseconds: 50),
            maxPeriod: const Duration(milliseconds: 50),
          )
          .listen(_onFadeTick),
      _player.playbackEventStream.listen(
        (_) {},
        onError: (Object e, StackTrace st) {
          Diagnostics.recordError('player', 'playbackEventStream error', st);
          Diagnostics.log('player', 'playbackEventStream error: $e');
        },
      ),
    ];
    unawaited(FadePrefs.load());
  }

  /// Consecutive failed loads after which playback stops instead of skipping.
  static const int maxConsecutiveFailures = 3;

  /// How long just_audio may take to accept a file before the load fails.
  static const Duration setSourceTimeout = Duration(seconds: 20);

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
  int _consecutiveFailures = 0;
  String? _lastError;

  bool _shuffle = false;
  RepeatMode _repeat = RepeatMode.off;

  /// When true, the next time a track finishes playing naturally the player
  /// pauses (queue position advanced to the next track, position 0) instead of
  /// starting it, and the flag resets to false. Used by the sleep timer.
  bool stopAfterCurrentTrack = false;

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
      lastError: _lastError,
    );
  }

  void _emit() {
    if (!_snapshotController.isClosed) {
      _snapshotController.add(snapshot);
    }
  }

  // The output volume is owned here alone: _sleepFactor (set by the sleep
  // timer through setVolume) times _fadeFactor (the crossfade).
  double _sleepFactor = 1.0;
  double _fadeFactor = 1.0;
  double _appliedVolume = 1.0;
  bool _crossfadeIn = false; // the loaded track was started by auto-advance

  /// Sleep-timer volume 0..1. Multiplied with the crossfade factor, so the two
  /// never fight over the player volume. Not persisted.
  Future<void> setVolume(double v) {
    _sleepFactor = v.clamp(0.0, 1.0).toDouble();
    return _applyVolume();
  }

  double get volume => _player.volume;

  // ---- public controls ----

  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async {
    _resetNavigation();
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
    Diagnostics.log('player', 'playQueue ${_queue.length} track(s), start index $_current');
    await _loadCurrent(autoPlay: true);
  }

  Future<void> play() async {
    _playRequested = true;
    final current = _current;
    Diagnostics.log(
      'player',
      'play() requested: current=${current == null ? 'none' : _queue[current].id} '
          'loading=$_loading loaded=$_loadedId',
    );
    if (current == null) return;
    if (_loading) return; // the pending load starts playback when it is ready
    if (_loadedId != _queue[current].id) {
      // The user asked for this track explicitly, so it gets a fresh try.
      _consecutiveFailures = 0;
      await _loadCurrent(autoPlay: true);
      return;
    }
    _startPlayback();
  }

  Future<void> pause() async {
    Diagnostics.log('player', 'pause() requested (loading=$_loading loaded=$_loadedId)');
    _playRequested = false;
    await _player.pause();
  }

  Future<void> togglePlay() => _player.playing ? pause() : play();

  Future<void> next() async {
    _resetNavigation();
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
    _resetNavigation();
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
    _resetNavigation();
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
    // wasPlaying is false while a load is still in progress, so keep an
    // earlier play request too; otherwise the replacement never starts.
    unawaited(_loadCurrent(autoPlay: wasPlaying || _playRequested));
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

  /// A user navigation starts a fresh attempt: forget earlier failures.
  void _resetNavigation() {
    _failed.clear();
    _consecutiveFailures = 0;
  }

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
    Diagnostics.log('player', 'play() on ${_loadedId ?? 'nothing loaded'}');
    // play() completes when playback pauses or ends, so do not await it.
    // Playback errors arrive on errorStream.
    unawaited(_player.play().catchError((Object e) {
      Diagnostics.log('player', 'play() failed: $e');
    }));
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
    _loading = false; // drops a superseded load's buffering state
    _loadedId = null;
    _prefetchId = null;
    await _player.stop();
  }

  Future<void> _loadCurrent({
    required bool autoPlay,
    bool crossfadeIn = false,
  }) async {
    final index = _current;
    if (index == null || index >= _queue.length) return;
    final token = ++_loadToken;
    final track = _queue[index];
    final id = track.id;
    _playRequested = autoPlay;
    _loading = true;
    _emit();
    Diagnostics.log(
      'player',
      '_loadCurrent start $id (index $index, token $token, autoPlay $autoPlay, '
          'failures so far $_consecutiveFailures)',
    );
    var phase = _LoadPhase.download;
    try {
      final path = track.localPath;
      final onDisk =
          path != null && path.isNotEmpty && File(path).existsSync();
      final AudioSource source;
      if (onDisk) {
        Diagnostics.log('player', '_loadCurrent $id is on disk ${_fileInfo(path)}');
        source = AudioSource.file(path);
      } else {
        // Start TDLib's download from the beginning, so the first bytes arrive
        // quickly; the source then streams the file as it grows.
        final file = await downloads.startStreaming(track, offset: 0);
        final done = file.local.isDownloadingCompleted &&
            file.local.path.isNotEmpty &&
            File(file.local.path).existsSync();
        source = done
            // The same file may already be complete (posted in another chat).
            ? AudioSource.file(file.local.path)
            : TelegramAudioSource(track, downloads);
      }
      if (token != _loadToken) {
        // A newer load owns playback now. Only log, so nothing is left idle
        // by this stale return: the newer load starts the track itself.
        Diagnostics.log(
          'player',
          'load of $id superseded after download '
              '(current=${_current == null ? 'none' : _queue[_current!].id}, '
              'playRequested=$_playRequested)',
        );
        return;
      }

      phase = _LoadPhase.play;
      Diagnostics.log(
        'player',
        'setAudioSource start $id (${onDisk ? 'file' : 'streaming'})',
      );
      await _player
          .setAudioSource(source)
          .timeout(
            setSourceTimeout,
            onTimeout: () => throw TimeoutException(
              'the player did not accept the file within '
              '${setSourceTimeout.inSeconds} s',
            ),
          );
      if (token != _loadToken) {
        Diagnostics.log('player', 'load of $id superseded during setAudioSource');
        return;
      }
      Diagnostics.log(
        'player',
        'setAudioSource done $id duration=${_player.duration} '
            'processingState=${_player.processingState.name}',
      );
      _loadedId = id;
      _loading = false;
      _consecutiveFailures = 0;
      _lastError = null;
      // Manual skips start at full volume; auto-advance may fade in.
      _crossfadeIn = crossfadeIn;
      _fadeFactor = _sleepFactor < 1.0
          ? 1.0
          : crossfadeFactor(
              position: Duration.zero,
              duration: _player.duration ?? track.duration,
              fadeSeconds: FadePrefs.current.seconds,
              fadeIn: crossfadeIn,
              fadeOut: false,
            );
      unawaited(_applyVolume().catchError((Object e) {
        Diagnostics.log('player', 'setVolume failed: $e');
      }));
      // Play-count bookkeeping must not interrupt playback on a DB error.
      unawaited(repo.markPlayed(id).catchError((Object _) {}));
      if (_playRequested) _startPlayback();
      _prefetchNext();
      _emit();
    } catch (e) {
      if (token != _loadToken) return;
      final downloadFailed = phase == _LoadPhase.download;
      Diagnostics.log(
        'player',
        '${downloadFailed ? 'download' : 'setAudioSource'} failed for $id: $e',
      );
      _loading = false;
      _loadedId = null;
      _recordFailure(
        id,
        downloadFailed
            ? "Couldn't download: $e"
            : "Couldn't play this file: $e",
      );
      if (!downloadFailed) {
        // Release a player stuck in loading, so the UI stops showing buffering.
        try {
          await _player.stop().timeout(const Duration(seconds: 5));
        } catch (stopError) {
          Diagnostics.log('player', 'stop after failed load: $stopError');
        }
      }
      _emit();
      await _skipAfterFailure();
    }
  }

  void _recordFailure(String id, String reason) {
    _failed.add(id);
    _consecutiveFailures++;
    _lastError = reason;
    Diagnostics.log('player', 'failure #$_consecutiveFailures: $reason');
  }

  /// Moves on after the current track could not be downloaded or played, or
  /// stops when there have been too many failures in a row. The failing track
  /// stays selected so the user can retry it.
  Future<void> _skipAfterFailure() async {
    if (_consecutiveFailures >= maxConsecutiveFailures) {
      Diagnostics.log(
        'player',
        'stopping after $_consecutiveFailures consecutive failures; '
            'keeping index $_current selected',
      );
      await _stopPlayback();
      _emit();
      return;
    }
    final index = _candidate(1,
        wrap: _repeat == RepeatMode.all, skipFailed: true);
    if (index == null) {
      Diagnostics.log('player', 'no playable track left after the failure');
      await _stopPlayback();
      _emit();
      return;
    }
    Diagnostics.log('player', 'skipping to index $index after the failure');
    _current = index;
    await _loadCurrent(autoPlay: true);
  }

  void _onProcessingState(ProcessingState state) {
    Diagnostics.log(
      'player',
      'processingState=${state.name} loading=$_loading loaded=$_loadedId '
          'playRequested=$_playRequested',
    );
    if (state == ProcessingState.completed && !_loading && _loadedId != null) {
      unawaited(_onTrackCompleted());
    }
    _emit();
  }

  Future<void> _onTrackCompleted() async {
    if (stopAfterCurrentTrack) {
      // Sleep timer: stop at the end of this track, but leave the next one
      // loaded and paused so that Next still works.
      stopAfterCurrentTrack = false;
      Diagnostics.log('player', 'stopping after the current track (sleep timer)');
      await _player.pause();
      final next = _candidate(1, wrap: _repeat == RepeatMode.all);
      if (next == null) {
        await _endOfQueue();
        return;
      }
      _current = next;
      await _loadCurrent(autoPlay: false);
      return;
    }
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
    await _loadCurrent(autoPlay: true, crossfadeIn: true);
  }

  void _onPlayerError(PlayerException error) {
    Diagnostics.log(
      'player',
      'errorStream: code=${error.code} message=${error.message} index=${error.index}',
    );
    // Errors during a load are handled by _loadCurrent.
    if (_loading || _loadedId == null) return;
    final id = _loadedId!;
    _loadedId = null;
    _recordFailure(id, "Couldn't play this file: ${error.message ?? error.code}");
    _emit();
    unawaited(_skipAfterFailure());
  }

  /// Ramps the crossfade from the playback position. While the sleep timer is
  /// fading (_sleepFactor below 1) the crossfade holds its last value, so the
  /// two ramps never run together.
  void _onFadeTick(Duration position) {
    if (_loadedId == null || _loading || _sleepFactor < 1.0) return;
    final current = _current;
    if (current == null || current >= _queue.length) return;
    final seconds = FadePrefs.current.seconds;
    final duration = _player.duration ?? _queue[current].duration;
    // The next-track search runs only near the end, to keep ticks cheap.
    final nearEnd = seconds > 0 &&
        duration >= Duration(seconds: 3 * seconds) &&
        duration - position <= Duration(seconds: seconds);
    final fadeOut = nearEnd &&
        !stopAfterCurrentTrack &&
        _repeat != RepeatMode.one &&
        _candidate(1, wrap: _repeat == RepeatMode.all) != null;
    final factor = crossfadeFactor(
      position: position,
      duration: duration,
      fadeSeconds: seconds,
      fadeIn: _crossfadeIn && _repeat != RepeatMode.one,
      fadeOut: fadeOut,
    );
    if (factor == _fadeFactor) return;
    _fadeFactor = factor;
    unawaited(_applyVolume().catchError((Object e) {
      Diagnostics.log('player', 'setVolume failed: $e');
    }));
  }

  /// Sends the combined volume to the player, skipping unchanged values.
  Future<void> _applyVolume() async {
    final v = (_fadeFactor * _sleepFactor).clamp(0.0, 1.0).toDouble();
    if (v == _appliedVolume) return;
    _appliedVolume = v;
    await _player.setVolume(v);
  }

  /// Prefetches the download of the track that will play next.
  void _prefetchNext() {
    final index = _candidate(1, wrap: _repeat == RepeatMode.all);
    if (index == null || index == _current) return;
    final track = _queue[index];
    if (track.id == _prefetchId) return;
    _prefetchId = track.id;
    unawaited(downloads.ensureLocal(track, priority: 8).then(
      _replaceTrack,
      onError: (Object e) {
        Diagnostics.log('player', 'prefetch of ${track.id} failed: $e');
        // Allow a later prefetch of the same track to retry.
        if (_prefetchId == track.id) _prefetchId = null;
      },
    ));
  }

  /// Keeps the queue's copy in step with a freshly downloaded track.
  void _replaceTrack(Track track) {
    for (var i = 0; i < _queue.length; i++) {
      if (_queue[i].id == track.id) _queue[i] = track;
    }
  }

  static String _fileInfo(String? path) {
    if (path == null || path.isEmpty) return '(no path)';
    try {
      final file = File(path);
      if (!file.existsSync()) return 'exists=false';
      return 'exists=true length=${file.lengthSync()}';
    } catch (e) {
      return 'stat failed: $e';
    }
  }
}
