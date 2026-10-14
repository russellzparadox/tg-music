import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../core/text.dart';
import '../data/library_repository.dart';
import 'td_client.dart';

/// Download state of one file, for progress indicators.
class DownloadProgress {
  final String trackId;
  final int downloaded;
  final int total;
  /// True when the download is no longer running: finished, failed, cancelled
  /// or stopped. Listeners drop the track's progress on this event.
  final bool completed;

  /// TDLib file id. Tracks that share a file (the same audio posted in two
  /// chats) get the same progress, so rows are matched on this id.
  final int fileId;
  const DownloadProgress(
    this.trackId,
    this.downloaded,
    this.total, {
    this.completed = false,
    this.fileId = 0,
  });
  double get fraction =>
      total <= 0 ? 0 : (downloaded / total).clamp(0.0, 1.0).toDouble();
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

const _tagTimeout = Duration(seconds: 15);
const _stallTimeout = Duration(seconds: 90);
/// How long a streamed range may wait for TDLib to deliver bytes.
const _streamStallTimeout = Duration(seconds: 30);

/// Top-level so the isolate closure captures nothing but the path.
AudioMetadata _readMetadataSync(String path) =>
    readMetadata(File(path), getImage: true);

/// Streams bytes [start, end) of a file that TDLib may still be downloading.
///
/// Each step asks [prefixSize] how many contiguous bytes are downloaded from
/// the current position. Available bytes (at most [chunkSize]) are read from
/// the file at [path] and yielded. When none are available, the loop waits for
/// the next event on [fileUpdates] or [pollInterval], whichever comes first.
/// If no bytes arrive for [stallTimeout], the stream fails with a
/// TimeoutException. The file is closed when the stream ends or is cancelled.
///
/// Every wait, read and stall is written to [Diagnostics] under 'stream'.
Stream<List<int>> readFileRange({
  required int start,
  required int end,
  required Future<int> Function(int offset) prefixSize,
  required Future<String> Function() path,
  required Stream<void> fileUpdates,
  String label = '',
  Duration stallTimeout = _streamStallTimeout,
  Duration pollInterval = const Duration(milliseconds: 250),
  int chunkSize = 256 * 1024,
}) async* {
  var pos = start;
  RandomAccessFile? file;
  Completer<void>? wake;
  final updates = fileUpdates.listen((_) {
    final w = wake;
    if (w != null && !w.isCompleted) w.complete();
  });
  final stall = Stopwatch();
  var waiting = false;
  try {
    while (pos < end) {
      // Created before the prefix check, so an update that arrives during the
      // check still wakes the wait below.
      final signal = Completer<void>();
      wake = signal;
      final available = await prefixSize(pos);
      if (available > 0) {
        file ??= await File(await path()).open();
        final n = min(min(available, chunkSize), end - pos);
        await file.setPosition(pos);
        final bytes = await file.read(n);
        if (bytes.isNotEmpty) {
          if (waiting) {
            Diagnostics.log(
              'stream',
              '$label data resumed at $pos after ${stall.elapsedMilliseconds} ms',
            );
            waiting = false;
            stall.stop();
            stall.reset();
          }
          Diagnostics.log(
            'stream',
            '$label yield ${bytes.length} bytes at $pos '
                '(prefix $available, range end $end)',
          );
          pos += bytes.length;
          yield bytes;
          continue;
        }
      }
      if (waiting && stall.elapsed > stallTimeout) {
        Diagnostics.log(
          'stream',
          '$label stalled at $pos: no data for ${stallTimeout.inSeconds} s',
        );
        throw TimeoutException('Stream stalled', stallTimeout);
      }
      if (!waiting) {
        waiting = true;
        stall
          ..reset()
          ..start();
        Diagnostics.log(
          'stream',
          '$label waiting for data at $pos (prefix $available)',
        );
      }
      await signal.future.timeout(pollInterval, onTimeout: () {});
    }
  } catch (e) {
    Diagnostics.log('stream', '$label failed at $pos: $e');
    rethrow;
  } finally {
    await updates.cancel();
    await file?.close();
    Diagnostics.log('stream', '$label range $start-$end closed at $pos');
  }
}

/// A TDLib download started for playback. TelegramAudioSource reads from it.
class _Stream {
  _Stream(this.track, this.fileId);
  final Track track;
  int fileId;
  /// Local path reported by TDLib; empty until TDLib creates the file.
  String path = '';
  /// True once TDLib reported the whole file. Later updates are ignored.
  bool done = false;
}

/// Downloads track files through TDLib and enriches tags.
///
/// ensureLocal: if track.localPath exists on disk, return it; otherwise
/// DownloadFile(fileId, priority 32, synchronous: false) and wait for
/// updateFile with local.isDownloadingCompleted, reporting progress. If the
/// fileId is stale (error 400), re-fetch the message with GetMessage to get a
/// fresh file id. Once the file is downloaded, its localPath is saved and
/// returned at once; tags (album/genre/year/trackNumber/artist/title, cover
/// picture saved to `<appSupport>/covers/<remoteUniqueId>.jpg`) are read in the
/// background, so a slow or broken file never delays playback.
///
/// Every step is written to [Diagnostics].
class DownloadService {
  DownloadService(this.client, this.repo);
  final TdClient client;
  final LibraryRepository repo;

