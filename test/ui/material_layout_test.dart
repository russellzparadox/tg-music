import 'package:flutter/material.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';

import '../support/telegram_fixtures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/tg_chat.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/cover_loader_providers.dart';
import 'package:tg_music/state/download_ahead_provider.dart';
import 'package:tg_music/state/effects_providers.dart';
import 'package:tg_music/state/fade_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/ui/screens/group_detail_screen.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/screens/settings_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/apple_list.dart';
import 'package:tg_music/ui/widgets/floating_tab_bar.dart';
import 'package:tg_music/ui/widgets/glass/glass_tab_bar.dart';
import 'package:tg_music/ui/widgets/glass/liquid_glass.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';

import 'gesture_test_support.dart';

/// The Material style uses the Apple placement (large collapsing titles, a
/// floating tab bar with the mini player above it, Play / Shuffle pills,
/// grouped settings) with Material visuals (M3 surfaces, no glass).

Track _song(String id, String title) => Track(
  id: id,
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-$id',
  title: title,
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: const Duration(minutes: 3, seconds: 5),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime(2024),
);

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}

List<Override> _fakeLibrary(List<Track> songs, {bool player = false}) => [
  telegramEnabledProvider.overrideWith(TelegramOn.new),
  telegramConnectionProvider.overrideWith(TelegramConnected.new),
  if (player)
    ...playerOverrides(FakePlayer())
  else
    playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
  sourceChatsProvider.overrideWith((ref) async => const <SourceChat>[]),
  libraryTracksProvider.overrideWith((ref, LibraryQuery q) async => songs),
  groupListProvider.overrideWith(
    (ref, GroupField f) async => const <LibraryGroup>[],
  ),
  activeSyncProvider.overrideWithValue(null),
  activeDownloadProvider.overrideWithValue(null),
  downloadsByFileProvider.overrideWith(_NoDownloads.new),
  eqSettingsProvider.overrideWith((ref) => const Stream.empty()),
  fadeLengthProvider.overrideWith((ref) => const Stream.empty()),
  downloadAheadProvider.overrideWith((ref) => const Stream.empty()),
  coverLoadProgressProvider.overrideWith(
    (ref) => Stream.value(const CoverLoadProgress()),
  ),
  thumbProvider.overrideWith((ref, id) async => null),
];

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

final _material = AppTheme.build(AppTheme.fallbackScheme(Brightness.light));

Future<ProviderContainer> _container({
  List<Track> songs = const [],
  bool player = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final p = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(p),
      ..._fakeLibrary(songs, player: player),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Widget _host(ProviderContainer container, Widget home) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: _material, home: home),
    );

