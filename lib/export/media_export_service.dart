import '../data/export_dao.dart';
import '../core/models/track.dart';
import '../telegram/download_service.dart';

/// Progress of one "Save to phone" run (feature A).
class ExportProgress {
  const ExportProgress({
    required this.done,
    required this.total,
    this.currentTitle,
    this.saved = 0,
    this.skipped = 0,
    this.failed = 0,
    this.finished = false,
  });

  final int done;
  final int total;
  final String? currentTitle;
  final int saved;
  final int skipped;
  final int failed;
  final bool finished;
}

/// Copies downloaded tracks into the phone's Music folder via MediaStore
/// (feature A). Skeleton: the Wave 2 owner replaces the bodies.
class MediaExportService {
  MediaExportService(this.downloads, this.exports);
  final DownloadService downloads;
  final ExportDao exports;

  Stream<ExportProgress> exportTracks(
    List<Track> tracks, {
    bool downloadMissing = false,
  }) => const Stream.empty();

  /// Storage permission, needed only before Android 10.
  Future<bool> ensurePermission() async => true;
}
