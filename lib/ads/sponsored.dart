import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics.dart';

/// Where the sponsored feed is read from. Overridable at build time:
/// `--dart-define=SPONSORED_FEED_URL=https://...`. This is the only place the
/// URL lives.
const String kSponsoredFeedUrl = String.fromEnvironment(
  'SPONSORED_FEED_URL',
  defaultValue: 'https://raw.githubusercontent.com/russellzparadox/tg-music/main/ads/sponsored.json',
);

/// The app version that cards with `minAppVersion` are compared against.
/// Keep in step with the version in pubspec.yaml.
const String kSponsoredAppVersion = '0.4.0';

/// The version shown in About and Diagnostics. Release builds can pass
/// `--dart-define=APP_VERSION=<name>+<build>`; it defaults to the pubspec
/// version above.
const String kAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: kSponsoredAppVersion,
);

/// Where a card comes from. House cards are sold directly by the developer;
/// network cards come from the ad network.
enum SponsoredKind { house, network }

/// One sponsored card. Parsed tolerantly: see [SponsoredCard.tryParse].
class SponsoredCard {
  const SponsoredCard({
    required this.id,
    required this.title,
    required this.text,
    required this.buttonLabel,
    required this.url,
    required this.sponsorName,
    this.imageUrl,
    this.startsAt,
    this.endsAt,
    this.weight = 1,
    this.locales,
    this.minAppVersion,
    this.badge = 'Sponsored',
    this.kind = SponsoredKind.house,
    this.imageBytes,
    this.reportClick,
  });

  /// The pool entry that stands for "ask the network for an ad now". Never
  /// shown itself; see [SponsoredSlot].
  static const String networkMarkerId = '__network__';

  /// Marker for the network slot in the picker's pool.
  static const SponsoredCard networkMarker = SponsoredCard(
    id: networkMarkerId,
    title: '',
    text: '',
    buttonLabel: '',
    url: '',
    sponsorName: '',
  );

  static const int maxTitle = 40;
  static const int maxText = 160;
  static const int maxButtonLabel = 20;
  static const int maxSponsorName = 40;

  /// Largest weight a card can take. Keeps one sponsor from drowning the rest.
  static const double maxWeight = 100;

  final String id;
  final String title;
  final String text;
  final String buttonLabel;

  /// Opened in the browser or Telegram when the button is tapped. https only.
  final String url;
  final String sponsorName;

  /// Optional thumbnail. https only; a card whose image is not https keeps
  /// its text and just has no picture.
  final String? imageUrl;
  final DateTime? startsAt;
  final DateTime? endsAt;

  /// Relative chance among the cards eligible at the same moment. Always > 0.
  final double weight;

  /// Language codes (e.g. `en`, `fa`). Null means every language.
  final List<String>? locales;

  /// Dotted version such as `0.4.0`. Null means every version.
  final String? minAppVersion;

  /// Small label above the card: "Sponsored" for house cards, "Ad" for
  /// network ads.
  final String badge;

  /// Which source the card came from. Drives the explanation text.
  final SponsoredKind kind;

  /// Image already in memory (network ads). Wins over [imageUrl].
  final Uint8List? imageBytes;

  /// Set for network ads: reports the tap to the SDK, which opens the
  /// advertiser's page. [url] is then empty and is not used.
  final Future<void> Function()? reportClick;

  /// True for the marker that asks the network for an ad.
  bool get isNetworkMarker => id == networkMarkerId;

