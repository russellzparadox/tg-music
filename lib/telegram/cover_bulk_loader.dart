import 'dart:async';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import 'thumbnail_service.dart';

/// Snapshot of a bulk cover load. [done] counts songs settled (cover found,
/// or Telegram had none), out of [total] in the current pass.
class CoverLoadProgress {
  const CoverLoadProgress({
    this.done = 0,
    this.total = 0,
    this.running = false,
  });

  final int done;
  final int total;
  final bool running;
}

/// Requests the Telegram thumbnail for every visible song without a cover.
/// Work goes through [ThumbnailService] at low priority, so playback and
/// visible rows still get served first, and its own limit of parallel
/// requests applies.
class CoverBulkLoader {
  CoverBulkLoader({
    required Future<List<Track>> Function() tracksWithoutCover,
    required ThumbnailService thumbnails,
  }) : _fetch = tracksWithoutCover,
       _thumbs = thumbnails;

  final Future<List<Track>> Function() _fetch;
  final ThumbnailService _thumbs;

  final _changes = StreamController<CoverLoadProgress>.broadcast();
  var _current = const CoverLoadProgress();

  /// The run in progress, or null when idle. Concurrent calls share it.
  Future<void>? _active;

  /// Songs requested in the current pass and not yet settled.
  final _pending = <String>{};

  /// Bumped by [cancel] so a stale run stops publishing and looping.
  var _runId = 0;

  /// Set when [loadAll] is called during a run: songs synced meanwhile get
  /// another pass once this one ends.
  var _rerun = false;
  var _cancelled = false;

  /// Emits each progress change. Listeners get no replay; read [current].
  Stream<CoverLoadProgress> get progress => _changes.stream;
  CoverLoadProgress get current => _current;

  /// True when the last run ended because of [cancel].
  bool get wasCancelled => _cancelled;

  /// Fetches covers for every visible song that has none. Returns the running
  /// future when a run is already in progress. [retryFailed] forgets earlier
  /// failures first, so those songs are asked for again.
  Future<void> loadAll({bool retryFailed = false}) {
    final active = _active;
    if (active != null) {
      _rerun = true;
      return active;
    }
    if (retryFailed) _thumbs.clearFailures();
    _cancelled = false;
    final run = ++_runId;
    _emit(const CoverLoadProgress(running: true));
    final future = _run(run);
    _active = future;
    return future;
  }

  /// Stops the run: queued requests are dropped and requests on the wire
  /// finish but are not counted. A no-op when nothing is running.
  void cancel() {
    if (_active == null) return;
    _cancelled = true;
    _runId++;
    _rerun = false;
    for (final id in _pending) {
      _thumbs.cancel(id);
    }
    _pending.clear();
    _active = null;
    _emit(
      CoverLoadProgress(
        done: _current.done,
        total: _current.total,
        running: false,
      ),
    );
  }

  void dispose() {
    cancel();
    _changes.close();
  }

  Future<void> _run(int run) async {
    try {
      do {
        _rerun = false;
        await _pass(run);
      } while (_rerun && run == _runId);
    } catch (e) {
      Diagnostics.log('covers', 'bulk cover load failed: $e');
    } finally {
      if (run == _runId) {
        _active = null;
        _emit(
          CoverLoadProgress(
            done: _current.done,
            total: _current.total,
            running: false,
          ),
        );
      }
    }
  }

  Future<void> _pass(int run) async {
    final tracks = await _fetch();
    if (run != _runId) return;
    final total = tracks.length;
    var done = 0;
    _pending.clear();
    _emit(CoverLoadProgress(total: total, running: true));
    final waits = <Future<void>>[];
    for (final t in tracks) {
      _pending.add(t.id);
      waits.add(
        _thumbs.ensureThumb(t, priority: ThumbnailService.lowPriority).then((
          _,
        ) {
          if (run != _runId) return;
          _pending.remove(t.id);
          _emit(CoverLoadProgress(done: ++done, total: total, running: true));
        }),
      );
    }
    await Future.wait(waits);
  }

  void _emit(CoverLoadProgress p) {
    _current = p;
    if (!_changes.isClosed) _changes.add(p);
  }
}
