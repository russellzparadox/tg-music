import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';

/// The ReplayGain track gain of a downloaded file in dB, or null when it is
/// unknown. Only Vorbis comments (Ogg, Opus, FLAC) carry a readable
/// REPLAYGAIN_TRACK_GAIN here; MP3/M4A files return null and play unchanged.
/// Results (including nulls) are memoized per track id.
Future<double?> replayGainFor(Track track) async {
  if (!track.isDownloaded) return null;
  final key = track.id;
  if (_cache.containsKey(key)) return _cache[key];
  final path = track.localPath!;
  double? db;
  try {
    final raw = await Isolate.run(() => _readGainSync(path))
        .timeout(const Duration(seconds: 10));
    db = raw == null ? null : parseReplayGainDb(raw);
  } catch (e) {
    Diagnostics.log('tuning', 'replaygain unreadable: $e');
    db = null;
  }
  _remember(key, db);
  return db;
}

/// Max memoized tracks; the oldest entry is dropped first.
const int _cacheLimit = 200;
final LinkedHashMap<String, double?> _cache = LinkedHashMap();

void _remember(String key, double? db) {
  _cache.remove(key);
  _cache[key] = db;
  while (_cache.length > _cacheLimit) {
    _cache.remove(_cache.keys.first);
  }
}

/// Clears the memo (tests, or after files change).
void clearReplayGainCache() => _cache.clear();

String? _readGainSync(String path) {
  final file = File(path);
  if (!file.existsSync()) return null;
  final tags = readAllMetadata(file, getImage: false);
  if (tags is VorbisMetadata && tags.replayGainTrackGain.isNotEmpty) {
    return tags.replayGainTrackGain.first;
  }
  return null;
}

final RegExp _gainPattern = RegExp(
  r'^([+-]?\d+(?:\.\d+)?|[+-]?\.\d+)\s*(?:db)?$',
  caseSensitive: false,
);

/// Parses a ReplayGain value such as `"-6.20 dB"`, `"+3.1dB"` or `"-6.2"`.
/// Returns null for anything else; clamps to [-20, +20] dB.
double? parseReplayGainDb(String raw) {
  final match = _gainPattern.firstMatch(raw.trim());
  if (match == null) return null;
  final value = double.tryParse(match.group(1)!);
  if (value == null || !value.isFinite) return null;
  return value.clamp(-20.0, 20.0).toDouble();
}
