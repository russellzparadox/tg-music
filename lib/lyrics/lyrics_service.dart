import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../data/lyrics_dao.dart';
import 'embedded_lyrics.dart';
import 'lrc_parser.dart';
import 'lrclib_client.dart';
import 'lyrics_provider.dart';
import 'lyrics_settings.dart';
import 'providers/lrclib_provider.dart';
import 'providers/netease_provider.dart';
import 'providers/ovh_provider.dart';
import 'providers/qq_provider.dart';

export 'lrc_parser.dart' show LyricLine;

/// Lyrics for one track (feature E). [source] is a provider id ('lrclib',
/// 'netease', 'qqmusic', 'ovh'), 'embedded' or 'none'.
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

/// Every provider that was asked failed (network, block, timeout) and there
/// is nothing cached to show. Unlike a miss (null), this is not remembered, so
/// the next open tries again. [tried] names the providers, for the message.
class LyricsUnavailableException implements Exception {
  const LyricsUnavailableException(this.cause, {this.tried = const []});
  final Object cause;

  /// Display names of the providers that failed.
  final List<String> tried;

  @override
  String toString() => 'LyricsUnavailableException: $cause';
}

/// Reads the lyrics tag of a local file. Injected in tests.
typedef EmbeddedReader = Future<String?> Function(String path);

/// Finds lyrics: cache, then embedded tags, then the enabled providers in the
/// user's order (feature E).
///
/// Lookups never need the file on disk: a streamed track without a local copy
/// goes straight to the providers.
class LyricsService {
  /// With [providers] omitted, [client] (when given) is the only provider, and
  /// otherwise the four built-in ones are used. [settings] is read on every
  /// lookup so changes apply at once; omitted, all of [providers] are asked in
  /// order, preferring synced text.
  LyricsService(
    this.dao, {
    LrclibClient? client,
    List<LyricsProvider>? providers,
    LyricsSettings Function()? settings,
    EmbeddedReader? readEmbedded,
    DateTime Function()? clock,
    this.providerTimeout = const Duration(seconds: 10),
  }) : providers =
           providers ??
           (client != null ? [LrclibProvider(client)] : defaultProviders()),
       // ignore: prefer_initializing_formals
       _settings = settings,
       _readEmbedded = readEmbedded ?? readEmbeddedLyrics,
       _clock = clock ?? DateTime.now;

  /// LRCLIB, NetEase, QQ Music and lyrics.ovh.
  static List<LyricsProvider> defaultProviders() => [
    LrclibProvider(),
    NeteaseProvider(),
    QqMusicProvider(),
    OvhProvider(),
  ];

  final LyricsDao dao;
  final List<LyricsProvider> providers;
  final Duration providerTimeout;
  final LyricsSettings Function()? _settings;
  final EmbeddedReader _readEmbedded;
  final DateTime Function() _clock;

  /// How long a "no lyrics anywhere" answer is trusted before asking again.
  static const Duration negativeTtl = Duration(days: 7);

  LyricsSettings get _current =>
      _settings?.call() ??
      LyricsSettings(order: [for (final p in providers) p.id]);

  /// The enabled providers, in the user's order.
  List<LyricsProvider> get enabledProviders {
    final s = _current;
    final byId = {for (final p in providers) p.id: p};
    return [
      for (final id in s.enabledIds)
        if (byId[id] != null) byId[id]!,
    ];
  }

  /// Returns the lyrics, or null when none exist. Throws
  /// [LyricsUnavailableException] when every provider failed and nothing is
  /// cached.
  Future<Lyrics?> lyricsFor(Track track, {bool forceRefresh = false}) {
    // One lookup per track at a time: the background prefetch and the lyrics
    // screen share the same request instead of asking the providers twice.
    final running = _inflight[track.id];
    if (running != null && !forceRefresh) return running;
    final future = _lookup(track, forceRefresh: forceRefresh);
    _inflight[track.id] = future;
    return future.whenComplete(() {
      if (identical(_inflight[track.id], future)) _inflight.remove(track.id);
    });
  }

  final Map<String, Future<Lyrics?>> _inflight = {};

  /// Whether a lookup for [trackId] is running right now.
  bool isFetching(String trackId) => _inflight.containsKey(trackId);

