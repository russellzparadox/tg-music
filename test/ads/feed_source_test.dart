import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/ads/sponsored.dart';

const _feed =
    '{"version":1,"cards":[{"id":"h1","title":"House","text":"Hi",'
    '"sponsorName":"Us","url":"https://example.com/h"}]}';

class _Clock {
  _Clock(this.now);
  DateTime now;
  DateTime call() => now;
}

Future<SharedPreferences> _prefs([
  Map<String, Object> initial = const {},
]) async {
  SharedPreferences.setMockInitialValues(initial);
  return SharedPreferences.getInstance();
}

void main() {
  test('the URL defaults to the house feed on GitHub', () {
    expect(
      kSponsoredFeedUrl,
      'https://raw.githubusercontent.com/russellzparadox/tg-music/main/ads/sponsored.json',
    );
  });

  test('fetches, caches the raw JSON and returns the cards', () async {
    var calls = 0;
    final prefs = await _prefs();
    final source = JsonFeedSource(
      prefs: prefs,
      now: _Clock(DateTime(2026, 1, 1)).call,
      client: MockClient((req) async {
        calls++;
        return http.Response(
          _feed,
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final cards = await source.refresh();
    expect(cards.map((c) => c.id), ['h1']);
    expect(calls, 1);
    expect(source.cachedCards().map((c) => c.id), ['h1']);
    expect(prefs.getString(JsonFeedSource.cacheKey), _feed);
  });

  test('at most one fetch every 6 hours', () async {
    var calls = 0;
    final clock = _Clock(DateTime(2026, 1, 1, 8));
    final source = JsonFeedSource(
      prefs: await _prefs(),
      now: clock.call,
      client: MockClient((req) async {
        calls++;
        return http.Response(_feed, 200);
      }),
    );
    await source.refresh();
    clock.now = DateTime(2026, 1, 1, 13, 59);
    await source.refresh();
    expect(calls, 1, reason: 'under 6 hours: no new request');
    clock.now = DateTime(2026, 1, 1, 14);
    await source.refresh();
    expect(calls, 2, reason: 'at 6 hours: due again');
  });

  test('a failed attempt also waits the full interval', () async {
    var calls = 0;
    final clock = _Clock(DateTime(2026, 1, 1));
    final source = JsonFeedSource(
      prefs: await _prefs(),
      now: clock.call,
      client: MockClient((req) async {
        calls++;
        return http.Response('down', 503);
      }),
    );
    expect(await source.refresh(), isEmpty);
    clock.now = DateTime(2026, 1, 1, 1);
    await source.refresh();
    expect(calls, 1);
  });

  test(
    'offline or a timeout: the cached cards are used and nothing throws',
    () async {
      final prefs = await _prefs({JsonFeedSource.cacheKey: _feed});
      final clock = _Clock(DateTime(2026, 1, 2));
      final source = JsonFeedSource(
        prefs: prefs,
        now: clock.call,
        timeout: const Duration(milliseconds: 50),
        client: MockClient((req) async {
          throw http.ClientException('no route to host');
        }),
      );
      final cards = await source.refresh();
      expect(cards.map((c) => c.id), ['h1']);
    },
  );

  test(
    'a request that never returns times out and falls back to the cache',
    () async {
      final prefs = await _prefs({JsonFeedSource.cacheKey: _feed});
      final source = JsonFeedSource(
        prefs: prefs,
        now: _Clock(DateTime(2026, 1, 2)).call,
        timeout: const Duration(milliseconds: 20),
        client: MockClient((req) => Completer<http.Response>().future),
      );
      expect((await source.refresh()).map((c) => c.id), ['h1']);
    },
  );

  test('a bad file does not replace the last good cache', () async {
    final prefs = await _prefs({JsonFeedSource.cacheKey: _feed});
    final source = JsonFeedSource(
      prefs: prefs,
      now: _Clock(DateTime(2026, 1, 2)).call,
      client: MockClient((req) async => http.Response('{"version":9}', 200)),
    );
    expect((await source.refresh()).map((c) => c.id), ['h1']);
    expect(prefs.getString(JsonFeedSource.cacheKey), _feed);
  });

  test('the cache is readable with no network at all', () async {
    final prefs = await _prefs({JsonFeedSource.cacheKey: _feed});
    final source = JsonFeedSource(
      prefs: prefs,
      now: _Clock(DateTime(2026, 1, 2)).call,
      client: MockClient((req) async => throw StateError('should not call')),
    );
    expect(source.cachedCards().map((c) => c.id), ['h1']);
  });

  test(
    'a clock that went backwards refreshes instead of waiting forever',
    () async {
      var calls = 0;
      final clock = _Clock(DateTime(2026, 1, 5));
      final source = JsonFeedSource(
        prefs: await _prefs(),
        now: clock.call,
        client: MockClient((req) async {
          calls++;
          return http.Response(_feed, 200);
        }),
      );
      await source.refresh();
      clock.now = DateTime(2026, 1, 1);
      await source.refresh();
      expect(calls, 2);
    },
  );

  test('the request carries no user data or query string', () async {
    Uri? seen;
    final source = JsonFeedSource(
      prefs: await _prefs(),
      now: _Clock(DateTime(2026, 1, 1)).call,
      client: MockClient((req) async {
        seen = req.url;
        return http.Response(utf8.decode(utf8.encode(_feed)), 200);
      }),
    );
    await source.refresh();
    expect(seen.toString(), kSponsoredFeedUrl);
    expect(seen!.hasQuery, isFalse);
  });
}
