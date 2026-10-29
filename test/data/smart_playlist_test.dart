import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/data/smart_playlist.dart';

void main() {
  group('rule JSON', () {
    final rules = <SmartRule>[
      const SmartTextRule(
        field: SmartTextField.genre,
        op: SmartTextOp.contains,
        text: 'rock',
      ),
      const SmartTextRule(
        field: SmartTextField.artist,
        op: SmartTextOp.is_,
        text: 'Artist',
      ),
      const SmartYearRule(min: 1990, max: 1999),
      const SmartYearRule(min: 2005),
      const SmartPlayCountRule(compare: SmartCompare.atLeast, count: 3),
      const SmartPlayCountRule(compare: SmartCompare.atMost, count: 0),
      const SmartLastPlayedRule(within: true, days: 7),
      const SmartLastPlayedRule(within: false, days: 30),
      const SmartAddedRule(days: 14),
      const SmartLikedRule(liked: true),
      const SmartLikedRule(liked: false),
      const SmartSourceRule(source: SmartSource.youtube),
      const SmartDurationRule(minSeconds: 60, maxSeconds: 300),
      const SmartDurationRule(maxSeconds: 90),
    ];

    test('every rule kind survives a JSON round trip', () {
      for (final rule in rules) {
        final json = jsonDecode(jsonEncode(rule.toJson()));
        final back = SmartRule.fromJson(json);
        expect(back, isNotNull, reason: rule.type);
        expect(back!.toJson(), rule.toJson(), reason: rule.type);
      }
    });

    test('the wire shape of a text rule', () {
      expect(rules[0].toJson(), {
        'type': 'text',
        'field': 'genre',
        'op': 'contains',
        'value': 'rock',
      });
    });

    test('unknown or malformed rules read as null', () {
      expect(SmartRule.fromJson({'type': 'moon_phase'}), isNull);
      expect(SmartRule.fromJson('text'), isNull);
      expect(SmartRule.fromJson(null), isNull);
      expect(
        SmartRule.fromJson({'type': 'text', 'field': 'color', 'op': 'is'}),
        isNull,
      );
      expect(
        SmartRule.fromJson({
          'type': 'text',
          'field': 'genre',
          'op': 'is',
          'value': 5,
        }),
        isNull,
      );
      expect(SmartRule.fromJson({'type': 'year'}), isNull);
      expect(
        SmartRule.fromJson({
          'type': 'playCount',
          'op': 'at_least',
          'value': -1,
        }),
        isNull,
      );
      expect(
        SmartRule.fromJson({'type': 'lastPlayed', 'within': true, 'days': 0}),
        isNull,
      );
      expect(SmartRule.fromJson({'type': 'added', 'days': '3'}), isNull);
      expect(SmartRule.fromJson({'type': 'liked', 'value': 'yes'}), isNull);
      expect(
        SmartRule.fromJson({'type': 'source', 'value': 'spotify'}),
        isNull,
      );
      expect(SmartRule.fromJson({'type': 'duration'}), isNull);
      expect(
        SmartRule.fromJson({'type': 'duration', 'minSeconds': -5}),
        isNull,
      );
    });
  });

  group('SmartPlaylist rules_json', () {
    test('writes match and rules, and reads them back', () {
      final playlist = SmartPlaylist(
        name: 'Mix',
        match: SmartMatch.any,
        rules: const [SmartAddedRule(days: 3), SmartLikedRule(liked: true)],
      );
      final decoded = jsonDecode(playlist.rulesJson) as Map<String, Object?>;
      expect(decoded['match'], 'any');
      expect(decoded['rules'], hasLength(2));

      final parsed = SmartPlaylist.parseRulesJson(playlist.rulesJson);
      expect(parsed.match, SmartMatch.any);
      expect(parsed.rules.map((r) => r.type), ['added', 'liked']);
    });

    test('unknown rules are dropped and the rest kept', () {
      const json =
          '{"match":"all","rules":['
          '{"type":"future_rule","x":1},'
          '{"type":"added","days":5}]}';
      final parsed = SmartPlaylist.parseRulesJson(json);
      expect(parsed.rules, hasLength(1));
      expect(parsed.rules.single, isA<SmartAddedRule>());
    });

    test('corrupt JSON gives no rules and match all', () {
      final parsed = SmartPlaylist.parseRulesJson('{not json');
      expect(parsed.match, SmartMatch.all);
      expect(parsed.rules, isEmpty);
    });

    test('an unknown match or sort falls back to the defaults', () {
      final parsed = SmartPlaylist.parseRulesJson(
        '{"match":"most","rules":[]}',
      );
      expect(parsed.match, SmartMatch.all);
      expect(SmartSort.fromWire('nonsense'), isNull);
      expect(SmartSort.fromWire('most_played'), SmartSort.mostPlayed);
    });

    test('equal values are equal, and a changed rule is not', () {
      const a = SmartPlaylist(
        name: 'A',
        rules: [SmartAddedRule(days: 2)],
        limit: 10,
      );
      const b = SmartPlaylist(
        name: 'A',
        rules: [SmartAddedRule(days: 2)],
        limit: 10,
      );
      const c = SmartPlaylist(
        name: 'A',
        rules: [SmartAddedRule(days: 3)],
        limit: 10,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == c, isFalse);
    });
  });

  group('built-ins', () {
    test('there are the four built-ins, each with a unique key', () {
      final keys = SmartPlaylist.builtIns.map((p) => p.builtinKey).toList();
      expect(keys, [
        'most_played',
        'recently_added',
        'not_played_month',
        'liked_rarely_played',
      ]);
      expect(keys.toSet(), hasLength(4));
      for (final p in SmartPlaylist.builtIns) {
        expect(p.isBuiltIn, isTrue);
        expect(p.id, isNull);
      }
    });

    test('Recently added is the last 14 days', () {
      final recent = SmartPlaylist.builtIns.firstWhere(
        (p) => p.builtinKey == 'recently_added',
      );
      expect(recent.rules.single, isA<SmartAddedRule>());
      expect((recent.rules.single as SmartAddedRule).days, 14);
    });

    test('Not played in a month is last played not within 30 days', () {
      final rule =
          SmartPlaylist.builtIns
                  .firstWhere((p) => p.builtinKey == 'not_played_month')
                  .rules
                  .single
              as SmartLastPlayedRule;
      expect(rule.within, isFalse);
      expect(rule.days, 30);
    });

    test('Most played is capped at 50', () {
      final most = SmartPlaylist.builtIns.firstWhere(
        (p) => p.builtinKey == 'most_played',
      );
      expect(most.sort, SmartSort.mostPlayed);
      expect(most.limit, 50);
    });
  });
}
