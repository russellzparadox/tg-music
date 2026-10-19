import '../core/models/track.dart';

/// Songs shorter than this are never scrobbled (Last.fm rule).
const Duration minScrobbleLength = Duration(seconds: 30);

/// A listen counts once half the song or this much has played, whichever is
/// first.
const Duration maxScrobbleAfter = Duration(minutes: 4);

/// What Last.fm needs to know about one song.
class ScrobbleInfo {
  const ScrobbleInfo({
    required this.artist,
    required this.title,
    required this.duration,
    this.album,
  });

  final String artist;
  final String title;
  final String? album;
  final Duration duration;
}

/// A listen waiting to be sent. [timestamp] is the start time in epoch seconds.
class PendingScrobble {
  const PendingScrobble({
    required this.artist,
    required this.title,
    required this.timestamp,
    this.album,
    this.duration = 0,
  });

  final String artist;
  final String title;
  final int timestamp;
  final String? album;

  /// Length of the song in seconds, 0 when unknown.
  final int duration;

  Map<String, Object?> toJson() => {
    'a': artist,
    't': title,
    'ts': timestamp,
    if (album != null) 'al': album,
    if (duration > 0) 'd': duration,
  };

  factory PendingScrobble.fromJson(Map<String, dynamic> json) =>
      PendingScrobble(
        artist: json['a'] as String,
        title: json['t'] as String,
        timestamp: (json['ts'] as num).toInt(),
        album: json['al'] as String?,
        duration: (json['d'] as num?)?.toInt() ?? 0,
      );
}

/// A like or unlike to mirror on Last.fm.
class LoveRequest {
  const LoveRequest({
    required this.artist,
    required this.title,
    required this.love,
  });

  final String artist;
  final String title;
  final bool love;

  Map<String, Object?> toJson() => {'a': artist, 't': title, 'l': love};

  factory LoveRequest.fromJson(Map<String, dynamic> json) => LoveRequest(
    artist: json['a'] as String,
    title: json['t'] as String,
    love: json['l'] as bool,
  );
}

/// Half the song, capped at [maxScrobbleAfter].
Duration scrobbleThreshold(Duration length) {
  final half = length ~/ 2;
  return half < maxScrobbleAfter ? half : maxScrobbleAfter;
}

/// "Artist - Title" split at the first " - ", or null when it does not fit.
(String, String)? splitArtistTitle(String text) {
  final i = text.indexOf(' - ');
  if (i <= 0) return null;
  final artist = text.substring(0, i).trim();
  final title = text.substring(i + 3).trim();
  if (artist.isEmpty || title.isEmpty) return null;
  return (artist, title);
}

/// The (artist, title) Last.fm should get for [track], or null when the song
/// has no usable artist. An unknown artist falls back to "Artist - Title" in
/// the title.
(String, String)? identityFor(Track track) {
  final artist = track.artist.trim();
  final title = track.title.trim();
  if (artist.isNotEmpty && artist != Track.unknownArtist) {
    return title.isEmpty ? null : (artist, title);
  }
  return splitArtistTitle(title);
}

/// What to scrobble for [track], or null when it must be skipped (too short
/// or no usable artist).
ScrobbleInfo? scrobbleInfoFor(Track track) {
  if (track.duration <= minScrobbleLength) return null;
  final identity = identityFor(track);
  if (identity == null) return null;
  final album = track.album.trim();
  return ScrobbleInfo(
    artist: identity.$1,
    title: identity.$2,
    album: album.isEmpty || album == Track.unknownAlbum ? null : album,
    duration: track.duration,
  );
}
