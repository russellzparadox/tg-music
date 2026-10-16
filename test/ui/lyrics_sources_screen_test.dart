import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/ui/screens/lyrics_sources_screen.dart';

void main() {
  testWidgets('lists providers in order and toggles one off', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: LyricsSourcesScreen()),
    ));

    expect(find.text('LRCLIB'), findsOneWidget);
    expect(find.text('NetEase'), findsOneWidget);
    expect(find.text('QQ Music'), findsOneWidget);
    expect(find.text('lyrics.ovh'), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle_rounded), findsNWidgets(4));

    await tester.tap(find.widgetWithText(SwitchListTile, 'NetEase'));
    await tester.pump();
    expect(container.read(lyricsSettingsProvider).isEnabled('netease'), isFalse);
    expect(prefs.getStringList('lyrics_providers_disabled'), ['netease']);
  });
}
