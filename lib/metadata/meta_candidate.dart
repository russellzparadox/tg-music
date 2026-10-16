import '../core/models/track.dart';
import '../core/text.dart';

/// Where a candidate came from.
enum MetaSource { itunes, deezer, musicbrainz }

extension MetaSourceLabel on MetaSource {
  String get label => switch (this) {
        MetaSource.itunes => 'iTunes',
        MetaSource.deezer => 'Deezer',
        MetaSource.musicbrainz => 'MusicBrainz',
      };
}

/// One possible match for a song, from one or several sources.
class MetaCandidate {
  const MetaCandidate({
    required this.title,
    required this.artist,
    required this.sources,
    this.album,
    this.genre,
    this.year,
    this.trackNumber,
    this.duration,
    this.artworkUrl,
  });

  final String title;
  final String artist;
  final Set<MetaSource> sources;
  final String? album;
  final String? genre;
  final int? year;
  final int? trackNumber;
  final Duration? duration;

  /// A cover at a useful size (about 500-600 px).
  final String? artworkUrl;

  /// Fills the gaps of this candidate from [other] (same song, other source).
  MetaCandidate mergedWith(MetaCandidate other) => MetaCandidate(
        title: title,
        artist: artist,
        sources: {...sources, ...other.sources},
        album: album ?? other.album,
        genre: genre ?? other.genre,
        year: year ?? other.year,
        trackNumber: trackNumber ?? other.trackNumber,
        duration: duration ?? other.duration,
        artworkUrl: artworkUrl ?? other.artworkUrl,
      );
}

/// What we know about the song being looked up.
class MetaQuery {
  const MetaQuery({required this.title, this.artist, this.album, this.duration});

  final String title;

  /// Null when the artist is unknown.
  final String? artist;
  final String? album;

  /// Null or zero when unknown.
  final Duration? duration;

  factory MetaQuery.fromTrack(Track t) {
    final artist = t.artist.trim();
    final album = t.album.trim();
    return MetaQuery(
      title: t.title.trim(),
      artist: artist.isEmpty || artist == Track.unknownArtist ? null : artist,
      album: album.isEmpty || album == Track.unknownAlbum ? null : album,
      duration: t.duration > Duration.zero ? t.duration : null,
    );
  }

  /// Search text for the services.
  String get searchText => [
        if (artist != null) normalizeMeta(artist!),
        normalizeMeta(title),
      ].where((s) => s.isNotEmpty).join(' ');
}

// ---- normalisation and similarity ----

final _brackets = RegExp(r'\([^)]*\)|\[[^\]]*\]|\{[^}]*\}|（[^）]*）');
final _featTail = RegExp(r'\s(feat|ft|featuring)\.?\s.*$');
final _versionTail = RegExp(
    r'\s-\s.*(remaster|version|edit|mix|live|mono|stereo|single).*$');
final _punct = RegExp(r'[^\p{L}\p{N}\s]', unicode: true);
final _spaces = RegExp(r'\s+');

/// Lower-cases and folds a title or artist for comparison: Arabic letter
/// variants become Persian ones (ي ك), diacritics, tatweel and zero-width
/// characters go (a half-space becomes a space), Persian and Arabic digits
/// become ASCII, bracketed parts and "feat." tails are dropped, punctuation
/// becomes a space.
String normalizeMeta(String input) {
  var s = sanitizeUtf16(input).toLowerCase();
  const map = {
    'ي': 'ی', 'ى': 'ی', 'ك': 'ک', 'ة': 'ه', 'ۀ': 'ه', 'آ': 'ا',
    'أ': 'ا', 'إ': 'ا', 'ؤ': 'و', '‌': ' ', 'ـ': '',
    '​': '', '‍': '', '‎': '', '‏': '', '﻿': '',
    '۰': '0', '۱': '1', '۲': '2', '۳': '3', '۴': '4',
    '۵': '5', '۶': '6', '۷': '7', '۸': '8', '۹': '9',
    '٠': '0', '١': '1', '٢': '2', '٣': '3', '٤': '4',
    '٥': '5', '٦': '6', '٧': '7', '٨': '8', '٩': '9',
    '&': ' and ',
  };
  final b = StringBuffer();
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    if ((r >= 0x064B && r <= 0x065F) || r == 0x0670) continue; // diacritics
    b.write(map[ch] ?? ch);
  }
  s = b.toString().replaceAll(_brackets, ' ');
  s = ' ${s.replaceAll(_spaces, ' ')}';
  s = s.replaceAll(_featTail, '').replaceAll(_versionTail, '');
  s = s.replaceAll(_punct, ' ').replaceAll(_spaces, ' ').trim();
  return s;
}

Set<String> _tokens(String normalized) => {
      for (final t in normalized.split(' '))
        if (t.isNotEmpty && t != 'and' && t != 'و') t,
    };

