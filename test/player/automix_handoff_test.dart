import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/player/player_service.dart';

void main() {
  group('AM-22: the planned next song of a running overlap', () {
    test('is found at its new index after a queue edit', () {
      // A song was inserted before it: the overlap keeps "b", now at 2.
      expect(mixNextIndex(['a', 'x', 'b', 'c'], 'b'), 2);
    });

    test('is null when it was removed, which cancels the overlap', () {
      expect(mixNextIndex(['a', 'c'], 'b'), isNull);
    });

    test('an empty queue has no next song', () {
      expect(mixNextIndex(const [], 'b'), isNull);
    });
  });
}
