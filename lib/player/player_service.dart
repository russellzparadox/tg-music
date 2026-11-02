import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:just_audio/just_audio.dart';

import '../core/audio_path.dart';
import '../core/diagnostics.dart';
import '../core/models/play_event.dart';
import '../core/models/track.dart';
import '../data/library_repository.dart';
import '../state/cover_prefs.dart';
import '../state/download_ahead_provider.dart';
import '../state/fade_providers.dart';
import '../telegram/download_service.dart';
import '../telegram/telegram_audio_source.dart';
import '../telegram/thumbnail_service.dart';
import '../youtube/yt_playback.dart';
import 'automix.dart';
import 'mix_deck.dart';
import 'mix_fx.dart';
import 'next_track_picker.dart';
import 'play_recorder.dart';
import 'preview_player.dart';
import 'stereo_pan.dart';

enum RepeatMode { off, all, one }

/// Resolves a ReplayGain-style gain in dB for a track, or null when unknown.
typedef GainResolver = Future<double?> Function(Track track);

/// The recorder the app uses: qualified plays go to the `plays` table.
PlayRecorder _defaultRecorder(LibraryRepository repo) => PlayRecorder(
  insert: (e) => repo.recordPlay(e).catchError((Object err) {
    Diagnostics.log('player', 'recordPlay failed: $err');
    throw err;
  }),
  update: (id, ms, completed) => repo
      .updatePlay(id, listenedMs: ms, completed: completed)
      .catchError((Object err) {
        Diagnostics.log('player', 'updatePlay failed: $err');
      }),
);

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

  /// True after the upcoming songs were shuffled and until the original
  /// order is restored. Display and persistence only: shuffling is an action
  /// ([PlayerService.shuffleUpcoming]), not a mode.
  final bool shuffle;
  final RepeatMode repeat;

  /// True when the upcoming source songs are not in their original order, so
  /// [PlayerService.restoreOriginalOrder] would change something.
  final bool canRestoreOrder;

  /// Human-readable reason the last load failed, e.g. "Couldn't download: ...".
  /// Null once a track has loaded successfully.
  final String? lastError;

  /// The tracks a swipe would skip to: the next and previous in PLAY order
  /// (shuffle and repeat applied), or null when there is none. Used by the
  /// swipe preview.
  final Track? nextTrack;
  final Track? previousTrack;

  /// True while an AutoMix overlap is playing.
  final bool mixing;

  /// Ids of queue songs that "Let AutoMix choose" put there.
  final Set<String> autoMixPicks;

  /// Play order of the source queue as indices into [queue] (shuffle applied;
  /// played tracks first). Null means plain queue order.
  final List<int>? order;

  /// The "Playing Next" list: indices into [queue], in the order they play.
  /// They play before the source queue continues.
  final List<int> nextUp;

  /// The source track that playback resumes after once [nextUp] is done. Only
  /// differs from [index] while a Playing Next song is playing.
  final int? anchor;

  /// Speed of the main player (AutoMix ramps it, and the user sets it).
  final double speed;
  const PlayerSnapshot({
    this.queue = const [],
    this.index,
    this.playing = false,
    this.buffering = false,
    this.speed = 1.0,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
    this.canRestoreOrder = false,
    this.lastError,
    this.nextTrack,
    this.previousTrack,
    this.mixing = false,
    this.autoMixPicks = const {},
    this.order,
    this.nextUp = const [],
    this.anchor,
  });
  Track? get current =>
      index != null && index! < queue.length ? queue[index!] : null;

  /// The source play order, never null.
  List<int> get playOrder =>
      order ?? [for (var i = 0; i < queue.length; i++) i];

  /// The queue split the way the sheet shows it, as indices into [queue].
  QueueSections get sections {
    final ord = playOrder;
    final cur = index;
    final boundary = cur != null && ord.contains(cur) ? cur : anchor;
    final pos = boundary == null ? -1 : ord.indexOf(boundary);
    final onSource = cur != null && boundary == cur;
    final histEnd = pos < 0 ? 0 : (onSource ? pos : pos + 1);
    final nextSet = nextUp.toSet();
    return QueueSections(
      history: ord.sublist(0, histEnd),
      playingNext: [
        for (final i in nextUp)
          if (i != cur && i >= 0 && i < queue.length) i,
      ],
      continuing: [
        for (final i in ord.sublist(pos + 1))
          if (i != cur && !nextSet.contains(i)) i,
      ],
    );
  }

  /// Queue indices of what plays after the current track, in order: Playing
  /// Next first, then the source queue (no repeat wrap).
  List<int> get upcoming {
    final sec = sections;
    return [...sec.playingNext, ...sec.continuing];
  }
}

/// See [PlayerSnapshot.sections]. All lists hold indices into the queue.
class QueueSections {
  final List<int> history;
  final List<int> playingNext;
  final List<int> continuing;
  const QueueSections({
    required this.history,
    required this.playingNext,
    required this.continuing,
  });
}

/// Where the planned next song of a running overlap sits in [queueIds] now,
/// or null when it was removed. An audible overlap keeps its incoming song
/// through queue edits (AM-22).
int? mixNextIndex(List<String> queueIds, String nextId) {
  final i = queueIds.indexOf(nextId);
  return i < 0 ? null : i;
}

/// Resumed overlaps are re-lined up only when off by more than this (AM-20):
/// a smaller error is inaudible, a larger one is a small skip that beats a
/// flam for the rest of the overlap.
const double mixResumeMinShiftMs = 15;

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
/// Shuffle/repeat are handled here, not by just_audio. Plays are recorded by a
/// [PlayRecorder] (see [playEvents]), never when a track merely loads.
///
/// A failed track is skipped automatically, but after
/// [maxConsecutiveFailures] failures in a row playback stops, keeps the
/// failing track selected and sets [PlayerSnapshot.lastError].
/// A Telegram song that is not on the phone, while offline. The queue skips
/// it; the message is shown to the user as it is.
class NotDownloadedOffline implements Exception {
  const NotDownloadedOffline();

  String get message => "Not downloaded, and you're offline";

  @override
  String toString() => message;
}

