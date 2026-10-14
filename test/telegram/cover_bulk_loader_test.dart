import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/thumbnail_service.dart';

Track _track(int id) => Track(
  id: '1_$id',
  chatId: 1,
  messageId: id,
  fileId: id,
  remoteUniqueId: 'ru$id',
  title: 'S$id',
  duration: const Duration(minutes: 1),
  fileSize: 1,
  mimeType: 'audio/mpeg',
  fileName: 'a.mp3',
  dateAdded: DateTime(2020),
);

/// Records requests and lets the test decide when each one finishes.
class _FakeThumbs extends Fake implements ThumbnailService {
  final requested = <String>[];
  final priorities = <int>[];
  final cancelled = <String>[];
  var clearCount = 0;
  final _completers = <String, Completer<String?>>{};

  @override
  Future<String?> ensureThumb(
    Track t, {
    int priority = ThumbnailService.normalPriority,
  }) {
    requested.add(t.id);
    priorities.add(priority);
    return _completers.putIfAbsent(t.id, Completer<String?>.new).future;
  }

  @override
  void cancel(String trackId) {
    cancelled.add(trackId);
    _completers.remove(trackId)?.complete(null);
  }

  @override
  void clearFailures() => clearCount++;

  void finish(String id) => _completers[id]!.complete('/covers/$id.jpg');
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('progress counts settled songs and ends idle', () async {
    final thumbs = _FakeThumbs();
    final loader = CoverBulkLoader(
      tracksWithoutCover: () async => [_track(1), _track(2), _track(3)],
      thumbnails: thumbs,
    );
    final seen = <CoverLoadProgress>[];
    final sub = loader.progress.listen(seen.add);

    final run = loader.loadAll();
    await _settle();

    expect(thumbs.requested, ['1_1', '1_2', '1_3']);
    expect(thumbs.priorities, everyElement(ThumbnailService.lowPriority));
    expect(loader.current.running, isTrue);
    expect(loader.current.total, 3);
    expect(loader.current.done, 0);

    thumbs.finish('1_2');
    await _settle();
    expect(loader.current.done, 1);

    thumbs.finish('1_1');
    thumbs.finish('1_3');
    await run;
    await _settle(); // stream events arrive asynchronously

    expect(loader.current.done, 3);
    expect(loader.current.running, isFalse);
    expect(loader.wasCancelled, isFalse);
    expect(seen.last.running, isFalse);
    expect(seen.map((p) => p.done), contains(2));

    await sub.cancel();
    loader.dispose();
  });

  test('a second call while running returns the same run', () async {
    final thumbs = _FakeThumbs();
    var round = 0;
    final loader = CoverBulkLoader(
      // The second pass finds nothing left: the first song got its cover.
      tracksWithoutCover: () async => round++ == 0 ? [_track(1)] : [],
      thumbnails: thumbs,
    );

    final first = loader.loadAll();
    final second = loader.loadAll();
    expect(identical(first, second), isTrue);
    await _settle();
    thumbs.finish('1_1');
    await first;

    expect(thumbs.requested, ['1_1']);
    expect(loader.current.running, isFalse);
    loader.dispose();
  });

  test('songs synced while a run is going get another pass', () async {
    final thumbs = _FakeThumbs();
    var round = 0;
    final loader = CoverBulkLoader(
      tracksWithoutCover: () async => round++ == 0 ? [_track(1)] : [_track(2)],
      thumbnails: thumbs,
    );

    final run = loader.loadAll();
    await _settle();
    loader.loadAll(); // a library change arrives mid-run
    thumbs.finish('1_1');
    await _settle();
    thumbs.finish('1_2');
    await run;

    expect(thumbs.requested, ['1_1', '1_2']);
    expect(loader.current.running, isFalse);
    loader.dispose();
  });

  test('retryFailed forgets earlier failures before the run', () async {
    final thumbs = _FakeThumbs();
    final loader = CoverBulkLoader(
      tracksWithoutCover: () async => [],
      thumbnails: thumbs,
    );

    await loader.loadAll();
    expect(thumbs.clearCount, 0);

    await loader.loadAll(retryFailed: true);
    expect(thumbs.clearCount, 1);
    loader.dispose();
  });

  test('cancel drops unfinished songs and stops counting', () async {
    final thumbs = _FakeThumbs();
    final loader = CoverBulkLoader(
      tracksWithoutCover: () async => [_track(1), _track(2), _track(3)],
      thumbnails: thumbs,
    );

    final run = loader.loadAll();
    await _settle();
    thumbs.finish('1_1');
    await _settle();

    loader.cancel();
    expect(thumbs.cancelled, ['1_2', '1_3']);
    expect(loader.current.running, isFalse);
    expect(loader.wasCancelled, isTrue);

    await run;
    expect(loader.current.done, 1);
    expect(loader.current.running, isFalse);
    loader.dispose();
  });

  test('cancel when idle does nothing', () {
    final thumbs = _FakeThumbs();
    final loader = CoverBulkLoader(
      tracksWithoutCover: () async => [_track(1)],
      thumbnails: thumbs,
    );

    loader.cancel();

    expect(thumbs.cancelled, isEmpty);
    expect(loader.wasCancelled, isFalse);
    loader.dispose();
  });
}