  final _progress = StreamController<DownloadProgress>.broadcast();
  final _waiters = <String, _Waiter>{}; // by track id
  /// Last (downloaded, total) emitted per track, so the waiter and the
  /// streaming path reporting the same TDLib update emit one event only.
  final _lastReported = <String, (int, int)>{};
  /// Last progress decile logged per track: one log line per 10%.
  final _lastDecile = <String, int>{};
  final _inFlight = <String, Future<Track>>{}; // by track id
  final _streams = <String, _Stream>{}; // playback streams, by track id
  /// Every updateFile, for the range readers waiting on new bytes.
  final _fileUpdates = StreamController<td.File>.broadcast();
  StreamSubscription<td.TdObject>? _sub;

  /// Call once after login; listens to updateFile.
  void start() {
    if (_sub != null) return;
    _sub = client.updates.listen((update) {
      if (update is td.UpdateFile) _onFile(update.file);
    });
  }

  Stream<DownloadProgress> get progress => _progress.stream;

  /// Emits one progress event for [trackId]; an identical consecutive event
  /// is dropped. [ended] clears the track's progress in listeners.
  void _report(
    String trackId,
    int fileId,
    int downloaded,
    int total, {
    bool ended = false,
  }) {
    if (ended) {
      _lastReported.remove(trackId);
      _lastDecile.remove(trackId);
    } else {
      final key = (downloaded, total);
      if (_lastReported[trackId] == key) return;
      _lastReported[trackId] = key;
      _lastDecile[trackId] =
          _logProgress(trackId, _lastDecile[trackId] ?? -1, downloaded, total);
    }
    _progress.add(DownloadProgress(
      trackId,
      downloaded,
      total,
      completed: ended,
      fileId: fileId,
    ));
  }

  /// Returns the updated Track with a valid localPath.
  Future<Track> ensureLocal(Track track, {int priority = 32}) {
    if (_hasLocalFile(track)) {
      Diagnostics.log('download', 'ensureLocal ${track.id}: already on disk');
      return Future.value(track);
    }
    // A second request for the same track joins the download already running.
    final running = _inFlight[track.id];
    if (running != null) {
      Diagnostics.log('download', 'ensureLocal ${track.id}: joining running download');
      return running;
    }
    Diagnostics.log(
      'download',
      'ensureLocal start ${track.id} fileId=${track.fileId} '
          'size=${track.fileSize} priority=$priority file=${track.fileName}',
    );
    // The callback must be a block: `() => _inFlight.remove(id)` returns the
    // very future whenComplete is building, and whenComplete waits for a
    // Future its callback returns, so the future would wait for itself and
    // never complete (the build-7 "playback never starts" hang).
    final future = _download(track, priority: priority).whenComplete(() {
      _inFlight.remove(track.id);
    });
    _inFlight[track.id] = future;
    return future;
  }

