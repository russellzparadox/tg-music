import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/models/track.dart';
import '../data/library_repository.dart';
import 'td_client.dart';

/// Download state of one file, for progress indicators.
class DownloadProgress {
  final String trackId;
  final int downloaded;
  final int total;
  final bool completed;
  const DownloadProgress(
    this.trackId,
    this.downloaded,
    this.total, {
    this.completed = false,
  });
  double get fraction => total == 0 ? 0 : downloaded / total;
}

/// Thrown from ensureLocal when the download was cancelled with [cancel].
class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
  @override
  String toString() => 'Download cancelled';
}

/// One in-flight download, waiting for TDLib to report it finished.
class _Waiter {
  _Waiter(this.trackId, this.fileId, this.priority) {
    // Errors are delivered to the awaiting caller; this only marks them handled.
    completer.future.ignore();
  }

  final String trackId;
  int fileId;
  final int priority;
  final completer = Completer<td.File>();
  bool seenActive = false;
  DateTime lastActivity = DateTime.now();
}

/// Downloads track files through TDLib and enriches tags.
///
/// ensureLocal: if track.localPath exists on disk, return it; otherwise
/// DownloadFile(fileId, priority 32, synchronous: false) and wait for
/// updateFile with local.isDownloadingCompleted, reporting progress. If the
/// fileId is stale (error 400), re-fetch the message with GetMessage to get a
/// fresh file id. After download, read tags with audio_metadata_reader
/// (readMetadata(File, getImage: true)), save the first picture to
/// `<appSupport>/covers/<remoteUniqueId>.jpg`, and update the track's
/// album/genre/year/trackNumber/artist/title (only overwrite with non-empty
/// tag values), tagsRead = true, via repo.saveDownloadResult.
class DownloadService {
  DownloadService(this.client, this.repo);
  final TdClient client;
  final LibraryRepository repo;

  final _progress = StreamController<DownloadProgress>.broadcast();
  final _waiters = <String, _Waiter>{}; // by track id
  final _inFlight = <String, Future<Track>>{}; // by track id
  StreamSubscription<td.TdObject>? _sub;

  /// Call once after login; listens to updateFile.
  void start() {
    if (_sub != null) return;
    _sub = client.updates.listen((update) {
      if (update is td.UpdateFile) _onFile(update.file);
    });
  }

  Stream<DownloadProgress> get progress => _progress.stream;

  /// Returns the updated Track with a valid localPath.
  Future<Track> ensureLocal(Track track, {int priority = 32}) {
    if (_hasLocalFile(track)) return Future.value(track);
    // A second request for the same track joins the download already running.
    return _inFlight[track.id] ??= _download(track, priority: priority)
        .whenComplete(() => _inFlight.remove(track.id));
  }

  /// Cancels an in-flight download (CancelDownloadFile).
  Future<void> cancel(Track track) async {
    final waiter = _waiters[track.id];
    await client.send<td.Ok>(
      td.CancelDownloadFile(
        fileId: waiter?.fileId ?? track.fileId,
        onlyIfPending: false,
      ),
    );
    if (waiter != null && !waiter.completer.isCompleted) {
      waiter.completer.completeError(const _DownloadCancelled());
    }
  }

  /// Downloads and tags every track of [tracks] in the background, one at a time.
  Future<void> downloadAll(List<Track> tracks) async {
    for (final track in tracks) {
      try {
        // Low priority so a playing track is not starved by bulk downloads.
        await ensureLocal(track, priority: 8);
      } catch (_) {
        // A failed or cancelled track must not stop the rest of the queue.
      }
    }
  }

