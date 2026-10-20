import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ads/sponsored.dart';

Map<String, Object?> _card([Map<String, Object?> extra = const {}]) => {
  'id': 'c1',
  'title': 'Title',
  'text': 'Body text',
  'sponsorName': 'Sponsor',
  'url': 'https://example.com/a',
  ...extra,
};

void main() {
  group('SponsoredCard.tryParse', () {
    test('reads a full card', () {
      final c = SponsoredCard.tryParse(
        _card({
          'buttonLabel': 'Visit',
          'imageUrl': 'https://example.com/i.png',
          'startsAt': '2026-01-01T00:00:00Z',
          'endsAt': '2026-02-01T00:00:00Z',
          'weight': 2,
          'locales': ['EN', ' fa '],
          'minAppVersion': '0.4.0',
        }),
      );
      expect(c, isNotNull);
      expect(c!.id, 'c1');
      expect(c.buttonLabel, 'Visit');
      expect(c.imageUrl, 'https://example.com/i.png');
      expect(c.startsAt, DateTime.utc(2026, 1, 1));
      expect(c.endsAt, DateTime.utc(2026, 2, 1));
      expect(c.weight, 2);
      expect(c.locales, ['en', 'fa']);
      expect(c.minAppVersion, '0.4.0');
    });

    test('defaults: button Open, weight 1, no image, no locales', () {
      final c = SponsoredCard.tryParse(_card())!;
      expect(c.buttonLabel, 'Open');
      expect(c.weight, 1);
      expect(c.imageUrl, isNull);
      expect(c.locales, isNull);
      expect(c.startsAt, isNull);
      expect(c.endsAt, isNull);
    });

    test('id falls back to the url when missing', () {
      final json = _card()..remove('id');
      expect(SponsoredCard.tryParse(json)!.id, 'https://example.com/a');
    });

    test('drops a card missing a required field', () {
      for (final key in ['title', 'text', 'sponsorName', 'url']) {
        final json = _card()..remove(key);
        expect(SponsoredCard.tryParse(json), isNull, reason: key);
      }
      expect(SponsoredCard.tryParse(_card({'title': '   '})), isNull);
    });

    test('drops non-map and wrong-typed input without throwing', () {
      expect(SponsoredCard.tryParse('card'), isNull);
      expect(SponsoredCard.tryParse(null), isNull);
      expect(SponsoredCard.tryParse(_card({'title': 42})), isNull);
    });

    test('rejects non-https links, and drops the card', () {
      expect(
        SponsoredCard.tryParse(_card({'url': 'http://example.com'})),
        isNull,
      );
      expect(
        SponsoredCard.tryParse(_card({'url': 'javascript:alert(1)'})),
        isNull,
      );
      expect(SponsoredCard.tryParse(_card({'url': 'not a url'})), isNull);
    });

    test('a non-https image is dropped but the card stays', () {
      final c = SponsoredCard.tryParse(
        _card({'imageUrl': 'http://example.com/i.png'}),
      );
      expect(c, isNotNull);
      expect(c!.imageUrl, isNull);
    });

    test('cuts long text to the limits instead of dropping the card', () {
      final c = SponsoredCard.tryParse(
        _card({
          'title': 'T' * 100,
          'text': 'x' * 400,
          'sponsorName': 'S' * 80,
          'buttonLabel': 'B' * 50,
        }),
      )!;
      expect(c.title.length, SponsoredCard.maxTitle);
      expect(c.title.endsWith('…'), isTrue);
      expect(c.text.length, SponsoredCard.maxText);
      expect(c.sponsorName.length, SponsoredCard.maxSponsorName);
      expect(c.buttonLabel.length, SponsoredCard.maxButtonLabel);
    });

    test('weight: zero or negative drops the card, huge weight is capped', () {
      expect(SponsoredCard.tryParse(_card({'weight': 0})), isNull);
      expect(SponsoredCard.tryParse(_card({'weight': -3})), isNull);
      expect(SponsoredCard.tryParse(_card({'weight': 'high'})), isNull);
      expect(
        SponsoredCard.tryParse(_card({'weight': 1e9}))!.weight,
        SponsoredCard.maxWeight,
      );
    });

    test('bad dates are treated as open-ended, not fatal', () {
      final c = SponsoredCard.tryParse(
        _card({'startsAt': 'soon', 'endsAt': 12}),
      )!;
      expect(c.startsAt, isNull);
      expect(c.endsAt, isNull);
    });

    test('a bad minAppVersion is ignored', () {
      expect(
        SponsoredCard.tryParse(_card({'minAppVersion': 'latest'}))!
            .minAppVersion,
        isNull,
      );
    });
  });

  group('date, locale and version filters', () {
    final c = SponsoredCard.tryParse(
      _card({
        'startsAt': '2026-03-01T00:00:00Z',
        'endsAt': '2026-04-01T00:00:00Z',
      }),
    )!;

    test('active only between start (inclusive) and end (exclusive)', () {
      expect(c.isActiveAt(DateTime.utc(2026, 2, 28, 23, 59)), isFalse);
      expect(c.isActiveAt(DateTime.utc(2026, 3, 1)), isTrue);
      expect(c.isActiveAt(DateTime.utc(2026, 3, 31, 23, 59)), isTrue);
      expect(c.isActiveAt(DateTime.utc(2026, 4, 1)), isFalse);
    });

    test('open-ended dates are always active', () {
      final open = SponsoredCard.tryParse(_card())!;
      expect(open.isActiveAt(DateTime.utc(1999)), isTrue);
      expect(open.isActiveAt(DateTime.utc(2999)), isTrue);
    });

    test('locales: null means all, a list means only those', () {
      final any = SponsoredCard.tryParse(_card())!;
      expect(any.matchesLocale(null), isTrue);
      expect(any.matchesLocale('de'), isTrue);
      final fa = SponsoredCard.tryParse(
        _card({
          'locales': ['fa'],
        }),
      )!;
      expect(fa.matchesLocale('fa'), isTrue);
      expect(fa.matchesLocale('FA'), isTrue);
      expect(fa.matchesLocale('en'), isFalse);
      expect(fa.matchesLocale(null), isFalse);
    });

    test('minAppVersion compares numerically, not as text', () {
      final c10 = SponsoredCard.tryParse(_card({'minAppVersion': '0.10.0'}))!;
      expect(c10.matchesAppVersion('0.4.0'), isFalse);
      expect(c10.matchesAppVersion('0.10.0'), isTrue);
      expect(c10.matchesAppVersion('1.0.0'), isTrue);
      final c4 = SponsoredCard.tryParse(_card({'minAppVersion': '0.4'}))!;
      expect(c4.matchesAppVersion('0.4.0+1'), isTrue);
      expect(c4.matchesAppVersion('0.3.9'), isFalse);
    });
  });

  group('SponsoredFeed.tryParse', () {
    test('keeps good cards and skips bad ones one by one', () {
      final feed = SponsoredFeed.tryParse(
        '{"version":1,"cards":[${'{"title":"x"}'},'
        '{"id":"ok","title":"T","text":"B","sponsorName":"S","url":"https://a.b"}]}',
      );
      expect(feed, isNotNull);
      expect(feed!.cards.map((c) => c.id), ['ok']);
    });

    test('an empty list is a valid feed with no cards', () {
      final feed = SponsoredFeed.tryParse('{"version":1,"cards":[]}');
      expect(feed, isNotNull);
      expect(feed!.cards, isEmpty);
    });

    test('rejects other versions, bad json and missing cards', () {
      expect(SponsoredFeed.tryParse('{"version":2,"cards":[]}'), isNull);
      expect(SponsoredFeed.tryParse('{"cards":[]}'), isNull);
      expect(SponsoredFeed.tryParse('{"version":1}'), isNull);
      expect(SponsoredFeed.tryParse('[1,2]'), isNull);
      expect(SponsoredFeed.tryParse('not json'), isNull);
      expect(SponsoredFeed.tryParse(''), isNull);
    });
  });
}
