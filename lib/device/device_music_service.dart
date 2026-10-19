import 'dart:async';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/library_repository.dart';

/// One song the device reports (a MediaStore row, see DeviceMusicChannel.kt).
class DeviceSong {
  const DeviceSong({
    required this.id,
    required this.uri,
    required this.path,
    required this.folder,
    required this.relativePath,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.size,
    required this.mime,
    required this.displayName,
    required this.dateAddedMs,
  });

  final int id;
  final String uri;
  final String? path;

  /// Absolute folder of [path].
  final String? folder;
  final String? relativePath;
  final String? title;
  final String? artist;
  final String? album;
  final int durationMs;
  final int size;
  final String? mime;
  final String? displayName;
  final int dateAddedMs;

  factory DeviceSong.fromMap(Map<Object?, Object?> m) => DeviceSong(
        id: (m['id'] as num).toInt(),
        uri: (m['uri'] as String?) ?? '',
        path: m['path'] as String?,
        folder: m['folder'] as String?,
        relativePath: m['relativePath'] as String?,
        title: m['title'] as String?,
        artist: m['artist'] as String?,
        album: m['album'] as String?,
        durationMs: ((m['durationMs'] as num?) ?? 0).toInt(),
        size: ((m['size'] as num?) ?? 0).toInt(),
        mime: m['mime'] as String?,
        displayName: m['displayName'] as String?,
        dateAddedMs: ((m['dateAddedMs'] as num?) ?? 0).toInt(),
      );
}

/// A folder that holds device songs, for the exclude checklist.
class DeviceFolder {
  const DeviceFolder({
    required this.path,
    required this.label,
    required this.songCount,
  });

  /// Absolute path; the key stored in the excluded-folders preference.
  final String path;

  /// Short name for the list, such as "Music/Albums".
  final String label;
  final int songCount;
}

/// Reads the device's songs. The real one talks to MainActivity's channel;
/// tests pass a fake.
abstract class DeviceMusicPlatform {
  /// Throws [PlatformException] with code 'PERMISSION' when the user has not
  /// allowed access to the music.
  Future<List<DeviceSong>> scan();
}

class MethodChannelDeviceMusic implements DeviceMusicPlatform {
  static const _channel = MethodChannel('com.amirhosin.tg_music/device_music');

  @override
  Future<List<DeviceSong>> scan() async {
    final rows = await _channel.invokeListMethod<Map<Object?, Object?>>('scan');
    return [
      for (final r in rows ?? const <Map<Object?, Object?>>[])
        DeviceSong.fromMap(r),
    ];
  }
}

/// Asks for the permission that lets the app read the music: READ_MEDIA_AUDIO
/// on Android 13 and newer, READ_EXTERNAL_STORAGE before. Returns true when
/// either one is granted (the other is a no-op on that Android version).
Future<bool> requestDeviceMusicPermission() async {
  final storage = await Permission.storage.request();
  final audio = await Permission.audio.request();
  return storage.isGranted || audio.isGranted;
}

/// Device music preferences, kept in SharedPreferences.
class DeviceMusicPrefs {
  DeviceMusicPrefs(this._prefs);

  final SharedPreferences _prefs;

  static const enabledKey = 'device_music_enabled';
  static const excludedKey = 'device_music_excluded_folders';

  /// Off until the user turns it on.
  bool get enabled => _prefs.getBool(enabledKey) ?? false;

  Set<String> get excludedFolders =>
      (_prefs.getStringList(excludedKey) ?? const []).toSet();

  Future<void> setEnabled(bool on) => _prefs.setBool(enabledKey, on);

  Future<void> setExcludedFolders(Set<String> folders) =>
      _prefs.setStringList(excludedKey, folders.toList()..sort());
}

/// What a sync is doing: the scan, then saving the songs in batches.
class DeviceSyncProgress {
  const DeviceSyncProgress({
    required this.scanning,
    this.done = 0,
    this.total = 0,
  });

  final bool scanning;
  final int done;
  final int total;
}

/// Outcome of one sync.
class DeviceSyncResult {
  const DeviceSyncResult({
    this.songCount = 0,
    this.removed = 0,
    this.error,
  });

  /// Device songs now in the library.
  final int songCount;

  /// Rows removed because their file is gone or their folder is excluded.
  final int removed;

  /// 'PERMISSION' when the music cannot be read. Nothing is removed then.
  final String? error;

  bool get ok => error == null;
}

/// Keeps the library's device songs in step with the phone (device music).
///
/// Only rows are written. A device song's file is never deleted, moved or
/// downloaded by this service or anything else in the app.
class DeviceMusicService {
  DeviceMusicService({
    required this.repo,
    required this.platform,
    required this.prefs,
  });

  final LibraryRepository repo;
  final DeviceMusicPlatform platform;
  final DeviceMusicPrefs prefs;

  final _progress = StreamController<DeviceSyncProgress?>.broadcast();
  Future<DeviceSyncResult>? _running;
  List<DeviceSong>? _lastScan;

  /// Null when no sync runs.
  Stream<DeviceSyncProgress?> get progress => _progress.stream;

