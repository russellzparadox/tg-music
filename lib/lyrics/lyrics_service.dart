import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/lyrics_dao.dart';
import 'embedded_lyrics.dart';
import 'lrc_parser.dart';
import 'lrclib_client.dart';

export 'lrc_parser.dart' show LyricLine;

/// Lyrics for one track (feature E). [source] is 'lrclib', 'embedded' or
/// 'none'.
class Lyrics {
  const Lyrics({
    this.lines = const [],
    this.plain,
    this.instrumental = false,
    required this.source,
  });

  final List<LyricLine> lines;
  final String? plain;
  final bool instrumental;
  final String source;

  bool get synced => lines.isNotEmpty;
}

/// LRCLIB could not be reached and there is nothing cached to show. Unlike a
/// miss (null), this is not remembered, so the next open tries again.
class LyricsUnavailableException implements Exception {
  const LyricsUnavailableException(this.cause);
  final Object cause;

  @override
  String toString() => 'LyricsUnavailableException: $cause';
}

/// Reads the lyrics tag of a local file. Injected in tests.
typedef EmbeddedReader = Future<String?> Function(String path);

/// Finds lyrics: cache, then embedded tags, then LRCLIB (feature E).
///
/// Lookups never need the file on disk: a streamed track without a local copy
/// goes straight to LRCLIB.
class LyricsService {
  LyricsService(
    this.dao, {
    LrclibClient? client,
    EmbeddedReader? readEmbedded,
    DateTime Function()? clock,
  })  : client = client ?? LrclibClient(),
        _readEmbedded = readEmbedded ?? readEmbeddedLyrics,
        _clock = clock ?? DateTime.now;

  final LyricsDao dao;
  final LrclibClient client;
  final EmbeddedReader _readEmbedded;
  final DateTime Function() _clock;

  /// How long a "no lyrics anywhere" answer is trusted before asking again.
  static const Duration negativeTtl = Duration(days: 1);

  /// Returns the lyrics, or null when none exist. Throws
  /// [LyricsUnavailableException] when LRCLIB is unreachable and nothing is
  /// cached.
  Future<Lyrics?> lyricsFor(Track track, {bool forceRefresh = false}) async {
    final cached = await dao.get(track.id);
    if (cached != null && !forceRefresh) {
      final negative = cached.source == 'none';
      final fresh = _clock().difference(cached.fetchedAt) < negativeTtl;
      if (negative ? fresh : !_plainOnlyStale(cached)) {
        return _fromRow(cached);
      }
    }

    final embedded = track.isDownloaded
        ? await _readEmbedded(track.localPath!)
        : null;
    if (embedded != null && looksSynced(embedded)) {
      await _store(track.id, 'embedded', synced: embedded);
      return _build('embedded', synced: embedded);
    }

    LrclibResult? remote;
    Object? failure;
    try {
      remote = await client.fetch(track);
    } on LrclibUnavailableException catch (e) {
      failure = e;
      Diagnostics.log('lyrics', 'LRCLIB unavailable for ${track.id}: $e');
    }

    if (remote != null) {
      final built = _build(
        'lrclib',
        synced: remote.syncedLrc,
        plain: remote.plainLyrics,
        instrumental: remote.instrumental,
      );
      if (built != null) {
        await _store(
          track.id,
          'lrclib',
          synced: remote.syncedLrc,
          plain: remote.plainLyrics,
          instrumental: remote.instrumental,
        );
        return built;
      }
    }

    if (embedded != null) {
      await _store(track.id, 'embedded', plain: embedded);
      return _build('embedded', plain: embedded);
    }

    if (failure != null) {
      // While refreshing, an older answer beats an error.
      if (cached != null && cached.source != 'none') return _fromRow(cached);
      throw LyricsUnavailableException(failure);
    }

    // LRCLIB answered and had nothing: remember that for a day.
    await _store(track.id, 'none');
    return null;
  }

  /// Builds before this date dropped LRCLIB's synced text, so their
  /// plain-only answers are looked up once more.
  static final DateTime syncedFixDate = DateTime.utc(2026, 10, 15, 7);

  /// A plain-only LRCLIB answer is re-checked after this long, in case
  /// someone has added timings since.
  static const Duration plainRecheck = Duration(days: 7);

  bool _plainOnlyStale(LyricsRow row) {
    if (row.source != 'lrclib' || row.instrumental) return false;
    if (row.syncedLrc != null && row.syncedLrc!.trim().isNotEmpty) return false;
    return row.fetchedAt.isBefore(syncedFixDate) ||
        _clock().difference(row.fetchedAt) >= plainRecheck;
  }

  Future<void> _store(
    String trackId,
    String source, {
    String? synced,
    String? plain,
    bool instrumental = false,
  }) =>
      dao.put(LyricsRow(
        trackId: trackId,
        source: source,
        syncedLrc: synced,
        plain: plain,
        instrumental: instrumental,
        fetchedAt: _clock(),
      ));

  Lyrics? _fromRow(LyricsRow row) {
    if (row.source == 'none') return null;
    return _build(
      row.source,
      synced: row.syncedLrc,
      plain: row.plain,
      instrumental: row.instrumental,
    );
  }

  /// Null when there is no usable text, so a bad source counts as a miss.
  static Lyrics? _build(
    String source, {
    String? synced,
    String? plain,
    bool instrumental = false,
  }) {
    if (instrumental) return Lyrics(instrumental: true, source: source);
    final lines = synced == null ? const <LyricLine>[] : parseLrc(synced);
    final text = plain == null || plain.trim().isEmpty ? null : plain;
    // Timestamps with no words at all are as good as no lyrics.
    final hasWords = lines.any((l) => l.text.isNotEmpty);
    if (!hasWords && text == null) return null;
    if (!hasWords) return Lyrics(plain: text, source: source);
    return Lyrics(lines: lines, plain: text, source: source);
  }
}
