import 'dart:convert';

/// Smart playlists (feature P): a saved set of rules that picks songs from
/// the library, plus a sort order and an optional limit.
///
/// Rules are stored in smart_playlists.rules_json as
/// `{"match": "all" | "any", "rules": [ {"type": ..., ...}, ... ]}`.
/// Unknown rule types (from a newer build) are skipped on read, so an older
/// build never fails on them.

/// How the rules combine: every rule must match, or at least one.
enum SmartMatch {
  all('all'),
  any('any');

  const SmartMatch(this.wire);
  final String wire;

  static SmartMatch? fromWire(Object? value) {
    for (final m in values) {
      if (m.wire == value) return m;
    }
    return null;
  }
}

/// Sort orders. [wire] is what smart_playlists.sort stores.
enum SmartSort {
  mostPlayed('most_played'),
  recentlyPlayed('recently_played'),
  recentlyAdded('recently_added'),
  title('title'),
  random('random');

  const SmartSort(this.wire);
  final String wire;

  static SmartSort? fromWire(Object? value) {
    for (final s in values) {
      if (s.wire == value) return s;
    }
    return null;
  }
}

/// The text fields a text rule can compare.
enum SmartTextField {
  genre('genre'),
  artist('artist'),
  album('album');

  const SmartTextField(this.wire);
  final String wire;
}

/// Text comparison: `is` is an exact match ignoring case, `contains` a
/// substring match ignoring case.
enum SmartTextOp {
  is_('is'),
  contains('contains');

  const SmartTextOp(this.wire);
  final String wire;
}

/// Comparison direction of a play-count rule.
enum SmartCompare {
  atLeast('at_least'),
  atMost('at_most');

  const SmartCompare(this.wire);
  final String wire;
}

/// Where a song comes from (tracks.source).
enum SmartSource {
  telegram('telegram'),
  device('device'),
  youtube('youtube');

  const SmartSource(this.wire);
  final String wire;
}

/// One condition of a smart playlist. Sealed so the SQL builder can switch on
/// every kind.
sealed class SmartRule {
  const SmartRule();

  /// The wire `type` of this rule.
  String get type;

  Map<String, Object?> toJson();

  /// Reads one rule. Returns null for an unknown type or a malformed rule, so
  /// the caller can skip it.
  static SmartRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final type = raw['type'];
    switch (type) {
      case 'text':
        final field = _textFields
            .where((f) => f.wire == raw['field'])
            .firstOrNull;
        final op = _textOps.where((o) => o.wire == raw['op']).firstOrNull;
        final text = raw['value'];
        if (field == null || op == null || text is! String) return null;
        return SmartTextRule(field: field, op: op, text: text);
      case 'year':
        final min = _intOrNull(raw['min']);
        final max = _intOrNull(raw['max']);
        if (min == null && max == null) return null;
        return SmartYearRule(min: min, max: max);
      case 'playCount':
        final cmp = SmartCompare.values
            .where((c) => c.wire == raw['op'])
            .firstOrNull;
        final count = _intOrNull(raw['value']);
        if (cmp == null || count == null || count < 0) return null;
        return SmartPlayCountRule(compare: cmp, count: count);
      case 'lastPlayed':
        final days = _intOrNull(raw['days']);
        final within = raw['within'];
        if (days == null || days < 1 || within is! bool) return null;
        return SmartLastPlayedRule(within: within, days: days);
      case 'added':
        final days = _intOrNull(raw['days']);
        if (days == null || days < 1) return null;
        return SmartAddedRule(days: days);
      case 'liked':
        final liked = raw['value'];
        if (liked is! bool) return null;
        return SmartLikedRule(liked: liked);
      case 'source':
        final source = _sources
            .where((s) => s.wire == raw['value'])
            .firstOrNull;
        if (source == null) return null;
        return SmartSourceRule(source: source);
      case 'duration':
        final min = _intOrNull(raw['minSeconds']);
        final max = _intOrNull(raw['maxSeconds']);
        if ((min == null && max == null) ||
            (min != null && min < 0) ||
            (max != null && max < 0)) {
          return null;
        }
        return SmartDurationRule(minSeconds: min, maxSeconds: max);
    }
    return null;
  }

  static const _textFields = SmartTextField.values;
  static const _textOps = SmartTextOp.values;
  static const _sources = SmartSource.values;

  static int? _intOrNull(Object? v) => v is int ? v : null;
}

/// genre / artist / album is or contains [text].
final class SmartTextRule extends SmartRule {
  const SmartTextRule({
    required this.field,
    required this.op,
    required this.text,
  });

  final SmartTextField field;
  final SmartTextOp op;
  final String text;

  @override
  String get type => 'text';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'field': field.wire,
    'op': op.wire,
    'value': text,
  };
}

/// Release year between [min] and [max] (either bound may be open).
final class SmartYearRule extends SmartRule {
  const SmartYearRule({this.min, this.max});

  final int? min;
  final int? max;

  @override
  String get type => 'year';

  @override
  Map<String, Object?> toJson() => {'type': type, 'min': min, 'max': max};
}

/// Play count at least or at most [count].
final class SmartPlayCountRule extends SmartRule {
  const SmartPlayCountRule({required this.compare, required this.count});

  final SmartCompare compare;
  final int count;

  @override
  String get type => 'playCount';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'op': compare.wire,
    'value': count,
  };
}

