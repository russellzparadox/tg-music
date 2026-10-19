/// Text normalisation for library search.
///
/// The same rules run in Dart ([normalize]) and inside SQLite
/// ([sqlNormalize], used by the `tracks.search_key` triggers and the group and
/// playlist name filters), so a stored name and a typed query meet in the same
/// form. Keep [_replacements] the single source of both.
///
/// Rules, applied per character:
///  - Arabic yeh and Arabic kaf become Persian yeh and kaf (ي→ی, ك→ک, ى→ی).
///  - ZWNJ, ZWJ and tatweel are removed (می‌خواهم matches میخواهم).
///  - Arabic harakat (vowel marks) are removed.
///  - Arabic-Indic and Persian digits become Latin digits.
///  - Common Latin letters with diacritics lose them (é→e, ş→s, ...).
///  - ASCII letters are lower-cased. Other letters keep their case; the
///    search is case-insensitive for Latin and Persian text.
class SearchText {
  SearchText._();

  static const Map<String, String> _replacements = {
    // Arabic letters written in Persian text.
    'ي': 'ی', 'ى': 'ی', 'ك': 'ک',
    // Invisible joiners and elongation.
    '‌': '', '‍': '', 'ـ': '',
    // Arabic-Indic and Persian digits.
    '٠': '0', '١': '1', '٢': '2', '٣': '3', '٤': '4',
    '٥': '5', '٦': '6', '٧': '7', '٨': '8', '٩': '9',
    '۰': '0', '۱': '1', '۲': '2', '۳': '3', '۴': '4',
    '۵': '5', '۶': '6', '۷': '7', '۸': '8', '۹': '9',
    // Latin letters with diacritics (both cases).
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
    'À': 'a', 'Á': 'a', 'Â': 'a', 'Ã': 'a', 'Ä': 'a', 'Å': 'a',
    'ç': 'c', 'Ç': 'c', 'ć': 'c', 'č': 'c', 'Č': 'c',
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
    'È': 'e', 'É': 'e', 'Ê': 'e', 'Ë': 'e',
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
    'Ì': 'i', 'Í': 'i', 'Î': 'i', 'Ï': 'i',
    'ñ': 'n', 'Ñ': 'n',
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o',
    'Ò': 'o', 'Ó': 'o', 'Ô': 'o', 'Õ': 'o', 'Ö': 'o', 'Ø': 'o',
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
    'Ù': 'u', 'Ú': 'u', 'Û': 'u', 'Ü': 'u',
    'ý': 'y', 'ÿ': 'y', 'Ý': 'y',
    'ş': 's', 'Ş': 's', 'š': 's', 'Š': 's',
    'ğ': 'g', 'Ğ': 'g', 'ž': 'z', 'Ž': 'z',
    // Arabic harakat (U+064B..U+065F) and superscript alef (U+0670).
    ..._harakat,
  };

  static const Map<String, String> _harakat = {
    'ً': '',
    'ٌ': '',
    'ٍ': '',
    'َ': '',
    'ُ': '',
    'ِ': '',
    'ّ': '',
    'ْ': '',
    'ٓ': '',
    'ٔ': '',
    'ٕ': '',
    'ٖ': '',
    'ٗ': '',
    '٘': '',
    'ٙ': '',
    'ٚ': '',
    'ٛ': '',
    'ٜ': '',
    'ٝ': '',
    'ٞ': '',
    'ٟ': '',
    'ٰ': '',
  };

  /// The normal form of [text] (see the library comment).
  static String normalize(String text) {
    final out = StringBuffer();
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      final mapped = _replacements[ch];
      if (mapped != null) {
        out.write(mapped);
      } else if (rune >= 0x41 && rune <= 0x5A) {
        // ASCII lower-case only, to match SQLite's LOWER().
        out.writeCharCode(rune + 32);
      } else {
        out.writeCharCode(rune);
      }
    }
    return out.toString();
  }

  /// The search terms of a query: normalised, split on whitespace, empty
  /// terms dropped. Every term must match (AND).
  static List<String> terms(String query) => [
    for (final t in normalize(query).split(RegExp(r'\s+')))
      if (t.isNotEmpty) t,
  ];

  /// The base name of a file name: the text before its extension. The
  /// extension is the part after the last dot, when that dot is within the
  /// last 5 characters (a dot and a 1 to 4 character extension). So
  /// `Song.mp3` gives `Song`, and a name without one is kept as it is.
  static String fileBase(String name) {
    for (var n = 1; n <= 4; n++) {
      final dot = name.length - n - 1;
      if (dot >= 0 && name[dot] == '.') return name.substring(0, dot);
    }
    return name;
  }

  /// SQL twin of [fileBase] for [column] (an expression). The checks run from
  /// the shortest extension, so the nearest dot wins, as in Dart.
  static String sqlFileBase(String column) {
    var expr = column;
    for (var n = 4; n >= 1; n--) {
      final dot = n + 1;
      expr =
          "CASE WHEN SUBSTR($column, -$dot, 1) = '.' "
          'THEN SUBSTR($column, 1, LENGTH($column) - $dot) ELSE $expr END';
    }
    return expr;
  }

  /// A SQL expression that applies [normalize] to the text of [column] (an
  /// expression, quoted by the caller if needed). Used by the search_key
  /// triggers and by name filters.
  static String sqlNormalize(String column) {
    // Each mapping is one character to one character (or nothing), so the
    // order of the REPLACE calls does not matter. LOWER() runs last and only
    // folds ASCII, as [normalize] does.
    var expr = column;
    for (final e in _replacements.entries) {
      expr = "REPLACE($expr, '${e.key}', '${e.value}')";
    }
    return 'LOWER($expr)';
  }
}