  /// Folders of the last scan (or a fresh scan when there is none yet), with
  /// their song counts. Empty when the music cannot be read.
  Future<List<DeviceFolder>> folders({bool askPermission = false}) async {
    if (_lastScan == null && askPermission) {
      await requestDeviceMusicPermission();
    }
    final songs = _lastScan ?? (await _scanSafely()).$1;
    if (songs == null) return const [];
    final counts = <String, int>{};
    final labels = <String, String>{};
    for (final s in songs) {
      final folder = s.folder;
      if (folder == null || folder.isEmpty) continue;
      counts[folder] = (counts[folder] ?? 0) + 1;
      labels.putIfAbsent(folder, () => _label(s));
    }
    final list = [
      for (final e in counts.entries)
        DeviceFolder(
          path: e.key,
          label: labels[e.key] ?? e.key,
          songCount: e.value,
        ),
    ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return list;
  }

  /// Syncs the library with the phone's music. One sync at a time: a call
  /// during a sync gets that sync's result. [askPermission] asks the user for
  /// the permission first (the Rescan button); the start-up sync does not.
  Future<DeviceSyncResult> rescan({bool askPermission = false}) {
    final running = _running;
    if (running != null) return running;
    final future = _rescan(askPermission).whenComplete(() {
      _running = null;
    });
    _running = future;
    return future;
  }

  /// Turning the feature off: removes the device songs from the library. Rows
  /// only; the files stay on the phone.
  Future<int> forgetDeviceSongs() async {
    _lastScan = null;
    return repo.syncDeviceTracks(const []);
  }

  /// Start-up sync, only when the feature is on. Silent on failure.
  Future<void> syncOnStart() async {
    if (!prefs.enabled) return;
    final result = await rescan();
    if (!result.ok) {
      Diagnostics.log('device', 'start-up sync skipped: ${result.error}');
    }
  }

  Future<DeviceSyncResult> _rescan(bool askPermission) async {
    try {
      _progress.add(const DeviceSyncProgress(scanning: true));
      if (askPermission) {
        final granted = await requestDeviceMusicPermission();
        if (!granted) {
          return const DeviceSyncResult(error: 'PERMISSION');
        }
      }
      final (songs, error) = await _scanSafely();
      if (songs == null) return DeviceSyncResult(error: error ?? 'SCAN_FAILED');
      _lastScan = songs;

      final excluded = prefs.excludedFolders;
      final tracks = <Track>[
        for (final s in songs)
          if (!excluded.contains(s.folder)) ?buildDeviceTrack(s),
      ];
      final removed = await repo.syncDeviceTracks(
        tracks,
        onProgress: (done, total) =>
            _progress.add(DeviceSyncProgress(
              scanning: false,
              done: done,
              total: total,
            )),
      );
      final count = await repo.deviceTrackCount();
      Diagnostics.log(
        'device',
        'sync: $count song(s), removed $removed, excluded ${excluded.length} folder(s)',
      );
      return DeviceSyncResult(songCount: count, removed: removed);
    } catch (e) {
      Diagnostics.log('device', 'sync failed: $e');
      return DeviceSyncResult(error: 'SYNC_FAILED');
    } finally {
      _progress.add(null);
    }
  }

  /// The scan, or null with the error code when it cannot be read. Never
  /// throws, so a failed scan can never be mistaken for "no songs".
  Future<(List<DeviceSong>?, String?)> _scanSafely() async {
    try {
      return (await platform.scan(), null);
    } on PlatformException catch (e) {
      return (null, e.code);
    } catch (e) {
      Diagnostics.log('device', 'scan failed: $e');
      return (null, 'SCAN_FAILED');
    }
  }

  /// The library row for a scanned song, or null when it has no file path
  /// (playback needs a path; content-only entries are left out).
  static Track? buildDeviceTrack(DeviceSong s) {
    final path = s.path;
    if (path == null || path.isEmpty) return null;
    final name = (s.displayName ?? p.basename(path)).trim();
    final title = _text(s.title) ?? _stripExtension(name);
    final added = DateTime.fromMillisecondsSinceEpoch(s.dateAddedMs);
    return Track(
      id: Track.makeDeviceId(s.id),
      chatId: LibraryRepository.deviceChatId,
      messageId: s.id,
      fileId: 0,
      remoteUniqueId: 'dev:${s.id}',
      title: title.isEmpty ? 'Untitled' : title,
      artist: _text(s.artist) ?? Track.unknownArtist,
      album: _text(s.album) ?? Track.unknownAlbum,
      duration: Duration(milliseconds: s.durationMs),
      fileSize: s.size,
      mimeType: _text(s.mime) ?? 'audio/mpeg',
      fileName: name,
      localPath: path,
      dateAdded: added,
      downloadedAt: added,
      tagsRead: false,
      caption: '',
      source: Track.sourceDevice,
    );
  }

  /// MediaStore writes `<unknown>` for a missing artist or album.
  static String? _text(String? s) {
    final t = s?.trim();
    if (t == null || t.isEmpty || t == '<unknown>') return null;
    return t;
  }

  static String _stripExtension(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  /// Folder label: the path below the storage root, such as "Music/Albums".
  static String _label(DeviceSong s) {
    final rel = s.relativePath;
    if (rel != null && rel.isNotEmpty) {
      return rel.endsWith('/') ? rel.substring(0, rel.length - 1) : rel;
    }
    return s.folder ?? '';
  }

  Future<void> dispose() async {
    await _progress.close();
  }
}
