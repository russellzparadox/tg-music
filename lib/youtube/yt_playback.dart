import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/library_repository.dart';
import 'innertube/innertube_client.dart';
import 'stream_resolver.dart';

// just_audio marks LockCachingAudioSource as experimental; the feature is built
// on it on purpose (a played song lands in the cache for AutoMix).
// ignore_for_file: experimental_member_use

/// What the player needs from YouTube playback. [YtPlayback] implements it;
/// tests use a fake.
abstract interface class YoutubePlaybackApi {
  /// The audio source for a youtube [track]: the complete cached file when
  /// there is one, otherwise a caching HTTP source for a fresh stream URL.
  Future<AudioSource> sourceFor(Track track);

  /// The complete cached or downloaded audio file of [track], or null.
  Future<String?> cachedPath(Track track);

  /// Drops the stream URL of [track] so the next [sourceFor] asks again.
  Future<void> invalidate(Track track);

  /// Downloads the track's cover into the covers dir (once) and stores its
  /// path. Null when there is no cover or it could not be fetched.
  Future<String?> ensureCover(Track track);

  /// Keeps a song that was just played, so plays and the queue find it. Does
  /// not add it to the library.
  Future<void> rememberPlayed(Track track);
}

/// Progress of a YouTube download, reported by [YtPlayback.download].
typedef YtDownloadProgress =
    void Function(
      String trackId,
      int downloaded,
      int total, {
      bool completed,
    });

/// Folders the YouTube code writes to. Tests point them at temp dirs.
class YtDirs {
  const YtDirs({
    required this.streams,
    required this.downloads,
    required this.covers,
  });

  /// Stream cache: played songs (`<videoId>.webm|m4a`), cleared by the user.
  final Future<Directory> Function() streams;

  /// Downloaded songs: app-owned, evicted by the LRU like Telegram downloads.
  final Future<Directory> Function() downloads;

  /// Covers, shared with Telegram covers.
  final Future<Directory> Function() covers;

  /// The app's real folders.
  factory YtDirs.standard() => YtDirs(
    streams: () async => _ensure(
      p.join((await getTemporaryDirectory()).path, 'yt_streams'),
    ),
    downloads: () async => _ensure(
      p.join((await getApplicationSupportDirectory()).path, 'downloads', 'youtube'),
    ),
    covers: () async => _ensure(
      p.join((await getApplicationSupportDirectory()).path, 'covers'),
    ),
  );

  static Future<Directory> _ensure(String path) async {
    final dir = Directory(path);
    await dir.create(recursive: true);
    return dir;
  }
}

/// YouTube songs: stream sources with a cache, covers, downloads and the
/// stream cache. Nothing here touches Telegram.
class YtPlayback implements YoutubePlaybackApi {
  YtPlayback({
    required this.resolver,
    required this.repo,
    YtDirs? dirs,
    http.Client? httpClient,
    this.onProgress,
  }) : dirs = dirs ?? YtDirs.standard(),
       _http = httpClient ?? http.Client();

  final YtStreamResolver resolver;
  final LibraryRepository repo;
  final YtDirs dirs;
  final http.Client _http;

  /// Receives download progress (see [YtDownloadProgress]).
  final YtDownloadProgress? onProgress;

  final _coversInFlight = <String, Future<String?>>{};
  final _downloadsInFlight = <String, Future<Track>>{};

  /// User agent sent with stream requests: the one of the client that gave
  /// the URL in most cases (ANDROID_VR).
  static final String streamUserAgent = YtClients.androidVr.userAgent;

  /// File extension of a stream, from its mime type: `webm` for WebM/Opus,
  /// otherwise `m4a`.
  static String extensionFor(String? mimeType) =>
      (mimeType ?? '').startsWith('audio/webm') ? 'webm' : 'm4a';

  /// The complete cached file of [videoId] (stream cache or download is
  /// checked separately), or null. A partial download is never returned.
  Future<File?> _completeCacheFile(String videoId) async {
    final dir = await dirs.streams();
    for (final ext in const ['webm', 'm4a']) {
      final file = File(p.join(dir.path, '$videoId.$ext'));
      if (await file.exists()) return file;
    }
    return null;
  }

  @override
  Future<String?> cachedPath(Track track) async {
    final downloaded = track.localPath;
    if (downloaded != null && downloaded.isNotEmpty && File(downloaded).existsSync()) {
      return downloaded;
    }
    return (await _completeCacheFile(track.youtubeVideoId))?.path;
  }

  @override
  Future<AudioSource> sourceFor(Track track) async {
    final videoId = track.youtubeVideoId;
    final cached = await _completeCacheFile(videoId);
    if (cached != null) {
      Diagnostics.log('yt', '$videoId: playing from the stream cache');
      return AudioSource.file(cached.path, tag: track.id);
    }
    final stream = await resolver.resolve(videoId);
    final dir = await dirs.streams();
    final file = File(
      p.join(dir.path, '$videoId.${extensionFor(stream.mimeType)}'),
    );
    return LockCachingAudioSource(
      Uri.parse(stream.url),
      headers: {'User-Agent': streamUserAgent},
      cacheFile: file,
      tag: track.id,
    );
  }

  @override
  Future<void> invalidate(Track track) async {
    resolver.invalidate(track.youtubeVideoId);
  }

