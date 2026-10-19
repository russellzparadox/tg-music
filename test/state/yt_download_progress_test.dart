import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/telegram/download_service.dart';

void main() {
  late StreamController<DownloadProgress> events;
  late ProviderContainer container;

  setUp(() {
    events = StreamController<DownloadProgress>.broadcast(sync: true);
    container = ProviderContainer(
      overrides: [
        downloadProgressProvider.overrideWith((ref) => events.stream),
      ],
    );
    // Keep the notifiers alive, as the app does while the rows are shown.
    container.listen(ytDownloadsByTrackProvider, (_, _) {});
    container.listen(downloadsByFileProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await events.close();
  });

  Future<void> pump() => Future<void>.delayed(Duration.zero);

  test('two YouTube downloads at once each keep their own progress', () async {
    events.add(const DownloadProgress('yt_aaaaaaaaaaa', 10, 100));
    events.add(const DownloadProgress('yt_bbbbbbbbbbb', 50, 100));
    await pump();

    final byTrack = container.read(ytDownloadsByTrackProvider);
    expect(byTrack.keys, containsAll(['yt_aaaaaaaaaaa', 'yt_bbbbbbbbbbb']));
    expect(
      container.read(downloadForTrackProvider('yt_aaaaaaaaaaa'))!.fraction,
      closeTo(0.1, 1e-9),
    );
    expect(
      container.read(downloadForTrackProvider('yt_bbbbbbbbbbb'))!.fraction,
      closeTo(0.5, 1e-9),
    );
  });

  test('one song finishing leaves the other one’s progress in place', () async {
    events.add(const DownloadProgress('yt_aaaaaaaaaaa', 10, 100));
    events.add(const DownloadProgress('yt_bbbbbbbbbbb', 50, 100));
    events.add(
      const DownloadProgress('yt_aaaaaaaaaaa', 100, 100, completed: true),
    );
    await pump();

    final byTrack = container.read(ytDownloadsByTrackProvider);
    expect(byTrack.keys, ['yt_bbbbbbbbbbb']);
    expect(container.read(downloadForTrackProvider('yt_aaaaaaaaaaa')), isNull);
    expect(
      container.read(downloadForTrackProvider('yt_bbbbbbbbbbb'))!.downloaded,
      50,
    );
  });

  test(
    'YouTube events never enter the Telegram map (file id 0 collides)',
    () async {
      events.add(const DownloadProgress('yt_aaaaaaaaaaa', 10, 100));
      events.add(const DownloadProgress('yt_bbbbbbbbbbb', 50, 100));
      await pump();

      expect(container.read(downloadsByFileProvider), isEmpty);
    },
  );
}
