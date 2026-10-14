import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/replaygain.dart';

void main() {
  group('parseReplayGainDb', () {
    final cases = <String, double?>{
      '-6.20 dB': -6.2,
      '+3.1dB': 3.1,
      '-6.2': -6.2,
      '  -6.20 dB  ': -6.2,
      '0 dB': 0.0,
      '4 DB': 4.0,
      '-25 dB': -20.0,
      '+30.5 dB': 20.0,
      '': null,
      'loud': null,
      'dB': null,
      '-6.2 dB extra': null,
      '1.2.3': null,
    };
    cases.forEach((raw, expected) {
      test('"$raw" -> $expected', () {
        final got = parseReplayGainDb(raw);
        if (expected == null) {
          expect(got, isNull);
        } else {
          expect(got, closeTo(expected, 1e-9));
        }
      });
    });
  });

  test('not-downloaded tracks have no gain', () async {
    final track = Track(
      id: '1_1',
      chatId: 1,
      messageId: 1,
      fileId: 1,
      remoteUniqueId: 'r',
      title: 't',
      duration: const Duration(minutes: 3),
      fileSize: 1,
      mimeType: 'audio/flac',
      fileName: 't.flac',
      dateAdded: DateTime(2024),
    );
    expect(await replayGainFor(track), isNull);
  });

  test('a missing downloaded file yields null', () async {
    clearReplayGainCache();
    final track = Track(
      id: '1_2',
      chatId: 1,
      messageId: 2,
      fileId: 2,
      remoteUniqueId: 'r2',
      title: 't',
      duration: const Duration(minutes: 3),
      fileSize: 1,
      mimeType: 'audio/flac',
      fileName: 't.flac',
      localPath: '/nonexistent/path/t.flac',
      dateAdded: DateTime(2024),
    );
    expect(await replayGainFor(track), isNull);
  });
}
