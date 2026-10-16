import '../core/models/track.dart';
import 'lrclib_client.dart' show LrclibQuery;

/// One search hit from a provider, reduced to what matching needs.
class LyricsCandidate {
  const LyricsCandidate({
    required this.title,
    this.artists = const [],
    this.durationSeconds,
  });

  final String title;
  final List<String> artists;

  /// Null when the provider did not say.
  final double? durationSeconds;
}

/// Compares provider search hits with the track being played, strictly: a
/// wrong song's lyrics are worse than none.
class LyricsMatcher {
  LyricsMatcher._();

  /// A hit must be this close in length to the track (when both are known).
  static const double durationTolerance = 3;

  /// When no artist matches (different script or spelling), a hit is still
  /// accepted if the title is identical and the length agrees this closely.
  static const double strongDurationTolerance = 1.5;

  /// Lower-case letters and digits only, with Arabic letter variants unified
  /// (Persian ی/ک, Arabic ي/ك) and diacritics and tatweel dropped.
  static String fold(String s) {
    final b = StringBuffer();
    for (final r in s.toLowerCase().runes) {
      switch (r) {
        case 0x064A: // Arabic yeh
        case 0x0649: // alef maksura
          b.writeCharCode(0x06CC); // Persian yeh
        case 0x0643: // Arabic kaf
          b.writeCharCode(0x06A9); // Persian keheh
        case 0x0629: // teh marbuta
          b.writeCharCode(0x0647); // heh
        case 0x0622: // alef madda
        case 0x0623:
        case 0x0625:
          b.writeCharCode(0x0627);
        default:
          if ((r >= 0x064B && r <= 0x065F) || r == 0x0640 || r == 0x0670) {
            break; // harakat, tatweel
          }
          b.writeCharCode(r);
      }
    }
    return b
        .toString()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  }

  static final RegExp _brackets = RegExp(r'\s*[\(\[\{（【][^\)\]\}）】]*[\)\]\}）】]');
  static final RegExp _artistSplit = RegExp(
    r'\s*(?:,|،|;|/|\\|&|\sx\s|\s(?:feat\.?|ft\.?|featuring|with|and)\s)\s*',
    caseSensitive: false,
  );

  /// Title without bracketed parts and "feat." tails, folded.
  static String coreTitle(String title) =>
      fold(LrclibQuery.stripFeat(title.replaceAll(_brackets, '')));

  static List<String> _artistParts(Iterable<String> names) => [
        for (final n in names)
          for (final p in n.split(_artistSplit))
            if (fold(p).isNotEmpty) fold(p),
      ];

  /// Null to reject; otherwise a score where higher is better.
  static double? score(Track track, LyricsCandidate c) {
    final q = LrclibQuery.fromTrack(track);
    final wantFull = fold(q.title);
    final wantCore = coreTitle(q.title);
    final candFull = fold(c.title);
    final candCore = coreTitle(c.title);
    if (wantCore.isEmpty || candCore.isEmpty) return null;

    final wantSeconds = track.duration.inMilliseconds / 1000;
    final haveWant = wantSeconds > 0;
    final haveCand = c.durationSeconds != null && c.durationSeconds! > 0;
    final diff =
        haveWant && haveCand ? (c.durationSeconds! - wantSeconds).abs() : null;
    if (diff != null && diff > durationTolerance) return null;

    // Title: exact beats core-equal beats containment.
    double title;
    if (wantFull == candFull) {
      title = 3;
    } else if (wantCore == candCore) {
      title = 2;
    } else {
      final shorter =
          wantCore.length <= candCore.length ? wantCore : candCore;
      final longer = wantCore.length <= candCore.length ? candCore : wantCore;
      final contained = shorter.length >= 4 &&
          longer.contains(shorter) &&
          shorter.length / longer.length >= 0.6;
      // Containment alone is weak: only with a confirmed length.
      if (!contained || diff == null) return null;
      title = 1;
    }

    final wantArtists = q.artist == null ? <String>[] : _artistParts([q.artist!]);
    final candArtists = _artistParts(c.artists);
    var artist = 0.0;
    if (wantArtists.isNotEmpty) {
      var matched = false;
      for (final w in wantArtists) {
        for (final a in candArtists) {
          if (w == a ||
              (w.length >= 3 && a.length >= 3 && (w.contains(a) || a.contains(w)))) {
            matched = true;
          }
        }
      }
      if (matched) {
        artist = 2;
      } else {
        // Different script or spelling: only a very tight length match on an
        // identical title is trusted.
        final strong = title >= 2 &&
            wantCore.length >= 3 &&
            diff != null &&
            diff <= strongDurationTolerance;
        if (!strong) return null;
      }
    } else if (diff == null) {
      // No artist and no length on one side: nothing to confirm the title.
      return null;
    }

    return title * 10 + artist * 5 - (diff ?? 1.5);
  }

  /// The best accepted hit, or null when none is good enough.
  static T? pick<T>(
    Track track,
    Iterable<T> hits,
    LyricsCandidate Function(T) toCandidate,
  ) {
    T? best;
    var bestScore = double.negativeInfinity;
    for (final h in hits) {
      final s = score(track, toCandidate(h));
      if (s != null && s > bestScore) {
        best = h;
        bestScore = s;
      }
    }
    return best;
  }

  /// Search strings to try for [track], best first: "artist title" for the
  /// cleaned tags, then the first artist alone, then the title only. At most
  /// [max] entries.
  static List<String> searchTerms(Track track, {int max = 3}) {
    final out = <String>[];
    for (final q in LrclibQuery.attemptsFor(track)) {
      final s = q.artist == null ? q.title : '${q.artist} ${q.title}';
      if (!out.contains(s)) out.add(s);
      if (out.length >= max) break;
    }
    return out;
  }
}