  /// Starts TDLib's download of [track] at [offset], so bytes from that
  /// position arrive first (a seek moves the download window). Returns TDLib's
  /// file state at once, without waiting for the download. A stale file id
  /// (error 400) is refreshed with GetMessage, as in [ensureLocal].
  Future<td.File> startStreaming(Track track, {required int offset}) async {
    final existing = _streams[track.id];
    final reuse = existing != null && !existing.done ? existing : null;
    var fileId = reuse?.fileId ?? track.fileId;
    td.File file;
    try {
      file = await _streamDownload(fileId, offset);
    } on TdException catch (e) {
      if (e.code != 400) rethrow;
      Diagnostics.log('stream', 'stale fileId $fileId for ${track.id} ($e); refreshing');
      final fresh = await _refreshFileId(track);
      fileId = fresh.fileId;
      Diagnostics.log('stream', 'stale-file refresh ${track.id}: fileId now $fileId');
      file = await _streamDownload(fileId, offset);
    }
    final state = reuse ?? _Stream(track, fileId);
    state.fileId = fileId;
    _streams[track.id] = state;
    _onStreamFile(state, file);
    return file;
  }

  /// Bytes [start, end) of the file started by [startStreaming] for [track].
  /// Waits for TDLib to download them. See [readFileRange].
  Stream<List<int>> readRange(Track track, int start, int end) {
    final state = _streams[track.id];
    if (state == null) {
      return Stream.error(
        StateError('no stream for ${track.id}; call startStreaming first'),
      );
    }
    final fileId = state.fileId;
    return readFileRange(
      start: start,
      end: end,
      prefixSize: (offset) => _prefixSize(fileId, offset),
      path: () => _awaitStreamPath(state),
      fileUpdates: _fileUpdates.stream
          .where((f) => f.id == fileId)
          .map<void>((_) {}),
      label: track.id,
    );
  }

  /// Cancels an in-flight download (CancelDownloadFile).
  Future<void> cancel(Track track) async {
    final waiter = _waiters[track.id];
    Diagnostics.log('download', 'cancel ${track.id} fileId=${waiter?.fileId ?? track.fileId}');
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
    final tracks = await repo.tracksNeedingTags();
    Diagnostics.log('tags', 'readMissingTags: ${tracks.length} track(s)');
    for (final track in tracks) {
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
        Diagnostics.log('download', 'stale fileId ${waiter.fileId} for ${track.id} ($e); refreshing');
        current = await _refreshFileId(track);
        waiter.fileId = current.fileId;
        Diagnostics.log('download', 'stale-file refresh ${track.id}: fileId now ${current.fileId}');
        await _requestDownload(waiter, priority);
      }
      // Fail a download that TDLib stopped reporting on, instead of hanging.
      watchdog = Timer.periodic(const Duration(seconds: 15), (_) {
        if (waiter.completer.isCompleted) return;
        final idle = DateTime.now().difference(waiter.lastActivity);
        if (idle > _stallTimeout) {
          Diagnostics.log(
            'download',
            'watchdog: ${track.id} had no TDLib update for ${idle.inSeconds}s; failing',
          );
          waiter.completer.completeError(TimeoutException('Download stalled'));
        }
      });
      final done = await waiter.completer.future;
      final path = done.local.path;
      if (path.isEmpty) {
        throw StateError('TDLib finished the download without a file path');
      }
      Diagnostics.log(
        'download',
        'complete ${track.id} path=$path bytes=${_total(done)}',
      );
      return await _saveCompleted(current, done, path);
    } catch (e) {
      if (e is _DownloadCancelled) {
        Diagnostics.log('download', 'cancelled ${track.id}');
      } else {
        Diagnostics.log('download', 'failed ${track.id}: $e');
      }
      rethrow;
    } finally {
      watchdog?.cancel();
      _waiters.remove(track.id);
      // Failed or cancelled: clear the percent. After success _saveCompleted
      // already reported the end, and this duplicate is harmless.
      _report(track.id, waiter.fileId, 0, 0, ended: true);
    }
  }

