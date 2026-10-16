import 'dart:convert';

import '../../core/models/track.dart';
import '../lyrics_matching.dart';
import '../lyrics_provider.dart';

/// QQ Music, through its public web endpoints (no key; the lyric endpoint
/// insists on a `Referer: https://y.qq.com/` header).
class QqMusicProvider extends LyricsProvider {
  QqMusicProvider({LyricsHttpGet? get}) : _get = get ?? defaultLyricsHttpGet;

  final LyricsHttpGet _get;

  static const Map<String, String> _headers = {
    'Referer': 'https://y.qq.com/',
  };

  @override
  String get id => 'qqmusic';

  @override
  String get displayName => 'QQ Music';

  @override
  bool get returnsSynced => true;

  @override
  Future<LyricsResult?> fetch(
    Track track, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final tried = <String>{};
    for (final term in LyricsMatcher.searchTerms(track)) {
      final res = await providerGet(
        _get,
        Uri.https('c.y.qq.com', '/soso/fcgi-bin/client_search_cp', {
          'w': term,
          'format': 'json',
          'n': '10',
          'p': '1',
        }),
        headers: _headers,
        timeout: timeout,
      );
      if (res.statusCode != 200) continue;
      final mid = pickSong(track, res.body);
      if (mid == null || !tried.add(mid)) continue;

      final lyric = await providerGet(
        _get,
        Uri.https('c.y.qq.com', '/lyric/fcgi-bin/fcg_query_lyric_new.fcg', {
          'songmid': mid,
          'format': 'json',
          'nobase64': '1',
        }),
        headers: _headers,
        timeout: timeout,
      );
      if (lyric.statusCode != 200) continue;
      final parsed = parseLyric(lyric.body);
      if (parsed != null) return parsed;
    }
    return null;
  }

  /// Some QQ endpoints wrap JSON in `callback(...)`; strips that.
  static String _unwrap(String body) {
    final t = body.trim();
    if (t.startsWith('{')) return t;
    final open = t.indexOf('(');
    final close = t.lastIndexOf(')');
    if (open >= 0 && close > open) return t.substring(open + 1, close);
    return t;
  }

  /// The songmid of the best matching song in a search response, or null.
  /// Handles both the classic (`songname`, `songmid`, `interval`) and the
  /// `new_json` (`name`, `mid`, `interval`) field names.
  static String? pickSong(Track track, String body) {
    final json = decodeJsonObject(_unwrap(body));
    final data = json['data'];
    final song = data is Map ? data['song'] : null;
    final list = song is Map ? song['list'] : null;
    if (list is! List) return null;
    final hits = <(String, LyricsCandidate)>[];
    for (final s in list) {
      if (s is! Map) continue;
      final mid = s['songmid'] ?? s['mid'];
      final name = s['songname'] ?? s['name'] ?? s['title'];
      if (mid is! String || mid.isEmpty || name is! String) continue;
      final singers = s['singer'];
      final interval = s['interval'];
      hits.add((
        mid,
        LyricsCandidate(
          title: name,
          artists: [
            if (singers is List)
              for (final a in singers)
                if (a is Map && a['name'] is String) a['name'] as String,
          ],
          durationSeconds: interval is num && interval > 0
              ? interval.toDouble()
              : null,
        ),
      ));
    }
    return LyricsMatcher.pick(track, hits, (h) => h.$2)?.$1;
  }

  /// Reads an `fcg_query_lyric_new` response. Null when there are no lyrics.
  static LyricsResult? parseLyric(String body) {
    final json = decodeJsonObject(_unwrap(body));
    final code = json['code'] ?? json['retcode'];
    if (code is num && code != 0) return null;
    final raw = json['lyric'];
    if (raw is! String || raw.trim().isEmpty) return null;
    var text = raw;
    // Without nobase64 the field is base64; accept it too.
    if (!text.contains('[') && !text.contains('&#')) {
      try {
        text = utf8.decode(base64.decode(text.trim()));
      } on FormatException {
        // Plain text after all.
      }
    }
    text = _decodeEntities(text).replaceAll('\r', '').trim();
    if (text.isEmpty) return null;
    if (_stamp.hasMatch(text)) {
      final words = _stripMeta(text);
      if (words.isEmpty) return null;
      return LyricsResult(synced: words);
    }
    return LyricsResult(plain: text);
  }

  static final RegExp _stamp = RegExp(r'\[\d{1,3}:\d{2}(?:[.:]\d{1,3})?\]');
  static final RegExp _numEntity = RegExp(r'&#(\d+);');

  /// QQ HTML-escapes the lyric text: `&#58;` for ":", `&#10;` for newlines...
  static String _decodeEntities(String s) => s
      .replaceAllMapped(
        _numEntity,
        (m) => String.fromCharCode(int.parse(m.group(1)!)),
      )
      .replaceAll('&apos;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');

  /// Drops `[ti:..]`, `[ar:..]`, `[offset:..]` header tags; keeps stamped
  /// lines. Returns '' when no line has words.
  static String _stripMeta(String text) {
    final kept = <String>[];
    var words = false;
    for (final line in text.split('\n')) {
      final l = line.trim();
      if (l.isEmpty) continue;
      if (RegExp(r'^\[(ti|ar|al|by|length|total|re|ve):', caseSensitive: false)
          .hasMatch(l)) {
        continue;
      }
      kept.add(l);
      if (_stamp.hasMatch(l) && l.replaceAll(_stamp, '').trim().isNotEmpty) {
        words = true;
      }
    }
    return words ? kept.join('\n') : '';
  }
}
