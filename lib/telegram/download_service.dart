import '../core/models/track.dart';
import '../data/library_repository.dart';
import 'td_client.dart';

/// Download state of one file, for progress indicators.
class DownloadProgress {
  final String trackId;
  final int downloaded;
  final int total;
  final bool completed;
  const DownloadProgress(this.trackId, this.downloaded, this.total,
      {this.completed = false});
  double get fraction => total == 0 ? 0 : downloaded / total;
}

/// Downloads track files through TDLib and enriches tags.
///
/// ensureLocal: if track.localPath exists on disk, return it; otherwise
/// DownloadFile(fileId, priority 32, synchronous: false) and wait for
/// updateFile with local.isDownloadingCompleted, reporting progress. If the
/// fileId is stale (error 400), re-fetch the message with GetMessage to get a
/// fresh file id. After download, read tags with audio_metadata_reader
/// (readMetadata(File, getImage: true)), save the first picture to
/// <appSupport>/covers/<remoteUniqueId>.jpg, and update the track's
/// album/genre/year/trackNumber/artist/title (only overwrite with non-empty
/// tag values), tagsRead = true, via repo.updateTrack.
class DownloadService {
  DownloadService(this.client, this.repo);
  final TdClient client;
  final LibraryRepository repo;

  /// Call once after login; listens to updateFile.
  void start() => throw UnimplementedError();

  Stream<DownloadProgress> get progress => throw UnimplementedError();

  /// Returns the updated Track with a valid localPath.
  Future<Track> ensureLocal(Track track) => throw UnimplementedError();

  /// Cancels an in-flight download (CancelDownloadFile).
  Future<void> cancel(Track track) => throw UnimplementedError();

  /// Downloads and tags every track of [tracks] in the background, one at a time.
  Future<void> downloadAll(List<Track> tracks) => throw UnimplementedError();

  /// Reads tags for downloaded tracks that have not been tagged yet.
  Future<void> readMissingTags() => throw UnimplementedError();
}
