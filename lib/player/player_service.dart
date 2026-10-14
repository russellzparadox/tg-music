import 'package:just_audio/just_audio.dart';

import '../core/models/track.dart';
import '../data/library_repository.dart';
import '../telegram/download_service.dart';

enum RepeatMode { off, all, one }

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
  const PlayerSnapshot({
    this.queue = const [],
    this.index,
    this.playing = false,
    this.buffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffle = false,
    this.repeat = RepeatMode.off,
  });
  Track? get current =>
      index != null && index! < queue.length ? queue[index!] : null;
}

/// Playback with a queue, built on just_audio + just_audio_background
/// (lock screen / notification controls via MediaItem tags, artUri from
/// coverPath).
///
/// Tracks may not be downloaded yet: before a track plays, call
/// DownloadService.ensureLocal and swap in an AudioSource.file. Keep it
/// simple and robust: hold the logical queue in Dart, and give just_audio
/// one source at a time (current track), prefetching the next track's
/// download while the current one plays. Shuffle/repeat are handled here,
/// not by just_audio. Calls repo.markPlayed when a track starts.
class PlayerService {
  PlayerService(this.downloads, this.repo, {AudioPlayer? player});
  final DownloadService downloads;
  final LibraryRepository repo;

  Stream<PlayerSnapshot> get snapshots => throw UnimplementedError();
  PlayerSnapshot get snapshot => throw UnimplementedError();

  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) =>
      throw UnimplementedError();
  Future<void> play() => throw UnimplementedError();
  Future<void> pause() => throw UnimplementedError();
  Future<void> togglePlay() => throw UnimplementedError();
  Future<void> next() => throw UnimplementedError();
  Future<void> previous() => throw UnimplementedError(); // restarts if >3s in
  Future<void> seek(Duration position) => throw UnimplementedError();
  Future<void> skipTo(int index) => throw UnimplementedError();
  void setShuffle(bool on) => throw UnimplementedError();
  void cycleRepeat() => throw UnimplementedError();
  void playNext(Track track) => throw UnimplementedError();
  void addToQueue(Track track) => throw UnimplementedError();
  void removeFromQueue(int index) => throw UnimplementedError();
  void moveInQueue(int from, int to) => throw UnimplementedError();
  Future<void> dispose() => throw UnimplementedError();
}