  /// Reads tags for downloaded tracks that have not been tagged yet.
  Future<void> readMissingTags() async {
    for (final track in await repo.tracksNeedingTags()) {
      final path = track.localPath;
      if (path == null || !File(path).existsSync()) continue;
      final updated = await _readTags(track, path);
      if (updated.tagsRead) await _saveTags(track.id, track.fileId, path, updated);
      // Let DB notifications and the UI run between tracks.
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<Track> _download(Track track, {int priority = 32}) async {
    final waiter = _Waiter(track.id, track.fileId, priority);
    _waiters[track.id] = waiter;
    Timer? watchdog;
    try {
      var current = track;
      try {
        await _requestDownload(waiter, priority);
      } on TdException catch (e) {
        if (e.code != 400) rethrow;
        // Stale file id: fetch the message again to get a fresh one.
        current = await _refreshFileId(track);
        waiter.fileId = current.fileId;
        await _requestDownload(waiter, priority);
      }
      // Fail a download that TDLib stopped reporting on, instead of hanging.
      watchdog = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!waiter.completer.isCompleted &&
            DateTime.now().difference(waiter.lastActivity) >
                const Duration(seconds: 90)) {
          waiter.completer.completeError(TimeoutException('Download stalled'));
        }
      });
      final done = await waiter.completer.future;
      final path = done.local.path;
      final total = _total(done);
      final updated = await _readTags(
        current.copyWith(fileId: done.id, localPath: path),
        path,
      );
      final saved = await _saveTags(track.id, done.id, path, updated);
      final result = saved ?? updated;
      _progress.add(DownloadProgress(track.id, total, total, completed: true));
      return result;
    } finally {
      watchdog?.cancel();
      _waiters.remove(track.id);
    }
  }

  /// Persists only the download and tag results, so favorite, play count and
  /// last played changed while the download ran are kept.
  Future<Track?> _saveTags(
    String trackId,
    int fileId,
    String path,
    Track updated,
  ) {
    return repo.saveDownloadResult(
      trackId,
      fileId: fileId,
      localPath: path,
      coverPath: updated.coverPath,
      tagsRead: updated.tagsRead ? true : null,
      title: updated.tagsRead ? updated.title : null,
      artist: updated.tagsRead ? updated.artist : null,
      album: updated.tagsRead ? updated.album : null,
      genre: updated.tagsRead ? updated.genre : null,
      year: updated.year,
      trackNumber: updated.trackNumber,
    );
  }

  Future<void> _requestDownload(_Waiter waiter, int priority) async {
    final file = await client.send<td.File>(
      td.DownloadFile(
        fileId: waiter.fileId,
        priority: priority,
        offset: 0,
        limit: 0,
        synchronous: false,
      ),
    );
    _apply(waiter, file);
  }

  Future<Track> _refreshFileId(Track track) async {
    final message = await client.send<td.Message>(
      td.GetMessage(chatId: track.chatId, messageId: track.messageId),
    );
    final content = message.content;
    final file = switch (content) {
      td.MessageAudio(:final audio) => audio.audio,
      td.MessageDocument(:final document) => document.document,
      _ => null,
    };
    if (file == null) {
      throw TdException(404, 'Message ${track.messageId} has no audio file');
    }
    return track.copyWith(fileId: file.id);
  }

  void _onFile(td.File file) {
    for (final entry in _waiters.entries) {
      if (entry.value.fileId == file.id) {
        _apply(entry.value, file);
      }
    }
  }

  /// Reports progress and settles the waiter once TDLib finishes or stops.
  void _apply(_Waiter waiter, td.File file) {
    waiter.lastActivity = DateTime.now();
    if (waiter.completer.isCompleted) return;
    final local = file.local;
    if (local.isDownloadingCompleted) {
      waiter.completer.complete(file);
      return;
    }
    if (local.isDownloadingActive) waiter.seenActive = true;
    if (waiter.seenActive && !local.isDownloadingActive) {
      // TDLib stopped without finishing: only happens after CancelDownloadFile.
      waiter.completer.completeError(const _DownloadCancelled());
      return;
    }
    _progress.add(
      DownloadProgress(waiter.trackId, local.downloadedSize, _total(file)),
    );
  }

  static int _total(td.File file) =>
      file.expectedSize > 0 ? file.expectedSize : file.size;

  static bool _hasLocalFile(Track track) {
    final path = track.localPath;
    return path != null && path.isNotEmpty && File(path).existsSync();
  }

  /// Reads tags from [path] and returns [track] with the non-empty ones applied.
  /// Returns [track] unchanged when the file has no readable tags.
  Future<Track> _readTags(Track track, String path) async {
    try {
      final meta = await Isolate.run(() => readMetadata(File(path), getImage: true));
      final coverPath = await _saveCover(track, meta);
      return track.copyWith(
        localPath: path,
        title: _nonEmpty(meta.title),
        artist: _nonEmpty(meta.artist),
        album: _nonEmpty(meta.album),
        genre: _firstNonEmpty(meta.genres),
        year: meta.year?.year,
        trackNumber: meta.trackNumber,
        coverPath: coverPath,
        tagsRead: true,
      );
    } catch (_) {
      return track.copyWith(localPath: path);
    }
  }

  static Future<String?> _saveCover(Track track, AudioMetadata meta) async {
    if (meta.pictures.isEmpty) return null;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'covers'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, '${track.remoteUniqueId}.jpg'));
    await file.writeAsBytes(meta.pictures.first.bytes);
    return file.path;
  }

  static String? _nonEmpty(String? s) {
    final t = s?.trim() ?? '';
    return t.isEmpty ? null : t;
  }

  static String? _firstNonEmpty(Iterable<String> values) {
    for (final v in values) {
      final t = _nonEmpty(v);
      if (t != null) return t;
    }
    return null;
  }
}