class PlayerService {
  PlayerService(
    this.downloads,
    this.repo, {
    AudioPlayer? player,
    PreviewVoice Function()? previewFactory,
    PlayRecorder? recorder,
    MixVoice Function()? mixDeckFactory,
    MixAnalysisLookup? analysisLookup,
    this.analysisPrefetch,
    NextTrackPicker? nextTrackPicker,
    MixFxApi? mixFx,
    this.youtube,
  }) : _mixFx = mixFx ?? MixFx(),
       _picker = nextTrackPicker ?? NextTrackPicker(),
       _player = player ?? AudioPlayer(),
       _mixDeckFactory = mixDeckFactory ?? (() => MixDeck()),
       _analysisLookup = analysisLookup ?? ((_) async => null),
       _previewFactory = previewFactory ?? (() => PreviewPlayer(downloads)),
       _recorder = recorder ?? _defaultRecorder(repo) {
    // The stereo swipe effect pans this player alone (by its just_audio id).
    StereoPan.mainIdProvider = () {
      try {
        return _player.playerId;
      } catch (_) {
        return null; // a fake player without an id
      }
    };
    _subs = [
      _player.playingStream.listen((playing) {
        // A pause from outside (focus loss, headset) must not leave the deck
        // playing on its own.
        final mix = _mix;
        // The hand-off counts too: the main player is not heard while the
        // deck still plays, and the cross-in waits for it (see _mixCrossIn).
        if (mix != null &&
            (mix.state == _MixState.running ||
                mix.state == _MixState.handoff)) {
          if (playing) {
            _resumeMix();
          } else {
            _pauseMix(mix);
          }
        }
        _emit();
      }),
      _player.processingStateStream.listen(_onProcessingState),
      _player.durationStream.listen((_) => _emit()),
      // Position updates throttled to ~200ms. Each tick also feeds the play
      // recorder, which counts listened time from these positions.
      _player
          .createPositionStream(
            steps: 200,
            minPeriod: const Duration(milliseconds: 200),
            maxPeriod: const Duration(milliseconds: 200),
          )
          .listen((position) {
            _recorder.tick(position, _player.playing);
            _emit();
          }),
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
    unawaited(DownloadAheadPrefs.load());
    unawaited(CoverAutoLoadPrefs.load());
    _aheadSub = DownloadAheadPrefs.changes.listen((_) => _prefetchNext());
    // AutoMix raises the download-ahead floor (see _downloadAhead).
    _fadeSub = FadePrefs.changes.listen((_) => _onFadeSettingChanged());
    _repoSub = repo.changes.listen((_) {
      _coverSync?.cancel();
      _coverSync = Timer(const Duration(milliseconds: 150), _syncCovers);
    });
  }

  /// Telegram thumbnails for the current and upcoming tracks; set once the
  /// session is ready. Null until then (and in tests).
  ThumbnailService? thumbnails;

  /// True while Telegram reports no network. A Telegram song that is not on
  /// the phone then fails at once with [NotDownloadedOffline], and the queue
  /// moves on; nothing waits for TDLib. Null in tests and while Telegram is off.
  bool Function()? isOffline;

  /// YouTube songs: stream sources, cache and covers. Null when YouTube
  /// playback is not wired (tests, or the feature is unavailable).
  final YoutubePlaybackApi? youtube;

  /// The YouTube song whose stream was already retried after a playback
  /// error. Each song gets one retry.
  String? _ytRetriedId;
  StreamSubscription<void>? _repoSub;
  Timer? _coverSync;

  /// Counts listening and emits one event per qualifying play.
  final PlayRecorder _recorder;

  /// Qualifying plays, one event each (see [PlayRecorder]).
  Stream<PlayEvent> get playEvents => _recorder.events;

  /// Gain lookup for normalization (G supplies it). Null means no gain known.
  GainResolver? gainResolver;
  bool _normalize = false;

  /// Linear gain applied for normalization; never above 1.0.
  double _normFactor = 1.0;

  /// Where a restored queue resumes. Applied by the next load, then cleared.
  Duration? _pendingSeek;

  /// Cover requests for the track that is loading (jumps the queue, runs in
  /// parallel with the audio load) and a low-priority look-ahead of three.
  void _requestCovers() {
    // Covers come from the network: nothing is asked for while offline. The
    // cached files still show.
    if (isOffline?.call() ?? false) return;
    final thumbs = thumbnails;
    final yt = youtube;
    final index = _current;
    if (index == null || index >= _queue.length) return;
    if (thumbs == null && yt == null) return;
    final ids = <String>{};
    void ask(Track t, int priority) {
      if (!ids.add(t.id)) return;
      if (t.coverPath != null && t.coverPath!.isNotEmpty) return;
      if (t.isYoutube) {
        // YouTube covers come from the song's image URL, once per song.
        if (yt != null) {
          yt.ensureCover(t).then((path) {
            if (path != null) _applyCover(t.id, path);
          }, onError: (Object _) {});
        }
        return;
      }
      if (thumbs == null) return;
      thumbs.ensureThumb(t, priority: priority).then((path) {
        if (path != null) _applyCover(t.id, path);
      }, onError: (Object _) {});
    }

    ask(_queue[index], ThumbnailService.urgentPriority);
    for (final i in _lookahead(3)) {
      ask(_queue[i], ThumbnailService.lowPriority);
    }
  }

  /// Gives queue entries a cover that arrived after they were snapshotted
  /// (Telegram thumbnail or embedded tag), so the mini player, Now Playing,
  /// notification and home widget all update from the one snapshot.
  void _applyCover(String id, String? path) {
    if (path == null || path.isEmpty) return;
    var changed = false;
    for (var i = 0; i < _queue.length; i++) {
      final t = _queue[i];
      if (t.id == id && t.coverPath != path) {
        _queue[i] = t.copyWith(coverPath: path);
        changed = true;
      }
    }
    if (changed) _emit();
  }

  /// Re-reads cover_path of the current and next few tracks after any
  /// library change (tag read finished, thumbnail saved).
  Future<void> _syncCovers() async {
    final index = _current;
    if (index == null || index >= _queue.length) return;
    final ids = <String>{_queue[index].id};
    for (final i in _lookahead(4)) {
      ids.add(_queue[i].id);
    }
    for (final id in ids) {
      try {
        final fresh = await repo.trackById(id);
        _applyCover(id, fresh?.coverPath);
      } catch (_) {}
    }
  }

  /// Consecutive failed loads after which playback stops instead of skipping.
  static const int maxConsecutiveFailures = 3;

  /// How long just_audio may take to accept a file before the load fails.
  static const Duration setSourceTimeout = Duration(seconds: 20);

  /// How long an AutoMix analysis lookup may take. A stuck lookup gives up the
  /// overlap for now (it is tried again), instead of holding [_mixBusy] for the
  /// rest of the session (AM-16). Public for tests.
  static Duration mixLookupTimeout = const Duration(seconds: 30);

  /// How long the deck may take to load its file before the overlap is dropped
  /// (AM-16). Public for tests.
  static Duration mixDeckTimeout = const Duration(seconds: 10);

  /// How long before the deck's start the deck is created: a plan made further
  /// ahead holds no second player (AM-28). Public for tests.
  static int deckLoadLeadMs = AutoMix.deckLoadLeadMs;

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

  /// The source queue in its original order (indices into [_queue]). Excludes
  /// Playing Next songs.
  List<int> _source = [];

  /// Play order of the source queue (indices into [_queue]; a permutation of
  /// [_source]). Tracks before the current one are the played ones. Treated as
  /// immutable: always replaced, never edited in place.
  List<int> _order = [];

  /// The "Playing Next" list: indices into [_queue], first plays first. A song
  /// leaves it when it starts (see the [_current] setter). Replaced, never
  /// edited in place.
  List<int> _nextUp = [];

  /// The source song playback resumes after while a Playing Next song plays.
  int? _anchor;

  int? _cur; // index into _queue
  int? get _current => _cur;

  /// Starting a Playing Next song takes it off that list; starting a source
  /// song makes it the resume point.
  set _current(int? v) {
    _cur = v;
    if (v == null) return;
    if (_nextUp.contains(v)) {
      _nextUp = [
        for (final i in _nextUp)
          if (i != v) i,
      ];
    } else if (_order.contains(v)) {
      _anchor = v;
    }
  }

  /// The source song the play order continues after: the current song when it
  /// is a source song, else the one Playing Next interrupted.
  int? get _anchorIdx {
    final c = _cur;
    if (c != null && _order.contains(c)) return c;
    return _anchor;
  }

  /// Position of [_anchorIdx] in [_order], or -1.
  int _anchorPos() {
    final a = _anchorIdx;
    return a == null ? -1 : _order.indexOf(a);
  }

  String? _loadedId; // id of the track set on the AudioPlayer, if any
  bool _loading = false; // resolving download / setting the source
  bool _playRequested = false;
  int _loadToken = 0; // bumped whenever a newer load supersedes an older one
  /// Download-ahead chain (see [_prefetchNext]): bumping [_prefetchToken]
  /// stops the running loop before its next download.
  int _prefetchToken = 0;
  List<String> _prefetchIds = const []; // window of the running chain
  bool _prefetchRunning = false;
  StreamSubscription<int>? _aheadSub;
  StreamSubscription<FadeLength>? _fadeSub;
  final Set<String> _failed = {}; // ids that failed during this navigation
  int _consecutiveFailures = 0;

  /// True while the current track is one the user chose (tap, next, previous,
  /// queue jump). A failure on it stops there with the error shown instead of
  /// skipping ahead; only automatic advances skip past broken tracks.
  bool _userPicked = false;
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
      // During a hand-off the deck is what is heard, so the main player's
      // loading is not shown as buffering (AM-23).
      buffering:
          _mix?.state != _MixState.handoff &&
          (_loading ||
              processing == ProcessingState.loading ||
              processing == ProcessingState.buffering),
      speed: _player.speed,
      position:
          _handoffPosition ??
          (_loadedId == null && _pendingSeek != null
              ? _pendingSeek!
              : _player.position),
      duration:
          (_handoffPosition != null &&
                  current != null &&
                  current < _queue.length
              ? _queue[current].duration
              : null) ??
          _player.duration ??
          (current != null && current < _queue.length
              ? _queue[current].duration
              : Duration.zero),
      shuffle: _shuffle,
      repeat: _repeat,
      canRestoreOrder: _canRestoreOrder(),
      lastError: _lastError,
      nextTrack: _neighbor(1),
      previousTrack: _neighbor(-1),
      mixing: _mixing,
      autoMixPicks: _autoPicksView,
      order: UnmodifiableListView(_order),
      nextUp: UnmodifiableListView(_nextUp),
      anchor: _anchorIdx,
    );
  }

  void _emit() {
    _pruneAutoPicks();
    if (!_snapshotController.isClosed) {
      _snapshotController.add(snapshot);
    }
  }

  // The output volume is owned here alone: _sleepFactor (set by the sleep
  // timer through setVolume) times _fadeFactor (the crossfade) times
  // _previewFactor (the swipe preview) times _normFactor (normalization).
  double _sleepFactor = 1.0;
  double _fadeFactor = 1.0;
  // The main player's share while a swipe previews a neighbour (1 - drag).
  double _previewFactor = 1.0;
  // AutoMix: the incoming track's loudness trim (at most 1), held for the
  // whole song after the hand-off. The overlap's volume curves run on the
  // native effect gain, not on the player volume.
  double _mixTrim = 1.0;
  double _appliedVolume = 1.0;
  bool _crossfadeIn = false; // the loaded track was started by auto-advance

  /// Sleep-timer volume 0..1. Multiplied with the crossfade factor, so the two
  /// never fight over the player volume. Not persisted.
  Future<void> setVolume(double v) {
    _sleepFactor = v.clamp(0.0, 1.0).toDouble();
    return _applyVolume();
  }

  double get volume => _player.volume;

  // ---- tuning passthroughs (persisted by PlaybackTuning, not here) ----

  Future<void> setSpeed(double v) {
    _userSpeed = v.clamp(0.5, 2.0).toDouble();
    return _player.setSpeed(_userSpeed);
  }

  Future<void> setPitch(double v) =>
      _player.setPitch(v.clamp(0.5, 2.0).toDouble());
  Future<void> setSkipSilence(bool on) => _player.setSkipSilenceEnabled(on);
  double get speed => _player.speed;
  double get pitch => _player.pitch;
  bool get skipSilence => _player.skipSilenceEnabled;

  /// Turns normalization on or off and applies it to the loaded track.
  Future<void> setNormalize(bool on) async {
    _normalize = on;
    final current = _current;
    if (current == null || _loadedId == null) {
      _normFactor = 1.0;
      return _applyVolume();
    }
    await _updateNormalization(_queue[current], _loadToken);
  }

  // ---- public controls ----

  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async {
    _resetNavigation();
    _autoPicks.clear();
    _queue
      ..clear()
      ..addAll(tracks);
    _nextUp = [];
    _anchor = null;
    if (_queue.isEmpty) {
      _current = null;
      _source = [];
      _order = [];
      await _stopPlayback();
      _emit();
      return;
    }
    _source = _order = List<int>.generate(_queue.length, (i) => i);
    _current = startIndex.clamp(0, _queue.length - 1);
    _buildFreshOrder();
    Diagnostics.log(
      'player',
      'playQueue ${_queue.length} track(s), start index $_current',
    );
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
      _userPicked = true;
      await _loadCurrent(autoPlay: true);
      return;
    }
    // A replay after the end of the queue is a new play of the loaded track.
    _recorder.start(_loadedId!, _player.duration ?? _queue[current].duration);
    _startPlayback();
  }

  Future<void> pause() async {
    Diagnostics.log(
      'player',
      'pause() requested (loading=$_loading loaded=$_loadedId)',
    );
    final mix = _mix;
    if (mix != null &&
        (mix.state == _MixState.running || mix.state == _MixState.handoff)) {
      _pauseMix(mix); // the deck waits; resuming continues the mix
    } else if (mix != null && mix.state != _MixState.ready) {
      _cancelMix('pause');
    }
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
    final mix = _mix;
    if (mix != null &&
        mix.state == _MixState.running &&
        mixNextIndex(_queue.map((t) => t.id).toList(), mix.next.id) == index) {
      // The incoming song already plays under the outgoing one: the hand-off
      // takes it over instead of restarting it from 0:00.
      mix.nextIndex = index;
      final handoff = _handoffMix(mix);
      _userPicked = true; // set after the hand-off's own reset of it
      await handoff;
      return;
    }
    _current = index;
    await _loadCurrent(autoPlay: true);
  }

  /// The previous button: restarts the current track if more than 3 seconds
  /// in, otherwise goes to the previous track in play order (from a Playing
  /// Next song that is the song it interrupted). With [restartIfPlayed] false
  /// (swipe gestures) it always goes to the previous track. With nothing
  /// before the current song it restarts it.
  Future<void> previous({bool restartIfPlayed = true}) async {
    if (restartIfPlayed && _player.position > const Duration(seconds: 3)) {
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

  /// Swipe-back: always the previous track, whatever the position.
  Future<void> skipToPrevious() => previous(restartIfPlayed: false);

  Future<void> seek(Duration position) async {
    _cancelMix();
    if (_loadedId == null) {
      // Nothing is on the player yet (a restored queue): remember the spot
      // for the next load.
      if (_current != null) {
        _pendingSeek = position;
        _emit();
      }
      return;
    }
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
    // The tapped song plays now; nothing between it and the current song is
    // skipped into history. A Playing Next song leaves that list on its own
    // (the other rows stay), a source song moves up to follow the current one.
    if (!_nextUp.contains(index)) _hoistAfterAnchor(index);
    _current = index;
    await _loadCurrent(autoPlay: true);
  }

  /// Moves source song [index] to directly after the current (resume) song in
  /// play order when it is further ahead, so jumping to it leaves the songs it
  /// passed upcoming. Songs already played are left alone. Without shuffle the
  /// source order follows.
  void _hoistAfterAnchor(int index) {
    final pos = _order.indexOf(index);
    final apos = _anchorPos();
    if (pos < 0 || apos < 0 || pos <= apos + 1) return;
    final ord = [..._order]..removeAt(pos);
    ord.insert(apos + 1, index);
    _order = ord;
    if (!_shuffle) {
      final anchor = _anchorIdx;
      final src = [
        for (final v in _source)
          if (v != index) v,
      ];
      src.insert(anchor == null ? 0 : src.indexOf(anchor) + 1, index);
      _source = src;
    }
  }

  /// Source rank of each queue index; the "original order".
  Map<int, int> _rank() => {
    for (var i = 0; i < _source.length; i++) _source[i]: i,
  };

  List<int>? _restoreKeyOrder, _restoreKeySource;
  int _restoreKeyCut = -1;
  bool _restoreCached = false;

  bool _canRestoreOrder() {
    final cut = _anchorPos() + 1;
    if (identical(_restoreKeyOrder, _order) &&
        identical(_restoreKeySource, _source) &&
        _restoreKeyCut == cut) {
      return _restoreCached;
    }
    final rank = _rank();
    var differs = false;
    var last = -1;
    for (var i = cut; i < _order.length; i++) {
      final r = rank[_order[i]] ?? 0;
      if (r < last) {
        differs = true;
        break;
      }
      last = r;
    }
    _restoreKeyOrder = _order;
    _restoreKeySource = _source;
    _restoreKeyCut = cut;
    return _restoreCached = differs;
  }

  /// Shuffles what is still to come. Played songs, the current one and
  /// "Playing Next" stay put. Every call reshuffles.
  void shuffleUpcoming() {
    _shuffle = true;
    final cut = _anchorPos() + 1;
    final rest = _order.sublist(cut)..shuffle(_rng);
    _order = [..._order.sublist(0, cut), ...rest];
    _prefetchNext();
    _emit();
  }

  /// Puts the coming songs back in their original source order, continuing
  /// after the current one. Played songs and "Playing Next" stay put.
  void restoreOriginalOrder() {
    _shuffle = false;
    final cut = _anchorPos() + 1;
    final rank = _rank();
    final rest = _order.sublist(cut)
      ..sort((a, b) => (rank[a] ?? 0).compareTo(rank[b] ?? 0));
    _order = [..._order.sublist(0, cut), ...rest];
    _prefetchNext();
    _emit();
  }

  /// Maps the media-session / widget shuffle switch: on shuffles the coming
  /// songs (unless already shuffled), off restores their original order.
  void setShuffle(bool on) {
    if (on == _shuffle) return;
    if (on) {
      shuffleUpcoming();
    } else {
      restoreOriginalOrder();
    }
  }

  void cycleRepeat() {
    _repeat = RepeatMode.values[(_repeat.index + 1) % RepeatMode.values.length];
    _prefetchNext();
    _emit();
  }

  /// Puts [track] at the top of "Playing Next".
  void playNext(Track track) => playNextAll([track]);

  /// Adds [track] to the end of "Playing Next".
  void addToQueue(Track track) => addAllToQueue([track]);

  /// Puts [tracks] at the top of "Playing Next" as one block, keeping their
  /// order. The latest call goes first. With nothing playing this is
  /// [playQueue].
  void playNextAll(List<Track> tracks) {
    if (tracks.isEmpty) return;
    if (_current == null) {
      unawaited(playQueue(tracks));
      return;
    }
    _compact();
    final base = _queue.length;
    _queue.addAll(tracks);
    _nextUp = [for (var i = 0; i < tracks.length; i++) base + i, ..._nextUp];
    _prefetchNext();
    _emit();
  }

  /// Appends [tracks] to the end of "Playing Next", keeping their order. With
  /// nothing playing this is [playQueue].
  void addAllToQueue(List<Track> tracks) {
    if (tracks.isEmpty) return;
    if (_current == null) {
      unawaited(playQueue(tracks));
      return;
    }
    _compact();
    final base = _queue.length;
    _queue.addAll(tracks);
    _nextUp = [..._nextUp, for (var i = 0; i < tracks.length; i++) base + i];
    _prefetchNext();
    _emit();
  }

  /// Empties "Playing Next"; the source queue continues after the current
  /// song.
  void clearPlayingNext() {
    if (_nextUp.isEmpty) return;
    _nextUp = [];
    _compact();
    _prefetchNext();
    _emit();
  }

  /// Restores a saved queue paused: nothing loads and no network is used. The
  /// track loads, and seeks to [position], when play() is first called. No-op
  /// unless the queue is empty and nothing is loaded.
  ///
  /// [order] (the saved play order), [nextUp] (the Playing Next list) and
  /// [anchor] are indices into [tracks]. Without [order] the queue is plain
  /// (and is shuffled from the current track when [shuffle] is set).
  Future<void> restoreQueue(
    List<Track> tracks, {
    required int index,
    Duration position = Duration.zero,
    bool shuffle = false,
    RepeatMode repeat = RepeatMode.off,
    List<int>? order,
    List<int> nextUp = const [],
    int? anchor,
  }) async {
    if (_queue.isNotEmpty || _loadedId != null || _loading) return;
    if (tracks.isEmpty) return;
    _queue.addAll(tracks);
    final n = _queue.length;
    final cur = index.clamp(0, n - 1);
    final seen = <int>{};
    bool ok(int i) => i >= 0 && i < n && i != cur && seen.add(i);
    _nextUp = [
      for (final i in nextUp)
        if (ok(i)) i,
    ];
    final nextSet = _nextUp.toSet();
    final curIsSource = order == null || order.contains(cur);
    _source = [
      for (var i = 0; i < n; i++)
        if (!nextSet.contains(i) && (i != cur || curIsSource)) i,
    ];
    final sourceSet = _source.toSet();
    final ord = <int>[];
    final inOrder = <int>{};
    for (final i in order ?? _source) {
      if (sourceSet.contains(i) && inOrder.add(i)) ord.add(i);
    }
    for (final i in _source) {
      if (inOrder.add(i)) ord.add(i);
    }
    _order = ord;
    _shuffle = shuffle;
    _repeat = repeat;
    _cur = cur;
    _anchor = _order.contains(cur)
        ? cur
        : (anchor != null && _order.contains(anchor) ? anchor : null);
    if (order == null && shuffle) _buildFreshOrder();
    _pendingSeek = position;
    _emit();
  }

  /// Removes the queue entry [index] (from Playing Next or the source queue).
  void removeFromQueue(int index) {
    if (index < 0 || index >= _queue.length) return;
    final wasPlaying = _player.playing;
    final current = _cur;
    final removingCurrent = index == current;
    if (removingCurrent) _pendingSeek = null; // the restored spot goes with it

    // What plays after the removed song, found before the lists change.
    int? follower;
    if (removingCurrent) {
      follower = _candidate(1, wrap: _repeat == RepeatMode.all);
      if (follower == index) follower = null;
    }
    // The resume point moves back one song when it is the one removed.
    final oldOrder = _order;
    final oldPos = oldOrder.indexOf(index);
    final wasAnchor = index == _anchorIdx;
    int fix(int v) => v > index ? v - 1 : v;
    int? fixOrNull(int? v) => v == null ? null : fix(v);
    int? newAnchor = _anchor == null || _anchor == index ? null : fix(_anchor!);
    if (wasAnchor && oldPos > 0) newAnchor = fix(oldOrder[oldPos - 1]);

    _queue.removeAt(index);
    List<int> shift(List<int> l) => [
      for (final v in l)
        if (v != index) fix(v),
    ];
    _source = shift(_source);
    _order = shift(_order);
    _nextUp = shift(_nextUp);
    _anchor = newAnchor;

    if (_queue.isEmpty) {
      _cur = null;
      _anchor = null;
      unawaited(_stopPlayback().then((_) => _emit()));
      return;
    }

    if (!removingCurrent) {
      _cur = fixOrNull(current);
      _prefetchNext();
      _emit();
      return;
    }

    // The playing track was removed: continue with what followed it.
    if (follower == null) {
      _cur = null;
      _loadToken++; // drop any in-flight load
      unawaited(_stopPlayback().then((_) => _emit()));
      return;
    }
    _cur = null;
    final mix = _mix;
    final playing = wasPlaying || _playRequested;
    if (mix != null &&
        mix.state == _MixState.running &&
        playing &&
        _queue[fix(follower)].id == mix.next.id) {
      // The follower already plays under the removed song: the hand-off takes
      // it over instead of restarting it from 0:00.
      mix.nextIndex = fix(follower);
      unawaited(_handoffMix(mix));
      return;
    }
    _current = fix(follower);
    // wasPlaying is false while a load is still in progress, so keep an
    // earlier play request too; otherwise the replacement never starts.
    unawaited(_loadCurrent(autoPlay: playing));
  }

  /// Moves a song inside "Continue Playing": [from] and [to] are positions in
  /// that section (as the sheet lists it), [to] being the final position.
  void moveUpcoming(int from, int to) {
    final cut = _anchorPos() + 1;
    final cur = _cur;
    final rest = [
      for (final i in _order.sublist(cut))
        if (i != cur) i,
    ];
    if (from < 0 || from >= rest.length || to < 0 || to >= rest.length) return;
    if (from == to) return;
    final item = rest.removeAt(from);
    rest.insert(to, item);
    _order = [..._order.sublist(0, cut), ...rest];
    if (!_shuffle) {
      // Without shuffle the move is the new source order too.
      final src = [
        for (final v in _source)
          if (v != item) v,
      ];
      if (to + 1 < rest.length) {
        src.insert(src.indexOf(rest[to + 1]), item);
      } else if (to > 0) {
        src.insert(src.indexOf(rest[to - 1]) + 1, item);
      } else {
        src.add(item);
      }
      _source = src;
    }
    _prefetchNext();
    _emit();
  }

  /// Moves one entry of the play order from [from] to [to] (order positions),
  /// leaving the source queue as it is. Used with shuffle, where the source
  /// order is not the play order.
  void _movePlayOrder(int from, int to) {
    if (from < 0 || from >= _order.length || to < 0 || to >= _order.length) {
      return;
    }
    final o = [..._order];
    o.insert(to, o.removeAt(from));
    _order = o;
    _prefetchNext();
  }

  /// Moves a song inside "Playing Next": positions in that list.
  void moveNextUp(int from, int to) {
    final l = [..._nextUp];
    if (from < 0 || from >= l.length || to < 0 || to >= l.length) return;
    if (from == to) return;
    l.insert(to, l.removeAt(from));
    _nextUp = l;
    _prefetchNext();
    _emit();
  }

  /// Drops queue entries that are neither in the source queue, in Playing
  /// Next, nor playing: Playing Next songs that already played. Shifts queue
  /// indices, so it only runs when a load or an AutoMix hand-off cannot hold
  /// an old one.
  void _compact() {
    if (_loading || _mix != null) return;
    final live = <int>{..._source, ..._nextUp};
    final cur = _cur;
    if (cur != null) live.add(cur);
    if (live.length == _queue.length) return;
    final remap = <int, int>{};
    final kept = <Track>[];
    for (var i = 0; i < _queue.length; i++) {
      if (live.contains(i)) {
        remap[i] = kept.length;
        kept.add(_queue[i]);
      }
    }
    _queue
      ..clear()
      ..addAll(kept);
    List<int> map(List<int> l) => [for (final v in l) remap[v]!];
    _source = map(_source);
    _order = map(_order);
    _nextUp = map(_nextUp);
    _cur = cur == null ? null : remap[cur];
    _anchor = _anchor == null ? null : remap[_anchor];
  }

  Future<void> dispose() async {
    _loadToken++;
    _pendingSeek = null;
    _coverSync?.cancel();
    _prefetchToken++;
    _cancelMix();
    await _aheadSub?.cancel();
    await _fadeSub?.cancel();
    await _repoSub?.cancel();
    _dropVoice();
    for (final sub in _subs) {
      await sub.cancel();
    }
    _recorder.dispose(); // finishes the open play first
    await _player.dispose();
    await _snapshotController.close();
  }

  // ---- swipe preview ----

  /// The track [step] places away from the current one in play order (1 =
  /// next, -1 = previous), or null.
  Track? _neighbor(int step) {
    final index = _candidate(step, wrap: _repeat == RepeatMode.all);
    if (index == null || index == _current || index >= _queue.length) {
      return null;
    }
    return _queue[index];
  }

  final PreviewVoice Function() _previewFactory;
  PreviewVoice? _voice;
  Track? _voiceTrack;
  bool _voiceStarted = false;
  int _voiceToken = 0;
  double _voiceVolume = -1;
  double _lastDx = 0;
  bool _committing = false;
  double _commitProgress = 0;

  /// Whether a swipe is previewing a neighbour right now (tests).
  bool get previewing => _voice != null || _previewFactor != 1.0;

  /// Reports the swipe offset (-1..1 of the width; negative = dragging left =
  /// next track). Crossfades the main player down and the neighbour's
  /// preview up, and pans the preview from the opposite side. A value near 0
  /// restores everything. Cheap enough to call on every drag update.
  void swipePreviewUpdate(double dx) {
    _lastDx = dx;
    var p = SwipeMix.progress(dx);
    if (_committing) {
      // The slide-out only ever grows; the reset to 0 after the skip must not
      // bring the old track's volume back before the new one is loaded.
      if (_commitProgress < p) _commitProgress = p;
      p = _commitProgress;
      dx = dx < 0 ? -p : p;
    } else {
      final Track? track = !PreviewPrefs.enabled
          ? null
          : (dx < 0 ? _neighbor(1) : (dx > 0 ? _neighbor(-1) : null));
      if (track == null || p < 0.005) {
        _endSwipePreview();
        return;
      }
      _cancelMix(); // the swipe takes over the sound
      if (_voiceTrack != null && _voiceTrack!.id != track.id) _dropVoice();
      if (_voice == null && p >= SwipeMix.startThreshold) {
        _startVoice(track);
      } else if (_voice != null && p < SwipeMix.stopThreshold) {
        _dropVoice();
      }
    }
    _previewFactor = SwipeMix.mainVolume(dx);
    unawaited(
      _applyVolume().catchError((Object e) {
        Diagnostics.log('player', 'setVolume failed: $e');
      }),
    );
    _mixVoice(dx);
  }

  /// The swipe decided to skip. Keeps the preview alive when it has played
  /// long enough to continue from, so the next load can pick up its position.
  void swipePreviewCommit() {
    if (!PreviewPrefs.enabled ||
        (_voiceTrack == null && _previewFactor == 1.0)) {
      return;
    }
    _committing = true;
    _commitProgress = SwipeMix.progress(_lastDx);
    final voice = _voice;
    if (voice == null ||
        !_voiceStarted ||
        voice.position <= SwipeMix.resumeAfter) {
      _dropVoice();
    }
  }

  /// Puts volume and pan back to neutral and releases the preview. Safe to
  /// call at any time, any number of times (drag cancel, spring-back, route
  /// pop, end of a skip).
  void swipePreviewEnd() => _endSwipePreview();

  void _endSwipePreview() {
    _committing = false;
    _commitProgress = 0;
    _dropVoice();
    if (_previewFactor != 1.0) {
      _previewFactor = 1.0;
      unawaited(
        _applyVolume().catchError((Object e) {
          Diagnostics.log('player', 'setVolume failed: $e');
        }),
      );
    }
  }

  void _startVoice(Track track) {
    // A YouTube song is not previewed while swiping (its stream is resolved
    // only when it plays).
    if (track.isYoutube) return;
    final PreviewVoice voice;
    try {
      voice = _previewFactory();
    } catch (e) {
      Diagnostics.log('player', 'preview player unavailable: $e');
      return;
    }
    final token = ++_voiceToken;
    _voice = voice;
    _voiceTrack = track;
    _voiceStarted = false;
    _voiceVolume = -1;
    voice
        .start(track)
        .then(
          (_) {
            if (token != _voiceToken) return;
            _voiceStarted = true;
            _mixVoice(
              _committing
                  ? (_lastDx < 0 ? -_commitProgress : _commitProgress)
                  : _lastDx,
            );
          },
          onError: (Object e) {
            Diagnostics.log('player', 'preview of ${track.id} failed: $e');
            if (token == _voiceToken) _dropVoice();
          },
        );
  }

  void _mixVoice(double dx) {
    final voice = _voice;
    if (voice == null || !_voiceStarted) return;
    final volume = (SwipeMix.previewVolume(dx) * _sleepFactor)
        .clamp(0.0, 1.0)
        .toDouble();
    if ((volume - _voiceVolume).abs() >= 0.01 ||
        (volume != _voiceVolume && (volume == 0 || volume == 1))) {
      _voiceVolume = volume;
      unawaited(voice.setVolume(volume).catchError((Object _) {}));
    }
    voice.setPan(SwipeMix.previewPan(dx));
  }

  void _dropVoice() {
    _voiceToken++;
    final voice = _voice;
    _voice = null;
    _voiceTrack = null;
    _voiceStarted = false;
    _voiceVolume = -1;
    if (voice != null) {
      voice.setPan(0);
      unawaited(voice.release().catchError((Object _) {}));
    }
  }

  /// After a skip that was previewed: seeks the freshly loaded track to the
  /// preview's position so the sound carries on without a restart.
  Future<void> _continueFromPreview(String id) async {
    final voice = _voice;
    if (!_committing || voice == null || !_voiceStarted) return;
    if (_voiceTrack?.id != id) return;
    final at = voice.position;
    if (at <= SwipeMix.resumeAfter) return;
    try {
      await _player.seek(at);
    } catch (e) {
      Diagnostics.log('player', 'seek to preview position failed: $e');
    }
  }

  // ---- internals ----

  /// A user navigation starts a fresh attempt: forget earlier failures.
  void _resetNavigation() {
    _userPicked = true;
    _failed.clear();
    _consecutiveFailures = 0;
    _pendingSeek = null; // a restored spot never carries into a new track
  }

  /// A fresh play order for a newly set queue: plain, or with shuffle on the
  /// current track first and the rest shuffled.
  void _buildFreshOrder() {
    if (!_shuffle) {
      _order = List<int>.of(_source);
      return;
    }
    final current = _cur;
    final rest = [
      for (final i in _source)
        if (i != current) i,
    ]..shuffle(_rng);
    _order = [
      if (current != null && _source.contains(current)) current,
      ...rest,
    ];
  }

  /// The queue index [step] places away from the current track in play order
  /// (1 or -1), or null when there is none. Playing Next comes before the
  /// source queue; repeat-all wraps only the source queue. Tracks in [_failed]
  /// are skipped when [skipFailed] is set.
  int? _candidate(int step, {required bool wrap, bool skipFailed = false}) {
    final current = _current;
    if (current == null) return null;
    if (step > 0) {
      for (final i in _nextUp) {
        if (i == current) continue;
        if (skipFailed && _failed.contains(_queue[i].id)) continue;
        return i;
      }
    }
    final n = _order.length;
    if (n == 0) return null;
    var pos = _order.indexOf(current);
    if (pos < 0) {
      // A Playing Next song: forward continues after the resume point, back
      // returns to it.
      pos = _anchorPos();
      if (step < 0) pos += 1;
    }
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

  /// Queue indices of the next [count] songs in play order: Playing Next, then
  /// the source queue (wrapping with repeat-all).
  List<int> _lookahead(int count) {
    final current = _current;
    if (current == null || count <= 0) return const [];
    final out = <int>[];
    for (final i in _nextUp) {
      if (out.length >= count) return out;
      if (i != current) out.add(i);
    }
    if (_order.isEmpty) return out;
    var pos = _order.indexOf(current);
    if (pos < 0) pos = _anchorPos();
    while (out.length < count) {
      pos++;
      if (pos >= _order.length) {
        if (_repeat != RepeatMode.all) break;
        pos %= _order.length;
      }
      final index = _order[pos];
      if (index == current) break;
      out.add(index);
    }
    return out;
  }

  void _startPlayback() {
    _playRequested = true;
    _resumeMix();
    Diagnostics.log('player', 'play() on ${_loadedId ?? 'nothing loaded'}');
    // play() completes when playback pauses or ends, so do not await it.
    // Playback errors arrive on errorStream.
    unawaited(
      _player.play().catchError((Object e) {
        Diagnostics.log('player', 'play() failed: $e');
      }),
    );
  }

  /// Stops at the end of the queue: pauses and rewinds the current track.
  Future<void> _endOfQueue() async {
    _playRequested = false;
    _recorder.finish(); // the play that just ended is closed here
    if (_loadedId == null) return;
    await _player.pause();
    await _player.seek(Duration.zero);
    _emit();
  }

  Future<void> _stopPlayback() async {
    _cancelMix();
    _recorder.finish();
    _playRequested = false;
    _loading = false; // drops a superseded load's buffering state
    _loadedId = null;
    _prefetchToken++;
    await _player.stop();
  }

  Future<void> _loadCurrent({
    required bool autoPlay,
    bool crossfadeIn = false,
    _MixSession? mixHandoff,
  }) async {
    final index = _current;
    if (index == null || index >= _queue.length) return;
    // The song is replaced: leftover mix effects must not carry into the new
    // one (a reset ramp would run over its first buffers).
    if (mixHandoff == null) _cancelMix('', AutoMix.cancelResetMs, false, true);
    final token = ++_loadToken;
    _recorder.finish(); // the previous track's play ends here
    final track = _queue[index];
    final id = track.id;
    _playRequested = autoPlay;
    _loading = true;
    _emit();
    _requestCovers();
    _prefetchNext(); // the window follows the new current track
    Diagnostics.log(
      'player',
      '_loadCurrent start $id (index $index, token $token, autoPlay $autoPlay, '
          'failures so far $_consecutiveFailures)',
    );
    var phase = _LoadPhase.download;
    try {
      if (track.isYoutube) {
        // Plays, stats and the queue find the song by its row, which exists
        // even when the song is not in the library.
        try {
          await youtube?.rememberPlayed(track);
        } catch (e) {
          Diagnostics.log('player', '_loadCurrent $id: could not keep row: $e');
        }
      }
      var path = track.localPath;
      if (track.isYoutube && (path == null || path.isEmpty)) {
        // A YouTube song played before: its complete cache file plays offline.
        path = await youtube?.cachedPath(track);
      }
      final onDisk = isUsableAudioFile(path, track.expectedLocalSize);
      if (!onDisk && track.isYoutube && path != null && path.isNotEmpty) {
        // A YouTube download whose file is gone: forget the path, stream again.
        Diagnostics.log(
          'player',
          '_loadCurrent $id: downloaded file is missing',
        );
        try {
          await repo.clearLocalPaths([id]);
        } catch (_) {}
      } else if (!onDisk &&
          path != null &&
          path.isNotEmpty &&
          File(path).existsSync()) {
        // A photo or a tiny file saved under a wrong file id: not the song.
        Diagnostics.log(
          'player',
          '_loadCurrent $id ignores local file ${_fileInfo(path)} '
              '(expected ${track.fileSize} bytes): $path',
        );
        try {
          await repo.clearLocalPaths([id]);
        } catch (_) {}
      }
      var source = await _sourceFor(track, onDisk ? path : null);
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
      try {
        await _setSource(source);
      } catch (firstError) {
        // A YouTube stream can be refused (HTTP 403 after its URL expired):
        // fetch a fresh one and try once more.
        final yt = youtube;
        if (!track.isYoutube || yt == null || _ytRetriedId == id) rethrow;
        _ytRetriedId = id;
        Diagnostics.log(
          'player',
          'youtube $id did not load ($firstError): fresh stream, one retry',
        );
        await yt.invalidate(track);
        source = await yt.sourceFor(track);
        if (token != _loadToken) return;
        await _setSource(source);
      }
      if (token != _loadToken) {
        Diagnostics.log(
          'player',
          'load of $id superseded during setAudioSource',
        );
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
      if (mixHandoff == null) _mixTrim = 1.0; // a new song: no held trim
      _fadeFactor = _sleepFactor < 1.0
          ? 1.0
          : crossfadeFactor(
              position: Duration.zero,
              duration: _player.duration ?? track.duration,
              fadeSeconds: FadePrefs.crossfadeSeconds,
              fadeIn: crossfadeIn && mixHandoff == null,
              fadeOut: false,
            );
      unawaited(
        _applyVolume().catchError((Object e) {
          Diagnostics.log('player', 'setVolume failed: $e');
        }),
      );
      _recorder.start(id, _player.duration ?? track.duration);
      unawaited(_updateNormalization(track, token));
      // A restored queue resumes where it was saved, once the track is loaded.
      final resume = _pendingSeek;
      _pendingSeek = null;
      if (resume != null && resume > Duration.zero) {
        try {
          await _player.seek(resume);
        } catch (e) {
          Diagnostics.log('player', 'resume seek failed: $e');
        }
      }
      _mixNextAttempt = null;
      _mixGaveUpToken = -1;
      // An AutoMix hand-off continues from the deck's position.
      if (mixHandoff != null) await _applyMixHandoff(mixHandoff);
      // A swipe that previewed this track: carry on from where it is.
      await _continueFromPreview(id);
      if (token != _loadToken) return;
      if (_playRequested) _startPlayback();
      _endSwipePreview();
      if (mixHandoff != null) unawaited(_mixCrossIn(mixHandoff));
      _emit();
    } catch (e) {
      if (token != _loadToken) return;
      final downloadFailed = phase == _LoadPhase.download;
      final isYt = track.isYoutube;
      Diagnostics.log(
        'player',
        '${isYt
            ? 'youtube'
            : downloadFailed
            ? 'download'
            : 'setAudioSource'} failed for $id: $e',
      );
      _loading = false;
      _loadedId = null;
      _endSwipePreview();
      _cancelMix();
      _recordFailure(
        id,
        isYt
            ? "Couldn't play from YouTube Music: $e"
            : e is NotDownloadedOffline
            ? e.message
            : downloadFailed
            ? "Couldn't download: $e"
            : "Couldn't play this file: $e",
      );
      if (!downloadFailed || isYt) {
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

  /// [track] with its localPath set to the complete cache file when it is a
  /// YouTube song that is not downloaded but was played before. AutoMix and
  /// its analysis read files, so they get the cached copy. Other songs come
  /// back unchanged.
  Future<Track> _withCachedFile(Track track) async {
    if (!track.isYoutube || track.isDownloaded) return track;
    final path = await youtube?.cachedPath(track);
    return path == null ? track : track.copyWith(localPath: path);
  }

  /// [track] as a usable local file, or null when it is not on disk. A song
  /// that was streamed keeps no local path in the queue, though it may have
  /// been downloaded since: the library row is asked, and the queue's copy is
  /// updated (AM-15).
  Future<Track?> _onDiskCopy(Track track) async {
    final cached = await _withCachedFile(track);
    if (isUsableAudioFile(cached.localPath, cached.expectedLocalSize)) {
      return cached;
    }
    try {
      final fresh = await repo.trackById(track.id);
      if (fresh != null &&
          isUsableAudioFile(fresh.localPath, fresh.expectedLocalSize)) {
        _replaceTrack(fresh);
        return fresh;
      }
    } catch (e) {
      Diagnostics.log(
        'player',
        'automix: library lookup of ${track.id} failed: $e',
      );
    }
    return null;
  }

  /// Hands [source] to just_audio, with the setup timeout.
  Future<void> _setSource(AudioSource source) => _player
      .setAudioSource(source)
      .timeout(
        setSourceTimeout,
        onTimeout: () => throw TimeoutException(
          'the player did not accept the file within '
          '${setSourceTimeout.inSeconds} s',
        ),
      );

  /// The audio source for [track]: its local [localFile] when it has one, a
  /// YouTube stream for a YouTube song, otherwise TDLib's stream of the file.
  Future<AudioSource> _sourceFor(Track track, String? localFile) async {
    final id = track.id;
    if (localFile != null) {
      Diagnostics.log(
        'player',
        '_loadCurrent $id is on disk ${_fileInfo(localFile)}',
      );
      return exactSeekFileSource(localFile);
    }
    if (!track.isYoutube && !track.isDevice && (isOffline?.call() ?? false)) {
      throw const NotDownloadedOffline();
    }
    if (track.isYoutube) {
      final yt = youtube;
      if (yt == null) {
        throw StateError('YouTube Music playback is not available');
      }
      return yt.sourceFor(track);
    }
    // Start TDLib's download from the beginning, so the first bytes arrive
    // quickly; the source then streams the file as it grows.
    final file = await downloads.startStreaming(track, offset: 0);
    final done =
        file.local.isDownloadingCompleted &&
        file.local.path.isNotEmpty &&
        File(file.local.path).existsSync();
    // The same file may already be complete (posted in another chat).
    return done
        ? exactSeekFileSource(file.local.path)
        : TelegramAudioSource(track, downloads);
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
    if (_userPicked) {
      Diagnostics.log(
        'player',
        'not skipping: the user chose this track; keeping index $_current',
      );
      await _stopPlayback();
      _emit();
      return;
    }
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
    final index = _candidate(
      1,
      wrap: _repeat == RepeatMode.all,
      skipFailed: true,
    );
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
    final mix = _mix;
    if (state == ProcessingState.completed && mix != null) {
      // The outgoing track ended inside a mix: finish it now.
      if (mix.state == _MixState.running) unawaited(_handoffMix(mix));
      if (mix.state == _MixState.running || mix.state == _MixState.handoff) {
        _emit();
        return;
      }
    }
    if (state == ProcessingState.completed && !_loading && _loadedId != null) {
      unawaited(_onTrackCompleted());
    }
    _emit();
  }

  Future<void> _onTrackCompleted() async {
    _recorder.completed();
    if (stopAfterCurrentTrack) {
      // Sleep timer: stop at the end of this track, but leave the next one
      // loaded and paused so that Next still works.
      stopAfterCurrentTrack = false;
      Diagnostics.log(
        'player',
        'stopping after the current track (sleep timer)',
      );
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
      // Each loop is a play of its own.
      final loop = _current;
      if (loop != null && loop < _queue.length) {
        _recorder.start(
          _queue[loop].id,
          _player.duration ?? _queue[loop].duration,
        );
      }
      _playRequested = true;
      _startPlayback();
      return;
    }
    final index = _candidate(1, wrap: _repeat == RepeatMode.all);
    if (index == null) {
      await _endOfQueue();
      return;
    }
    _userPicked = false;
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
    final yt = youtube;
    final track = _current != null && _current! < _queue.length
        ? _queue[_current!]
        : null;
    if (yt != null &&
        track != null &&
        track.id == id &&
        track.isYoutube &&
        _ytRetriedId != id) {
      // A YouTube stream failed mid-song (its URL expired): reload it once,
      // from where playback stopped.
      _ytRetriedId = id;
      _loadedId = null;
      Diagnostics.log(
        'player',
        'youtube $id failed while playing (${error.message ?? error.code}): '
            'fresh stream, one retry',
      );
      _pendingSeek = _player.position;
      unawaited(
        yt
            .invalidate(track)
            .then((_) => _loadCurrent(autoPlay: _playRequested)),
      );
      return;
    }
    _loadedId = null;
    _recordFailure(
      id,
      "Couldn't play this file: ${error.message ?? error.code}",
    );
    _emit();
    unawaited(_skipAfterFailure());
  }

  /// Ramps the crossfade from the playback position. While the sleep timer is
  /// fading (_sleepFactor below 1) the crossfade holds its last value, so the
  /// two ramps never run together.
  void _onFadeTick(Duration position) {
    _lastPosMs = position.inMilliseconds;
    if (_loadedId == null || _loading) return;
    final current = _current;
    if (current == null || current >= _queue.length) return;
    if (_mixTick(position)) return; // an AutoMix overlap owns the volume
    if (_sleepFactor < 1.0) return;
    final seconds = FadePrefs.crossfadeSeconds;
    final duration = _player.duration ?? _queue[current].duration;
    // The next-track search runs only near the end, to keep ticks cheap.
    final nearEnd =
        seconds > 0 &&
        duration >= Duration(seconds: 3 * seconds) &&
        duration - position <= Duration(seconds: seconds);
    final fadeOut =
        nearEnd &&
        !_mixAwaitingExit &&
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
    unawaited(
      _applyVolume().catchError((Object e) {
        Diagnostics.log('player', 'setVolume failed: $e');
      }),
    );
  }

  /// Sends the combined volume to the player, skipping unchanged values.
  Future<void> _applyVolume() async {
    final v =
        (_fadeFactor * _sleepFactor * _previewFactor * _normFactor * _mixTrim)
            .clamp(0.0, 1.0)
            .toDouble();
    if (v == _appliedVolume) return;
    _appliedVolume = v;
    await _player.setVolume(v);
  }

  /// Looks up the track's gain and sets [_normFactor]. Only the load that
  /// still owns [token] may change it.
  Future<void> _updateNormalization(Track track, int token) async {
    double? db;
    final resolver = gainResolver;
    if (_normalize && resolver != null) {
      try {
        db = await resolver(track);
      } catch (_) {
        db = null; // unknown gain: play at full level
      }
    }
    if (token != _loadToken) return;
    // Only ever attenuates: a positive gain would clip loud masters.
    _normFactor = db == null ? 1.0 : min(1.0, pow(10, db / 20).toDouble());
    try {
      await _applyVolume();
    } catch (e) {
      Diagnostics.log('player', 'setVolume failed: $e');
    }
  }

  /// Restarts the download-ahead chain: the next [DownloadAheadPrefs.current]
  /// tracks in play order are downloaded one at a time at low priority. Called
  /// whenever the current track, queue, shuffle, repeat or the setting changes.
  /// If the window is unchanged and the chain still runs, nothing restarts.
  /// A style or next-song change of AutoMix: a session still being prepared
  /// or waiting for its exit point keeps the old settings, so it is dropped
  /// and planned again with the new ones (AM-30).
  void _onFadeSettingChanged() {
    final s = _mix;
    if (s != null &&
        (s.state == _MixState.preparing ||
            s.state == _MixState.planned ||
            s.state == _MixState.ready)) {
      final changed =
          s.nextSong != FadePrefs.nextSong ||
          (s.state != _MixState.preparing && s.style != FadePrefs.mixStyle);
      if (changed) _cancelMix('setting changed');
    }
    _prefetchNext();
  }

  void _prefetchNext() {
    _mixQueueChanged();
    // A restored queue sits paused and unloaded: nothing downloads until play.
    if (_loadedId == null && !_loading) {
      _prefetchToken++;
      _prefetchRunning = false;
      return;
    }
    _prefetchAnalysis();
    final ids = _upcomingIds(_downloadAhead);
    if (_prefetchRunning && _sameIds(ids, _prefetchIds)) return;
    _prefetchIds = ids;
    _prefetchRunning = true;
    final token = ++_prefetchToken;
    unawaited(
      _runPrefetch(token, ids).whenComplete(() {
        if (token == _prefetchToken) _prefetchRunning = false;
      }),
    );
  }

  /// Songs to download ahead. AutoMix needs the next song on disk to mix into
  /// it, so with AutoMix on the count is at least one (AM-30).
  int get _downloadAhead => FadePrefs.current.isAutoMix
      ? max(1, DownloadAheadPrefs.current)
      : DownloadAheadPrefs.current;

  /// Queues the analysis of the next two songs, so AutoMix has both ready
  /// when the exit point comes (AM-25).
  void _prefetchAnalysis() {
    final prefetch = analysisPrefetch;
    if (prefetch == null) return;
    prefetch([for (final i in _lookahead(2)) _queue[i]]);
  }

  /// Ids of the next [count] tracks in play order. Same stepping as
  /// [_candidate] with repeat-all wrap, so the window matches what next() plays.
  List<String> _upcomingIds(int count) => [
    for (final i in _lookahead(count)) _queue[i].id,
  ];

  /// Downloads [ids] in order, awaiting each before starting the next. Stops
  /// once [token] is stale. An in-flight download is never cancelled here: it
  /// finishes, and a later chain that still wants that track joins it.
  Future<void> _runPrefetch(int token, List<String> ids) async {
    for (final id in ids) {
      // The playing track has priority: wait out any load in progress, and
      // the current song's Telegram stream, which shares TDLib's bandwidth.
      while ((_loading || _currentStreaming()) && token == _prefetchToken) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (token != _prefetchToken) return;
      final index = _queue.indexWhere((t) => t.id == id);
      if (index < 0) continue;
      final track = _queue[index];
      final path = track.localPath;
      if (isUsableAudioFile(path, track.expectedLocalSize)) continue;
      // YouTube songs stream and cache on play; nothing to download ahead.
      if (track.isYoutube) continue;
      // Offline: downloads cannot run, so the chain waits for the next load.
      if (isOffline?.call() ?? false) return;
      try {
        _replaceTrack(await downloads.ensureLocal(track, priority: 8));
      } catch (e, st) {
        // One failed track must not stop the chain; the next one still runs.
        Diagnostics.recordError('player', 'prefetch of $id failed: $e', st);
      }
    }
  }

  /// True while the loaded song is still streaming from TDLib.
  bool _currentStreaming() {
    final id = _loadedId;
    if (id == null) return false;
    final index = _queue.indexWhere((t) => t.id == id);
    // YouTube songs never go through TDLib, so there is nothing to wait for.
    if (index < 0 || _queue[index].isYoutube) return false;
    return downloads.isStreaming(id);
  }

  static bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Keeps the queue's copy in step with a freshly downloaded track.
  void _replaceTrack(Track track) {
    for (var i = 0; i < _queue.length; i++) {
      if (_queue[i].id == track.id) _queue[i] = track;
    }
  }

  /// Shows edited song info on the queued copies of the song: every copy with
  /// the id of [fresh], and every copy with the same remote unique id (the
  /// same song posted in another chat, which saveMetaEdit also updates). Each
  /// sibling's own row is read through [load]. Returns the fresh rows applied,
  /// so the caller can refresh covers. The queue, Playing Next, original-order
  /// and current entries are indices into [_queue], so replacing the copies
  /// covers them all. Position, order and playback are not touched; the
  /// queued copy's download fields (local file, size, download time) are kept.
  /// Emits a snapshot so the mini player, Now Playing, notification and widget
  /// update at once.
  Future<List<Track>> refreshTrackInfo(
    Track fresh, {
    Future<Track?> Function(String id)? load,
  }) async {
    final rows = <Track>[fresh];
    final rui = fresh.remoteUniqueId;
    if (rui.isNotEmpty) {
      final siblings = <String>{
        for (final t in _queue)
          if (t.remoteUniqueId == rui && t.id != fresh.id) t.id,
      };
      for (final id in siblings) {
        if (load == null) break;
        final row = await load(id);
        if (row != null) rows.add(row);
      }
    }
    var changed = false;
    for (final row in rows) {
      for (var i = 0; i < _queue.length; i++) {
        final queued = _queue[i];
        if (queued.id != row.id) continue;
        _queue[i] = _withInfoOf(queued, row);
        changed = true;
      }
    }
    if (changed) _emit();
    return rows;
  }

  /// [queued] with the library's song info from [fresh]. Built directly, not
  /// with copyWith, so a cleared year or track number really clears.
  static Track _withInfoOf(Track queued, Track fresh) => Track(
    id: queued.id,
    chatId: queued.chatId,
    messageId: queued.messageId,
    fileId: queued.fileId,
    remoteUniqueId: queued.remoteUniqueId,
    title: fresh.title,
    artist: fresh.artist,
    album: fresh.album,
    genre: fresh.genre,
    year: fresh.year,
    trackNumber: fresh.trackNumber,
    duration: queued.duration,
    fileSize: queued.fileSize,
    mimeType: queued.mimeType,
    fileName: queued.fileName,
    localPath: queued.localPath ?? fresh.localPath,
    coverPath: fresh.coverPath ?? queued.coverPath,
    dateAdded: queued.dateAdded,
    tagsRead: fresh.tagsRead,
    playCount: fresh.playCount,
    lastPlayed: fresh.lastPlayed,
    favorite: fresh.favorite,
    downloadedAt: queued.downloadedAt ?? fresh.downloadedAt,
    caption: fresh.caption,
    metaEdited: fresh.metaEdited,
  );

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

  // ---- AutoMix ----

  final MixVoice Function() _mixDeckFactory;

  /// Queues background analysis of the given songs (AutoMix's lookahead).
  final void Function(List<Track> upcoming)? analysisPrefetch;
  final MixAnalysisLookup _analysisLookup;
  final NextTrackPicker _picker;
  final Set<String> _autoPicks = {};
  late final Set<String> _autoPicksView = UnmodifiableSetView(_autoPicks);

  /// Drops "AutoMix pick" tags once the song is playing or has left the queue,
  /// so the tag never sticks to it later (AM-24).
  void _pruneAutoPicks() {
    if (_autoPicks.isEmpty) return;
    final current = _current;
    final playingId = current != null && current < _queue.length
        ? _queue[current].id
        : null;
    final queued = {for (final t in _queue) t.id};
    _autoPicks.removeWhere((id) => id == playingId || !queued.contains(id));
  }

  int _pickToken = -1; // load token for which "Let AutoMix choose" ran
  _MixSession? _mix;
  _MixRamp? _ramp;
  bool _mixBusy = false; // an analysis lookup / deck preparation is running
  DateTime? _mixNextAttempt;
  int _mixGaveUpToken = -1; // load token for which AutoMix stopped trying
  int _lastPosMs = 0;
  double _userSpeed = 1.0; // speed set through setSpeed (PlaybackTuning)
  bool _speedTouched = false; // AutoMix changed the main player's speed

  /// While the main player is taking the incoming song over from the deck
  /// (loading, seeking, lining up), the deck is what is heard: the UI shows
  /// its position and the new song's length, not the outgoing song's position
  /// nor 0:00 and then a jump.
  Duration? get _handoffPosition {
    final s = _mix;
    final v = s?.voice;
    if (s == null || v == null || s.state != _MixState.handoff) return null;
    return v.position;
  }

  /// An overlap is playing, or one is ready and starts within 15 s (background
  /// analysis waits for it, AM-25).
  bool get mixSoon {
    final s = _mix;
    if (s == null) return false;
    if (mixing) return true;
    return s.state == _MixState.ready && s.deckStartOutMs - _lastPosMs < 15000;
  }

  /// Whether an AutoMix overlap is playing.
  bool get mixing {
    final s = _mix;
    return s != null &&
        (s.state == _MixState.running || s.state == _MixState.handoff);
  }

  bool get _mixing => mixing;

  /// An AutoMix session still being prepared, or waiting for its exit point,
  /// owns the end of the song. The plain crossfade must not pre-fade the song
  /// then: the overlap would start from a quieter level, and the volume would
  /// stay frozen through the overlap (AM-27).
  bool get _mixAwaitingExit {
    final s = _mix;
    return _mixBusy ||
        (s != null &&
            (s.state == _MixState.planned ||
                s.state == _MixState.preparing ||
                s.state == _MixState.ready));
  }

  /// Runs once per 20 Hz tick. Returns true while the overlap owns the main
  /// volume (the plain crossfade stays out of the way).
  bool _mixTick(Duration position) {
    final ms = position.inMilliseconds;
    final s = _mix;
    // The ease-back after a hand-off runs while no overlap is playing. A
    // session that is only being prepared or is waiting for its exit point
    // must not stop it, or the speed stays where the deck left it.
    if (s == null ||
        s.state == _MixState.planned ||
        s.state == _MixState.preparing ||
        s.state == _MixState.ready) {
      _rampTick(ms);
    }
    if (s != null) {
      if (s.state != _MixState.handoff &&
          (!FadePrefs.current.isAutoMix || stopAfterCurrentTrack)) {
        // The setting changed, or the sleep timer wants this song to end.
        _cancelMix(
          !FadePrefs.current.isAutoMix ? 'setting changed' : 'sleep timer',
        );
        return false;
      }
      switch (s.state) {
        case _MixState.handoff:
          return true;
        case _MixState.running:
          if (!s.paused) _runMix(s, ms);
          return true;
        case _MixState.ready:
          final plan = s.plan!;
          // The deck starts silent, ahead of its entry, to be aligned before
          // it is heard. Effects are already scheduled natively.
          final start = s.deckStartOutMs - AutoMix.deckStartLeadMs;
          // Paused: the deck must not start while the app shows "paused".
          if (ms >= start && _player.playing) {
            if (ms > plan.outStartMs + 400) {
              // Too late to start on the beat: leave it to the crossfade.
              Diagnostics.log(
                'player',
                'automix skipped: ${ms - plan.outStartMs} ms past the exit '
                    'point (ticks stalled or seek); using the crossfade',
              );
              _mixGaveUpToken = s.token;
              _cancelMix('late');
              return false;
            }
            _startMix(s);
            _runMix(s, ms);
            return true;
          }
          // The exit point falls inside the next tick: start on a timer so
          // the deck is not up to a tick (50 ms) off the beat.
          final wait = (start - ms) / _userSpeed;
          if (wait < 80 && s.startTimer == null && _player.playing) {
            s.startTimer = Timer(Duration(milliseconds: wait.round()), () {
              s.startTimer = null;
              if (_mix == s &&
                  s.state == _MixState.ready &&
                  !s.cancelled &&
                  _player.playing) {
                _startMix(s);
              }
            });
          }
          return false;
        case _MixState.planned:
          // The deck is created shortly before its start (AM-28).
          if (!s.deckLoading && ms >= s.deckStartOutMs - deckLoadLeadMs) {
            s.deckLoading = true;
            unawaited(
              _loadDeck(s).catchError((Object e) => _deckLoadFailed(s, e)),
            );
          }
          return false;
        case _MixState.preparing:
          return false;
      }
    }
    if (!FadePrefs.current.isAutoMix ||
        _mixBusy ||
        !_player.playing ||
        _mixGaveUpToken == _loadToken ||
        stopAfterCurrentTrack ||
        _repeat == RepeatMode.one) {
      return false;
    }
    final now = DateTime.now();
    final wait = _mixNextAttempt;
    if (wait != null && now.isBefore(wait)) return false;
    final current = _current!;
    final duration = _player.duration ?? _queue[current].duration;
    if (duration - position <= const Duration(seconds: 12)) return false;
    _mixNextAttempt = now.add(const Duration(seconds: 5));
    unawaited(_prepareMix());
    return false;
  }

  int _mixWaitLogToken = -1;

  /// Looks up both analyses, plans the overlap and readies the deck. Leaves no
  /// session behind when AutoMix cannot apply (the crossfade covers it).
  Future<void> _prepareMix() async {
    final token = _loadToken;
    final cur = _current;
    if (cur == null || cur >= _queue.length) return;
    // Skip-silence cuts the main player's timeline, so the scheduled effects
    // and the deck would drift off the beat. AutoMix stays off for this song.
    if (skipSilence) {
      Diagnostics.log('player', 'automix off: skip silence is on');
      return;
    }
    final curT = await _onDiskCopy(_queue[cur]);
    if (curT == null) return;
    _mixBusy = true;
    _MixSession? s;
    try {
      // "Let AutoMix choose": put the best match next, early enough for the
      // deck to prepare.
      if (FadePrefs.nextSong == NextSongMode.autoMixChoose &&
          _pickToken != token) {
        await _pickNext(token);
        if (token != _loadToken) return;
      }
      final nextIdx = _candidate(1, wrap: _repeat == RepeatMode.all);
      if (nextIdx == null || nextIdx == cur) return;
      final nextT = await _onDiskCopy(_queue[nextIdx]);
      if (nextT == null) {
        final nextId = _queue[nextIdx].id;
        if (_mixWaitLogToken != token) {
          _mixWaitLogToken = token;
          Diagnostics.log(
            'player',
            'automix waiting: $nextId is not on disk yet',
          );
        }
        return; // the next song may still be downloading: try again later
      }
      // The effects cannot run on this stream format (5.1 and the like): an
      // overlap would cut and fade nothing, so the plain crossfade covers the
      // song instead (AM-29).
      if (!await _mainFxSupported()) {
        Diagnostics.log('player', 'automix off: effects unsupported here');
        _mixGaveUpToken = token;
        return;
      }
      s = _MixSession(token, nextT, nextIdx)
        ..style = FadePrefs.mixStyle
        ..nextSong = FadePrefs.nextSong;
      _mix = s;
      final a = await _lookupAnalysis(curT);
      final b = a == null ? null : await _lookupAnalysis(nextT);
      if (_mixStale(s)) return;
      if (a == null || b == null) {
        return _discardMix(s); // analysis pending: retried in 5 s
      }
      final style = FadePrefs.mixStyle;
      s.style = style;
      var plan = planTransition(
        a,
        b,
        style: style,
        allowQuickCut: !_recentMixTypes.contains(TransitionType.quickCut),
      );
      if (plan != null &&
          plan.midSong &&
          _lastPosMs > plan.outStartMs - _leadNeeded(plan)) {
        // Too late for the DJ exit (e.g. a seek): mix at the end instead.
        plan = planTransition(a, b);
      }
      if (plan == null || _lastPosMs > plan.outStartMs - _leadNeeded(plan)) {
        Diagnostics.log(
          'player',
          plan == null
              ? 'automix skipped for ${nextT.id}: songs too short to mix'
              : 'automix skipped for ${nextT.id}: planned exit '
                    '${plan.outStartMs} ms is under 3 s away (at $_lastPosMs ms)',
        );
        _mixGaveUpToken = token;
        return _discardMix(s);
      }
      s.plan = plan;
      final timeline = buildMixTimeline(plan);
      s.timeline = timeline;
      s.summary = plan.describe(a, b, style: style);
      // Loudness: with normalization on, the incoming song gets its own
      // normalization gain (the main player will apply the same after the
      // hand-off); otherwise the analysis-based trim.
      var norm = 1.0;
      final resolver = gainResolver;
      if (_normalize && resolver != null) {
        try {
          final db = await resolver(nextT);
          if (db != null) norm = min(1.0, pow(10, db / 20).toDouble());
        } catch (_) {}
        if (_mixStale(s)) return;
      }
      s.normFactor = norm;
      // The incoming song's trim is held for the whole song (no lift after
      // the swap), so it is relative to the level the outgoing song really
      // plays at (its own held trim), and never more than the planner's cap.
      s.gain = _normalize ? 1.0 : chainedTrimGain(plan.trimDb, _mixTrim);
      s.deckGain = _normalize ? norm : s.gain;
      s.deckSpeed = plan.speed * _userSpeed;
      // The deck starts deckPreStartMs before its entry, always (AM-07). When
      // the entry is nearer the start of the song than that, the deck starts
      // at its first sample and a silent lead (a shift, see [_startMix]) makes
      // up the rest, so the start is never less than the pre-start early.
      final preInContent = AutoMix.deckPreStartMs * plan.speed;
      final preIn = min(preInContent, plan.inStartMs.toDouble());
      s.deckStartInMs = plan.inStartMs - preIn;
      s.deckStartOutMs = plan.outStartMs - AutoMix.deckPreStartMs;
      s.silentLeadMs = preInContent - preIn;
      // The deck (a second player and decoder) is created only close to its
      // start. A plan made further ahead waits as [_MixState.planned] (AM-28).
      if (_lastPosMs > s.deckStartOutMs - deckLoadLeadMs) {
        await _loadDeck(s);
      } else {
        s.state = _MixState.planned;
        Diagnostics.log(
          'player',
          'automix planned ${curT.id} -> ${nextT.id}: ${s.summary}',
        );
      }
    } catch (e) {
      Diagnostics.log('player', 'automix preparation failed: $e');
      // A cancel during the load (a reorder, a pause, the setting) is not a
      // failure of this song: the next attempt may still mix it (AM-17).
      if (s == null || !_mixStale(s)) _mixGaveUpToken = token;
      if (s != null) _discardMix(s);
    } finally {
      _mixBusy = false;
      if (s != null && _mixStale(s)) _discardMix(s);
    }
  }

  /// Creates the deck, cues it to its start and schedules the overlap's
  /// effects; the session becomes ready. Errors are left to the caller.
  Future<void> _loadDeck(_MixSession s) async {
    final voice = _mixDeckFactory();
    s.voice = voice;
    await voice
        .prepare(
          s.next,
          Duration(milliseconds: s.deckStartInMs.round()),
          s.deckSpeed,
          pitch: _player.pitch,
        )
        .timeout(mixDeckTimeout);
    if (_mixStale(s)) return;
    // The deck is silent (volume 0), and its effects start from the
    // transition's opening state before it is ever made audible.
    _fx(voice.playerId, s.timeline!.inInitial);
    _scheduleFx(s);
    s.state = _MixState.ready;
    Diagnostics.log('player', 'automix ready -> ${s.next.id}: ${s.summary}');
  }

  /// A planned session whose deck could not be created gives up for this
  /// song, as a failed preparation does (see [_prepareMix]).
  void _deckLoadFailed(_MixSession s, Object e) {
    Diagnostics.log('player', 'automix preparation failed: $e');
    if (!_mixStale(s)) _mixGaveUpToken = s.token;
    _discardMix(s);
  }

  /// The analysis lookup with a timeout: a stuck one counts as "not yet", and
  /// AutoMix tries again later (AM-16).
  Future<MixAnalysis?> _lookupAnalysis(Track track) => _analysisLookup(track)
      .timeout(
        mixLookupTimeout,
        onTimeout: () {
          Diagnostics.log(
            'player',
            'automix analysis of ${track.id} timed out',
          );
          return null;
        },
      );

  /// Chooses the next song with the [NextTrackPicker] and queues it as next.
  /// Only runs once per loaded song, while at least 40 s remain.
  Future<void> _pickNext(int token) async {
    final cur = _current;
    if (cur == null || cur >= _queue.length) return;
    final curT = _queue[cur];
    final duration = _player.duration ?? curT.duration;
    if (duration - Duration(milliseconds: _lastPosMs) <=
        const Duration(seconds: 40)) {
      _pickToken = token; // too late: follow the queue
      return;
    }
    if (_nextUp.isNotEmpty) {
      _pickToken = token; // the user's Playing Next goes first
      return;
    }
    final a = await _lookupAnalysis(curT);
    if (a == null || token != _loadToken) return; // retried next attempt
    _pickToken = token;
    final queued = {for (final t in _queue) t.id};
    Track? pick;
    try {
      pick = await _picker.pick(current: curT, currentAnalysis: a);
    } catch (e) {
      Diagnostics.log('player', 'automix pick failed: $e');
    }
    if (pick == null || token != _loadToken || _current != cur) return;
    final next = _candidate(1, wrap: _repeat == RepeatMode.all);
    if (next != null && _queue[next].id == pick.id) return;
    final at = queued.contains(pick.id)
        ? _order.indexWhere((i) => _queue[i].id == pick!.id)
        : -1;
    final apos = _anchorPos();
    if (_nextUp.isEmpty && at > apos) {
      if (_shuffle) {
        // The song is already later in the shuffled play order: move that
        // entry up instead of queueing a second copy (AM-24).
        _movePlayOrder(at, apos + 1);
      } else {
        moveUpcoming(at - apos - 1, 0);
      }
    } else {
      playNext(pick);
    }
    _autoPicks.add(pick.id);
    Diagnostics.log('player', 'automix picked ${pick.id} to follow ${curT.id}');
    _emit();
  }

  /// How far ahead of the exit point a plan must be ready: the pre-roll, the
  /// deck's silent pre-start, and slack for preparing the deck.
  int _leadNeeded(TransitionPlan plan) =>
      plan.preRollMs + AutoMix.deckPreStartMs + 2500;

  bool _mixStale(_MixSession s) =>
      _mix != s || s.cancelled || s.token != _loadToken;

  /// Drops [s] without touching volumes or speed. With [fadeDeckMs] the deck
  /// is faded out through its gain and released afterwards.
  void _discardMix(_MixSession s, {int fadeDeckMs = 0}) {
    s.cancelled = true;
    s.startTimer?.cancel();
    s.startTimer = null;
    if (_mix == s) _mix = null;
    final voice = s.voice;
    s.voice = null;
    if (voice == null) return;
    if (fadeDeckMs > 0) {
      _fx(voice.playerId, [FxStep(FxParam.gain, 0, rampMs: fadeDeckMs)]);
      Timer(Duration(milliseconds: fadeDeckMs + 50), () {
        unawaited(voice.release().catchError((Object _) {}));
      });
    } else {
      unawaited(voice.release().catchError((Object _) {}));
    }
  }

  // ---- Effects ----

  final MixFxApi _mixFx;

  /// The last two transition types that started (the quick cut may not be
  /// used twice in three mixes).
  final List<TransitionType> _recentMixTypes = [];

  /// Whether the main player's stream format takes the effects. Unknown (no
  /// reading yet) counts as supported.
  Future<bool> _mainFxSupported() async {
    final id = _mainFxId;
    if (id == null) return true;
    try {
      return (await _mixFx.clock([id]))[id]?.fx ?? true;
    } catch (_) {
      return true;
    }
  }

  String? get _mainFxId {
    try {
      return _player.playerId;
    } catch (_) {
      return null; // a fake player without an id
    }
  }

  void _fx(String? id, List<FxStep> steps) {
    if (steps.isEmpty) return;
    unawaited(
      _mixFx.automate(id, steps).catchError((Object e) {
        Diagnostics.log('player', 'mix fx failed: $e');
      }),
    );
  }

  void _fxReset(String? id, int rampMs, {bool atNextTrack = false}) {
    unawaited(
      _mixFx.reset(id, rampMs: rampMs, atNextTrack: atNextTrack).catchError((
        Object e,
      ) {
        Diagnostics.log('player', 'mix fx reset failed: $e');
      }),
    );
  }

  void _fxAt(String? id, List<FxStep> steps, double atMs) {
    if (steps.isEmpty) return;
    unawaited(
      _mixFx.automateAt(id, steps, atMs).catchError((Object e) {
        Diagnostics.log('player', 'mix fx failed: $e');
      }),
    );
  }

  /// Position in the incoming song that stands for the outgoing song's
  /// position [outMs] (the deck runs at the plan's speed).
  static double _deckTime(TransitionPlan plan, num outMs) =>
      plan.inStartMs + (outMs - plan.outStartMs) * plan.speed;

  /// Sends the whole timeline at once: each batch and sound is keyed to the
  /// song position of its voice, and the native processor starts it on that
  /// exact sample (pauses and audio latency included).
  void _scheduleFx(_MixSession s) {
    final tl = s.timeline;
    final plan = s.plan;
    if (tl == null || plan == null) return;
    final main = _mainFxId;
    final deck = s.voice?.playerId;
    s.mainTouched = true;
    for (final b in tl.batches) {
      if (b.side == MixSide.out) {
        _fxAt(main, b.steps, b.atMs.toDouble());
      } else {
        _fxAt(deck, b.steps, _deckTime(plan, b.atMs));
      }
    }
    for (final c in tl.sounds) {
      unawaited(
        _mixFx
            .sfx(main, c.kind, c.atMs.toDouble(), c.lengthMs, c.gain)
            .catchError((Object e) {
              Diagnostics.log('player', 'mix sound failed: $e');
            }),
      );
    }
  }

  /// Shifts [followerId] (silent) until its heard position matches
  /// [expected] of the leader's, sample-exactly. Returns the last error in
  /// ms, or null when the positions could not be read (no native clock).
  /// The session ended, or the deck died: nothing left to line up (AM-18, a
  /// dead deck must not wait out the alignment rounds).
  bool _alignAbandoned(_MixSession s) =>
      _mix != s || s.cancelled || (s.voice?.failed ?? false);

  Future<double?> _align(
    _MixSession s,
    String? leaderId,
    String? followerId,
    double Function(double leaderPosMs) expected, {
    required String label,
    bool Function()? mayShift,
    double maxErrMs = 3000,
    double minShiftMs = 0,
  }) async {
    s.clockMissing = false;
    s.clockIdle = false;
    if (leaderId == null || followerId == null) return null;
    double? err;
    for (var round = 0; round < AutoMix.alignRounds; round++) {
      final c = await _mixFx.clock([leaderId, followerId]);
      if (_alignAbandoned(s)) return err;
      final a = c[leaderId], b = c[followerId];
      if (a == null || b == null) {
        s.clockMissing = true; // no native clock (or no such player yet)
        return err;
      }
      if (!a.playing || !b.playing) {
        s.clockIdle = true; // a player has not started yet: try again later
        return err;
      }
      err = b.posMs - expected(a.posMs);
      if (err.abs() <= AutoMix.alignToleranceMs || err.abs() <= minShiftMs) {
        break;
      }
      if (err.abs() > maxErrMs || (mayShift != null && !mayShift())) break;
      await _mixFx.shift(followerId, err);
      // A shift is only heard once the audio already buffered has played.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (_alignAbandoned(s)) return err;
    }
    Diagnostics.log(
      'player',
      'automix align ($label): ${err == null ? 'no clock' : '${err.toStringAsFixed(1)} ms off'}',
    );
    return err;
  }

  /// Lines the silent deck up with the main player before its entry.
  Future<void> _alignDeck(_MixSession s) async {
    final plan = s.plan!;
    // While the silent lead plays the deck's heard position reads 0, which is
    // not on the plan yet: wait until its content is out before comparing.
    await Future<void>.delayed(
      Duration(
        milliseconds:
            AutoMix.clockSettleMs + (s.silentLeadMs / plan.speed).round(),
      ),
    );
    if (_mix != s || s.cancelled) return;
    final err = await _align(
      s,
      _mainFxId,
      s.voice?.playerId,
      (mainPos) => _deckTime(plan, mainPos),
      label: 'deck',
      // Never once the deck can be heard: that would be a skip.
      mayShift: () => _lastPosMs < plan.outStartMs - 120,
    );
    s.aligned = err != null;
  }

  void _startMix(_MixSession s) {
    s.startTimer?.cancel();
    s.startTimer = null;
    s.state = _MixState.running;
    final plan = s.plan!;
    _recentMixTypes.add(plan.type);
    if (_recentMixTypes.length > 2) _recentMixTypes.removeAt(0);
    Diagnostics.log(
      'player',
      'automix start ${s.next.id} (${plan.type.name}) at $_lastPosMs ms '
          '(${_lastPosMs - s.deckStartOutMs} ms vs plan, entry in '
          '${plan.outStartMs - _lastPosMs} ms)',
    );
    final voice = s.voice!;
    // The deck is silent until its entry, so it can be moved freely now. It
    // should be heard at the planned content position for this moment:
    // silent lead (AM-07) when its entry is near the song start, and the
    // tick lateness (AM-08) when the exit point came late. Positive is
    // silence, negative drops input; same units as [_align].
    final shiftMs =
        s.deckStartInMs - _deckTime(plan, _lastPosMs + AutoMix.deckStartLeadMs);
    if (shiftMs.abs() > 15) {
      Diagnostics.log(
        'player',
        'automix deck shift ${shiftMs.round()} ms before start',
      );
      unawaited(
        _mixFx.shift(voice.playerId, shiftMs).catchError((Object _) {}),
      );
    }
    // The deck's effect gain is already 0; now it may take its normal volume.
    final dv = (s.deckGain * _sleepFactor).clamp(0.0, 1.0).toDouble();
    s.deckVolume = dv;
    unawaited(voice.setVolume(dv).catchError((Object _) {}));
    voice.play().catchError((Object e) {
      Diagnostics.log('player', 'automix deck failed: $e');
      if (_mix == s) _deckFailed(s);
    });
    unawaited(_alignDeck(s));
    _emit();
  }

  void _runMix(_MixSession s, int ms) {
    final plan = s.plan!;
    final voice = s.voice;
    if (voice == null) return;
    if (voice.failed) {
      _deckFailed(s);
      return;
    }
    final into = ms - plan.outStartMs;
    // Only the sleep timer still scales the deck's player volume.
    final dv = (s.deckGain * _sleepFactor).clamp(0.0, 1.0).toDouble();
    if ((dv - s.deckVolume).abs() >= 0.002) {
      s.deckVolume = dv;
      unawaited(voice.setVolume(dv).catchError((Object _) {}));
    }
    // Keep the deck on the plan: nudge its speed gently (glide, never seek).
    // The deck's position is an estimate for its first moments, so wait.
    var target = 1.0;
    if (s.aligned) {
      // Heard positions, read natively every few ticks.
      if (!s.clockBusy && ++s.clockTick % 5 == 0) unawaited(_readDrift(s));
      final d = s.driftMs;
      if (d != null) target = driftNudge(d);
    } else if (into >= AutoMix.driftSettleMs) {
      final planned = plan.inStartMs + into * plan.speed;
      target = driftNudge(voice.position.inMilliseconds - planned);
    }
    final step = (target - s.nudge).clamp(
      -AutoMix.nudgeSlewPerTick,
      AutoMix.nudgeSlewPerTick,
    );
    s.nudge += step.toDouble();
    final speed = plan.speed * _userSpeed * s.nudge;
    if ((speed - s.deckSpeed).abs() > 0.0005) {
      s.deckSpeed = speed;
      unawaited(voice.setSpeed(speed).catchError((Object _) {}));
    }
    if (into >= plan.mixMs) unawaited(_handoffMix(s));
  }

  Future<void> _readDrift(_MixSession s) async {
    final main = _mainFxId, deck = s.voice?.playerId, plan = s.plan;
    if (main == null || deck == null || plan == null) return;
    s.clockBusy = true;
    try {
      final c = await _mixFx.clock([main, deck]);
      final a = c[main], b = c[deck];
      if (a != null && b != null && a.playing && b.playing) {
        s.driftMs = b.posMs - _deckTime(plan, a.posMs);
      }
    } catch (_) {
    } finally {
      s.clockBusy = false;
    }
  }

  /// The deck died mid-mix: stop it and bring the outgoing song's effects
  /// back to neutral over 400 ms, so there is never dead air.
  void _deckFailed(_MixSession s) {
    final t = s.plan == null
        ? 0.0
        : ((_lastPosMs - s.plan!.outStartMs) / s.plan!.mixMs).clamp(0.0, 1.0);
    Diagnostics.log(
      'player',
      'automix deck failed at ${(t * 100).round()} % of the overlap: '
          'giving the outgoing song its volume back',
    );
    _mixGaveUpToken = s.token;
    _cancelMix('deck failed', 400, true);
  }

  /// Pause mid-overlap: the deck pauses with the main player and resumes with
  /// it, so the mix carries on where it was.
  void _pauseMix(_MixSession s) {
    if (s.paused) return;
    s.paused = true;
    Diagnostics.log('player', 'automix paused with the player');
    unawaited(s.voice?.pause().catchError((Object _) {}));
  }

  /// Waits while the deck is held with the player. False when the session
  /// ended meanwhile.
  Future<bool> _whileMixPaused(_MixSession s) async {
    while (s.paused && _mix == s && !s.cancelled) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return _mix == s && !s.cancelled;
  }

  void _resumeMix() {
    final s = _mix;
    if (s == null || !s.paused) return;
    s.paused = false;
    Diagnostics.log('player', 'automix resumed');
    unawaited(s.voice?.play().catchError((Object _) {}));
    if (s.state == _MixState.running) {
      unawaited(_realignAfterResume(s, ++s.resumeTick));
    }
  }

  /// The deck and the main player start through separate calls, so a resumed
  /// overlap can be a few ms apart, and the nudge corrects that only slowly.
  /// Once the players have settled, line the deck up again. A large error is
  /// left to the nudge: a big shift would be a skip in the audible overlap.
  Future<void> _realignAfterResume(_MixSession s, int tick) async {
    await Future<void>.delayed(
      const Duration(milliseconds: AutoMix.clockSettleMs),
    );
    if (_mix != s ||
        s.cancelled ||
        s.paused ||
        s.resumeTick != tick ||
        s.state != _MixState.running) {
      return;
    }
    final plan = s.plan;
    if (plan == null) return;
    await _align(
      s,
      _mainFxId,
      s.voice?.playerId,
      (mainPos) => _deckTime(plan, mainPos),
      label: 'resume',
      minShiftMs: mixResumeMinShiftMs,
      maxErrMs: 300,
    );
  }

  /// End of the overlap: the queue advances once and the main player takes
  /// the incoming song over from the deck's position (see
  /// [_applyMixHandoff]).
  Future<void> _handoffMix(_MixSession s) async {
    if (s.state != _MixState.running || _mix != s) return;
    s.state = _MixState.handoff;
    final plan = s.plan!;
    s.handoffState = s.timeline!.stateAt(
      MixSide.inn,
      _lastPosMs.clamp(plan.outStartMs, plan.outStartMs + plan.mixMs),
    );
    // Whatever is still scheduled on the main player belongs to the outgoing
    // song; it is about to play the incoming one.
    unawaited(_mixFx.clearScheduled(_mainFxId).catchError((Object _) {}));
    // Leaving the song through a mix, even mid-song, is a finished play and
    // not a skip.
    _recorder.completed();
    _userPicked = false;
    _current = s.nextIndex;
    await _loadCurrent(autoPlay: true, mixHandoff: s);
  }

  /// The deck's heard position in its song (native clock, sample-exact), or
  /// its estimated position without one.
  Future<int> _deckHeardMs(MixVoice voice) async {
    var at = voice.position.inMilliseconds;
    final id = voice.playerId;
    if (id != null) {
      try {
        final pos = (await _mixFx.clock([id]))[id]?.posMs;
        if (pos != null) at = pos.round();
      } catch (_) {}
    }
    return at;
  }

  /// Inside the hand-off load: gives the main player the deck's speed and
  /// loudness, and seeks it to where the deck will be once the seek is done.
  /// The main player's effect gain is 0 (the outgoing song faded out) and the
  /// deck is the only thing heard until [_mixCrossIn], so a second seek is
  /// inaudible.
  Future<void> _applyMixHandoff(_MixSession s) async {
    final voice = s.voice;
    final plan = s.plan;
    if (voice == null || plan == null || s.cancelled) return;
    _normFactor = _normalize ? s.normFactor : 1.0;
    try {
      _speedTouched = true;
      await _player.setSpeed(s.deckSpeed);
    } catch (e) {
      Diagnostics.log('player', 'automix speed failed: $e');
    }
    if (s.cancelled) return;
    final watch = Stopwatch()..start();
    var deckAt = await _deckHeardMs(voice);
    if (s.cancelled) return;
    // The deck plays [deckSpeed] song-ms per ms: the allowance is in song time.
    var at = deckAt + (AutoMix.handoffLatencyMs * s.deckSpeed).round();
    try {
      await _player.seek(Duration(milliseconds: at));
    } catch (e) {
      Diagnostics.log('player', 'automix seek failed: $e');
    }
    final seekMs = watch.elapsedMilliseconds;
    var reseeked = false;
    if (!s.cancelled && seekMs > AutoMix.handoffLatencyMs + 25) {
      // The seek took longer than the allowance, so the main player is now
      // behind the deck. Seek again with the measured delay.
      // The heard position again (not the estimate: it can be stale).
      deckAt = await _deckHeardMs(voice);
      if (s.cancelled) return;
      at = deckAt + (seekMs * s.deckSpeed).round();
      reseeked = true;
      try {
        await _player.seek(Duration(milliseconds: at));
      } catch (e) {
        Diagnostics.log('player', 'automix re-seek failed: $e');
      }
    }
    if (s.cancelled) return;
    Diagnostics.log(
      'player',
      'automix hand-off to ${s.next.id}: deck at $deckAt ms, main seeks to '
          '$at ms (seek took $seekMs ms${reseeked ? ', seeked twice' : ''}), '
          'speed ${s.deckSpeed.toStringAsFixed(4)}',
    );
    // The deck's current effect values, set at once while the main player is
    // still silent; the rest of the automation carries on from the tick.
    final st = s.handoffState ?? fxNeutral;
    _fx(_mainFxId, [
      const FxStep(FxParam.gain, 0),
      FxStep(FxParam.lowCutHz, st[FxParam.lowCutHz]!),
      FxStep(FxParam.highCutHz, st[FxParam.highCutHz]!),
      FxStep(FxParam.bassDb, st[FxParam.bassDb]!),
      FxStep(FxParam.echoWet, st[FxParam.echoWet]!),
    ]);
    s.mainTouched = true;
    // The incoming voice's automation still to come, now on the main player
    // (same song, same positions).
    final handoffAt = plan.outStartMs + plan.mixMs;
    var lastIn = 0.0;
    for (final b in s.timeline!.forSide(MixSide.inn)) {
      if (b.atMs <= handoffAt) continue;
      final at = _deckTime(plan, b.atMs);
      lastIn = max(lastIn, at);
      _fxAt(_mainFxId, b.steps, at);
    }
    _mixTrim = s.gain;
    _ramp = _MixRamp(
      plan,
      at,
      lastIn.round(),
      // The deck's actual speed (with its drift nudge), as a multiple of the
      // user's: the ease-back starts from it, not from the planned speed.
      s.deckSpeed / _userSpeed,
    );
    await _applyVolume().catchError((Object e) {
      Diagnostics.log('player', 'setVolume failed: $e');
    });
  }

  /// The quick deck-to-main crossfade after the hand-off, then the deck goes.
  /// Both play the same audio, so the gains sum to 1 (a linear crossfade) in
  /// small steps; the deck stays until the main player is really playing.
  Future<void> _mixCrossIn(_MixSession s) async {
    // The deck is what is heard until this crossfade, so a deck that dies
    // meanwhile must not leave silence until the timeouts run out (AM-18).
    bool deckDead() => s.voice?.failed ?? true;
    var waitUntil = DateTime.now().add(const Duration(seconds: 3));
    while (_mix == s &&
        !s.cancelled &&
        !deckDead() &&
        !(_player.playing &&
            _player.processingState == ProcessingState.ready)) {
      // Held with the player (a call, unplugged headphones): the wait does not
      // count, it restarts on resume.
      if (s.paused) {
        waitUntil = DateTime.now().add(const Duration(seconds: 3));
      } else if (!DateTime.now().isBefore(waitUntil)) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if (_mix != s || s.cancelled) return;
    if (deckDead()) {
      _giveMainBack(s);
      return;
    }
    // Line the main player up with the deck, sample-exactly, while it is
    // still silent: then the two copies overlap without any flam.
    await Future<void>.delayed(
      const Duration(milliseconds: AutoMix.clockSettleMs),
    );
    if (_mix != s || s.cancelled) return;
    if (deckDead()) {
      _giveMainBack(s);
      return;
    }
    // The deck keeps playing alone until the main player is on its position:
    // a crossfade between two copies that are not aligned is an audible skip.
    // Retried while a player is not reporting yet or the error is still large
    // (a slow seek); a native shift can correct several seconds.
    var alignUntil = DateTime.now().add(
      const Duration(milliseconds: AutoMix.handoffAlignMaxMs),
    );
    var reseeked = false;
    for (;;) {
      if (s.paused) {
        // Nothing to align against while held: the deadline restarts after.
        if (!await _whileMixPaused(s)) return;
        alignUntil = DateTime.now().add(
          const Duration(milliseconds: AutoMix.handoffAlignMaxMs),
        );
      }
      final err = await _align(
        s,
        s.voice?.playerId,
        _mainFxId,
        (deckPos) => deckPos,
        label: 'hand-off',
        maxErrMs: AutoMix.handoffAlignRangeMs,
      );
      if (_mix != s || s.cancelled) return;
      if (deckDead()) break;
      if (s.clockMissing) break; // no native clock: nothing to measure with
      if (err != null && err.abs() <= AutoMix.handoffAlignOkMs) break;
      if (err != null && err.abs() > AutoMix.handoffAlignRangeMs && !reseeked) {
        // Further off than a shift can correct: seek the main player to the
        // deck once, instead of polling a hopeless error (AM-19).
        reseeked = true;
        await _reseekMainToDeck(s);
        if (_mix != s || s.cancelled) return;
      }
      if (DateTime.now().isAfter(alignUntil)) {
        Diagnostics.log(
          'player',
          'automix hand-off: crossfading ${err?.toStringAsFixed(1)} ms off '
              '(alignment timed out)',
        );
        break;
      }
      // Pace the retries: each one is a platform clock read, so a player that
      // is not reporting yet must not be polled in a tight loop (AM-19).
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (_mix != s || s.cancelled) return;
    }
    if (deckDead()) {
      _giveMainBack(s);
      return;
    }
    // Never crossfade into a main player that is held.
    if (!await _whileMixPaused(s)) return;
    if (deckDead()) {
      _giveMainBack(s);
      return;
    }
    // Both play the same audio: a short linear crossfade on the effect gain,
    // sample-smooth in the native processor.
    final target = (s.handoffState ?? fxNeutral)[FxParam.gain]!;
    _fx(_mainFxId, [
      FxStep(FxParam.gain, target, rampMs: AutoMix.handoffFadeMs),
    ]);
    _fx(s.voice?.playerId, [
      const FxStep(FxParam.gain, 0, rampMs: AutoMix.handoffFadeMs),
    ]);
    await Future<void>.delayed(
      const Duration(milliseconds: AutoMix.handoffFadeMs + 30),
    );
    if (_mix != s || s.cancelled) return;
    _endCrossIn(s);
  }

  /// The deck died before the cross-in finished: the main player, which is
  /// still at effect gain 0, comes up over 150 ms and the deck is released, so
  /// the hand-off never leaves silence (AM-18).
  void _giveMainBack(_MixSession s) {
    Diagnostics.log(
      'player',
      'automix deck failed during the hand-off: the main player takes over',
    );
    final target = (s.handoffState ?? fxNeutral)[FxParam.gain]!;
    _fx(_mainFxId, [FxStep(FxParam.gain, target, rampMs: 150)]);
    _endCrossIn(s);
  }

  /// Seeks the (silent) main player to where the deck is heard, with the same
  /// allowance as the hand-off seek (AM-19).
  Future<void> _reseekMainToDeck(_MixSession s) async {
    final voice = s.voice;
    if (voice == null) return;
    final deckAt = await _deckHeardMs(voice);
    if (_mix != s || s.cancelled) return;
    final at = deckAt + (AutoMix.handoffLatencyMs * s.deckSpeed).round();
    Diagnostics.log(
      'player',
      'automix hand-off: main is out of range, seeking it to $at ms',
    );
    try {
      await _player.seek(Duration(milliseconds: at));
    } catch (e) {
      Diagnostics.log('player', 'automix re-seek failed: $e');
    }
  }

  /// The cross-in is over: the deck goes, and the eases start from the speed
  /// and level the deck had.
  void _endCrossIn(_MixSession s) {
    _discardMix(s);
    final ramp = _ramp;
    if (ramp != null) {
      // The eases start now, from the speed and level the deck had: nothing
      // moves while the two copies are being lined up and swapped.
      ramp.crossDone = true;
      ramp.startMs = _player.position.inMilliseconds;
    }
    Diagnostics.log(
      'player',
      'automix done: ${s.next.id} plays on its own from '
          '${_player.position.inMilliseconds} ms, speed '
          '${_player.speed.toStringAsFixed(3)} easing back over '
          '${s.plan?.rampBackMs} ms',
    );
    _emit();
  }

  /// After the hand-off: speed back to the user's over the ramp. The loudness
  /// trim stays (see [_mixTrim]).
  void _rampTick(int ms) {
    final r = _ramp;
    if (r == null) return;
    // Until the deck has handed over, the main player keeps the deck's speed
    // and level (see [_mixCrossIn]).
    if (!r.crossDone) return;
    final after = ms - r.startMs;
    if (after < 0) return;
    // Once the scheduled automation is over: neutral over two bars.
    if (ms > r.lastInMs + 100 && !r.resetSent) {
      r.resetSent = true;
      _fxReset(_mainFxId, r.resetMs);
    }
    final done = after >= r.durationMs;
    // The planned ease-back plus the deck's leftover drift nudge, which fades
    // out over the same time (no step where the deck's speed ends).
    final p0 = done ? 1.0 : after / r.durationMs;
    final off =
        (r.startSpeed - r.plan.speed) * (1 - (0.5 - 0.5 * cos(p0 * pi)));
    final speed = _userSpeed * (mixSpeedAfter(r.plan, after) + off);
    if ((speed - _player.speed).abs() > 0.001 || done) {
      unawaited(_player.setSpeed(speed).catchError((Object _) {}));
    }
    // The loudness trim is not eased: the incoming song reaches its final
    // level during the overlap and keeps it (a lift afterwards is heard as
    // the volume dipping and coming back up).
    if (done) {
      _ramp = null;
      _speedTouched = false;
    }
  }

  /// A queue edit, shuffle or repeat change: the plan survives only when the
  /// next track is still the same.
  void _mixQueueChanged() {
    final s = _mix;
    if (s == null || s.state == _MixState.handoff) return;
    if (s.state == _MixState.running) {
      // The incoming song already plays under the outgoing one: the overlap
      // finishes into it wherever it now sits in the queue (AM-22). Only a
      // removed song cancels it.
      final at = mixNextIndex(_queue.map((t) => t.id).toList(), s.next.id);
      if (at == null) {
        _cancelMix('queue, shuffle or repeat changed');
      } else {
        s.nextIndex = at;
      }
      return;
    }
    final idx = _repeat == RepeatMode.one
        ? null
        : _candidate(1, wrap: _repeat == RepeatMode.all);
    if (idx == null || idx >= _queue.length || _queue[idx].id != s.next.id) {
      _cancelMix('queue, shuffle or repeat changed');
    } else {
      s.nextIndex = idx;
    }
  }

  /// Cancels any mix: releases the deck, restores the main player's volume
  /// and speed. Safe to call at any time. [keepMainVolume] leaves the
  /// outgoing volume for the caller to ramp up.
  void _cancelMix([
    String reason = '',
    int resetMs = AutoMix.cancelResetMs,
    bool deckDead = false,
    bool newTrack = false,
  ]) {
    final s = _mix;
    final ramp = _ramp;
    _mix = null;
    _ramp = null;
    var wasMixing = false;
    var touchedMain = ramp != null;
    if (s != null) {
      wasMixing = s.state == _MixState.running || s.state == _MixState.handoff;
      touchedMain = touchedMain || wasMixing || s.mainTouched;
      if (s.state != _MixState.preparing) {
        Diagnostics.log(
          'player',
          'automix cancelled (${reason.isEmpty ? 'user action' : reason}) '
              'while ${s.state.name}',
        );
      }
      // An audible deck fades out through its gain; nothing jumps.
      _discardMix(s, fadeDeckMs: wasMixing && !deckDead ? resetMs : 0);
    }
    if (touchedMain) _fxReset(_mainFxId, resetMs, atNextTrack: newTrack);
    // The held loudness trim belongs to the playing song: only a new song
    // (see [_loadCurrent]) resets it, so cancelling a mix never steps the
    // level.
    if (_speedTouched) {
      _speedTouched = false;
      unawaited(_player.setSpeed(_userSpeed).catchError((Object _) {}));
    }
    if (wasMixing || ramp != null) _emit();
  }
}

/// [planned]: the plan is made but the deck is not created yet (AM-28).
enum _MixState { planned, preparing, ready, running, handoff }

/// One planned transition from the playing track into [next].
class _MixSession {
  _MixSession(this.token, this.next, this.nextIndex);

  /// The load this session belongs to.
  final int token;
  final Track next;
  int nextIndex;
  _MixState state = _MixState.preparing;
  TransitionPlan? plan;

  /// The deck is being created (set once, by [_mixTick]).
  bool deckLoading = false;

  /// The AutoMix settings this session was started with. A change makes the
  /// session stale (see [PlayerService._onFadeSettingChanged]).
  MixStyle style = MixStyle.dj;
  NextSongMode nextSong = NextSongMode.followQueue;
  MixVoice? voice;
  bool cancelled = false;

  /// The player was paused mid-overlap; the deck waits with it.
  bool paused = false;

  /// Counts the resumes, so only the latest one re-aligns the deck.
  int resumeTick = 0;
  Timer? startTimer;
  String summary = '';
  MixTimeline? timeline;

  /// Where the deck starts (incoming song) and when (outgoing song): ahead
  /// of the entry, silent, to be aligned first.
  double deckStartInMs = 0;
  int deckStartOutMs = 0;

  /// Incoming-song time the deck must stay silent before its first sample,
  /// when its entry is nearer the start of the song than the pre-start (0
  /// otherwise). Applied as a shift when the deck starts.
  double silentLeadMs = 0;

  /// The deck was aligned by heard positions; drift is then read natively.
  bool aligned = false;
  bool clockBusy = false;
  int clockTick = 0;
  double? driftMs;

  /// Set by [_align]: the native clock does not know a player / a player is
  /// not playing yet.
  bool clockMissing = false;
  bool clockIdle = false;

  /// Effects were sent to the main player (cancel resets them).
  bool mainTouched = false;

  /// The deck's effect values at the hand-off.
  Map<FxParam, double>? handoffState;

  /// Linear loudness trim of the incoming track (at most 1) that the main
  /// player takes over, easing back to 1.
  double gain = 1.0;

  /// Volume scale of the deck: the trim, or the song's normalization gain.
  double deckGain = 1.0;

  /// Normalization gain of the incoming song (1 without normalization).
  double normFactor = 1.0;
  double deckSpeed = 1.0;
  double deckVolume = -1;

  /// Smoothed drift nudge applied to the deck speed.
  double nudge = 1.0;
}

/// The speed and loudness ease-back after a hand-off.
class _MixRamp {
  _MixRamp(this.plan, this.startMs, this.lastInMs, [double? startSpeed])
    : startSpeed = startSpeed ?? plan.speed,
      resetMs = (plan.inBeatMs * 8).round().clamp(500, 8000),
      durationMs = plan.rampBackMs > 0 ? plan.rampBackMs : 15000;
  final TransitionPlan plan;

  /// Main-player position where the ramp starts (set when the deck has
  /// handed over).
  int startMs;

  /// The deck's speed at the hand-off, as a multiple of the user's speed.
  final double startSpeed;
  final int durationMs;

  /// Position of the last automation scheduled after the hand-off.
  final int lastInMs;

  /// Length of the final reset to neutral (two bars of the incoming song).
  final int resetMs;
  bool crossDone = false;
  bool resetSent = false;
}
