/// Null-safe helpers for walking InnerTube JSON. Nothing here throws: a shape
/// that does not match gives null, an empty list or the fallback value.
library;

import '../../../core/diagnostics.dart';

typedef JsonMap = Map<String, dynamic>;

/// [v] as a JSON object, or null.
JsonMap? asMap(Object? v) => v is Map<String, dynamic> ? v : null;

/// The JSON objects in [v] (non-objects are skipped), or empty.
List<JsonMap> asMaps(Object? v) => v is List
    ? v.whereType<Map<String, dynamic>>().toList(growable: false)
    : const [];

/// A non-empty string, or null.
String? asString(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

/// An int from a JSON number or a numeric string (InnerTube often sends sizes
/// and lengths as strings), or null.
int? asInt(Object? v) => switch (v) {
  int() => v,
  double() => v.toInt(),
  String() => int.tryParse(v.trim()),
  _ => null,
};

/// Walks [path] through objects (String keys) and lists (int indexes).
/// Returns null as soon as one step does not match.
Object? dig(Object? node, List<Object> path) {
  Object? cur = node;
  for (final step in path) {
    if (step is String) {
      if (cur is! Map<String, dynamic>) return null;
      cur = cur[step];
    } else if (step is int) {
      if (cur is! List || step < 0 || step >= cur.length) return null;
      cur = cur[step];
    }
    if (cur == null) return null;
  }
  return cur;
}

/// The first object found by walking [path], or null.
JsonMap? mapAt(Object? node, List<Object> path) => asMap(dig(node, path));

/// The objects of the list found by walking [path], or empty.
List<JsonMap> listAt(Object? node, List<Object> path) =>
    asMaps(dig(node, path));

/// The display text of a `{simpleText}` or `{runs: [...]}` node, or null.
String? textOf(Object? node) {
  final map = asMap(node);
  if (map == null) return null;
  final simple = asString(map['simpleText']);
  if (simple != null) return simple.trim();
  final runs = asMaps(map['runs']);
  if (runs.isEmpty) return null;
  final text = runs.map(runText).join().trim();
  return text.isEmpty ? null : text;
}

/// The text of one run, or empty.
String runText(JsonMap run) => asString(run['text']) ?? '';

/// The `runs` list of a text node, or empty.
List<JsonMap> runsOf(Object? node) => asMaps(asMap(node)?['runs']);

/// The first object at [key] found by a depth-limited search of [node].
/// Lists and objects are both searched, in key order.
Object? findKey(Object? node, String key, {int depth = 14}) {
  if (depth < 0) return null;
  if (node is Map<String, dynamic>) {
    if (node.containsKey(key) && node[key] != null) return node[key];
    for (final value in node.values) {
      final found = findKey(value, key, depth: depth - 1);
      if (found != null) return found;
    }
  } else if (node is List) {
    for (final value in node) {
      final found = findKey(value, key, depth: depth - 1);
      if (found != null) return found;
    }
  }
  return null;
}

/// Every object stored under [key] anywhere in [node] (depth-limited). Does not
/// look inside a match for more matches of the same key.
List<JsonMap> findAllObjects(Object? node, String key, {int depth = 14}) {
  final out = <JsonMap>[];
  void walk(Object? n, int d) {
    if (d < 0) return;
    if (n is Map<String, dynamic>) {
      final hit = asMap(n[key]);
      if (hit != null) {
        out.add(hit);
        return;
      }
      for (final value in n.values) {
        walk(value, d - 1);
      }
    } else if (n is List) {
      for (final value in n) {
        walk(value, d - 1);
      }
    }
  }

  walk(node, depth);
  return out;
}

/// The first continuation token under [node]: a `continuationCommand.token`,
/// a `nextContinuationData`, `nextRadioContinuationData` or
/// `reloadContinuationData` `continuation`. Null when there is none.
String? continuationTokenIn(Object? node, {int depth = 14}) {
  if (depth < 0) return null;
  if (node is Map<String, dynamic>) {
    final command = asMap(node['continuationCommand']);
    final commandToken = asString(command?['token']);
    if (commandToken != null) return commandToken;
    for (final key in const [
      'nextContinuationData',
      'nextRadioContinuationData',
      'reloadContinuationData',
    ]) {
      final token = asString(asMap(node[key])?['continuation']);
      if (token != null) return token;
    }
    for (final value in node.values) {
      final found = continuationTokenIn(value, depth: depth - 1);
      if (found != null) return found;
    }
  } else if (node is List) {
    for (final value in node) {
      final found = continuationTokenIn(value, depth: depth - 1);
      if (found != null) return found;
    }
  }
  return null;
}

/// The largest thumbnail under a thumbnail node (`thumbnails` list, possibly
/// wrapped in `musicThumbnailRenderer` or `croppedSquareThumbnailRenderer`).
/// Null when there is none.
String? thumbnailOf(Object? node, {int depth = 6}) {
  if (depth < 0) return null;
  final map = asMap(node);
  if (map == null) return null;
  final thumbs = asMaps(map['thumbnails']);
  if (thumbs.isNotEmpty) {
    JsonMap? best;
    var bestArea = -1;
    for (final t in thumbs) {
      final url = asString(t['url']);
      if (url == null) continue;
      final area = (asInt(t['width']) ?? 0) * (asInt(t['height']) ?? 0);
      if (best == null || area >= bestArea) {
        best = t;
        bestArea = area;
      }
    }
    final url = asString(best?['url']);
    if (url != null) return url;
  }
  for (final key in const [
    'thumbnail',
    'thumbnailRenderer',
    'musicThumbnailRenderer',
    'croppedSquareThumbnailRenderer',
    'foregroundThumbnail',
  ]) {
    final found = thumbnailOf(map[key], depth: depth - 1);
    if (found != null) return found;
  }
  return null;
}

final _durationPattern = RegExp(r'^\d{1,2}(:\d{2}){1,2}$');

/// "3:45" or "1:02:03" as milliseconds, or null for anything else (including
/// "LIVE").
int? parseDurationMs(String? text) {
  final t = text?.trim();
  if (t == null || !_durationPattern.hasMatch(t)) return null;
  final parts = t.split(':').map(int.parse).toList();
  var seconds = 0;
  for (final p in parts) {
    seconds = seconds * 60 + p;
  }
  return seconds * 1000;
}

/// The first 4-digit year (1900-2099) in [text], or null.
String? yearIn(String? text) {
  final match = RegExp(r'\b(19|20)\d{2}\b').firstMatch(text ?? '');
  return match?.group(0);
}

/// The leading count in "12 songs" or "1,234 tracks", or null.
int? songCountIn(String? text) {
  final match = RegExp(
    r'^([\d.,]+)\s*(songs?|tracks?)$',
    caseSensitive: false,
  ).firstMatch(text?.trim() ?? '');
  if (match == null) return null;
  return int.tryParse(match.group(1)!.replaceAll(RegExp(r'[.,]'), ''));
}

/// True when a badges list carries InnerTube's explicit badge.
bool hasExplicitBadge(Object? badges) {
  for (final badge in asMaps(badges)) {
    final renderer = asMap(badge['musicInlineBadgeRenderer']);
    if (renderer == null) continue;
    final icon = asMap(renderer['icon']);
    if (icon?['iconType'] == 'MUSIC_EXPLICIT_BADGE') return true;
  }
  return false;
}

/// Logs one line when a parser had to skip items or found no content root.
void logParse(String what, {int skipped = 0, bool missingRoot = false}) {
  if (missingRoot) {
    Diagnostics.log('yt', 'parse $what: content not found');
  } else if (skipped > 0) {
    Diagnostics.log('yt', 'parse $what: skipped $skipped unreadable item(s)');
  }
}

/// Logs the counts a parser found. With [count] zero, also logs the key names
/// of the answer's top level and of its first `contents` level, so a changed
/// YouTube layout can be seen in Settings > Diagnostics. Values are never
/// logged.
void logCounts(
  String what, {
  int? shelves,
  required int items,
  Object? json,
}) {
  final shelfText = shelves == null ? '' : '$shelves shelf(s), ';
  Diagnostics.log('yt', 'parse $what: $shelfText$items item(s)');
  if (items > 0 || json is! Map) return;
  final top = json.keys.join(', ');
  final contents = asMap(json['contents'])?.keys.join(', ') ?? '-';
  Diagnostics.log(
    'yt',
    'parse $what: nothing found; top-level keys: [$top]; contents keys: [$contents]',
  );
}
