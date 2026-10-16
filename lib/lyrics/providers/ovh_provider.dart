import '../../core/models/track.dart';
import '../lrclib_client.dart' show LrclibQuery;
import '../lyrics_matching.dart';
import '../lyrics_provider.dart';

/// lyrics.ovh: plain text lyrics looked up by exact artist and title. It
/// has no search and no length, so a track without a known artist is skipped
/// rather than guessed at.
class OvhProvider extends LyricsProvider {
  OvhProvider({LyricsHttpGet? get}) : _get = get ?? defaultLyricsHttpGet;

  final LyricsHttpGet _get;

  @override
  String get id => 'ovh';

  @override
  String get displayName => 'lyrics.ovh';

  @override
  bool get returnsSynced => false;

  @override
  Future<LyricsResult?> fetch(
    Track track, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final seen = <String>{};
    var asked = 0;
    for (final q in LrclibQuery.attemptsFor(track)) {
      final artist = q.artist;
      if (artist == null) continue;
      if (!seen.add('${LyricsMatcher.fold(artist)}|${LyricsMatcher.fold(q.title)}')) {
        continue;
      }
      if (++asked > 2) break;
      final res = await providerGet(
        _get,
        Uri(
          scheme: 'https',
          host: 'api.lyrics.ovh',
          pathSegments: ['v1', artist, q.title],
        ),
        timeout: timeout,
      );
      if (res.statusCode != 200) continue; // 404: "No lyrics found"
      final parsed = parse(res.body);
      if (parsed != null) return parsed;
    }
    return null;
  }

  /// Reads a `/v1/<artist>/<title>` response.
  static LyricsResult? parse(String body) {
    final json = decodeJsonObject(body);
    final raw = json['lyrics'];
    if (raw is! String) return null;
    var lines = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    // lyrics.ovh often starts with "Paroles de la chanson X par Y".
    if (lines.isNotEmpty &&
        RegExp(r'^paroles de la chanson ', caseSensitive: false)
            .hasMatch(lines.first.trim())) {
      lines = lines.sublist(1);
    }
    final text = lines.join('\n').trim();
    if (text.isEmpty) return null;
    return LyricsResult(plain: text.replaceAll(RegExp(r'\n{3,}'), '\n\n'));
  }
}
