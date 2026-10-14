import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/diagnostics.dart';

void main() {
  group('DiagnosticsBuffer', () {
    test('keeps at most the capacity and drops the oldest lines', () {
      final buffer = DiagnosticsBuffer(500);
      for (var i = 0; i < 600; i++) {
        buffer.add('line $i');
      }
      expect(buffer.length, 500);
      expect(buffer.lines.first, 'line 100');
      expect(buffer.lines.last, 'line 599');
    });

    test('lines getter is a copy', () {
      final buffer = DiagnosticsBuffer(3)..add('a');
      expect(() => buffer.lines.add('b'), throwsUnsupportedError);
    });

    test('clear empties the buffer', () {
      final buffer = DiagnosticsBuffer(3)
        ..add('a')
        ..clear();
      expect(buffer.length, 0);
    });
  });

  group('Diagnostics', () {
    setUp(Diagnostics.clear);

    test('log writes a timestamped tagged line and notifies listeners', () async {
      var notified = 0;
      final sub = Diagnostics.changes.listen((_) => notified++);

      Diagnostics.log('download', 'hello');
      await pumpEventQueue();

      expect(Diagnostics.lines, hasLength(1));
      expect(
        Diagnostics.lines.single,
        matches(RegExp(r'^\d{2}:\d{2}:\d{2}\.\d{3} \[download\] hello$')),
      );
      expect(notified, 1);
      await sub.cancel();
    });

    test('multi-line messages count one line per row', () {
      Diagnostics.log('player', 'first\nsecond');
      expect(Diagnostics.lines, hasLength(2));
      expect(Diagnostics.lines.last, endsWith('second'));
    });

    test('log keeps only the last 500 lines', () {
      for (var i = 0; i < 520; i++) {
        Diagnostics.log('t', 'n$i');
      }
      expect(Diagnostics.lines, hasLength(Diagnostics.capacity));
      expect(Diagnostics.text.split('\n'), hasLength(500));
      expect(Diagnostics.lines.last, endsWith('n519'));
    });
  });
}
