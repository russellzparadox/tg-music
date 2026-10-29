import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/data/smart_playlist.dart';
import 'package:tg_music/state/liked_songs_providers.dart';
import 'package:tg_music/state/playlist_providers.dart';
import 'package:tg_music/state/smart_playlist_providers.dart';
import 'package:tg_music/ui/screens/playlists_tab.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

void main() {
  final themes = <String, ThemeData>{
    'apple': AppTheme.buildApple(Brightness.light),
    'material': AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    'oneUi': AppTheme.buildOneUi(Brightness.light),
  };

  for (final entry in themes.entries) {
    testWidgets('${entry.key}: smart playlists sit above the regular ones', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            likedTracksProvider.overrideWith((ref) async => const []),
            playlistsProvider.overrideWith((ref) async => const []),
            smartPlaylistsProvider.overrideWith(
              (ref) async => [
                ...SmartPlaylist.builtIns,
                const SmartPlaylist(id: 9, name: 'Mine', rules: []),
              ],
            ),
          ],
          child: MaterialApp(
            theme: entry.value,
            home: const Scaffold(body: PlaylistsTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Apple section labels are upper-cased, so match the words loosely.
      Finder label(String words) => find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').toLowerCase() == words,
      );
      expect(label('smart playlists'), findsOneWidget);
      expect(find.text('Most played'), findsOneWidget);
      expect(find.text('Mine'), findsOneWidget);
      expect(find.text('New smart playlist'), findsOneWidget);
      // The empty-state button repeats the row's label when there are no playlists.
      expect(find.text('New playlist'), findsWidgets);

      final smartTop = tester.getTopLeft(label('smart playlists')).dy;
      final regularTop = tester.getTopLeft(label('playlists')).dy;
      final mineTop = tester.getTopLeft(find.text('Mine')).dy;
      expect(smartTop, lessThan(mineTop));
      expect(mineTop, lessThan(regularTop));
    });
  }
}
