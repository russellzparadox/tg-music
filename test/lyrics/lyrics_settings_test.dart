import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/lyrics/lyrics_settings.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/storage_providers.dart';

void main() {
  Future<ProviderContainer> container() async {
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('defaults: LRCLIB, NetEase, QQ Music, lyrics.ovh, all on, prefer synced',
      () async {
    SharedPreferences.setMockInitialValues({});
    final s = (await container()).read(lyricsSettingsProvider);
    expect(s.order, ['lrclib', 'netease', 'qqmusic', 'ovh']);
    expect(s.enabledIds, s.order);
    expect(s.preferSynced, isTrue);
  });

  test('order, switches and prefer-synced survive a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final first = await container();
    final n = first.read(lyricsSettingsProvider.notifier);
    await n.move(3, 0); // ovh to the top
    await n.setEnabled('lrclib', false);
    await n.setPreferSynced(false);

    // New container over the same stored preferences = app restart.
    final second = (await container()).read(lyricsSettingsProvider);
    expect(second.order, ['ovh', 'lrclib', 'netease', 'qqmusic']);
    expect(second.enabledIds, ['ovh', 'netease', 'qqmusic']);
    expect(second.preferSynced, isFalse);
  });

  test('reset restores the defaults', () async {
    SharedPreferences.setMockInitialValues({});
    final c = await container();
    final n = c.read(lyricsSettingsProvider.notifier);
    await n.setEnabled('ovh', false);
    await n.reset();
    final again = (await container()).read(lyricsSettingsProvider);
    expect(again.order, LyricsSettings.defaults.order);
    expect(again.disabled, isEmpty);
  });

  test('unknown saved ids are dropped and missing ones appended', () async {
    SharedPreferences.setMockInitialValues({
      LyricsSettings.orderKey: ['qqmusic', 'gone', 'qqmusic', 'lrclib'],
      LyricsSettings.disabledKey: ['gone', 'netease'],
    });
    final s = (await container()).read(lyricsSettingsProvider);
    expect(s.order, ['qqmusic', 'lrclib', 'netease', 'ovh']);
    expect(s.disabled, {'netease'});
  });
}
