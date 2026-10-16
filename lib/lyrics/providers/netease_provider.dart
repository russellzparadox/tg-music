import '../../core/models/track.dart';
import '../lyrics_matching.dart';
import '../lyrics_provider.dart';

/// NetEase Cloud Music, through its public web API (no key):
/// `/api/search/get` then `/api/song/lyric`.
class NeteaseProvider extends LyricsProvider {
  NeteaseProvider({LyricsHttpGet? get}) : _get = get ?? defaultLyricsHttpGet;

  final LyricsHttpGet _get;

  static const Map<String, String> _headers = {
    'Referer': 'https://music.163.com/',
    'Cookie': 'appver=2.0.2',
  };

  @override
  String get id => 'netease';

  @override
  String get displayName => 'NetEase';

  @override
  bool get returnsSynced => true;

  @override
  Future<LyricsResult?> fetch(
    Track track, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final tried = <int>{};
    for (final term in LyricsMatcher.searchTerms(track)) {
      final res = await providerGet(
        _get,
        Uri.https('music.163.com', '/api/search/get', {
          's': term,
          'type': '1',
          'limit': '10',
        }),
        headers: _headers,
        timeout: timeout,
      );
      if (res.statusCode != 200) continue;
      final hit = pickSong(track, res.body);
      if (hit == null || !tried.add(hit)) continue;

      final lyric = await providerGet(
        _get,
        Uri.https('music.163.com', '/api/song/lyric', {
          'id': '$hit',
          'lv': '1',
          'kv': '1',
          'tv': '-1',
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

  /// The id of the best matching song in a search response, or null.
  static int? pickSong(Track track, String body) {
    final json = decodeJsonObject(body);
    final result = json['result'];
    final songs = result is Map ? result['songs'] : null;
    if (songs is! List) return null;
    final hits = <(int, LyricsCandidate)>[];
    for (final s in songs) {
      if (s is! Map) continue;
      final id = s['id'];
      final name = s['name'];
      if (id is! num || name is! String) continue;
      final artists = s['artists'] ?? s['ar'];
      final ms = s['duration'] ?? s['dt'];
      hits.add((
        id.toInt(),
        LyricsCandidate(
          title: name,
          artists: [
            if (artists is List)
              for (final a in artists)
                if (a is Map && a['name'] is String) a['name'] as String,
          ],
          durationSeconds: ms is num && ms > 0 ? ms / 1000 : null,
        ),
      ));
    }
    return LyricsMatcher.pick(track, hits, (h) => h.$2)?.$1;
  }

  /// Reads a `/api/song/lyric` response. Null when the song has no lyrics.
  static LyricsResult? parseLyric(String body) {
    final json = decodeJsonObject(body);
    if (json['nolyric'] == true || json['uncollected'] == true) return null;
    final lrc = json['lrc'];
    final text = lrc is Map && lrc['lyric'] is String
        ? (lrc['lyric'] as String).trim()
        : '';
    if (text.isEmpty) return null;
    // "Pure music, please enjoy" is NetEase's marker for instrumentals.
    if (text.contains('纯音乐，请欣赏') || text.contains('纯音乐, 请欣赏')) {
      return const LyricsResult(instrumental: true);
    }
    return _classify(text);
  }

  static final RegExp _stamp = RegExp(r'\[\d{1,3}:\d{2}(?:[.:]\d{1,3})?\]');

  static LyricsResult _classify(String text) {
    if (_stamp.hasMatch(text)) return LyricsResult(synced: text);
    return LyricsResult(plain: text);
  }
}
