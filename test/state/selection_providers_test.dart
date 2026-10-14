import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/state/selection_providers.dart';

Track _t(String id) => Track(
      id: id,
      chatId: 1,
      messageId: 1,
      fileId: 1,
      remoteUniqueId: 'ru_$id',
      title: id,
      duration: const Duration(minutes: 3),
      fileSize: 1,
      mimeType: 'audio/mpeg',
      fileName: '$id.mp3',
      dateAdded: DateTime(2024),
    );

void main() {
  late ProviderContainer container;
  SelectionNotifier notifier() => container.read(selectionProvider.notifier);
  SelectionState state() => container.read(selectionProvider);

  setUp(() => container = ProviderContainer());
  tearDown(() => container.dispose());

  final visible = [_t('a'), _t('b'), _t('c')];

  test('start selects the first track and reports the scope', () {
    notifier().start('songs', visible, 'b');
    expect(state().active, isTrue);
    expect(state().scope, 'songs');
    expect(state().ids, {'b'});
    expect(state().selectedTracks.map((t) => t.id), ['b']);
  });

  test('toggling the last selected id clears selection', () {
    notifier().start('songs', visible, 'a');
    notifier().toggle('c');
    expect(state().ids, {'a', 'c'});
    notifier().toggle('a');
    notifier().toggle('c');
    expect(state().active, isFalse);
    expect(state().ids, isEmpty);
  });

  test('selectAll selects every visible track in display order', () {
    notifier().start('songs', visible, 'a');
    notifier().selectAll();
    expect(state().ids, {'a', 'b', 'c'});
    expect(state().selectedTracks.map((t) => t.id), ['a', 'b', 'c']);
  });

  test('updateVisible prunes ids that left the list, clears when none remain',
      () {
    notifier().start('songs', visible, 'a');
    notifier().toggle('b');
    notifier().updateVisible([_t('b'), _t('c')]);
    expect(state().ids, {'b'});
    expect(state().visible.map((t) => t.id), ['b', 'c']);

    notifier().updateVisible([_t('z')]);
    expect(state().active, isFalse);
  });

  test('starting another scope replaces the selection', () {
    notifier().start('songs', visible, 'a');
    notifier().toggle('b');
    notifier().start('group', visible, 'c');
    expect(state().scope, 'group');
    expect(state().ids, {'c'});
  });

  test('clear leaves selection mode', () {
    notifier().start('songs', visible, 'a');
    notifier().clear();
    expect(state().active, isFalse);
  });
}