  Future<Lyrics?> _lookup(Track track, {required bool forceRefresh}) async {
    final cached = await dao.get(track.id);
    if (cached != null && !forceRefresh) {
      final negative = cached.source == 'none';
      final fresh = _clock().difference(cached.fetchedAt) < negativeTtl;
      if (negative ? fresh : !_plainOnlyStale(cached)) {
        return _fromRow(cached);
      }
    }

    // An unreadable file means no embedded text, not a failed lookup.
    final embedded = track.isDownloaded
        ? await _readEmbedded(track.localPath!).catchError((Object _) => null)
        : null;
    if (embedded != null && looksSynced(embedded)) {
      await _store(track.id, 'embedded', synced: embedded);
      return _build('embedded', synced: embedded);
    }

    final preferSynced = _current.preferSynced;
    final failed = <LyricsProvider>[];
    Object? failure;
    var answered = 0;
    var attempts = 0;
    ({LyricsProvider provider, LyricsResult result})? plainHit;

    for (final provider in enabledProviders) {
      attempts++;
      LyricsResult? result;
      try {
        result = await provider.fetch(track, timeout: providerTimeout);
        answered++;
      } on ProviderUnavailableException catch (e) {
        failed.add(provider);
        failure ??= e;
        Diagnostics.log(
          'lyrics',
          '${provider.displayName} unavailable for ${track.id}: $e',
        );
        continue;
      } catch (e) {
        // A bug or odd payload in one provider must not hide the others.
        failed.add(provider);
        failure ??= e;
        Diagnostics.log(
          'lyrics',
          '${provider.displayName} failed for ${track.id}: $e',
        );
        continue;
      }
      if (result == null) continue;
      final built = _buildResult(provider.id, result);
      if (built == null) continue;
      if (built.synced || built.instrumental || !preferSynced) {
        await _storeResult(track.id, provider.id, result);
        return built;
      }
      plainHit ??= (provider: provider, result: result);
    }

    if (plainHit != null) {
      await _storeResult(track.id, plainHit.provider.id, plainHit.result);
      return _buildResult(plainHit.provider.id, plainHit.result);
    }

    if (embedded != null) {
      await _store(track.id, 'embedded', plain: embedded);
      return _build('embedded', plain: embedded);
    }

    if (attempts > 0 && failed.length == attempts) {
      // While refreshing, an older answer beats an error.
      if (cached != null && cached.source != 'none') return _fromRow(cached);
      throw LyricsUnavailableException(
        failure!,
        tried: [for (final p in failed) p.displayName],
      );
    }

    // Some provider answered with nothing. If others were down the answer is
    // not trustworthy enough to remember, so it is asked again next time.
    if (failed.isEmpty && answered > 0) await _store(track.id, 'none');
    return null;
  }

  /// The stored lyrics for [trackId], or null when none are stored (a stored
  /// "no lyrics" answer counts as none). Never touches the network.
  Future<Lyrics?> cachedLyrics(String trackId) async {
    final row = await dao.get(trackId);
    return row == null ? null : _fromRow(row);
  }

  /// Fetches from one provider only (the "try another source" menu) and
  /// replaces the cached lyrics with its answer. Returns null, leaving the
  /// cache alone, when that provider has nothing for the track. Throws
  /// [LyricsUnavailableException] when it cannot be reached.
  Future<Lyrics?> fetchFrom(Track track, String providerId) async {
    final provider = providers.where((p) => p.id == providerId).firstOrNull;
    if (provider == null) return null;
    try {
      final result = await provider.fetch(track, timeout: providerTimeout);
      if (result == null) return null;
      final built = _buildResult(provider.id, result);
      if (built == null) return null;
      await _storeResult(track.id, provider.id, result);
      return built;
    } on ProviderUnavailableException catch (e) {
      throw LyricsUnavailableException(e, tried: [provider.displayName]);
    }
  }

  Lyrics? _buildResult(String source, LyricsResult r) => _build(
    source,
    synced: r.synced,
    plain: r.plain,
    instrumental: r.instrumental,
  );

  Future<void> _storeResult(String trackId, String source, LyricsResult r) =>
      _store(
        trackId,
        source,
        synced: r.synced,
        plain: r.plain,
        instrumental: r.instrumental,
      );

  /// Builds before this date dropped LRCLIB's synced text, so their
  /// plain-only answers are looked up once more.
  static final DateTime syncedFixDate = DateTime.utc(2026, 10, 15, 7);

  bool _plainOnlyStale(LyricsRow row) {
    if (row.source == 'embedded' || row.source == 'none') return false;
    if (row.instrumental) return false;
    if (row.syncedLrc != null && row.syncedLrc!.trim().isNotEmpty) return false;
    if (row.source == 'lrclib' && row.fetchedAt.isBefore(syncedFixDate)) {
      return true;
    }
    // Anything else is permanent: stored lyrics are read from the database
    // with no network call until the user refreshes or changes source.
    return false;
  }

  Future<void> _store(
    String trackId,
    String source, {
    String? synced,
    String? plain,
    bool instrumental = false,
  }) => dao.put(
    LyricsRow(
      trackId: trackId,
      source: source,
      syncedLrc: synced,
      plain: plain,
      instrumental: instrumental,
      fetchedAt: _clock(),
    ),
  );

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
