import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';

/// Tests must never reach YouTube. These fail loudly if the real client or API
/// is built without a fake.
void main() {
  test('the real InnerTube client cannot be built in a test', () {
    expect(() => InnertubeClient(), throwsStateError);
  });

  test('the real YouTube API cannot be built in a test', () {
    expect(() => YtMusicApi(), throwsStateError);
  });

  test('ytApiProvider has no default: a test must override it', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(
      () => container.read(ytApiProvider),
      throwsA(predicate((e) => '$e'.contains('ytApiProvider is overridden'))),
    );
  });
}
