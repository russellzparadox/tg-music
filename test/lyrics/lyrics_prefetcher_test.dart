import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/lyrics/lyrics_prefetcher.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';

import 'lyrics_fixtures.dart';

void main() {
  late List<String> calls;
  var on = true;
  var now = DateTime(2026);

  LyricsPrefetcher make({
    Future<Lyrics?> Function(String id)? answer,
    Duration nextDelay = Duration.zero,
  }) => LyricsPrefetcher(
    lookup: (t) {
      calls.add(t.id);
      return answer == null ? Future.value(null) : answer(t.id);
    },
    enabled: () => on,
    nextDelay: nextDelay,
    clock: () => now,
  );

  setUp(() {
    calls = [];
    on = true;
    now = DateTime(2026);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  test('fetches the current track, then the next one', () async {
    final p = make();
    p.update(
      current: lyricsTrack(messageId: 1),
      next: lyricsTrack(messageId: 2),
    );
    await settle();
    expect(calls, ['1_1', '1_2']);
  });

  test('does nothing while lyrics are disabled', () async {
    on = false;
    final p = make();
    p.update(
      current: lyricsTrack(messageId: 1),
      next: lyricsTrack(messageId: 2),
    );
    await settle();
    expect(calls, isEmpty);
  });

  test('a track already in flight is not fetched twice', () async {
    final gate = Completer<Lyrics?>();
    final p = make(answer: (_) => gate.future);
    final t = lyricsTrack(messageId: 1);
    p.update(current: t);
    p.update(current: t);
    p.update(current: t);
    await settle();
    expect(calls, ['1_1']);
    gate.complete(null);
    await settle();
    p.update(current: t); // finished: not asked again this session
    await settle();
    expect(calls, ['1_1']);
  });

  test('a failed lookup is retried only after the cooldown', () async {
    final p = make(answer: (_) => Future.error(Exception('offline')));
    final t = lyricsTrack(messageId: 1);
    p.update(current: t);
    await settle();
    p.update(current: t);
    await settle();
    expect(calls, ['1_1']);
    now = now.add(const Duration(minutes: 3));
    p.update(current: t);
    await settle();
    expect(calls, ['1_1', '1_1']);
  });

  test(
    'skipping past the next track before the delay cancels its lookup',
    () async {
      final p = make(nextDelay: const Duration(milliseconds: 50));
      p.update(
        current: lyricsTrack(messageId: 1),
        next: lyricsTrack(messageId: 2),
      );
      await settle();
      p.update(
        current: lyricsTrack(messageId: 3),
        next: lyricsTrack(messageId: 4),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(calls, ['1_1', '1_3', '1_4']);
    },
  );
}
