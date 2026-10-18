import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/liked_songs_providers.dart';
import 'package:tg_music/state/playlist_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/ui/screens/playlist_detail_screen.dart';
import 'package:tg_music/ui/screens/playlists_tab.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

Track _track(int n, String title) => Track(
  id: '1_$n',
  chatId: 1,
  messageId: n,
  fileId: 100 + n,
  remoteUniqueId: 'ru_$n',
  title: title,
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime(2024),
  favorite: true,
);

final _liked = [_track(1, 'Alpha Song'), _track(2, 'Beta Song')];

List<Override> _overrides({required List<Track> liked}) => [
  likedTracksProvider.overrideWith((ref) async => liked),
  playlistsProvider.overrideWith(
    (ref) async => [
      Playlist(
        id: 1,
        name: 'Road Trip',
        trackCount: 0,
        updatedAt: DateTime(2024),
      ),
    ],
  ),
  playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  activeDownloadProvider.overrideWithValue(null),
  downloadsByFileProvider.overrideWith(_NoDownloads.new),
];

Widget _app(List<Track> liked) => ProviderScope(
  overrides: _overrides(liked: liked),
  child: MaterialApp(
    theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    home: const Scaffold(body: PlaylistsTab()),
  ),
);

void main() {
  testWidgets('Liked songs card is pinned first, shows the count and opens '
      'the list', (tester) async {
    // Tall enough for the album-style header and both rows.
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(_liked));
    await tester.pumpAndSettle();

    final card = find.widgetWithText(ListTile, 'Liked songs');
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('2 songs')),
      findsOneWidget,
    );
    // Above the "New playlist" row and the playlists themselves.
    final newRow = find.widgetWithText(ListTile, 'New playlist');
    expect(tester.getTopLeft(card).dy, lessThan(tester.getTopLeft(newRow).dy));

    await tester.tap(card);
    await tester.pumpAndSettle();

    // Detail screen: the songs, Play and Shuffle, and no playlist actions.
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Shuffle'), findsOneWidget);
    final detail = find.byType(PlaylistDetailScreen);
    expect(
      find.descendant(of: detail, matching: find.byIcon(Icons.more_vert)),
      findsNWidgets(2),
    );
    expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);
  });

  testWidgets('empty Liked songs card reads 0 songs and opens an empty state', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const []));
    await tester.pumpAndSettle();

    final card = find.widgetWithText(ListTile, 'Liked songs');
    expect(
      find.descendant(of: card, matching: find.text('0 songs')),
      findsOneWidget,
    );

    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('No liked songs yet'), findsOneWidget);
  });
}

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}
