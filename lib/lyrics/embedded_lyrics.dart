import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import '../core/diagnostics.dart';

/// The lyrics tag of a downloaded file (ID3 USLT, Vorbis LYRICS, MP4 ©lyr),
/// or null when there is none or it cannot be read. Parsing runs in an
/// isolate, like the download service's tag reader.
Future<String?> readEmbeddedLyrics(String path) async {
  try {
    final raw = await Isolate.run(() => _readLyricsSync(path))
        .timeout(const Duration(seconds: 10));
    if (raw == null || raw.trim().isEmpty) return null;
    return raw;
  } catch (e) {
    Diagnostics.log('lyrics', 'embedded lyrics unreadable: $e');
    return null;
  }
}

String? _readLyricsSync(String path) =>
    readMetadata(File(path), getImage: false).lyrics;