final _tabBar = find.byKey(const ValueKey('floating-tab-bar'));

Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byType(FloatingTabBar),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home shell floats a tonal tab bar like the Apple pill', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container(songs: [_song('1_1', 'First Song')]);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(FloatingTabBar), findsOneWidget);
    expect(find.byType(GlassTabBar), findsNothing);
    expect(find.byType(LiquidGlass), findsNothing);
    for (final label in ['Home', 'Songs', 'Artists', 'Albums', 'Playlists']) {
      expect(find.text(label), findsWidgets);
    }
    // Floating: inset 16 from both screen edges, compact 64dp, 8 above the
    // bottom edge, every label fully on screen (no clipping at 360dp).
    final rect = tester.getRect(_tabBar);
    expect(rect.left, 16);
    expect(rect.right, 360 - 16);
    expect(rect.height, FloatingTabBar.fullHeight);
    expect(rect.bottom, closeTo(800 - 8, 0.5));
    for (final label in ['Home', 'Songs', 'Artists', 'Albums', 'Playlists']) {
      final r = tester.getRect(
        find.descendant(
          of: find.byType(FloatingTabBar),
          matching: find.text(label),
        ),
      );
      expect(r.left, greaterThanOrEqualTo(rect.left));
      expect(r.right, lessThanOrEqualTo(rect.right));
    }

    // A large title heads the page and Settings sits at the top end.
    final homeLefts = [
      for (var i = 0; i < find.text('Home').evaluate().length; i++)
        tester.getTopLeft(find.text('Home').at(i)).dx,
    ];
    expect(
      homeLefts.any((x) => x < 40),
      isTrue,
      reason: 'left aligned large title',
    );
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(tester.getCenter(find.byTooltip('Settings')).dx, greaterThan(300));

    await _openTab(tester, 'Songs');
    expect(find.text('First Song'), findsOneWidget);
  });

  testWidgets('the mini player floats above the tab bar', (tester) async {
    _phone(tester);
    final container = await _container(
      songs: [_song('1_1', 'First Song')],
      player: true,
    );
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();

    final mini = tester.getRect(find.byType(MiniPlayer));
    final bar = tester.getRect(_tabBar);
    // One unit: slim 64dp card, 8dp gap to the bar, same side margins.
    // (the widget carries its own 8dp bottom padding as the gap)
    expect(mini.height, 64 + 8);
    expect(bar.top - mini.bottom, closeTo(0, 0.5));
    final line = tester.getRect(find.byType(LinearProgressIndicator));
    // Inset by the pill's end radius (height / 2 = 32) so the clipped curve
    // never hides the start of the bar (HOME-17).
    expect(line.left, closeTo(bar.left + 32, 0.5));
    expect(line.right, closeTo(bar.right - 32, 0.5));
    // Thin progress line along the bottom edge, play and next.
    expect(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Next'), findsOneWidget);
  });

  testWidgets('scrolling down minimises the tab bar, up restores it', (
    tester,
  ) async {
    _phone(tester);
    final songs = [for (var i = 0; i < 40; i++) _song('s_$i', 'Song $i')];
    final container = await _container(songs: songs, player: true);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Songs');

    final full = tester.getSize(_tabBar);
    expect(full.width, closeTo(360 - 32, 0.5));
    final miniFull = tester.getRect(find.byType(MiniPlayer));

    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(_tabBar).width,
      closeTo(FloatingTabBar.compactWidth, 1),
    );
    // The mini player slid inline beside the compact pill.
    final miniCompact = tester.getRect(find.byType(MiniPlayer));
    expect(miniCompact.left, greaterThan(16 + FloatingTabBar.compactWidth));
    expect(miniCompact.bottom, greaterThan(miniFull.bottom));

    await tester.drag(find.byType(ListView).first, const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(tester.getSize(_tabBar).width, closeTo(full.width, 0.5));

    // Tapping the compact pill expands it too.
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(_tabBar);
    await tester.pumpAndSettle();
    expect(tester.getSize(_tabBar).width, closeTo(full.width, 0.5));
  });

  testWidgets('Songs: search in the header, Play and Shuffle lead the list', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container(songs: [_song('1_1', 'First Song')]);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();
    // Library search is in the header of every tab.
    expect(find.byType(SearchBar), findsOneWidget);
    await _openTab(tester, 'Songs');

    expect(find.byType(SearchBar), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    final play = find.widgetWithText(FilledButton, 'Play');
    final shuffle = find.widgetWithText(FilledButton, 'Shuffle');
    expect(play, findsOneWidget);
    expect(shuffle, findsOneWidget);
    // Side by side, under the search field and above the first row.
    expect(tester.getCenter(play).dy, closeTo(tester.getCenter(shuffle).dy, 1));
    expect(tester.getCenter(play).dx, lessThan(tester.getCenter(shuffle).dx));
    expect(
      tester.getCenter(find.byType(SearchBar)).dy,
      lessThan(tester.getCenter(play).dy),
    );
    expect(
      tester.getCenter(play).dy,
      lessThan(tester.getCenter(find.text('First Song')).dy),
    );
  });

  testWidgets('Albums: the Albums / Genres switch lives in the header', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container();
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();
    await _openTab(tester, 'Albums');

    final segmented = find.byWidgetPredicate(
      (w) => w is SegmentedButton,
      description: 'SegmentedButton',
    );
    expect(segmented, findsOneWidget);
    // Directly under the large title, above the albums grid.
    expect(
      tester.getCenter(segmented).dy,
      lessThan(tester.getCenter(find.text('No songs yet')).dy),
    );
    await tester.tap(find.text('Genres'));
    await tester.pumpAndSettle();
    expect(find.text('Years'), findsOneWidget);
  });

  testWidgets('album detail: big centered art, then Play and Shuffle', (
    tester,
  ) async {
    _phone(tester);
    final songs = [_song('1_1', 'First Song'), _song('1_2', 'Second Song')];
    final container = await _container(songs: songs);
    await tester.pumpWidget(
      _host(
        container,
        const GroupDetailScreen(
          field: GroupField.album,
          groupKey: 'Fake Album',
          label: 'Fake Album',
          subtitle: 'Fake Artist',
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The header title, not the app bar's copy of it (the app bar is listed last).
    final title = tester.getCenter(find.text('Fake Album').first);
    expect(title.dx, closeTo(180, 1), reason: 'title centered');
    final play = find.widgetWithText(FilledButton, 'Play');
    final shuffle = find.widgetWithText(FilledButton, 'Shuffle');
    expect(play, findsOneWidget);
    expect(shuffle, findsOneWidget);
    expect(tester.getCenter(play).dy, closeTo(tester.getCenter(shuffle).dy, 1));
    expect(tester.getCenter(play).dy, greaterThan(title.dy));
    expect(
      tester.getCenter(find.text('First Song')).dy,
      greaterThan(tester.getCenter(play).dy),
    );
    // The app bar no longer carries the title; it is in the header.
    // The header and the app bar title (the bar names the group too).
    expect(find.text('Fake Album'), findsNWidgets(2));
  });

  testWidgets('Settings: large title over inset groups', (tester) async {
    _phone(tester);
    final container = await _container();
    await tester.pumpWidget(_host(container, const SettingsScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(AppleNavBar), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('Settings'), findsWidgets);
    expect(find.text('APPEARANCE'), findsNothing, reason: 'Material case');
    // Settings is a lazy list; the Sources group sits above Appearance.
    await tester.scrollUntilVisible(
      find.text('Appearance'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Appearance'), findsOneWidget);
  });

  testWidgets('tapping the mini player opens the Material Now Playing', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container(
      songs: [_song('1_1', 'First Song')],
      player: true,
    );
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('Fake Song'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
  });
}
