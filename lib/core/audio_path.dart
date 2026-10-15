import 'dart:io';

/// Path fragments of TDLib folders that never hold a song.
const _nonAudioDirs = [
  '/profile_photos/',
  '/thumbnails/',
  '/photos/',
  '/stickers/',
];

const _nonAudioExtensions = ['.jpg', '.jpeg', '.png', '.webp', '.gif'];

/// True when [path] is an image or sits in a TDLib photo folder, so it cannot
/// be a track's audio. An older build saved such paths for tracks whose stored
/// TDLib file id had come to point at another file.
bool isNonAudioPath(String path) {
  final lower = path.toLowerCase().replaceAll('\\', '/');
  for (final ext in _nonAudioExtensions) {
    if (lower.endsWith(ext)) return true;
  }
  for (final dir in _nonAudioDirs) {
    if (lower.contains(dir)) return true;
  }
  return false;
}

/// True when [path] exists, is not a non-audio path and, when the track's
/// [expectedSize] is known, is at least half that size (a 21 KB file is not a
/// 12 MB song).
bool isUsableAudioFile(String? path, int expectedSize) {
  if (path == null || path.isEmpty || isNonAudioPath(path)) return false;
  try {
    final file = File(path);
    if (!file.existsSync()) return false;
    if (expectedSize > 0 && file.lengthSync() * 2 < expectedSize) return false;
    return true;
  } catch (_) {
    return false;
  }
}