  /// Saves the path of a finished download, reports it complete and reads its
  /// tags in the background, so playback never waits on tags.
  Future<Track> _saveCompleted(Track current, td.File done, String path) async {
    final total = _total(done);
    var saved = current.copyWith(fileId: done.id, localPath: path);
    try {
      saved = await repo.saveDownloadResult(
            current.id,
            fileId: done.id,
            localPath: path,
          ) ??
          saved;
    } catch (e) {
      Diagnostics.log('download', 'saving download result failed for ${current.id}: $e');
    }
    _report(current.id, done.id, total, total, ended: true);
    unawaited(_tagInBackground(saved, done.id, path));
    return saved;
  }

  Future<td.File> _streamDownload(int fileId, int offset) async {
    Diagnostics.log('stream', 'DownloadFile fileId=$fileId offset=$offset priority=32');
    final file = await client.send<td.File>(
      td.DownloadFile(
        fileId: fileId,
        priority: 32,
        offset: offset,
        limit: 0,
        synchronous: false,
      ),
    );
    final local = file.local;
    Diagnostics.log(
      'stream',
      'DownloadFile response fileId=${file.id} offset=$offset '
          'path=${local.path.isEmpty ? '(none)' : local.path} '
          'prefix=${local.downloadedPrefixSize} downloaded=${local.downloadedSize} '
          'expected=${_total(file)} active=${local.isDownloadingActive} '
          'completed=${local.isDownloadingCompleted}',
    );
    return file;
  }

  Future<int> _prefixSize(int fileId, int offset) async {
    final result = await client.send<td.FileDownloadedPrefixSize>(
      td.GetFileDownloadedPrefixSize(fileId: fileId, offset: offset),
    );
    return result.size;
  }

  /// The local path of a streamed file, once TDLib has reported one.
  Future<String> _awaitStreamPath(_Stream state) async {
    final deadline = DateTime.now().add(_streamStallTimeout);
    while (state.path.isEmpty) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('TDLib did not report a file path');
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return state.path;
  }

  /// Reads tags for a downloaded track and saves them. Never throws.
  Future<void> _tagInBackground(Track track, int fileId, String path) async {
    try {
      final updated = await _readTags(track.copyWith(fileId: fileId), path);
      if (updated.tagsRead) {
        await _saveTags(track.id, fileId, path, updated);
      }
    } catch (e) {
      Diagnostics.log('tags', 'background tagging failed for ${track.id}: $e');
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
    Diagnostics.log('download', 'DownloadFile fileId=${waiter.fileId} priority=$priority');
    final file = await client.send<td.File>(
      td.DownloadFile(
        fileId: waiter.fileId,
        priority: priority,
        offset: 0,
        limit: 0,
        synchronous: false,
      ),
    );
    final local = file.local;
    Diagnostics.log(
      'download',
      'DownloadFile response id=${file.id} local.path=${local.path} '
          'isDownloadingCompleted=${local.isDownloadingCompleted} '
          'isDownloadingActive=${local.isDownloadingActive} '
          'downloadedSize=${local.downloadedSize} '
          'expectedSize=${file.expectedSize} size=${file.size}',
    );
    _apply(waiter, file);
  }

  Future<Track> _refreshFileId(Track track) async {
    Diagnostics.log('download', 'GetMessage chat=${track.chatId} message=${track.messageId}');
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
    for (final state in _streams.values.toList()) {
      if (state.fileId == file.id) _onStreamFile(state, file);
    }
    _fileUpdates.add(file);
  }

  /// Reports progress for a streamed file and settles it once TDLib finishes.
  /// A file that also has a waiter from [ensureLocal] is settled by that waiter.
  void _onStreamFile(_Stream state, td.File file) {
    if (state.done) return;
    final local = file.local;
    if (local.path.isNotEmpty) state.path = local.path;
    final total = _total(file);
    if (!local.isDownloadingCompleted && !local.isDownloadingActive) {
      // TDLib paused or cancelled the streamed download: drop the stale percent.
      _report(state.track.id, file.id, 0, 0, ended: true);
      return;
    }
    _report(state.track.id, file.id, local.downloadedSize, total);
    if (!local.isDownloadingCompleted) return;
    state.done = true;
    final path = local.path;
    if (path.isEmpty) {
      _report(state.track.id, file.id, 0, 0, ended: true);
      Diagnostics.log('stream', 'complete ${state.track.id} without a file path');
      return;
    }
    Diagnostics.log('stream', 'complete ${state.track.id} path=$path bytes=$total');
    if (_waiters.values.any((w) => w.fileId == file.id)) return;
    unawaited(_saveCompleted(state.track, file, path));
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
      Diagnostics.log(
        'download',
        'TDLib stopped ${waiter.trackId} before completion '
            '(downloaded ${local.downloadedSize} bytes)',
      );
      waiter.completer.completeError(const _DownloadCancelled());
      return;
    }
    final total = _total(file);
    _report(waiter.trackId, file.id, local.downloadedSize, total);
  }

