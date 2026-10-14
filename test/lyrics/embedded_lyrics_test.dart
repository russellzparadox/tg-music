import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/lyrics/embedded_lyrics.dart';

// The repo has no audio fixtures, so these only cover the failure paths: a
// tag reader must never throw into the lyrics lookup.
void main() {
  test('a missing file gives no embedded lyrics', () async {
    expect(
      await readEmbeddedLyrics('/nonexistent/path/song.mp3'),
      isNull,
    );
  });

  test('a file that is not audio gives no embedded lyrics', () async {
    final dir = Directory.systemTemp.createTempSync('lyrics_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/not_audio.mp3')
      ..writeAsBytesSync(List<int>.generate(512, (i) => i % 7));

    expect(await readEmbeddedLyrics(file.path), isNull);
  });
}
