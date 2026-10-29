import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:tg_music/player/mix_deck.dart';

void main() {
  test('local files use MP3 index seeking, so seeks are exact', () {
    final source = exactSeekFileSource('/data/music/song.mp3');
    expect(source, isA<ProgressiveAudioSource>());
    expect(source.uri, Uri.file('/data/music/song.mp3'));
    final flags = source.options?.androidExtractorOptions?.mp3Flags ?? 0;
    expect(
      flags & AndroidExtractorOptions.flagMp3EnableIndexSeeking,
      AndroidExtractorOptions.flagMp3EnableIndexSeeking,
    );
  });
}
