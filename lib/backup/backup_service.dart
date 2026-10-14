import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/library_repository.dart';

// Skeleton (P0a). Package I replaces the bodies.

class BackupSummary {
  final int playlists, playlistTracks, plays, searches, favorites, settings, lyricsOffsets;
  const BackupSummary({
    this.playlists = 0,
    this.playlistTracks = 0,
    this.plays = 0,
    this.searches = 0,
    this.favorites = 0,
    this.settings = 0,
    this.lyricsOffsets = 0,
  });
}

/// The SAF seam (storage access framework), faked in tests.
abstract class BackupFiles {
  /// Returns a display name/URI, null if the user cancelled.
  Future<String?> save(String suggestedName, Uint8List bytes);

  /// Null if the user cancelled.
  Future<Uint8List?> open();
}

class ChannelBackupFiles implements BackupFiles {
  @override
  Future<String?> save(String suggestedName, Uint8List bytes) async => null;

  @override
  Future<Uint8List?> open() async => null;
}

class BackupService {
  BackupService(this.repo, this.prefs, {DateTime Function()? now});
  final LibraryRepository repo;
  final SharedPreferences prefs;

  Future<Uint8List> buildBackup() async => Uint8List(0);

  /// Throws FormatException on bad files.
  Future<BackupSummary> inspect(Uint8List bytes) async => throw UnimplementedError();
  Future<BackupSummary> restore(Uint8List bytes) async => throw UnimplementedError();
  String suggestedFileName() => 'tg-music-backup.tgmbackup';
}
