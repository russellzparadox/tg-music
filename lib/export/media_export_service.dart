import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/export_dao.dart';
import '../telegram/download_service.dart';
import 'lyrics_tagger.dart';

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
    this.permissionDenied = false,
  });

  /// Emitted instead of any progress when storage access was refused.
  const ExportProgress.noPermission()
    : this(done: 0, total: 0, finished: true, permissionDenied: true);

  final int done;
  final int total;
  final String? currentTitle;
  final int saved;
  final int skipped;
  final int failed;
  final bool finished;
  final bool permissionDenied;
}

/// Makes a name safe for the Android file system and for display: replaces
/// `\ / : * ? " < > |` and control characters with `_`, collapses whitespace,
/// strips trailing dots, caps the length at 80 characters and falls back to
/// [fallback] when nothing is left.
String sanitizeFileName(String input, {String fallback = 'Untitled'}) {
  var s = input
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (s.length > 80) s = s.substring(0, 80);
  s = s.replaceAll(RegExp(r'[.\s]+$'), '');
  return s.isEmpty ? fallback : s;
}

/// Copies downloaded tracks into the phone's Music folder via MediaStore
/// (feature A). Writes go through the Kotlin `MediaExporter` channel.
class MediaExportService {
  MediaExportService(
    this.downloads,
    this.exports, {
    this.lyricsFor,
    this.downloadYoutube,
  });

  /// Downloads a YouTube song that is not on disk yet (its file comes from
  /// YouTube, not TDLib). Null: such songs are skipped.
  final Future<Track> Function(Track track)? downloadYoutube;
  final DownloadService downloads;
  final ExportDao exports;

  /// Lyrics to write into each saved file's tags (timed when available).
  /// [allowNetwork] is false for big batches, which then use only what is
  /// already stored. Null, or a null/failed answer, saves the file as is.
  final Future<TagLyrics?> Function(Track track, {required bool allowNetwork})?
  lyricsFor;

  /// Batches up to this size may look lyrics up online while saving.
  static const int networkLyricsMaxTracks = 3;

  static const _channel = MethodChannel('com.amirhosin.tg_music/media_export');
  static const _root = 'Music/TG Music';

  /// Saves [tracks] one at a time. Tracks that are not downloaded are skipped
  /// unless [downloadMissing] is true, in which case they are fetched first.
  Stream<ExportProgress> exportTracks(
    List<Track> tracks, {
    bool downloadMissing = false,
  }) async* {
    if (!await ensurePermission()) {
      yield const ExportProgress.noPermission();
      return;
    }
    var done = 0, saved = 0, skipped = 0, failed = 0;
    for (final t in tracks) {
      yield ExportProgress(
        done: done,
        total: tracks.length,
        currentTitle: t.title,
        saved: saved,
        skipped: skipped,
        failed: failed,
      );
      try {
        var track = t;
        // A device song is already on the phone: there is nothing to save.
        if (track.isDevice) {
          skipped++;
          done++;
          continue;
        }
        if (!_onDisk(track)) {
          if (!downloadMissing) {
            skipped++;
            done++;
            continue;
          }
          if (track.isYoutube) {
            final download = downloadYoutube;
            if (download == null) {
              skipped++;
              done++;
              continue;
            }
            track = await download(track);
          } else {
            track = await downloads.ensureLocal(track);
          }
        }
        final exportedUri = (await exports.exportedUris([track.id]))[track.id];
        if (exportedUri != null) {
          // Skip only if the copy still exists; the user may have deleted it.
          if (await _uriExists(exportedUri)) {
            skipped++;
            done++;
            continue;
          }
          await exports.remove(track.id);
        }
        final ext = _extension(track);
        final rel = await _uniqueRelativePath(track, ext);
        final tagged = await _withLyrics(
          track,
          allowNetwork: tracks.length <= networkLyricsMaxTracks,
        );
        final Map<String, Object?>? result;
        try {
          result = await _channel.invokeMapMethod<String, Object?>(
            'exportAudio',
            {
              'sourcePath': tagged ?? track.localPath,
              'displayName': p.basename(rel),
              'relativeDir': p.dirname(rel),
              'mimeType': _mime(track, ext),
              'title': track.title,
              'artist': track.artist,
              'album': track.album,
              'year': track.year,
              'trackNumber': track.trackNumber,
              'durationMs': track.duration.inMilliseconds,
            },
          );
        } finally {
          if (tagged != null) {
            try {
              File(tagged).parent.deleteSync(recursive: true);
            } catch (_) {}
          }
        }
        await exports.put(track.id, result!['uri'] as String, rel);
        saved++;
      } catch (e, st) {
        failed++;
        Diagnostics.recordError('export', e, st);
      }
      done++;
    }
    yield ExportProgress(
      done: done,
      total: tracks.length,
      saved: saved,
      skipped: skipped,
      failed: failed,
      finished: true,
    );
  }

