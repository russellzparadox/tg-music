import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/track.dart';
import '../data/library_repository.dart';
import '../player/player_service.dart';
import '../telegram/td_client.dart';

/// How much downloaded audio there is, in total and per chat (feature G).
class CacheStats {
  const CacheStats(this.totalBytes, this.trackCount, this.bytesByChat);
  final int totalBytes;
  final int trackCount;
  final Map<int, int> bytesByChat;
}

/// Deletes downloaded audio to free space and enforces the size limit
/// (feature G). Skeleton: the Wave 2 owner replaces the bodies.
class CacheManager {
  CacheManager(this.client, this.repo, this.prefs, this.player);
  final TdClient client;
  final LibraryRepository repo;
  final SharedPreferences prefs;
  final PlayerService player;

  Future<CacheStats> stats() async => const CacheStats(0, 0, {});

  /// Returns bytes freed.
  Future<int> clearAll() async => 0;
  Future<int> clearChat(int chatId) async => 0;
  Future<int> clearTrack(Track t) async => 0;

  /// 0 means unlimited.
  int get maxBytes => 0;
  Future<void> setMaxBytes(int bytes) async {}
  Future<int> enforceLimit() async => 0;
}
