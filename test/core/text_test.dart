import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/text.dart';

void main() {
  test('sanitizeUtf16 keeps good strings and replaces lone surrogates', () {
    const ok = 'Naaji \u{1F3B5} -0-';
    expect(identical(sanitizeUtf16(ok), ok), isTrue);
    final cut = '\u{1F3B5} x'.substring(0, 1); // half an emoji
    expect(sanitizeUtf16(cut), '�');
    expect(sanitizeUtf16('a\uDC00b\uD83D'), 'a�b�');
  });

  test('initialOf never splits an emoji', () {
    expect(initialOf('\u{1F3B5} Music'), '\u{1F3B5}');
    expect(initialOf('  naaji'), 'N');
    expect(initialOf(''), '?');
    expect(initialOf('   '), '?');
  });
}
