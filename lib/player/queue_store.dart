import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics.dart';
import 'player_service.dart' show RepeatMode;

/// The queue as saved on the last change, for restoring it at startup.
class SavedQueue {
  final List<String> ids;
  final int index;
  final Duration position;
  final bool shuffle;
  final RepeatMode repeat;

  const SavedQueue({
    required this.ids,
    required this.index,
    required this.position,
    required this.shuffle,
    required this.repeat,
  });
}

/// Saves the queue in SharedPreferences, so it survives an app restart. Every
/// method swallows errors: a failed save must never break playback.
class QueueStore {
  QueueStore(this.prefs);

  final SharedPreferences prefs;

  static const idsKey = 'queue_ids'; // List<String>
  static const indexKey = 'queue_index'; // int, index into ids (logical order)
  static const positionKey = 'queue_position_ms';
  static const shuffleKey = 'queue_shuffle';
  static const repeatKey = 'queue_repeat'; // RepeatMode.index

  Future<void> saveQueue({
    required List<String> ids,
    required int index,
    required bool shuffle,
    required RepeatMode repeat,
  }) async {
    try {
      await prefs.setStringList(idsKey, ids);
      await prefs.setInt(indexKey, index);
      await prefs.setBool(shuffleKey, shuffle);
      await prefs.setInt(repeatKey, repeat.index);
    } catch (e) {
      _log('saveQueue failed: $e');
    }
  }

  Future<void> savePosition(Duration position) async {
    try {
      await prefs.setInt(positionKey, position.inMilliseconds);
    } catch (e) {
      _log('savePosition failed: $e');
    }
  }

  /// The saved queue, or null when none is saved. An out-of-range index
  /// clamps to 0; an unknown repeat index means off.
  SavedQueue? load() {
    try {
      final ids = prefs.getStringList(idsKey);
      if (ids == null || ids.isEmpty) return null;
      final rawIndex = prefs.getInt(indexKey) ?? 0;
      final index = rawIndex >= 0 && rawIndex < ids.length ? rawIndex : 0;
      final rawRepeat = prefs.getInt(repeatKey) ?? 0;
      final repeat = rawRepeat >= 0 && rawRepeat < RepeatMode.values.length
          ? RepeatMode.values[rawRepeat]
          : RepeatMode.off;
      return SavedQueue(
        ids: ids,
        index: index,
        position: Duration(milliseconds: prefs.getInt(positionKey) ?? 0),
        shuffle: prefs.getBool(shuffleKey) ?? false,
        repeat: repeat,
      );
    } catch (e) {
      _log('load failed: $e');
      return null;
    }
  }

  Future<void> clear() async {
    try {
      await prefs.remove(idsKey);
      await prefs.remove(indexKey);
      await prefs.remove(positionKey);
      await prefs.remove(shuffleKey);
      await prefs.remove(repeatKey);
    } catch (e) {
      _log('clear failed: $e');
    }
  }

  static void _log(String msg) => Diagnostics.log('queue', msg);
}
