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
  }) : _isLocal = isLocal ?? _defaultIsLocal;

  final TrackAnalyzerApi analyzer;
  final TrackAnalysisDao dao;
  final bool Function(Track) _isLocal;

  static bool _defaultIsLocal(Track t) =>
      t.isDownloaded && isUsableAudioFile(t.localPath, t.fileSize);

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
            result = await analyzer.analyze(path);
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
