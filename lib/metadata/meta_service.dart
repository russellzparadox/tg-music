import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/library_repository.dart';
import 'meta_candidate.dart';
import 'meta_sources.dart';

/// Values from the editor form. Empty text falls back to the "Unknown ..."
/// placeholders (a title falls back to the current one).
class MetaEdit {
  const MetaEdit({
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    this.year,
    this.trackNumber,
    this.coverUrl,
    this.coverBytes,
  });

  final String title, artist, album, genre;
  final int? year, trackNumber;

  /// A new cover to download, or its [coverBytes]; both null keeps the cover.
  final String? coverUrl;
  final List<int>? coverBytes;
}

class FixProgress {
  const FixProgress(this.done, this.total, this.current, this.summary);
  final int done, total;
  final String current;
  final FixSummary summary;
}

class FixSummary {
  const FixSummary({
    this.updated = 0,
    this.unchanged = 0,
    this.skippedEdited = 0,
    this.noMatch = 0,
    this.failed = 0,
    this.stopped = false,
    this.offline = false,
  });

  /// Changed from a high-confidence match.
  final int updated;

  /// Matched, but already had the same info.
  final int unchanged;

  /// Already edited by the user (or fixed earlier); never touched.
  final int skippedEdited;

  /// No high-confidence match.
  final int noMatch;

  /// Lookup errors.
  final int failed;

  /// Cancelled by the user.
  final bool stopped;

  /// Gave up after repeated network failures.
  final bool offline;

  int get skipped => unchanged + skippedEdited + noMatch + failed;
  int get total => updated + skipped;

  FixSummary copyWith({
    int? updated,
    int? unchanged,
    int? skippedEdited,
    int? noMatch,
    int? failed,
    bool? stopped,
    bool? offline,
  }) =>
      FixSummary(
        updated: updated ?? this.updated,
        unchanged: unchanged ?? this.unchanged,
        skippedEdited: skippedEdited ?? this.skippedEdited,
        noMatch: noMatch ?? this.noMatch,
        failed: failed ?? this.failed,
        stopped: stopped ?? this.stopped,
        offline: offline ?? this.offline,
      );

  String describe() {
    final b = StringBuffer('$updated updated, $skipped skipped');
    final parts = [
      if (skippedEdited > 0) '$skippedEdited already edited',
      if (noMatch > 0) '$noMatch without a sure match',
      if (unchanged > 0) '$unchanged already correct',
      if (failed > 0) '$failed failed',
    ];
    if (parts.isNotEmpty) b.write(' (${parts.join(', ')})');
    if (offline) b.write('. Stopped: no connection to the lookup services');
    if (stopped) b.write('. Cancelled');
    return b.toString();
  }
}

/// Called after a track's metadata was written to the database, with the
/// track as it was before and the fresh row. Wired in meta_providers.dart to
/// update the player's copies, the cover images and the library providers.
typedef MetaChanged = Future<void> Function(Track before, Track after);

/// Saves manual edits and runs the automatic fix. Database only: the audio
/// file is never rewritten.
class MetaService {
  MetaService({
    required this.repo,
    required this.client,
    Future<Directory> Function()? coversDir,
    MetaBytesFetcher? imageFetcher,
    this.pause = const Duration(milliseconds: 400),
    Future<void> Function(Duration)? delay,
    this.onChanged,
  })  : _coversDir = coversDir ?? _defaultCoversDir,
        _image = imageFetcher ?? MetadataClient.fetchImageBytes,
        _delay = delay ?? Future<void>.delayed;

  final LibraryRepository repo;
  final MetadataClient client;
  final Future<Directory> Function() _coversDir;
  final MetaBytesFetcher _image;
  final Future<void> Function(Duration) _delay;
  final MetaChanged? onChanged;

  /// Between tracks of a bulk run, to stay polite to the services.
  final Duration pause;