/// 0..1 similarity of two already normalised strings: the better of word
/// overlap and character-pair overlap.
double textSimilarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  final ta = _tokens(a), tb = _tokens(b);
  var token = 0.0;
  if (ta.isNotEmpty && tb.isNotEmpty) {
    token = 2 * ta.intersection(tb).length / (ta.length + tb.length);
  }
  final ca = a.replaceAll(' ', ''), cb = b.replaceAll(' ', '');
  var pairs = 0.0;
  if (ca.length >= 2 && cb.length >= 2) {
    final pa = <String, int>{};
    for (var i = 0; i < ca.length - 1; i++) {
      pa.update(ca.substring(i, i + 2), (v) => v + 1, ifAbsent: () => 1);
    }
    var hits = 0;
    for (var i = 0; i < cb.length - 1; i++) {
      final k = cb.substring(i, i + 2);
      final n = pa[k] ?? 0;
      if (n > 0) {
        hits++;
        pa[k] = n - 1;
      }
    }
    pairs = 2 * hits / ((ca.length - 1) + (cb.length - 1));
  }
  return token > pairs ? token : pairs;
}

/// True when both titles are the same song title after normalisation.
bool titlesMatch(String a, String b) {
  final na = normalizeMeta(a).replaceAll(' ', '');
  final nb = normalizeMeta(b).replaceAll(' ', '');
  return na.isNotEmpty && na == nb;
}

/// True when the artists are the same after normalisation. A credit that
/// lists the other one among several names ("A & B" vs "A") counts.
bool artistsMatch(String a, String b) {
  final ta = _tokens(normalizeMeta(a)), tb = _tokens(normalizeMeta(b));
  if (ta.isEmpty || tb.isEmpty) return false;
  return ta.containsAll(tb) || tb.containsAll(ta);
}

/// 1 within [MetaRanker.confidentToleranceSeconds], falling to 0 at 20 s off;
/// 0.5 when either length is unknown.
double durationScore(Duration? a, Duration? b) {
  if (a == null || b == null || a == Duration.zero || b == Duration.zero) {
    return 0.5;
  }
  final d = (a - b).inMilliseconds.abs() / 1000;
  if (d <= MetaRanker.confidentToleranceSeconds) return 1;
  if (d >= 20) return 0;
  return 1 - (d - MetaRanker.confidentToleranceSeconds) /
      (20 - MetaRanker.confidentToleranceSeconds);
}

class MetaRanker {
  const MetaRanker._();

  static const confidentToleranceSeconds = 3;

  /// 0..1: title 50 %, artist 30 %, length 20 %.
  static double score(MetaQuery q, MetaCandidate c) {
    final title = titlesMatch(q.title, c.title)
        ? 1.0
        : textSimilarity(normalizeMeta(q.title), normalizeMeta(c.title));
    final double artist;
    if (q.artist == null) {
      artist = 0.5;
    } else if (artistsMatch(q.artist!, c.artist)) {
      artist = 1;
    } else {
      artist =
          textSimilarity(normalizeMeta(q.artist!), normalizeMeta(c.artist));
    }
    return 0.5 * title + 0.3 * artist + 0.2 * durationScore(q.duration, c.duration);
  }

  /// Best first. Equal scores keep their order.
  static List<MetaCandidate> rank(MetaQuery q, Iterable<MetaCandidate> items) {
    final scored = [
      for (final (i, c) in items.indexed) (score(q, c), i, c),
    ]..sort((a, b) {
        final byScore = b.$1.compareTo(a.$1);
        return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
      });
    return [for (final s in scored) s.$3];
  }

  /// The rule for changing a song without asking: title and artist match
  /// after normalisation, both lengths are known and within 3 s.
  static bool isConfident(MetaQuery q, MetaCandidate c) {
    if (q.artist == null) return false;
    final qd = q.duration, cd = c.duration;
    if (qd == null || cd == null || qd == Duration.zero) return false;
    if ((qd - cd).inMilliseconds.abs() > confidentToleranceSeconds * 1000) {
      return false;
    }
    return titlesMatch(q.title, c.title) && artistsMatch(q.artist!, c.artist);
  }

  /// The best confident candidate, or null.
  static MetaCandidate? bestConfident(
      MetaQuery q, Iterable<MetaCandidate> items) {
    for (final c in rank(q, items)) {
      if (isConfident(q, c)) return c;
    }
    return null;
  }

  /// Merges candidates that are the same recording (title, artist, album)
  /// from different sources.
  static List<MetaCandidate> merge(Iterable<MetaCandidate> items) {
    final byKey = <String, MetaCandidate>{};
    for (final c in items) {
      final key = '${normalizeMeta(c.title)}|${normalizeMeta(c.artist)}|'
          '${normalizeMeta(c.album ?? '')}';
      final old = byKey[key];
      byKey[key] = old == null ? c : old.mergedWith(c);
    }
    return byKey.values.toList();
  }
}