/// Last played within the last [days] days, or not within them. A song that
/// was never played counts as not played within any window.
final class SmartLastPlayedRule extends SmartRule {
  const SmartLastPlayedRule({required this.within, required this.days});

  final bool within;
  final int days;

  @override
  String get type => 'lastPlayed';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'within': within,
    'days': days,
  };
}

/// Added to the library within the last [days] days.
final class SmartAddedRule extends SmartRule {
  const SmartAddedRule({required this.days});

  final int days;

  @override
  String get type => 'added';

  @override
  Map<String, Object?> toJson() => {'type': type, 'days': days};
}

/// Liked ([liked] true) or not liked.
final class SmartLikedRule extends SmartRule {
  const SmartLikedRule({required this.liked});

  final bool liked;

  @override
  String get type => 'liked';

  @override
  Map<String, Object?> toJson() => {'type': type, 'value': liked};
}

/// Song comes from one source (Telegram, device or YouTube).
final class SmartSourceRule extends SmartRule {
  const SmartSourceRule({required this.source});

  final SmartSource source;

  @override
  String get type => 'source';

  @override
  Map<String, Object?> toJson() => {'type': type, 'value': source.wire};
}

/// Duration between [minSeconds] and [maxSeconds] (either bound may be open).
final class SmartDurationRule extends SmartRule {
  const SmartDurationRule({this.minSeconds, this.maxSeconds});

  final int? minSeconds;
  final int? maxSeconds;

  @override
  String get type => 'duration';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'minSeconds': minSeconds,
    'maxSeconds': maxSeconds,
  };
}

/// A smart playlist. Built-ins have a [builtinKey] and no [id]; they are not
/// stored in the database.
class SmartPlaylist {
  const SmartPlaylist({
    this.id,
    this.builtinKey,
    required this.name,
    this.match = SmartMatch.all,
    this.rules = const [],
    this.sort = SmartSort.recentlyAdded,
    this.limit,
    this.createdAt,
  });

  /// smart_playlists.id, null for built-ins and unsaved drafts.
  final int? id;

  /// Stable key of a built-in playlist (see [builtIns]), null otherwise.
  final String? builtinKey;
  final String name;
  final SmartMatch match;
  final List<SmartRule> rules;
  final SmartSort sort;

  /// Maximum number of songs, or null for no limit.
  final int? limit;
  final DateTime? createdAt;

  bool get isBuiltIn => builtinKey != null;

  /// The rules_json column: match plus the rule list.
  String get rulesJson => jsonEncode({
    'match': match.wire,
    'rules': [for (final r in rules) r.toJson()],
  });

  /// Reads the rules_json column. A document that is not valid JSON gives
  /// no rules (which matches every song); unknown rules are dropped.
  static ({SmartMatch match, List<SmartRule> rules}) parseRulesJson(
    String json,
  ) {
    Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      return (match: SmartMatch.all, rules: const []);
    }
    if (decoded is! Map) {
      return (match: SmartMatch.all, rules: const []);
    }
    final match = SmartMatch.fromWire(decoded['match']) ?? SmartMatch.all;
    final raw = decoded['rules'];
    final rules = <SmartRule>[
      if (raw is List)
        for (final item in raw)
          if (SmartRule.fromJson(item) case final SmartRule rule) rule,
    ];
    return (match: match, rules: rules);
  }

  /// Builds a playlist from one row of smart_playlists.
  factory SmartPlaylist.fromRow(Map<String, Object?> row) {
    final parsed = parseRulesJson(row['rules_json'] as String);
    return SmartPlaylist(
      id: row['id'] as int,
      name: row['name'] as String,
      match: parsed.match,
      rules: parsed.rules,
      sort: SmartSort.fromWire(row['sort']) ?? SmartSort.recentlyAdded,
      limit: row['limit'] as int?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    );
  }

  /// Equality by value, so a playlist can key a Riverpod family.
  @override
  bool operator ==(Object other) =>
      other is SmartPlaylist &&
      other.id == id &&
      other.builtinKey == builtinKey &&
      other.name == name &&
      other.match == match &&
      other.sort == sort &&
      other.limit == limit &&
      other.rulesJson == rulesJson;

  @override
  int get hashCode =>
      Object.hash(id, builtinKey, name, match, sort, limit, rulesJson);

  /// The four built-in playlists. They are read-only; the UI may hide them.
  static const builtIns = <SmartPlaylist>[
    SmartPlaylist(
      builtinKey: 'most_played',
      name: 'Most played',
      rules: [SmartPlayCountRule(compare: SmartCompare.atLeast, count: 1)],
      sort: SmartSort.mostPlayed,
      limit: 50,
    ),
    SmartPlaylist(
      builtinKey: 'recently_added',
      name: 'Recently added',
      rules: [SmartAddedRule(days: 14)],
      sort: SmartSort.recentlyAdded,
    ),
    SmartPlaylist(
      builtinKey: 'not_played_month',
      name: 'Not played in a month',
      rules: [SmartLastPlayedRule(within: false, days: 30)],
      sort: SmartSort.title,
    ),
    SmartPlaylist(
      builtinKey: 'liked_rarely_played',
      name: 'Liked & rarely played',
      match: SmartMatch.all,
      rules: [
        SmartLikedRule(liked: true),
        SmartPlayCountRule(compare: SmartCompare.atMost, count: 2),
      ],
      sort: SmartSort.title,
    ),
  ];
}
