/// Text helpers for strings that come from Telegram or from audio tags.
///
/// Flutter's text layout throws "string is not well-formed UTF-16" for a
/// string with an unpaired surrogate. Such strings appear when something
/// cuts a string in the middle of an emoji (`substring(0, 1)` on a title that
/// starts with an emoji), or when a tag decoder produces a half pair.
library;

/// [s] with every unpaired surrogate replaced by U+FFFD.
/// Returns the same instance when [s] is already well formed.
String sanitizeUtf16(String s) {
  var bad = false;
  final units = s.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final u = units[i];
    if (u >= 0xD800 && u <= 0xDBFF) {
      if (i + 1 < units.length &&
          units[i + 1] >= 0xDC00 &&
          units[i + 1] <= 0xDFFF) {
        i++; // a valid pair
      } else {
        bad = true;
        break;
      }
    } else if (u >= 0xDC00 && u <= 0xDFFF) {
      bad = true;
      break;
    }
  }
  if (!bad) return s;
  final out = StringBuffer();
  for (var i = 0; i < units.length; i++) {
    final u = units[i];
    if (u >= 0xD800 && u <= 0xDBFF) {
      if (i + 1 < units.length &&
          units[i + 1] >= 0xDC00 &&
          units[i + 1] <= 0xDFFF) {
        out.writeCharCode(u);
        out.writeCharCode(units[++i]);
      } else {
        out.writeCharCode(0xFFFD);
      }
    } else if (u >= 0xDC00 && u <= 0xDFFF) {
      out.writeCharCode(0xFFFD);
    } else {
      out.writeCharCode(u);
    }
  }
  return out.toString();
}

/// The first user-visible character of [s] as a whole code point (an emoji
/// stays whole), upper-cased; [fallback] when [s] is blank.
String initialOf(String s, {String fallback = '?'}) {
  final t = sanitizeUtf16(s).trim();
  if (t.isEmpty) return fallback;
  return String.fromCharCode(t.runes.first).toUpperCase();
}
