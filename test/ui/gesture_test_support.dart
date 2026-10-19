import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/sleep_timer.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sleep_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/widgets/player/beat_animation_setting.dart';

/// Shared fakes for the gesture tests (mini player, Now Playing, queue).

Track makeTrack(String id, {String title = 'Fake Song'}) => Track(
  id: id,
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-$id',
  title: title,
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'fake.mp3',
  dateAdded: DateTime(2024),
);

final sampleTrack = makeTrack('1_2');

class FakePlayer extends Fake implements PlayerService {
  int nexts = 0;
  int previouses = 0;

  // Read and written by the sleep timer while Now Playing is built.
  @override
  bool stopAfterCurrentTrack = false;

  @override
  Future<void> next() async => nexts++;

  @override
  Future<void> previous({bool restartIfPlayed = true}) async => previouses++;

  /// Swipe-back calls; counted in [previouses] too.
  int swipePreviouses = 0;

  @override
  Future<void> skipToPrevious() async {
    swipePreviouses++;
    previouses++;
  }

  @override
  Future<void> togglePlay() async {}

  // Swipe preview hooks, recorded.
  final List<double> previewUpdates = [];
  int previewCommits = 0;
  int previewEnds = 0;

  @override
  void swipePreviewUpdate(double dx) => previewUpdates.add(dx);

  @override
  void swipePreviewCommit() => previewCommits++;

  @override
  void swipePreviewEnd() => previewEnds++;
}

/// Overrides for the mini player and Now Playing screen: a fake player, a
/// fixed queue, and no database or sleep-timer service behind them.
List<Override> playerOverrides(
  FakePlayer player, {
  List<Track>? queue,
  int index = 0,
  bool mixing = false,
  Set<String> autoMixPicks = const {},
  // The beat effect ticks while a song plays, which never lets
  // pumpAndSettle finish. Off unless a test asks for it.
  bool beatEffects = false,
}) {
  final tracks = queue ?? [sampleTrack];
  return [
    playerServiceProvider.overrideWithValue(player),
    playerStateProvider.overrideWithValue(
      PlayerSnapshot(
        queue: tracks,
        index: index,
        duration: tracks[index].duration,
        nextTrack: index + 1 < tracks.length ? tracks[index + 1] : null,
        previousTrack: index > 0 ? tracks[index - 1] : null,
        mixing: mixing,
        autoMixPicks: autoMixPicks,
      ),
    ),
    trackByIdProvider.overrideWith((ref, id) async => tracks[index]),
    if (!beatEffects) beatEffectOnProvider.overrideWithValue(false),
    sleepTimerStateProvider.overrideWith(
      (ref) => Stream.value(const SleepTimerState.off()),
    ),
  ];
}