  /// Stores the cover URL's image in the covers dir (`<track id>.jpg`, fetched
  /// once) and as the track's cover.
  @override
  Future<String?> ensureCover(Track track) {
    final existing = track.coverPath;
    if (existing != null && existing.isNotEmpty && File(existing).existsSync()) {
      return Future.value(existing);
    }
    final pending = _coversInFlight[track.id];
    if (pending != null) return pending;
    final future = _cover(track).whenComplete(() {
      _coversInFlight.remove(track.id);
    });
    _coversInFlight[track.id] = future;
    return future;
  }

  Future<String?> _cover(Track track) async {
    try {
      final dir = await dirs.covers();
      final file = File(p.join(dir.path, '${track.id}.jpg'));
      if (file.existsSync()) {
        await repo.setCoverPathIfEmpty(track.id, file.path);
        return file.path;
      }
      final url = track.coverUrl;
      if (url == null || url.isEmpty) return null;
      return await _fetchCover(track, url, file);
    } catch (e) {
      Diagnostics.log('yt', 'cover of ${track.id} failed: $e');
      return null;
    }
  }

  Future<String?> _fetchCover(Track track, String url, File file) async {
    final response = await _http
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      Diagnostics.log('yt', 'cover of ${track.id}: HTTP ${response.statusCode}');
      return null;
    }
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(response.bodyBytes, flush: true);
    await tmp.rename(file.path);
    await repo.setCoverPathIfEmpty(track.id, file.path);
    return file.path;
  }

  /// Adds [track] to the library (or keeps its row). Idempotent. Called before
  /// a like, a playlist add or a download, which need a row.
  Future<void> storeInLibrary(Track track) => repo.addYoutubeToLibrary(track);

  /// Keeps a played song that is not in the library (hidden from the library
  /// lists) so its plays and the queue can find it. See
  /// [LibraryRepository.rememberPlayedYoutube].
  @override
  Future<void> rememberPlayed(Track track) =>
      repo.rememberPlayedYoutube(track);

  /// Downloads the best audio stream of [track] into the downloads dir, stores
  /// the song in the library and marks it downloaded. Returns the track with
  /// its localPath. Throws [YtException] or an IO error with friendly text.
  Future<Track> download(Track track) {
    final pending = _downloadsInFlight[track.id];
    if (pending != null) return pending;
    final future = _download(track).whenComplete(() {
      _downloadsInFlight.remove(track.id);
    });
    _downloadsInFlight[track.id] = future;
    return future;
  }

  Future<Track> _download(Track track) async {
    final videoId = track.youtubeVideoId;
    await storeInLibrary(track);
    final existing = track.localPath;
    if (existing != null && existing.isNotEmpty && File(existing).existsSync()) {
      return track.copyWith(localPath: existing);
    }
    YtResolvedStream stream;
    http.StreamedResponse response;
    try {
      stream = await resolver.resolve(videoId);
      response = await _open(stream.url);
    } catch (e) {
      // A 403 or a dead URL: ask again once, for a fresh stream.
      Diagnostics.log('yt', 'download of $videoId: first URL failed ($e), retrying');
      stream = await resolver.resolve(videoId, forceRefresh: true);
      response = await _open(stream.url);
    }

    final dir = await dirs.downloads();
    final target = File(
      p.join(dir.path, '$videoId.${extensionFor(stream.mimeType)}'),
    );
    final part = File('${target.path}.part');
    final sink = part.openWrite();
    var received = 0;
    final total = response.contentLength ?? stream.contentLength ?? 0;
    try {
      onProgress?.call(track.id, 0, total);
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(track.id, received, total);
      }
      await sink.close();
      if (received == 0) {
        throw const YtException(YtMessages.unreadable);
      }
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
    } catch (e) {
      await sink.close().catchError((_) {});
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      rethrow;
    } finally {
      onProgress?.call(track.id, received, total, completed: true);
    }
    await repo.markYoutubeDownloaded(
      track.id,
      localPath: target.path,
      fileSize: received,
    );
    Diagnostics.log('yt', 'downloaded $videoId: $received bytes');
    return track.copyWith(localPath: target.path);
  }

  Future<http.StreamedResponse> _open(String url) async {
    final request = http.Request('GET', Uri.parse(url))
      ..headers['User-Agent'] = streamUserAgent;
    final response = await _http.send(request).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      await response.stream.drain<void>().catchError((_) {});
      throw YtException(
        YtMessages.forStatus(response.statusCode),
        statusCode: response.statusCode,
        retryable: response.statusCode == 429 || response.statusCode >= 500,
      );
    }
    return response;
  }

  /// Video ids whose complete stream is cached (`<videoId>.webm|m4a`). A
  /// partial file is not listed. Empty when there is no cache folder yet.
  Future<Set<String>> cachedVideoIds() async {
    final dir = await dirs.streams();
    final ids = <String>{};
    if (!await dir.exists()) return ids;
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      final dot = name.lastIndexOf('.');
      if (dot <= 0) continue;
      final ext = name.substring(dot + 1);
      if (ext == 'webm' || ext == 'm4a') ids.add(name.substring(0, dot));
    }
    return ids;
  }

  /// Deletes the stream cache (played songs). Downloads are kept. Returns the
  /// number of files removed.
  Future<int> clearStreamCache() async {
    final dir = await dirs.streams();
    var removed = 0;
    if (!await dir.exists()) return 0;
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      try {
        await entity.delete();
        removed++;
      } catch (e) {
        Diagnostics.log('yt', 'could not delete ${entity.path}: $e');
      }
    }
    Diagnostics.log('yt', 'stream cache cleared: $removed file(s)');
    return removed;
  }

  void close() => _http.close();
}
