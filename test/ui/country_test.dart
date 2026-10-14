import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/data/countries.dart';

void main() {
  group('flagEmoji', () {
    test('builds the flag from regional indicator symbols', () {
      expect(flagEmoji('IR'), '🇮🇷');
      expect(flagEmoji('us'), '🇺🇸');
      expect(countryByIso('DE')!.flag, '🇩🇪');
    });
  });

  group('parseInternationalNumber', () {
    test('prefers the longest dial code (Bahamas +1242 over US +1)', () {
      final parts = parseInternationalNumber('+12425551234')!;
      expect(parts.country.iso2, 'BS');
      expect(parts.country.dialCode, '1242');
      expect(parts.national, '5551234');
    });

    test('detects Iran from a full number', () {
      final parts = parseInternationalNumber('+989121234567')!;
      expect(parts.country.iso2, 'IR');
      expect(parts.national, '9121234567');
    });

    test('falls back to US for a plain +1 number', () {
      final parts = parseInternationalNumber('+1 (555) 123-4567')!;
      expect(parts.country.iso2, 'US');
      expect(parts.national, '5551234567');
    });

    test('ignores input without a leading +', () {
      expect(parseInternationalNumber('09121234567'), isNull);
    });

    test('waits while a longer dial code could still match', () {
      expect(parseInternationalNumber('+1', complete: false), isNull);
      expect(parseInternationalNumber('+12', complete: false), isNull);
      expect(
        parseInternationalNumber('+1242', complete: false)!.country.iso2,
        'BS',
      );
    });
  });

  group('buildSubmittedPhone', () {
    test('strips a leading 0 from the national number', () {
      expect(buildSubmittedPhone('98', '0912 123 4567'), '+989121234567');
    });

    test('keeps a national number without a leading 0', () {
      expect(buildSubmittedPhone('98', '9121234567'), '+989121234567');
    });

    test('strips only one leading 0 and any formatting', () {
      expect(buildSubmittedPhone('1', '(055) 123-4567'), '+1551234567');
      expect(buildSubmittedPhone('98', '00912'), '+980912');
    });
  });

  group('defaults and search', () {
    test('defaultCountry uses the locale and falls back to Iran', () {
      expect(defaultCountry('de').iso2, 'DE');
      expect(defaultCountry(null).iso2, 'IR');
      expect(defaultCountry('XX').iso2, 'IR');
    });

    test('countryForDialCode prefers the main country for shared codes', () {
      expect(countryForDialCode('1')!.iso2, 'US');
      expect(countryForDialCode('999'), isNull);
    });

    test('search matches name, ISO code and dial code', () {
      expect(searchCountries('iran').map((c) => c.iso2), contains('IR'));
      expect(searchCountries('IR').map((c) => c.iso2), contains('IR'));
      expect(searchCountries('+98').map((c) => c.iso2), ['IR']);
      expect(searchCountries('  '), countries);
    });
  });
}