  /// Reads one card from decoded JSON. Returns null when the card cannot be
  /// shown safely: a missing required field, a non-https link, or a weight of
  /// zero or less. Long text is cut to the limits rather than dropped.
  static SponsoredCard? tryParse(Object? json) {
    if (json is! Map) return null;
    final url = _httpsUrl(json['url']);
    final title = _clean(json['title'], maxTitle);
    final text = _clean(json['text'], maxText);
    final sponsor = _clean(json['sponsorName'], maxSponsorName);
    if (url == null || title == null || text == null || sponsor == null) {
      return null;
    }
    final id = _clean(json['id'], 80) ?? url;
    final weightRaw = json['weight'];
    final weight = weightRaw == null
        ? 1.0
        : (weightRaw is num ? weightRaw.toDouble() : double.nan);
    if (weight.isNaN || weight.isInfinite) return null;
    if (weight <= 0) return null;
    final locales = json['locales'];
    final minVersion = json['minAppVersion'];
    return SponsoredCard(
      id: id,
      title: title,
      text: text,
      sponsorName: sponsor,
      url: url,
      buttonLabel: _clean(json['buttonLabel'], maxButtonLabel) ?? 'Open',
      imageUrl: _httpsUrl(json['imageUrl']),
      startsAt: _date(json['startsAt']),
      endsAt: _date(json['endsAt']),
      weight: weight > maxWeight ? maxWeight : weight,
      locales: locales is List
          ? [
              for (final l in locales)
                if (l is String && l.trim().isNotEmpty) l.trim().toLowerCase(),
            ]
          : null,
      minAppVersion: minVersion is String && _versionParts(minVersion) != null
          ? minVersion.trim()
          : null,
    );
  }

  /// True when [now] is inside the card's start and end dates. Missing dates
  /// are open-ended.
  bool isActiveAt(DateTime now) {
    if (startsAt != null && now.isBefore(startsAt!)) return false;
    if (endsAt != null && !now.isBefore(endsAt!)) return false;
    return true;
  }

  /// True when the card is for [languageCode] (or for every language).
  bool matchesLocale(String? languageCode) {
    final wanted = locales;
    if (wanted == null || wanted.isEmpty) return true;
    if (languageCode == null) return false;
    return wanted.contains(languageCode.toLowerCase());
  }

  /// True when [appVersion] is at least the card's `minAppVersion`.
  bool matchesAppVersion(String appVersion) {
    final min = minAppVersion;
    if (min == null) return true;
    final have = _versionParts(appVersion);
    final need = _versionParts(min);
    if (have == null || need == null) return false;
    for (var i = 0; i < 3; i++) {
      if (have[i] != need[i]) return have[i] > need[i];
    }
    return true;
  }

  static String? _clean(Object? raw, int max) {
    if (raw is! String) return null;
    final s = raw.trim();
    if (s.isEmpty) return null;
    if (s.length <= max) return s;
    return '${s.substring(0, max - 1).trimRight()}…';
  }

  static String? _httpsUrl(Object? raw) {
    if (raw is! String) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return uri.toString();
  }

  static DateTime? _date(Object? raw) {
    if (raw is! String) return null;
    return DateTime.tryParse(raw.trim());
  }

  /// `1.2.3` (or `1.2`, missing parts as 0) as three ints, or null.
  static List<int>? _versionParts(String v) {
    final core = v.trim().split(RegExp(r'[+\-]')).first;
    final parts = core.split('.');
    if (parts.isEmpty || parts.length > 3) return null;
    final out = <int>[0, 0, 0];
    for (var i = 0; i < parts.length; i++) {
      final n = int.tryParse(parts[i]);
      if (n == null || n < 0) return null;
      out[i] = n;
    }
    return out;
  }
}

/// A parsed feed file: `{"version":1,"cards":[...]}`.
class SponsoredFeed {
  const SponsoredFeed({required this.cards});

  /// The only feed format this app understands.
  static const int supportedVersion = 1;

  final List<SponsoredCard> cards;

  /// Parses the whole file. Null when it is not JSON, not a version-1 feed, or
  /// has no `cards` list. Cards that fail [SponsoredCard.tryParse] are left
  /// out one by one; the rest still load.
  static SponsoredFeed? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final version = decoded['version'];
      if (version is! num || version.toInt() != supportedVersion) return null;
      final list = decoded['cards'];
      if (list is! List) return null;
      final cards = <SponsoredCard>[
        for (final item in list) ?SponsoredCard.tryParse(item),
      ];
      return SponsoredFeed(cards: cards);
    } catch (_) {
      return null;
    }
  }
}

