import 'dart:async';

import '../core/diagnostics.dart';
import '../data/library_repository.dart';
import 'player_service.dart';
import 'queue_store.dart';

/// Keeps the play queue across app restarts: [restore] puts the saved queue
/// back (paused, nothing downloaded) at startup, and [start] saves later
/// changes. Structural changes are debounced so a burst of queue edits writes
/// once; the position is written only every [positionEvery] while playing, on
/// pause and on a track change, never on every position tick.
class QueuePersistence {
  QueuePersistence({
    required this.player,
    required this.store,
    required this.repo,
    this.debounce = const Duration(seconds: 1),
    this.positionEvery = const Duration(seconds: 10),
  });

  final PlayerService player;
  final QueueStore store;
  final LibraryRepository repo;
  final Duration debounce;
  final Duration positionEvery;

  StreamSubscription<PlayerSnapshot>? _sub;
  Timer? _saveTimer;
  Timer? _positionTimer;

  // Last seen state. Null structure means no snapshot seen yet.
  List<String>? _ids;
  int? _index;
  bool _shuffle = false;
  RepeatMode _repeat = RepeatMode.off;
  List<int> _order = const [];
  List<int> _next = const [];
  int? _anchor;
  String? _currentId;
  bool _playing = false;

  /// True once this session has seen a non-empty queue. Only then may an empty
  /// queue clear the store, so the empty startup queue never wipes the save.
  bool _seenNonEmpty = false;

  /// Puts the saved queue back, paused. Never throws: a failure must not block
  /// startup.
  Future<void> restore() async {
    try {
      final saved = store.load();
      if (saved == null || player.snapshot.queue.isNotEmpty) return;
      final sw = Stopwatch()..start();
      final tracks = await repo.tracksByIds(saved.ids);
      Diagnostics.log(
        'db',
        'queue restore: ${saved.ids.length} id(s) -> ${tracks.length} track(s) in ${sw.elapsedMilliseconds} ms',
      );
      if (tracks.isEmpty) {
        await store.clear();
        _log('saved queue has no tracks left; cleared');
        return;
      }
      // tracksByIds keeps the given order and drops unknown ids, so the
      // survivors before the saved index give the new index. If the current
      // track vanished, that lands on the nearest following survivor, else 0.
      final survivors = {for (final t in tracks) t.id};
      var index = 0;
      for (var i = 0; i < saved.index; i++) {
        if (survivors.contains(saved.ids[i])) index++;
      }
      final currentKept = survivors.contains(saved.ids[saved.index]);
      if (index >= tracks.length) index = 0;
      // Saved index -> index among the survivors, for the order lists.
      final remap = <int, int>{};
      var kept = 0;
      for (var i = 0; i < saved.ids.length; i++) {
        if (survivors.contains(saved.ids[i])) remap[i] = kept++;
      }
      List<int> mapped(List<int> l) => [
        for (final i in l)
          if (remap.containsKey(i)) remap[i]!,
      ];
      await player.restoreQueue(
        tracks,
        index: index,
        // The saved position belongs to the saved track only.
        position: currentKept ? saved.position : Duration.zero,
        shuffle: saved.shuffle,
        repeat: saved.repeat,
        order: saved.order == null ? null : mapped(saved.order!),
        nextUp: mapped(saved.next),
        anchor: saved.anchor == null ? null : remap[saved.anchor],
      );
      _log('restored ${tracks.length} tracks');
    } catch (e) {
      _log('restore failed: $e');
    }
  }

  /// Starts saving queue changes. Called after [restore] completes. Never
  /// throws: it runs from a startup callback where an error would go unhandled.
  void start() {
    if (_sub != null) return;
    try {
      // snapshots builds its first event inside listen(), where an error
      // escapes this try; reading it here first turns that into a log line.
      player.snapshot;
      _sub = player.snapshots.listen(
        _onSnapshot,
        onError: (Object e) {
          _log('snapshot error: $e');
        },
      );
    } catch (e) {
      _log('start failed: $e');
    }
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
    _positionTimer?.cancel();
    _positionTimer = null;
    // Flush a pending structural save so a quick edit before shutdown is kept.
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      _writeQueue();
    }
    _saveTimer = null;
  }

  void _onSnapshot(PlayerSnapshot s) {
    final ids = [for (final t in s.queue) t.id];
    final first = _ids == null;

    if (ids.isEmpty) {
      _saveTimer?.cancel();
      _stopPositionTimer();
      if (_seenNonEmpty) {
        _seenNonEmpty = false;
        unawaited(store.clear());
        _log('queue emptied; saved queue cleared');
      }
      _remember(s, ids);
      _playing = false;
      return;
    }
    _seenNonEmpty = true;

    final structureChanged =
        !first &&
        (!_sameIds(ids, _ids!) ||
            s.index != _index ||
            s.shuffle != _shuffle ||
            s.repeat != _repeat ||
            !_sameInts(s.playOrder, _order) ||
            !_sameInts(s.nextUp, _next) ||
            s.anchor != _anchor);
    final currentId = s.current?.id;
    final trackChanged = !first && currentId != _currentId;
    _remember(s, ids);

    if (structureChanged) _scheduleQueueSave();
    if (trackChanged) unawaited(store.savePosition(Duration.zero));

    if (s.playing && !_playing) {
      _positionTimer?.cancel();
      _positionTimer = Timer.periodic(positionEvery, (_) {
        unawaited(store.savePosition(player.snapshot.position));
      });
    } else if (!s.playing && _playing) {
      _stopPositionTimer();
      // A track change already wrote 0; the paused spot is the newer truth
      // only when the track stayed the same.
      if (!trackChanged) unawaited(store.savePosition(s.position));
    }
    _playing = s.playing;
  }

  void _remember(PlayerSnapshot s, List<String> ids) {
    _ids = ids;
    _index = s.index;
    _shuffle = s.shuffle;
    _repeat = s.repeat;
    _order = List.of(s.playOrder);
    _next = List.of(s.nextUp);
    _anchor = s.anchor;
    _currentId = s.current?.id;
  }

  void _scheduleQueueSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(debounce, _writeQueue);
  }

  void _writeQueue() {
    final ids = _ids;
    final index = _index;
    if (ids == null || ids.isEmpty || index == null) return;
    // Keep what is in the source order, in Playing Next or playing; a Playing
    // Next song that already played is dropped. Order lists are re-indexed
    // into the kept ids.
    final live = <int>{..._order, ..._next, index};
    final remap = <int, int>{};
    final kept = <String>[];
    for (var i = 0; i < ids.length; i++) {
      if (live.contains(i)) {
        remap[i] = kept.length;
        kept.add(ids[i]);
      }
    }
    unawaited(
      store.saveQueue(
        ids: kept,
        index: remap[index]!,
        shuffle: _shuffle,
        repeat: _repeat,
        order: [
          for (final i in _order)
            if (remap.containsKey(i)) remap[i]!,
        ],
        next: [
          for (final i in _next)
            if (remap.containsKey(i)) remap[i]!,
        ],
        anchor: _anchor == null ? null : remap[_anchor],
      ),
    );
  }

  static bool _sameInts(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _stopPositionTimer() {
    _positionTimer?.cancel();
    _positionTimer = null;
  }

  static bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static void _log(String msg) => Diagnostics.log('queue', msg);
}
