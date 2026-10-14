import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/lyrics/romanize.dart';

void main() {
  group('romanize', () {
    // Input -> exactly what the character rules produce.
    const cases = <String, String>{
      '': '',
      'سلام': 'slam',
      // و after a consonant is a vowel (u); at a word start it is v.
      'دوست': 'dust',
      'کتاب': 'ktab',
      'وطن': 'vtn',
      'خواب': 'khuab',
      // و after a long-vowel letter is v; ی inside a word is i.
      'دیوانه': 'divanh',
      'یار': 'yar',
      'ژاله': 'zhalh',
      'آب': 'ab',
      'إسلام': 'islam',
      // Diacritics, tanwin, Arabic kaf.
      'كِتَابٌ': 'ketaabon',
      // Shadda doubles the consonant, also after a vowel mark.
      'بّ': 'bb',
      'بَّ': 'bba',
      'شّ': 'shsh',
      // Shadda does not double the glottal stop; lone marks.
      'عّ': "'",
      'َ': 'a',
      'ّ': '',
      // Sukun, tatweel and ZWNJ disappear.
      'سْ': 's',
      'ـسـلام': 'slam',
      'می‌خواهم': 'mikhuahm',
      // Digits and punctuation.
      '۱۲۳': '123',
      '٤٥': '45',
      'سلام، خوبی؟': 'slam, khubi?',
      '«سلام»': '"slam"',
      'آ؛ب': 'a;b',
      // Mixed scripts: everything else passes through.
      'Love عشق': "Love 'shgh",
      'Привет 你好\nok!': 'Привет 你好\nok!',
      'ؤ ئ ء': "' ' '",
    };

    for (final entry in cases.entries) {
      test(
        '${entry.key.isEmpty ? '(empty)' : entry.key} -> ${entry.value}',
        () {
          expect(romanize(entry.key), entry.value);
        },
      );
    }

    test('never throws on odd input', () {
      // Lone surrogate, presentation forms, control characters.
      expect(() => romanize('\uD800ﻻ\u0000‍'), returnsNormally);
    });
  });

  group('hasArabicScript', () {
    test('detects Arabic, Persian and presentation forms', () {
      expect(hasArabicScript('سلام'), isTrue);
      expect(hasArabicScript('hello دوست'), isTrue);
      expect(hasArabicScript('ݐ'), isTrue);
      expect(hasArabicScript('ﻻ'), isTrue);
      expect(hasArabicScript('ﭐ'), isTrue);
    });

    test('is false for other scripts and empty text', () {
      expect(hasArabicScript(''), isFalse);
      expect(hasArabicScript('hello'), isFalse);
      expect(hasArabicScript('Привет 你好'), isFalse);
      expect(hasArabicScript('שלום'), isFalse);
    });
  });
}
