import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/player/play_recorder.dart';

/// Fake clock and fake storage for the recorder.
class _Harness {
  DateTime clock = DateTime(2026, 1, 1);
  final inserts = <PlayEvent>[];
  final updates = <(int, int, bool)>[];
  bool failInsert = false;
  late final PlayRecorder recorder = PlayRecorder(
    now: () => clock,
    insert: (e) async {
      if (failInsert) throw StateError('disk full');
      inserts.add(e);
      return inserts.length;
    },
    update: (id, ms, c) async => updates.add((id, ms, c)),
  );

  /// Ticks from 0 to [to] in [step] increments while playing.
  void play(Duration to, {Duration step = const Duration(milliseconds: 200)}) {
    var pos = Duration.zero;
    recorder.tick(pos, true);
    while (pos < to) {
      pos += step;
      recorder.tick(pos, true);
    }
  }
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  test('a 3 min track qualifies after 30 s, exactly once per session', () async {
    final h = _Harness();
    h.recorder.start('1_1', const Duration(minutes: 3));
    h.play(const Duration(seconds: 29));
    expect(h.inserts, isEmpty);
    h.play(const Duration(seconds: 31));
    expect(h.inserts, hasLength(1));
    h.play(const Duration(seconds: 60));
    expect(h.inserts, hasLength(1));
  });

  test('a 40 s track qualifies at 20 s (50 % rule)', () async {
    final h = _Harness();
    h.recorder.start('1_1', const Duration(seconds: 40));
    h.play(const Duration(seconds: 19));
    expect(h.inserts, isEmpty);
    h.play(const Duration(seconds: 20));
    expect(h.inserts, hasLength(1));
  });

  test('unknown duration uses 30 s', () async {
    final h = _Harness();
    h.recorder.start('1_1', Duration.zero);
    h.play(const Duration(seconds: 29));
    expect(h.inserts, isEmpty);
    h.play(const Duration(seconds: 30));
    expect(h.inserts, hasLength(1));
  });

  test('a seek jump adds no listening time', () async {
    final h = _Harness();
    h.recorder.start('1_1', const Duration(minutes: 3));
    h.recorder.tick(Duration.zero, true);
    h.recorder.tick(const Duration(seconds: 100), true); // jump, not counted
    h.recorder.tick(const Duration(seconds: 50), true); // backwards, not counted
    h.recorder.tick(const Duration(seconds: 51), true);
    expect(h.inserts, isEmpty);
    h.recorder.finish();
    await _flush();
    expect(h.updates, isEmpty, reason: 'not qualified, nothing to write');
  });

  test('pause adds no time', () async {
    final h = _Harness();
    h.recorder.start('1_1', const Duration(minutes: 3));
    h.play(const Duration(seconds: 10)); // 10 s listened
    for (var s = 11; s <= 300; s++) {
      h.recorder.tick(Duration(seconds: s), false); // paused for 290 s
    }
    expect(h.inserts, isEmpty);
    // Resume in 200 ms steps: 10 s + 15 s = 25 s, still below 30 s.
    var pos = const Duration(seconds: 300);
    for (var i = 0; i < 75; i++) {
      pos += const Duration(milliseconds: 200);
      h.recorder.tick(pos, true);
    }
    expect(h.inserts, isEmpty);
    // Five more seconds make 30 s.
    for (var i = 0; i < 25; i++) {
      pos += const Duration(milliseconds: 200);
      h.recorder.tick(pos, true);
    }
    expect(h.inserts, hasLength(1));
  });

  test('completed() qualifies after 5 s, but not before', () async {
    final h = _Harness();
    h.recorder.start('1_1', const Duration(minutes: 3));
    h.play(const Duration(seconds: 4));
    h.recorder.completed();
    expect(h.inserts, isEmpty);

    h.recorder.start('1_2', const Duration(minutes: 3));
    h.play(const Duration(seconds: 6));
    h.recorder.completed();
    expect(h.inserts, hasLength(1));
    expect(h.inserts.single.trackId, '1_2');
    expect(h.inserts.single.completed, isTrue);
  });

  test('finish() writes the final numbers once', () async {
    final h = _Harness();
    h.recorder.start('1_1', const Duration(minutes: 3));
    h.play(const Duration(seconds: 40));
    expect(h.inserts, hasLength(1));
    h.recorder.completed();
    h.recorder.finish();
    h.recorder.finish();
    await _flush();
    expect(h.updates, hasLength(1));
    expect(h.updates.single.$1, 1);
    expect(h.updates.single.$3, isTrue);
    expect(h.updates.single.$2, closeTo(40000, 300));
  });

  test('repeat-one loop: completed then start gives each loop its own play',
      () async {
    final h = _Harness();
    h.recorder.start('1_1', const Duration(seconds: 40));
    h.play(const Duration(seconds: 40));
    h.recorder.completed();
    h.recorder.start('1_1', const Duration(seconds: 40));
    h.play(const Duration(seconds: 25));
    expect(h.inserts, hasLength(2));
    await _flush();
    expect(h.updates, hasLength(1), reason: 'the first loop was finished');
  });

  test('an insert failure does not throw and playback keeps going', () async {
    final h = _Harness()..failInsert = true;
    h.recorder.start('1_1', const Duration(minutes: 3));
    h.play(const Duration(seconds: 35));
    h.recorder.finish();
    await _flush();
    expect(h.inserts, isEmpty);
    expect(h.updates, isEmpty);
  });

  test('calls without a session are ignored', () async {
    final h = _Harness();
    h.recorder.tick(const Duration(seconds: 100), true);
    h.recorder.completed();
    h.recorder.finish();
    expect(h.inserts, isEmpty);
  });
}
