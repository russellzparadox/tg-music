import 'dart:async';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import 'lyrics_service.dart';

/// Looks lyrics up in the background for the playing track and the one after
/// it, so the lyrics screen finds them already stored.
///
/// Each track is asked at most once at a time and, after a lookup finishes
/// (found, missing or failed), not again for the rest of the session unless
/// it failed long enough ago ([retryAfter]). Failures such as being offline are
/// swallowed. The lookup goes through [LyricsService.lyricsFor], which reads
/// the database first, so a stored answer costs no network call.
class LyricsPrefetcher {
  LyricsPrefetcher({
    required this.lookup,
    required this.enabled,
    this.nextDelay = const Duration(seconds: 3),
    this.retryAfter = const Duration(minutes: 2),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Future<Lyrics?> Function(Track track) lookup;

  /// False while lyrics are switched off (no provider enabled).
  final bool Function() enabled;

  /// Pause before looking up the next track, so the playing one goes first
  /// and a quick skip does not start a lookup for nothing.
  final Duration nextDelay;
  final Duration retryAfter;
  final DateTime Function() _clock;

  final Set<String> _running = {};
  final Set<String> _done = {};
  final Map<String, DateTime> _failedAt = {};
  String? _wantedNext;

  /// Tracks a lookup has started for, in order (test hook).
  final List<String> started = [];

  /// Call whenever the playing or next track may have changed.
  void update({Track? current, Track? next}) {
    if (!enabled()) return;
    _wantedNext = next?.id;
    unawaited(_run(current, next));
  }

  Future<void> _run(Track? current, Track? next) async {
    if (current != null) await _fetch(current);
    if (next == null) return;
    if (nextDelay > Duration.zero) await Future<void>.delayed(nextDelay);
    // Skipped past, or switched off, while waiting.
    if (_wantedNext != next.id || !enabled()) return;
    await _fetch(next);
  }

  Future<void> _fetch(Track track) async {
    final id = track.id;
    if (_done.contains(id) || _running.contains(id)) return;
    final failed = _failedAt[id];
    if (failed != null && _clock().difference(failed) < retryAfter) return;
    _running.add(id);
    started.add(id);
    try {
      await lookup(track);
      _done.add(id);
      _failedAt.remove(id);
    } catch (e) {
      _failedAt[id] = _clock();
      Diagnostics.log('lyrics', 'prefetch failed for $id: $e');
    } finally {
      _running.remove(id);
    }
  }
}
