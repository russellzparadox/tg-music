import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/player/queue_store.dart';

void main() {
  test('save, then load returns the same queue', () async {
    SharedPreferences.setMockInitialValues({});
    final store = QueueStore(await SharedPreferences.getInstance());
    await store.saveQueue(
      ids: const ['1_1', '1_2', '1_3'],
      index: 2,
      shuffle: true,
      repeat: RepeatMode.all,
    );
    await store.savePosition(const Duration(milliseconds: 4200));

    final saved = store.load()!;
    expect(saved.ids, ['1_1', '1_2', '1_3']);
    expect(saved.index, 2);
    expect(saved.shuffle, isTrue);
    expect(saved.repeat, RepeatMode.all);
    expect(saved.position, const Duration(milliseconds: 4200));
  });

  test('order, Playing Next and anchor round-trip', () async {
    SharedPreferences.setMockInitialValues({});
    final store = QueueStore(await SharedPreferences.getInstance());
    await store.saveQueue(
      ids: const ['1_1', '1_2', '1_3', '1_4'],
      index: 3,
      shuffle: true,
      repeat: RepeatMode.off,
      order: const [1, 0, 2],
      next: const [3],
      anchor: 2,
    );
    final saved = store.load()!;
    expect(saved.order, [1, 0, 2]);
    expect(saved.next, [3]);
    expect(saved.anchor, 2);
  });

  test('a queue saved before Playing Next loads as a plain queue', () async {
    SharedPreferences.setMockInitialValues({
      QueueStore.idsKey: ['1_1', '1_2'],
      QueueStore.indexKey: 1,
      QueueStore.shuffleKey: true,
    });
    final saved = QueueStore(await SharedPreferences.getInstance()).load()!;
    expect(saved.order, isNull);
    expect(saved.next, isEmpty);
    expect(saved.anchor, isNull);
    expect(saved.index, 1);
  });

  test('no saved ids means null', () async {
    SharedPreferences.setMockInitialValues({});
    final store = QueueStore(await SharedPreferences.getInstance());
    expect(store.load(), isNull);
  });

  test(
    'an out-of-range index clamps to 0 and an unknown repeat means off',
    () async {
      SharedPreferences.setMockInitialValues({
        QueueStore.idsKey: ['1_1', '1_2'],
        QueueStore.indexKey: 9,
        QueueStore.repeatKey: 42,
      });
      final store = QueueStore(await SharedPreferences.getInstance());
      final saved = store.load()!;
      expect(saved.index, 0);
      expect(saved.repeat, RepeatMode.off);
      expect(saved.position, Duration.zero);
      expect(saved.shuffle, isFalse);
    },
  );

  test('clear removes the saved queue', () async {
    SharedPreferences.setMockInitialValues({});
    final store = QueueStore(await SharedPreferences.getInstance());
    await store.saveQueue(
      ids: const ['1_1'],
      index: 0,
      shuffle: false,
      repeat: RepeatMode.off,
    );
    await store.clear();
    expect(store.load(), isNull);
  });
}
