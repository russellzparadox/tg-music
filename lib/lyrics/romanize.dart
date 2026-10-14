/// Latin transliteration of Arabic-script lyrics (Persian and Arabic), shown
/// under the original lines so a listener who cannot read the script can sing
/// along.
///
/// The result is intentionally approximate: it works character by character,
/// with no network and no word list, so short vowels that the script does not
/// write are not guessed ("سلام" becomes "slam", not "salam"). Written
/// diacritics (fatha, kasra, damma, tanwin, shadda) are honored when present.
library;

/// True when [s] contains any character from the Arabic, Arabic Supplement or
/// Arabic Presentation Forms blocks.
bool hasArabicScript(String s) {
  for (final c in s.codeUnits) {
    if (_isArabicScript(c)) return true;
  }
  return false;
}

bool _isArabicScript(int c) =>
    (c >= 0x0600 && c <= 0x06FF) ||
    (c >= 0x0750 && c <= 0x077F) ||
    (c >= 0xFB50 && c <= 0xFDFF) ||
    (c >= 0xFE70 && c <= 0xFEFF);

/// Consonant and long-vowel letters with a fixed spelling. و and ی/ي depend on
/// their position and are handled in [romanize].
const Map<int, String> _letters = {
  0x0627: 'a', // ا
  0x0622: 'a', // آ
  0x0623: 'a', // أ
  0x0625: 'i', // إ
  0x0628: 'b', // ب
  0x067E: 'p', // پ
  0x062A: 't', // ت
  0x062B: 's', // ث
  0x062C: 'j', // ج
  0x0686: 'ch', // چ
  0x062D: 'h', // ح
  0x062E: 'kh', // خ
  0x062F: 'd', // د
  0x0630: 'z', // ذ
  0x0631: 'r', // ر
  0x0632: 'z', // ز
  0x0698: 'zh', // ژ
  0x0633: 's', // س
  0x0634: 'sh', // ش
  0x0635: 's', // ص
  0x0636: 'z', // ض
  0x0637: 't', // ط
  0x0638: 'z', // ظ
  0x0639: "'", // ع
  0x063A: 'gh', // غ
  0x0641: 'f', // ف
  0x0642: 'gh', // ق
  0x06A9: 'k', // ک
  0x0643: 'k', // ك
  0x06AF: 'g', // گ
  0x0644: 'l', // ل
  0x0645: 'm', // م
  0x0646: 'n', // ن
  0x0647: 'h', // ه
  0x0629: 'h', // ة
  0x0621: "'", // ء
  0x0626: "'", // ئ
  0x0624: "'", // ؤ
};

const int _vav = 0x0648; // و
const int _yeh = 0x06CC; // ی (Persian)
const int _arabicYeh = 0x064A; // ي
const int _alefMaksura = 0x0649; // ى, written for a final ی in Arabic text
const int _shadda = 0x0651;

/// Letters after which و reads as a consonant (v): another و or a long-vowel
/// letter.
const Set<int> _vowelLetters = {
  0x0627, 0x0622, 0x0623, 0x0625, _vav, _yeh, _arabicYeh, _alefMaksura, //
};

const Map<int, String> _diacritics = {
  0x064E: 'a', // fatha
  0x0650: 'e', // kasra
  0x064F: 'o', // damma
  0x064B: 'an', // tanwin fath
  0x064D: 'en', // tanwin kasra
  0x064C: 'on', // tanwin damma
};

/// Marks that leave no trace: sukun, tatweel, ZWNJ, ZWJ.
const Set<int> _dropped = {0x0652, 0x0640, 0x200C, 0x200D};

const Map<int, String> _punctuation = {
  0x060C: ',', // ،
  0x061B: ';', // ؛
  0x061F: '?', // ؟
  0x00AB: '"', // «
  0x00BB: '"', // »
};

bool _isLetter(int c) =>
    _letters.containsKey(c) ||
    c == _vav ||
    c == _yeh ||
    c == _arabicYeh ||
    c == _alefMaksura;

/// Transliterates the Arabic-script characters of [s] to Latin letters and
/// leaves everything else (Latin, spaces, newlines, symbols, other scripts)
/// unchanged. Never throws. See the library doc for why it is approximate.
String romanize(String s) {
  final out = StringBuffer();
  // The previous letter in the current word, or null at a word start. Marks
  // (diacritics, ZWNJ, tatweel) do not end a word; anything else does.
  int? prevLetter;
  // The last letter's Latin spelling and where it ended in [out], so a shadda
  // can double it even when a vowel mark was written between them.
  String? lastMapping;
  var lastEnd = 0;

  for (final rune in s.runes) {
    if (_isLetter(rune)) {
      final String latin;
      if (rune == _vav) {
        final consonant =
            prevLetter == null || _vowelLetters.contains(prevLetter);
        latin = consonant ? 'v' : 'u';
      } else if (rune == _yeh || rune == _arabicYeh || rune == _alefMaksura) {
        latin = prevLetter == null ? 'y' : 'i';
      } else {
        latin = _letters[rune]!;
      }
      out.write(latin);
      prevLetter = rune;
      lastMapping = latin;
      lastEnd = out.length;
      continue;
    }

    final mark = _diacritics[rune];
    if (mark != null) {
      out.write(mark);
      continue;
    }

    if (rune == _shadda) {
      final m = lastMapping;
      if (m != null && !_startsWithVowel(m)) {
        // Inserts mid-buffer, so the buffer is rebuilt; shaddas are rare.
        final text = out.toString();
        out
          ..clear()
          ..write(text.substring(0, lastEnd))
          ..write(m)
          ..write(text.substring(lastEnd));
        lastEnd += m.length;
      }
      continue;
    }

    if (_dropped.contains(rune)) continue;

    // Anything else ends the word.
    prevLetter = null;
    lastMapping = null;

    if (rune >= 0x06F0 && rune <= 0x06F9) {
      out.writeCharCode(0x30 + rune - 0x06F0);
    } else if (rune >= 0x0660 && rune <= 0x0669) {
      out.writeCharCode(0x30 + rune - 0x0660);
    } else {
      final p = _punctuation[rune];
      if (p != null) {
        out.write(p);
      } else {
        out.writeCharCode(rune);
      }
    }
  }
  return out.toString();
}

/// Vowels and the glottal-stop apostrophe are not doubled by a shadda.
bool _startsWithVowel(String latin) => 'aeiou\''.contains(latin[0]);
