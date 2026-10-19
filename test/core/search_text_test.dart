import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/search_text.dart';

void main() {
  group('SearchText.normalize', () {
    test('Arabic yeh and kaf become Persian yeh and kaf', () {
      expect(SearchText.normalize('كتاب'), 'کتاب');
      expect(SearchText.normalize('علي'), 'علی');
      expect(SearchText.normalize('ى'), 'ی');
      expect(SearchText.normalize('ی ک'), 'ی ک');
    });

    test('ZWNJ, ZWJ and tatweel are removed', () {
      expect(SearchText.normalize('می‌خواهم'), 'میخواهم');
      expect(SearchText.normalize('‍سلام'), 'سلام');
      expect(SearchText.normalize('عــلی'), 'علی');
    });

    test('Arabic harakat are removed', () {
      expect(SearchText.normalize('مُحَمَّد'), 'محمد');
      expect(SearchText.normalize('بَیْت'), 'بیت');
    });

    test('Arabic-Indic and Persian digits become Latin digits', () {
      expect(SearchText.normalize('۱۳۹۹'), '1399');
      expect(SearchText.normalize('١٢٣'), '123');
      expect(SearchText.normalize('track ۱۲'), 'track 12');
    });

    test('ASCII case is folded', () {
      expect(SearchText.normalize('Pink FLOYD'), 'pink floyd');
    });

    test('Latin diacritics are dropped', () {
      expect(SearchText.normalize('Beyoncé'), 'beyonce');
      expect(SearchText.normalize('Sigur Rós'), 'sigur ros');
      expect(SearchText.normalize('MÜNCHEN'), 'munchen');
      expect(SearchText.normalize('Şebnem'), 'sebnem');
    });

    test('plain text passes through unchanged', () {
      expect(SearchText.normalize('Hello world 42'), 'hello world 42');
      expect(SearchText.normalize(''), '');
    });

    test('a Persian and an Arabic-spelt query meet in the same form', () {
      expect(
        SearchText.normalize('مَیْخواهم'),
        SearchText.normalize('می‌خواهم'),
      );
      expect(SearchText.normalize('ك'), SearchText.normalize('ک'));
      expect(SearchText.normalize('ي'), SearchText.normalize('ی'));
    });
  });

  group('SearchText.terms', () {
    test('splits on whitespace and drops empty terms', () {
      expect(SearchText.terms('  Pink   FLOYD '), ['pink', 'floyd']);
      expect(SearchText.terms('   '), isEmpty);
      expect(SearchText.terms(''), isEmpty);
    });

    test('normalises each term', () {
      expect(SearchText.terms('علي ۱۳'), ['علی', '13']);
    });
  });

  group('SearchText.fileBase', () {
    test('drops the extension of a file name', () {
      expect(SearchText.fileBase('Song.mp3'), 'Song');
      expect(SearchText.fileBase('a.b.flac'), 'a.b');
      expect(SearchText.fileBase('Track 01.m4a'), 'Track 01');
      expect(SearchText.fileBase('song.aiff'), 'song');
      expect(SearchText.fileBase('Vol.2'), 'Vol');
      expect(SearchText.fileBase('a.b.c.d.e'), 'a.b.c.d');
    });

    test('keeps names without an extension', () {
      expect(SearchText.fileBase('noext'), 'noext');
      expect(SearchText.fileBase('x'), 'x');
      expect(SearchText.fileBase('Long name'), 'Long name');
      expect(SearchText.fileBase('Long name.extension'), 'Long name.extension');
    });

    test('a trailing dot keeps the name, a leading dot leaves none', () {
      expect(SearchText.fileBase('song.'), 'song.');
      expect(SearchText.fileBase('.mp3'), '');
    });
  });
}
