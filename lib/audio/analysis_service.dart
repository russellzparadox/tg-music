import 'dart:async';
import 'dart:collection';

import '../core/audio_path.dart';
import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/track_analysis_dao.dart';
import 'analysis_channel.dart';
import 'track_analysis.dart';

/// Lazy AutoMix analysis of local songs. One analysis runs at a time.
///
/// [analysisFor] is for a song that is needed soon: it jumps ahead of the
/// background queue. [prefetch] queues upcoming songs behind everything else
/// and never waits. Results are cached in [TrackAnalysisDao] and reused while
/// their version is current. Songs that are not on disk, or fail to analyze,
/// give null (a failure is not retried until the app restarts).
class AnalysisService {
  AnalysisService({
    required this.analyzer,
    required this.dao,
    bool Function(Track track)? isLocal,
    this.tracksByIds,
    this.downloadedTracks,
    this.analyzeTimeout = const Duration(seconds: 60),
  }) : _isLocal = isLocal ?? _defaultIsLocal;

  final TrackAnalyzerApi analyzer;
  final TrackAnalysisDao dao;
  final bool Function(Track) _isLocal;

  /// Resolves track ids to tracks (for [analyzedLibrary]).
  final Future<List<Track>> Function(Iterable<String> ids)? tracksByIds;

  /// Lists downloaded tracks (for [backgroundTick]).
  final Future<List<Track>> Function()? downloadedTracks;

  /// How long one analysis may take. A stuck decode counts as a failure, so
  /// the queue moves on instead of stalling every later song.
  final Duration analyzeTimeout;

  /// Whether background work must wait (AutoMix is mixing, or about to). The
  /// tick then does nothing and the timer keeps running.
  bool Function()? isBusy;
  Timer? _timer;

  String? _libraryGen;
  Map<String, TrackAnalysis> _library = const {};

  static bool _defaultIsLocal(Track t) =>
      t.isDownloaded && isUsableAudioFile(t.localPath, t.expectedLocalSize);

  final Queue<_Job> _queue = Queue<_Job>();
  final Map<String, _Job> _jobs = {};
  final Set<String> _failed = {};
  bool _running = false;

  /// Jobs waiting or running (for tests and diagnostics).
  int get pending => _jobs.length;

  /// The analysis of [track], from the cache when current, otherwise computed
  /// now. Null when the song is not a usable local file or analysis failed.
  Future<TrackAnalysis?> analysisFor(Track track) async {
    if (!_isLocal(track)) return null;
    final cached = await _cached(track.id);
    if (cached != null) return cached;
    if (_failed.contains(track.id)) return null;
    return _enqueue(track, urgent: true).completer.future;
  }

  /// Queues [tracks] (in order) for background analysis. Non-local songs and
  /// ones already analyzed are skipped.
  void prefetch(List<Track> tracks) {
    for (final t in tracks) {
      if (!_isLocal(t) || _failed.contains(t.id) || _jobs.containsKey(t.id)) {
        continue;
      }
      unawaited(_prefetchOne(t));
    }
  }

  Future<void> _prefetchOne(Track t) async {
    try {
      if (await _cached(t.id) != null) return;
      if (_jobs.containsKey(t.id)) return;
      _enqueue(t, urgent: false);
    } catch (e) {
      Diagnostics.log('analysis', 'prefetch failed for ${t.id}: $e');
    }
  }

  /// Every local song that has a current analysis: the pool AutoMix can pick
  /// from. Empty when [tracksByIds] was not given.
  Future<List<(Track, TrackAnalysis)>> analyzedLibrary() async {
    final lookup = tracksByIds;
    if (lookup == null) return const [];
    // Decoding every stored row is costly; reuse the last result until the
    // table changes (see TrackAnalysisDao.generation).
    final gen = await dao.generation();
    if (gen != _libraryGen) {
      _library = await dao.allCurrent();
      _libraryGen = gen;
    }
    final all = _library;
    if (all.isEmpty) return const [];
    final tracks = await lookup(all.keys);
    return [
      for (final t in tracks)
        if (all[t.id] != null && _isLocal(t)) (t, all[t.id]!),
    ];
  }

  /// One background step: when nothing is queued, queues up to [batch]
  /// downloaded songs that lack a current analysis. Returns how many.
  Future<int> backgroundTick({int batch = 2}) async {
    final list = downloadedTracks;
    if (list == null || _queue.isNotEmpty || _running) return 0;
    if (isBusy?.call() ?? false) return 0;
    try {
      final done = await dao.analyzedIds();
      final todo = <Track>[];
      for (final t in await list()) {
        if (todo.length >= batch) break;
        if (done.contains(t.id) || _failed.contains(t.id) || !_isLocal(t)) {
          continue;
        }
        todo.add(t);
      }
      // Nothing left to analyse: the timer stops until the library changes
      // (the app calls [startBackground] again then).
      if (todo.isEmpty) stopBackground();
      prefetch(todo);
      return todo.length;
    } catch (e) {
      Diagnostics.log('analysis', 'background tick failed: $e');
      return 0;
    }
  }

  /// Starts the idle loop: a [backgroundTick] every [interval] (and soon after
  /// the call). Safe to call twice.
  void startBackground({Duration interval = const Duration(seconds: 20)}) {
    if (_timer != null) return;
    _timer = Timer.periodic(interval, (_) => unawaited(backgroundTick()));
    unawaited(Future<void>.delayed(const Duration(seconds: 5), backgroundTick));
  }

  /// Stops the idle loop. [startBackground] starts it again.
  void stopBackground() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => stopBackground();

  Future<TrackAnalysis?> _cached(String id) async {
    try {
      final stored = await dao.get(id);
      if (stored != null && stored.version >= TrackAnalysis.currentVersion) {
        return stored;
      }
    } catch (e) {
      Diagnostics.log('analysis', 'cache read failed for $id: $e');
    }
    return null;
  }

  _Job _enqueue(Track track, {required bool urgent}) {
    final existing = _jobs[track.id];
    if (existing != null) {
      if (urgent && _queue.remove(existing)) _queue.addFirst(existing);
      return existing;
    }
    final job = _Job(track);
    _jobs[track.id] = job;
    urgent ? _queue.addFirst(job) : _queue.addLast(job);
    unawaited(_pump());
    return job;
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeFirst();
        TrackAnalysis? result;
        try {
          final path = job.track.localPath;
          if (path != null && _isLocal(job.track)) {
            result = await analyzer.analyze(path).timeout(analyzeTimeout);
          }
          if (result != null) {
            await dao.put(job.track.id, result);
          } else {
            _failed.add(job.track.id);
          }
        } catch (e) {
          _failed.add(job.track.id);
          Diagnostics.log('analysis', 'failed for ${job.track.id}: $e');
        }
        _jobs.remove(job.track.id);
        job.completer.complete(result);
      }
    } finally {
      _running = false;
    }
  }
}

class _Job {
  _Job(this.track);
  final Track track;
  final Completer<TrackAnalysis?> completer = Completer<TrackAnalysis?>();
}