  /// A temporary copy of the track's file with its lyrics written into the
  /// tags, or null when there are none, the format is not supported or
  /// anything fails (the original is then exported unchanged). The original
  /// download is never modified.
  Future<String?> _withLyrics(Track track, {required bool allowNetwork}) async {
    final lookup = lyricsFor;
    if (lookup == null) return null;
    File? copy;
    try {
      final lyrics = await lookup(track, allowNetwork: allowNetwork);
      if (lyrics == null || lyrics.isEmpty) return null;
      final dir = await Directory.systemTemp.createTemp('tgm_export_');
      copy = File(p.join(dir.path, 'audio${p.extension(track.localPath!)}'));
      await File(track.localPath!).copy(copy.path);
      if (await embedLyricsInFile(copy.path, lyrics)) return copy.path;
    } catch (e) {
      Diagnostics.log('export', 'Could not embed lyrics: $e');
    }
    if (copy != null) {
      try {
        copy.parent.deleteSync(recursive: true);
      } catch (_) {}
    }
    return null;
  }

  /// Storage permission, needed only before Android 10. Off Android (tests,
  /// desktop) and on Android 10+ no prompt is shown.
  Future<bool> ensurePermission() async {
    if (!Platform.isAndroid) return true;
    final sdk = await _channel.invokeMethod<int>('sdkInt') ?? 0;
    if (sdk >= 29) return true;
    final status = await Permission.storage.request();
    return status.isGranted;
  }

  /// Whether an exported copy still exists. A failed check counts as missing,
  /// so the track is exported again rather than silently skipped.
  Future<bool> _uriExists(String uri) async {
    try {
      return await _channel.invokeMethod<bool>('exists', {'uri': uri}) ?? false;
    } catch (e) {
      Diagnostics.log('export', 'Could not check $uri: $e');
      return false;
    }
  }

  /// True when the file is recorded as downloaded and still exists on disk.
  static bool _onDisk(Track t) {
    final path = t.localPath;
    return path != null && path.isNotEmpty && File(path).existsSync();
  }

  static String _extension(Track t) {
    final ext = p
        .extension(t.localPath ?? '')
        .replaceFirst('.', '')
        .toLowerCase();
    return ext.isEmpty ? 'mp3' : ext;
  }

  /// `Music/TG Music/<Artist>/<Title>.<ext>`, with ` (2)`, ` (3)`... appended
  /// when another track already owns that path.
  Future<String> _uniqueRelativePath(Track track, String ext) async {
    final artist = sanitizeFileName(
      track.artist,
      fallback: Track.unknownArtist,
    );
    final title = sanitizeFileName(track.title, fallback: 'Untitled');
    var name = '$title.$ext';
    var n = 2;
    while (await exports.relativePathTakenByOther(
      '$_root/$artist/$name',
      track.id,
    )) {
      name = '$title ($n).$ext';
      n++;
    }
    return '$_root/$artist/$name';
  }

  /// Uses the track's own audio mime type when it has one, otherwise maps the
  /// file extension.
  static String _mime(Track t, String ext) {
    if (t.mimeType.startsWith('audio/')) return t.mimeType;
    return switch (ext) {
      'mp3' => 'audio/mpeg',
      'm4a' || 'mp4' => 'audio/mp4',
      'flac' => 'audio/flac',
      'ogg' || 'opus' => 'audio/ogg',
      'wav' => 'audio/x-wav',
      'aac' => 'audio/aac',
      _ => 'audio/mpeg',
    };
  }
}