  /// Logs progress once per 10% step. Returns the decile now logged.
  static int _logProgress(String trackId, int lastDecile, int downloaded, int total) {
    final pct = total > 0 ? downloaded * 100 ~/ total : 0;
    final decile = (pct ~/ 10).clamp(0, 10);
    if (decile == lastDecile) return lastDecile;
    Diagnostics.log(
      'download',
      '$trackId $pct% (${_mb(downloaded)} of ${_mb(total)} MB)',
    );
    return decile;
  }

  static String _mb(int bytes) => (bytes / 1048576).toStringAsFixed(1);

  static int _total(td.File file) =>
      file.expectedSize > 0 ? file.expectedSize : file.size;

  static bool _hasLocalFile(Track track) {
    final path = track.localPath;
    return path != null && path.isNotEmpty && File(path).existsSync();
  }

  /// Reads tags from [path] and returns [track] with the non-empty ones applied.
  /// Returns [track] with only localPath set when the file has no readable
  /// tags, when reading fails, or when reading takes longer than 15 seconds.
  Future<Track> _readTags(Track track, String path) async {
    try {
      final meta = await _readMetadataInIsolate(path).timeout(_tagTimeout);
      final coverPath = await _saveCover(track, meta);
      final result = track.copyWith(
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
      Diagnostics.log(
        'tags',
        'read ${track.id}: title=${result.title} artist=${result.artist} '
            'album=${result.album} genre=${result.genre} year=${result.year} '
            'track=${result.trackNumber} cover=${coverPath != null}',
      );
      return result;
    } on TimeoutException {
      Diagnostics.log(
        'tags',
        'timed out after ${_tagTimeout.inSeconds}s reading ${track.id}; keeping the file without tags',
      );
      return track.copyWith(localPath: path);
    } catch (e) {
      Diagnostics.log('tags', 'read failed for ${track.id}: $e');
      return track.copyWith(localPath: path);
    }
  }

  /// Runs the tag parser on a background isolate. The closure captures only
  /// [path], never this service or a track.
  static Future<AudioMetadata> _readMetadataInIsolate(String path) =>
      Isolate.run(() => _readMetadataSync(path));

  static Future<String?> _saveCover(Track track, AudioMetadata meta) async {
    if (meta.pictures.isEmpty) return null;
    final bytes = meta.pictures.first.bytes;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'covers'));
    await dir.create(recursive: true);
    // The name carries a content hash: a re-tagged file with a new picture gets
    // a new path, so Flutter's image cache never serves the stale cover.
    final file = File(
      p.join(dir.path, coverFileName(track.remoteUniqueId, bytes)),
    );
    if (!file.existsSync() || file.lengthSync() != bytes.length) {
      // Write beside the target and rename, so an image is never read half-written.
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
    }
    final old = track.coverPath;
    if (old != null && old != file.path && p.dirname(old) == dir.path) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
    return file.path;
  }

  /// `<uniqueId>_<fnv1a(bytes)>.jpg`.
  @visibleForTesting
  static String coverFileName(String uniqueId, List<int> bytes) {
    var h = 0xcbf29ce484222325;
    for (final b in bytes) {
      h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return '${uniqueId}_${h.toUnsigned(64).toRadixString(16)}.jpg';
  }

  static String? _nonEmpty(String? s) {
    // Tag decoders can yield half a surrogate pair, which breaks text layout.
    final t = sanitizeUtf16(s ?? '').trim();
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
