import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/innertube/parsers/browse_parser.dart';
import 'package:tg_music/youtube/innertube/parsers/next_parser.dart';
import 'package:tg_music/youtube/innertube/parsers/player_parser.dart';
import 'package:tg_music/youtube/innertube/parsers/search_parser.dart';

import '../fixture_loader.dart';

/// Every parser, run on any JSON value. Parsers must return, never throw.
final _parsers = <String, void Function(Object? json)>{
  'search': (j) => parseSearch(j),
  'suggestions': (j) => parseSearchSuggestions(j),
  'next': (j) => parseNext(j),
  'home': (j) => parseHome(j),
  'album': (j) => parseAlbumPage(j, browseId: 'MPREb_test'),
  'artist': (j) => parseArtistPage(j, browseId: 'UCtest'),
  'playlist': (j) => parsePlaylistPage(j, playlistId: 'PLtest'),
  'playlistContinuation': (j) => parsePlaylistContinuation(j),
  'player': (j) => parsePlayerResponse(j, clientName: 'IOS'),
};

Object? _deepCopy(Object? v) => v == null ? null : jsonDecode(jsonEncode(v));

/// Every key path in [node], as lists of keys and indexes.
void _paths(
  Object? node,
  List<Object> prefix,
  List<List<Object>> out,
  int depth,
) {
  if (depth > 20) return;
  if (node is Map<String, dynamic>) {
    for (final entry in node.entries) {
      out.add([...prefix, entry.key]);
      _paths(entry.value, [...prefix, entry.key], out, depth + 1);
    }
  } else if (node is List) {
    for (var i = 0; i < node.length; i++) {
      out.add([...prefix, i]);
      _paths(node[i], [...prefix, i], out, depth + 1);
    }
  }
}

/// [root] with the value at [path] replaced by [replacement] (or removed when
/// [remove] is set). Works on a copy.
Object? _mutate(
  Object? root,
  List<Object> path,
  Object? replacement, {
  required bool remove,
}) {
  final copy = _deepCopy(root);
  Object? parent = copy;
  for (var i = 0; i < path.length - 1; i++) {
    final step = path[i];
    parent = step is String
        ? (parent as Map<String, dynamic>)[step]
        : (parent as List)[step as int];
  }
  final last = path.last;
  if (last is String) {
    if (remove) {
      (parent as Map<String, dynamic>).remove(last);
    } else {
      (parent as Map<String, dynamic>)[last] = replacement;
    }
  } else if (remove) {
    (parent as List).removeAt(last as int);
  } else {
    (parent as List)[last as int] = replacement;
  }
  return copy;
}

void main() {
  const fixtures = [
    'search_songs.json',
    'search_songs_degraded.json',
    'search_all.json',
    'search_suggestions.json',
    'next_radio.json',
    'next_continuation.json',
    'browse_home.json',
    'browse_album.json',
    'browse_artist.json',
    'browse_playlist.json',
    'browse_playlist_continuation.json',
    'player_android_vr.json',
    'player_ios_cipher.json',
  ];

  for (final name in fixtures) {
    test('no parser throws on mutated $name', () {
      final original = loadYtFixture(name);
      final paths = <List<Object>>[];
      _paths(original, const [], paths, 0);
      expect(paths, isNotEmpty);

      for (final path in paths) {
        for (final mutant in [
          _mutate(original, path, null, remove: true),
          _mutate(original, path, 'junk', remove: false),
          _mutate(original, path, 42, remove: false),
          _mutate(original, path, const <Object?>[], remove: false),
        ]) {
          for (final entry in _parsers.entries) {
            try {
              entry.value(mutant);
            } catch (e, st) {
              fail('${entry.key} threw on $name at $path: $e\n$st');
            }
          }
        }
      }
    });
  }
}