/// Where sponsored cards come from. The app only ever talks to this
/// interface, so an ad network can be added later as another implementation.
/// Both methods never throw.
abstract class SponsoredSource {
  /// Cards available now, without waiting for the network. Sync.
  List<SponsoredCard> cachedCards();

  /// Brings the cards up to date when a refresh is due, and returns them.
  /// Falls back to the cache on any failure.
  Future<List<SponsoredCard>> refresh();
}

/// Source that never has cards. Used when the preferences are unavailable.
class NoSponsoredSource implements SponsoredSource {
  const NoSponsoredSource();

  @override
  List<SponsoredCard> cachedCards() => const [];

  @override
  Future<List<SponsoredCard>> refresh() async => const [];
}

/// Reads the feed JSON from [url] at most once every [minInterval]. The last
/// good file is kept in preferences, so the app works offline from it. A
/// failed attempt also counts as the attempt for the interval, so a bad
/// connection does not retry on every song.
class JsonFeedSource implements SponsoredSource {
  JsonFeedSource({
    required this.prefs,
    this.url = kSponsoredFeedUrl,
    http.Client? client,
    DateTime Function()? now,
    this.minInterval = const Duration(hours: 6),
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? http.Client(),
       _now = now ?? DateTime.now;

  static const String cacheKey = 'ads.feed.cache';
  static const String checkedAtKey = 'ads.feed.checkedAtMs';

  final SharedPreferences prefs;
  final String url;
  final http.Client _client;
  final DateTime Function() _now;
  final Duration minInterval;
  final Duration timeout;

  @override
  List<SponsoredCard> cachedCards() {
    try {
      final raw = prefs.getString(cacheKey);
      if (raw == null) return const [];
      return SponsoredFeed.tryParse(raw)?.cards ?? const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<SponsoredCard>> refresh() async {
    try {
      final nowMs = _now().millisecondsSinceEpoch;
      final checked = prefs.getInt(checkedAtKey);
      final due =
          checked == null ||
          nowMs < checked ||
          nowMs - checked >= minInterval.inMilliseconds;
      if (!due) return cachedCards();
      // Recorded before the request, so a failure also waits out the interval.
      await prefs.setInt(checkedAtKey, nowMs);

      final res = await _client
          .get(Uri.parse(url), headers: const {'Accept': 'application/json'})
          .timeout(timeout);
      if (res.statusCode != 200) {
        Diagnostics.log('ads', 'feed fetch: HTTP ${res.statusCode}');
        return cachedCards();
      }
      final raw = utf8.decode(res.bodyBytes, allowMalformed: true);
      final feed = SponsoredFeed.tryParse(raw);
      if (feed == null) {
        Diagnostics.log('ads', 'feed fetch: not a version-1 feed, kept cache');
        return cachedCards();
      }
      await prefs.setString(cacheKey, raw);
      return feed.cards;
    } catch (e) {
      // The type only: the error text can carry the URL.
      Diagnostics.log('ads', 'feed fetch failed: ${e.runtimeType}');
      return cachedCards();
    }
  }
}

/// Chooses at most one card per song.
///
/// Rules, in order: nothing on the first song of the app session; only active
/// cards (dates, locale, app version); at most one card every
/// [everyNSongs] songs; at most [dailyCap] cards per local day; then a weighted
/// random pick. The count lives in preferences, so it survives restarts. The
/// decision for a song is remembered for the session, so rebuilding the screen
/// never counts a song twice.
class SponsoredPicker {
  SponsoredPicker({
    this.prefs,
    DateTime Function()? now,
    math.Random? random,
    this.appVersion = kSponsoredAppVersion,
    this.languageCode,
  }) : _now = now ?? DateTime.now,
       _random = random ?? math.Random();

  static const int everyNSongs = 3;
  static const int dailyCap = 6;

  static const String songsSinceKey = 'ads.songsSinceCard';
  static const String dayKey = 'ads.day';
  static const String dayCountKey = 'ads.dayCount';

  /// Null when preferences are unavailable: the counts then live in memory.
  final SharedPreferences? prefs;
  final DateTime Function() _now;
  final math.Random _random;
  final Map<String, Object> _memory = {};
  final String appVersion;
  final String? languageCode;

  /// Track id to its decision (null: no card). Session memory only.
  final Map<String, SponsoredCard?> _decided = {};
  final Set<String> _drawn = {};
  bool _sessionStarted = false;

  /// The card for [trackId], or null. [cards] is what the source has right
  /// now. With no cards, nothing is decided or counted, so the first song that
  /// does have cards to pick from can still be decided later.
  SponsoredCard? decide(String trackId, List<SponsoredCard> cards) {
    if (_decided.containsKey(trackId)) return _decided[trackId];
    if (cards.isEmpty) return null;
    if (!_sessionStarted) {
      // The first song of the session never gets a card.
      _sessionStarted = true;
      _decided[trackId] = null;
      return null;
    }

    final now = _now();
    final since = _readInt(songsSinceKey, everyNSongs) + 1;
    final shownToday = _shownToday(now);

    final candidates = [
      for (final c in cards)
        if (c.isActiveAt(now) &&
            c.matchesLocale(languageCode) &&
            c.matchesAppVersion(appVersion))
          c,
    ];
    final allowed = since >= everyNSongs && shownToday < dailyCap;
    final chosen = allowed && candidates.isNotEmpty
        ? _weightedPick(candidates)
        : null;

    // A song that gets no card moves the every-3-songs count on. A chosen
    // card does not count until markShown(): if it is never drawn, the
    // gap and the daily cap are left as they were.
    if (chosen == null) _writeInt(songsSinceKey, since);
    _decided[trackId] = chosen;
    return chosen;
  }

  /// Call once the card for [trackId] is actually drawn. Only then does it
  /// use up the every-3-songs gap and one of the day's cards. Repeated calls
  /// for the same song count once.
  void markShown(String trackId) {
    if (_drawn.contains(trackId) || _decided[trackId] == null) return;
    _drawn.add(trackId);
    final now = _now();
    final shownToday = _shownToday(now);
    _writeInt(songsSinceKey, 0);
    _writeString(dayKey, _dayStamp(now));
    _writeInt(dayCountKey, shownToday + 1);
  }

  /// Cards drawn today, counted from the saved day.
  int _shownToday(DateTime now) =>
      _readString(dayKey) == _dayStamp(now) ? _readInt(dayCountKey, 0) : 0;

  /// Hides the card for [trackId] for the rest of the session.
  void hide(String trackId) => _decided[trackId] = null;

  SponsoredCard _weightedPick(List<SponsoredCard> cards) {
    final total = cards.fold<double>(0, (sum, c) => sum + c.weight);
    var roll = _random.nextDouble() * total;
    for (final c in cards) {
      roll -= c.weight;
      if (roll < 0) return c;
    }
    return cards.last;
  }

  static String _dayStamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)}';
  }

  int _readInt(String key, int fallback) {
    final prefs = this.prefs;
    if (prefs == null) return (_memory[key] as int?) ?? fallback;
    try {
      return prefs.getInt(key) ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  String? _readString(String key) {
    final prefs = this.prefs;
    if (prefs == null) return _memory[key] as String?;
    try {
      return prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  void _writeInt(String key, int value) {
    _memory[key] = value;
    try {
      prefs?.setInt(key, value);
    } catch (_) {
      // The count still holds for this session.
    }
  }

  void _writeString(String key, String value) {
    _memory[key] = value;
    try {
      prefs?.setString(key, value);
    } catch (_) {}
  }
}
