import '../core/models/track.dart';
import 'library_repository.dart';

// Skeleton (P0a). Package A replaces the bodies.

/// Stats window. Spans 7, 30, 365 days; [all] is unbounded.
enum StatsPeriod { week, month, year, all }

class StatsSummary {
  final int plays;
  final int listenedMs;
  final int distinctSongs;
  const StatsSummary(this.plays, this.listenedMs, this.distinctSongs);
}

class TopSong {
  final Track track;
  final int plays;
  final int listenedMs;
  const TopSong(this.track, this.plays, this.listenedMs);
}

class TopArtist {
  final String artist;
  final int plays;
  final int listenedMs;
  final String? coverPath;
  const TopArtist(this.artist, this.plays, this.listenedMs, this.coverPath);
}

class TopChat {
  final int chatId;
  final String title;
  final int plays;
  final int listenedMs;
  const TopChat(this.chatId, this.title, this.plays, this.listenedMs);
}

class HistoryEntry {
  final int playId;
  final Track track;
  final DateTime playedAt;
  final int listenedMs;
  final bool completed;
  const HistoryEntry(
      this.playId, this.track, this.playedAt, this.listenedMs, this.completed);
}

class PlaysDao {
  PlaysDao(this.repo, {DateTime Function()? now});
  final LibraryRepository repo;

  Future<StatsSummary> summary(StatsPeriod p) async => const StatsSummary(0, 0, 0);
  Future<List<TopSong>> topSongs(StatsPeriod p, {int limit = 10}) async => const [];
  Future<List<TopArtist>> topArtists(StatsPeriod p, {int limit = 10}) async => const [];
  Future<List<TopChat>> topChats(StatsPeriod p, {int limit = 5}) async => const [];

  /// Newest first. [beforePlayId] pages: only rows with id < it.
  Future<List<HistoryEntry>> history({int limit = 100, int? beforePlayId}) async =>
      const [];
  Future<void> deletePlay(int playId) async {}
  Future<void> clearHistory() async {}
}
