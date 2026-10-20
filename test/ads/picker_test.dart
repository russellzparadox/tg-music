import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/ads/sponsored.dart';

SponsoredCard _card(String id, {double weight = 1, String? from, String? to}) =>
    SponsoredCard.tryParse({
      'id': id,
      'title': 'Title $id',
      'text': 'Text',
      'sponsorName': 'Sponsor',
      'url': 'https://example.com/$id',
      'weight': weight,
      'startsAt': ?from,
      'endsAt': ?to,
    })!;

/// A clock the test moves by hand.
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

/// Decides a song and, as the screen does when it draws a card, marks it shown.
SponsoredCard? _show(SponsoredPicker p, String id, List<SponsoredCard> cards) {
  final c = p.decide(id, cards);
  if (c != null) p.markShown(id);
  return c;
}

void main() {
  final cards = [_card('a')];

  test('the first song of a session never gets a card', () async {
    final picker = SponsoredPicker(
      prefs: await _prefs(),
      now: _Clock(DateTime(2026, 5, 1)).call,
    );
    expect(_show(picker, 's0', cards), isNull);
    // The next song is eligible at once, because nothing has been shown yet.
    expect(_show(picker, 's1', cards), isNotNull);
  });

  test(
    'no cards: nothing is decided, so the first real song is still protected',
    () async {
      final picker = SponsoredPicker(
        prefs: await _prefs(),
        now: _Clock(DateTime(2026, 5, 1)).call,
      );
      expect(_show(picker, 's0', const []), isNull);
      // The first song that has cards to choose from is the session's first.
      expect(_show(picker, 's1', cards), isNull);
      expect(_show(picker, 's2', cards), isNotNull);
    },
  );

  test('at most one card every 3 songs', () async {
    final picker = SponsoredPicker(
      prefs: await _prefs(),
      now: _Clock(DateTime(2026, 5, 1)).call,
    );
    _show(picker, 'first', cards); // skipped
    final shown = <int>[];
    for (var i = 1; i <= 9; i++) {
      if (_show(picker, 'song$i', cards) != null) shown.add(i);
    }
    expect(shown, [1, 4, 7]);
  });

  test('a song decided once keeps its decision (no double counting)', () async {
    final picker = SponsoredPicker(
      prefs: await _prefs(),
      now: _Clock(DateTime(2026, 5, 1)).call,
    );
    _show(picker, 'first', cards);
    final once = _show(picker, 'x', cards);
    expect(_show(picker, 'x', cards), same(once));
    expect(_show(picker, 'x', cards), same(once));
    // The count moved by one song only: the next card is 3 songs later.
    expect(_show(picker, 'y', cards), isNull);
    expect(_show(picker, 'z', cards), isNull);
    expect(_show(picker, 'w', cards), isNotNull);
  });

  test(
    'at most 6 cards a day, counted across restarts through preferences',
    () async {
      final clock = _Clock(DateTime(2026, 5, 1, 9));
      final prefs = await _prefs();
      var picker = SponsoredPicker(prefs: prefs, now: clock.call);
      _show(picker, 'first', cards);
      var shown = 0;
      for (var i = 0; i < 40; i++) {
        if (_show(picker, 'd$i', cards) != null) shown++;
      }
      expect(shown, SponsoredPicker.dailyCap);

      // A restart keeps the count: still no more cards today.
      picker = SponsoredPicker(prefs: prefs, now: clock.call);
      _show(picker, 'after-restart-first', cards);
      var more = 0;
      for (var i = 0; i < 20; i++) {
        if (_show(picker, 'e$i', cards) != null) more++;
      }
      expect(more, 0);

      // The next local day starts again.
      clock.now = DateTime(2026, 5, 2, 9);
      picker = SponsoredPicker(prefs: prefs, now: clock.call);
      _show(picker, 'day2-first', cards);
      expect(_show(picker, 'f1', cards), isNotNull);
    },
  );

  test('only cards whose dates include now are chosen', () async {
    final picker = SponsoredPicker(
      prefs: await _prefs(),
      now: _Clock(DateTime.utc(2026, 5, 10)).call,
    );
    final expired = [_card('old', to: '2026-05-01T00:00:00Z')];
    final future = [_card('soon', from: '2026-06-01T00:00:00Z')];
    _show(picker, 'first', [...expired, ...future]);
    // Nothing active: no card, but the song still counts.
    expect(_show(picker, 's1', [...expired, ...future]), isNull);
    expect(_show(picker, 's2', [...expired, ...future]), isNull);
    expect(_show(picker, 's3', [...expired, ...future]), isNull);
    expect(
      _show(picker, 's4', [...expired, ...future, _card('now')]),
      isNotNull,
    );
  });

  test(
    'cards for other locales or newer app versions are not chosen',
    () async {
      final picker = SponsoredPicker(
        prefs: await _prefs(),
        now: _Clock(DateTime(2026, 5, 1)).call,
        languageCode: 'en',
        appVersion: '0.4.0',
      );
      final fa = SponsoredCard.tryParse({
        'id': 'fa',
        'title': 'T',
        'text': 'B',
        'sponsorName': 'S',
        'url': 'https://a.b',
        'locales': ['fa'],
      })!;
      final newer = SponsoredCard.tryParse({
        'id': 'newer',
        'title': 'T',
        'text': 'B',
        'sponsorName': 'S',
        'url': 'https://a.b',
        'minAppVersion': '0.5.0',
      })!;
      _show(picker, 'first', [fa, newer]);
      expect(_show(picker, 's1', [fa, newer]), isNull);
    },
  );

  test('weighted choice follows the weights', () async {
    final heavy = _card('heavy', weight: 9);
    final light = _card('light');
    final picker = SponsoredPicker(
      prefs: await _prefs(),
      now: _Clock(DateTime(2026, 5, 1)).call,
      random: math.Random(7),
    );
    final counts = <String, int>{'heavy': 0, 'light': 0};
    _show(picker, 'first', [heavy, light]);
    // Each shown card resets the gap, so run many independent pickers.
    for (var i = 0; i < 2000; i++) {
      final p = SponsoredPicker(
        prefs: await _prefs({'ads.songsSinceCard': 3}),
        now: _Clock(DateTime(2026, 5, 1)).call,
        random: math.Random(i),
      );
      _show(p, 'first', [heavy, light]);
      final c = _show(p, 's', [heavy, light]);
      if (c != null) counts[c.id] = counts[c.id]! + 1;
    }
    final total = counts.values.reduce((a, b) => a + b);
    expect(total, greaterThan(1500));
    expect(counts['heavy']! / total, closeTo(0.9, 0.05));
  });

  test('hide() removes the card for that song for the session', () async {
    final picker = SponsoredPicker(
      prefs: await _prefs(),
      now: _Clock(DateTime(2026, 5, 1)).call,
    );
    _show(picker, 'first', cards);
    expect(_show(picker, 's1', cards), isNotNull);
    picker.hide('s1');
    expect(_show(picker, 's1', cards), isNull);
  });

  test('works without preferences (counts kept in memory)', () {
    final picker = SponsoredPicker(now: _Clock(DateTime(2026, 5, 1)).call);
    _show(picker, 'first', cards);
    final shown = [
      for (var i = 1; i <= 6; i++) _show(picker, 'm$i', cards) != null,
    ];
    expect(shown, [true, false, false, true, false, false]);
  });

  test(
    'a chosen card that is never drawn spends neither the gap nor the day',
    () async {
      final prefs = await _prefs();
      final picker = SponsoredPicker(
        prefs: prefs,
        now: _Clock(DateTime(2026, 5, 1)).call,
      );
      picker.decide('first', cards); // skipped
      // Chosen but not drawn (no room), for several songs: still eligible.
      expect(picker.decide('s1', cards), isNotNull);
      expect(picker.decide('s2', cards), isNotNull);
      expect(prefs.getInt('ads.dayCount'), isNull);
      // Drawn now: the next card waits for the full gap again.
      picker.markShown('s2');
      expect(prefs.getInt('ads.dayCount'), 1);
      expect(picker.decide('s3', cards), isNull);
      expect(picker.decide('s4', cards), isNull);
      expect(picker.decide('s5', cards), isNotNull);
    },
  );

  test('markShown counts a song once, however often it is called', () async {
    final prefs = await _prefs();
    final picker = SponsoredPicker(
      prefs: prefs,
      now: _Clock(DateTime(2026, 5, 1)).call,
    );
    picker.decide('first', cards);
    picker.decide('s1', cards);
    picker.markShown('s1');
    picker.markShown('s1');
    picker.markShown('s1');
    expect(prefs.getInt('ads.dayCount'), 1);
  });

  test('markShown does nothing for a song with no card', () async {
    final prefs = await _prefs();
    final picker = SponsoredPicker(
      prefs: prefs,
      now: _Clock(DateTime(2026, 5, 1)).call,
    );
    picker.decide('first', cards);
    picker.decide('s1', const []);
    picker.markShown('s1');
    expect(prefs.getInt('ads.dayCount'), isNull);
  });
}
