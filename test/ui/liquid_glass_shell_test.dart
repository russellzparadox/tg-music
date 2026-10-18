import 'package:flutter/material.dart';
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
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/apple_list.dart';
import 'package:tg_music/ui/widgets/glass/glass_tab_bar.dart';
import 'package:tg_music/ui/widgets/mini_player.dart';

import 'gesture_test_support.dart';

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

Widget _host(ProviderContainer container, Widget home, {ThemeData? theme}) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme ?? AppTheme.buildApple(Brightness.light),
        home: home,
      ),
    );

Future<ProviderContainer> _container({
  Map<String, Object> prefs = const {},
  List<Track> songs = const [],
  bool player = false,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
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

Size _tabBarSize(WidgetTester tester) =>
    tester.getSize(find.byKey(const ValueKey('glass-tab-bar')));

void main() {
  testWidgets('glass tab bar renders as a floating pill with all tabs', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container(songs: [_song('1_1', 'First Song')]);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(GlassTabBar), findsOneWidget);
    expect(find.byKey(const ValueKey('glass-tab-bar')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    for (final label in ['Home', 'Songs', 'Artists', 'Albums', 'Playlists']) {
      expect(find.text(label), findsWidgets);
    }
    // Floating: inset from both screen edges.
    final rect = tester.getRect(find.byKey(const ValueKey('glass-tab-bar')));
    expect(rect.left, 16);
    expect(rect.right, 360 - 16);
  });

  testWidgets('the droplet slides to the tapped tab', (tester) async {
    _phone(tester);
    final container = await _container(songs: [_song('1_1', 'First Song')]);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();

    final droplet = find.byKey(const ValueKey('glass-droplet'));
    final before = tester.getCenter(droplet).dx;
    await tester.tap(
      find.descendant(
        of: find.byType(GlassTabBar),
        matching: find.text('Albums'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final mid = tester.getCenter(droplet).dx;
    expect(mid, greaterThan(before), reason: 'moving toward the tab');
    await tester.pumpAndSettle();
    final after = tester.getCenter(droplet).dx;
    expect(after, greaterThan(mid));
    // Albums is the 4th of 5 tabs: its centre is 3.5 slots in.
    final bar = tester.getRect(find.byKey(const ValueKey('glass-tab-bar')));
    final slot = (bar.width - 8) / 5;
    expect(after, closeTo(bar.left + 4 + slot * 3.5, 1));
  });

  testWidgets(
    'scrolling down minimises the tab bar, scrolling up restores it',
    (tester) async {
      _phone(tester);
      final songs = [for (var i = 0; i < 40; i++) _song('s_$i', 'Song $i')];
      final container = await _container(songs: songs, player: true);
      await tester.pumpWidget(_host(container, const HomeScreen()));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(GlassTabBar),
          matching: find.text('Songs'),
        ),
      );
      await tester.pumpAndSettle();

      final full = _tabBarSize(tester);
      expect(full.width, closeTo(360 - 32, 0.5));
      final miniFull = tester.getRect(find.byType(MiniPlayer));

      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      final compact = _tabBarSize(tester);
      expect(compact.width, lessThan(full.width / 2));
      expect(compact.width, closeTo(GlassTabBar.compactWidth, 1));
      // The mini player slid inline: beside the compact pill, not above it.
      final miniCompact = tester.getRect(find.byType(MiniPlayer));
      expect(miniCompact.left, greaterThan(16 + GlassTabBar.compactWidth));
      expect(miniCompact.bottom, greaterThan(miniFull.bottom));

      await tester.drag(find.byType(ListView).first, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(_tabBarSize(tester).width, closeTo(full.width, 0.5));
      expect(tester.getRect(find.byType(MiniPlayer)).bottom, miniFull.bottom);
    },
  );

  testWidgets('tapping the compact pill expands the tab bar', (tester) async {
    _phone(tester);
    final songs = [for (var i = 0; i < 40; i++) _song('s_$i', 'Song $i')];
    final container = await _container(songs: songs);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(GlassTabBar),
        matching: find.text('Songs'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_tabBarSize(tester).width, closeTo(GlassTabBar.compactWidth, 1));

    await tester.tap(find.byKey(const ValueKey('glass-tab-bar')));
    await tester.pumpAndSettle();
    expect(_tabBarSize(tester).width, closeTo(360 - 32, 0.5));
  });

  testWidgets('segmented control thumb slides to the chosen segment', (
    tester,
  ) async {
    var value = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildApple(Brightness.light),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: AppleSegmented<int>(
                  value: value,
                  options: const [(0, 'One'), (1, 'Two')],
                  onChanged: (v) => setState(() => value = v),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final thumb = find.byKey(const ValueKey('segmented-thumb'));
    final before = tester.getCenter(thumb).dx;
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(thumb).dx, greaterThan(before + 100));
  });

  testWidgets('Songs scroll under the glass header, which fades its glass in', (
    tester,
  ) async {
    _phone(tester);
    final songs = [for (var i = 0; i < 40; i++) _song('s_$i', 'Song $i')];
    final container = await _container(songs: songs);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(GlassTabBar),
        matching: find.text('Songs'),
      ),
    );
    await tester.pumpAndSettle();

    // At rest the list starts below the header (title + search).
    final headerBottom = tester
        .getBottomLeft(find.byType(AppleGlassBackdrop))
        .dy;
    expect(find.byType(AppleGlassBackdrop), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Play').first).dy,
      greaterThanOrEqualTo(headerBottom - 1),
    );

    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pumpAndSettle();
    // Rows are now beneath the (collapsed) header: the glass is on.
    expect(
      tester.getTopLeft(find.text('Song 5')).dy,
      lessThan(tester.getBottomLeft(find.byType(AppleGlassBackdrop)).dy + 400),
    );
    final blur = find.descendant(
      of: find.byType(AppleGlassBackdrop),
      matching: find.byType(BackdropFilter),
    );
    expect(blur, findsOneWidget);
  });

  testWidgets('Material style keeps its NavigationBar', (tester) async {
    _phone(tester);
    final container = await _container();
    await tester.pumpWidget(
      _host(
        container,
        const HomeScreen(),
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(GlassTabBar), findsNothing);
  });
}