  static Future<Directory> _defaultCoversDir() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'covers'));
  }

  /// Saves a manual edit. Returns the fresh track.
  Future<Track?> saveEdit(Track track, MetaEdit e) async {
    String? coverPath;
    final bytes = e.coverBytes ??
        (e.coverUrl == null ? null : await _image(Uri.parse(e.coverUrl!)));
    if (bytes != null && MetadataClient.looksLikeImage(bytes)) {
      coverPath = await _saveCover(track, bytes);
    }
    String orElse(String v, String fallback) {
      final t = v.trim();
      return t.isEmpty ? fallback : t;
    }

    await repo.saveMetaEdit(
      track.id,
      title: orElse(e.title, track.title),
      artist: orElse(e.artist, Track.unknownArtist),
      album: orElse(e.album, Track.unknownAlbum),
      genre: orElse(e.genre, Track.unknownGenre),
      year: e.year,
      trackNumber: e.trackNumber,
      coverPath: coverPath,
    );
    final fresh = await repo.trackById(track.id);
    if (fresh != null) await onChanged?.call(track, fresh);
    return fresh;
  }

  /// Same layout as the tag covers (`<uniqueId>_<hash>.jpg`, written beside
  /// the target and renamed) but in the `custom` sub-folder, which tag reading
  /// never cleans up.
  Future<String> _saveCover(Track track, List<int> bytes) async {
    final base = await _coversDir();
    final dir = Directory(p.join(base.path, LibraryRepository.customCoverDir));
    await dir.create(recursive: true);
    final file = File(p.join(
      dir.path,
      coverFileName(
          track.remoteUniqueId.isEmpty ? track.id : track.remoteUniqueId,
          bytes),
    ));
    if (!file.existsSync() || file.lengthSync() != bytes.length) {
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

  /// Looks each track up and applies only high-confidence matches. Songs the
  /// user edited (or that were fixed before) are never touched.
  Future<FixSummary> autoFix(
    Iterable<Track> tracks, {
    void Function(FixProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final list = tracks.toList();
    var s = const FixSummary();
    var failuresInARow = 0;
    for (var i = 0; i < list.length; i++) {
      if (isCancelled?.call() ?? false) {
        s = s.copyWith(stopped: true);
        break;
      }
      final track = list[i];
      onProgress?.call(FixProgress(i, list.length, track.title, s));
      final fresh = await repo.trackById(track.id);
      if (fresh == null) continue;
      if (fresh.isMetaEdited) {
        s = s.copyWith(skippedEdited: s.skippedEdited + 1);
        continue;
      }
      try {
        final result = await _fixOne(fresh);
        failuresInARow = 0;
        s = switch (result) {
          _Fixed.updated => s.copyWith(updated: s.updated + 1),
          _Fixed.unchanged => s.copyWith(unchanged: s.unchanged + 1),
          _Fixed.none => s.copyWith(noMatch: s.noMatch + 1),
        };
      } on MetaUnavailableException {
        failuresInARow++;
        s = s.copyWith(failed: s.failed + 1);
        if (failuresInARow >= 3) {
          s = s.copyWith(offline: true);
          break;
        }
      } catch (e) {
        Diagnostics.log('meta', 'auto fix failed for ${track.id}: $e');
        s = s.copyWith(failed: s.failed + 1);
      }
      if (i < list.length - 1 && pause > Duration.zero) await _delay(pause);
    }
    onProgress?.call(FixProgress(list.length, list.length, '', s));
    return s;
  }

  Future<_Fixed> _fixOne(Track t) async {
    final q = MetaQuery.fromTrack(t);
    if (q.artist == null || q.duration == null || q.title.isEmpty) {
      return _Fixed.none;
    }
    // iTunes and Deezer first; the slow, rate-limited MusicBrainz only when
    // they find nothing sure.
    var hit = MetaRanker.bestConfident(
      q,
      await client.search(q, sources: {MetaSource.itunes, MetaSource.deezer}),
    );
    hit ??= MetaRanker.bestConfident(
      q,
      await client.search(q, sources: {MetaSource.musicbrainz}),
    );
    if (hit == null) return _Fixed.none;

    final title = hit.title;
    final artist = hit.artist;
    final album = hit.album ?? t.album;
    final genre = hit.genre ?? t.genre;
    final year = hit.year ?? t.year;
    final number = hit.trackNumber ?? t.trackNumber;

    String? coverPath;
    final hasCover = t.coverPath != null && t.coverPath!.isNotEmpty;
    if (!hasCover && hit.artworkUrl != null) {
      final bytes = await _image(Uri.parse(hit.artworkUrl!));
      if (bytes != null && MetadataClient.looksLikeImage(bytes)) {
        coverPath = await _saveCover(t, bytes);
      }
    }
    final same = title == t.title &&
        artist == t.artist &&
        album == t.album &&
        genre == t.genre &&
        year == t.year &&
        number == t.trackNumber &&
        coverPath == null;
    if (same) return _Fixed.unchanged;
    await repo.saveMetaEdit(
      t.id,
      title: title,
      artist: artist,
      album: album,
      genre: genre,
      year: year,
      trackNumber: number,
      coverPath: coverPath,
      source: 2,
    );
    final fresh = await repo.trackById(t.id);
    if (fresh != null) await onChanged?.call(t, fresh);
    return _Fixed.updated;
  }
}

/// `<uniqueId>_<fnv1a(bytes)>.jpg`; the same scheme as the tag covers in
/// DownloadService (that helper is test-only visible).
String coverFileName(String uniqueId, List<int> bytes) {
  var h = 0xcbf29ce484222325;
  for (final b in bytes) {
    h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return '${uniqueId}_${h.toUnsigned(64).toRadixString(16)}.jpg';
}

enum _Fixed { updated, unchanged, none }
