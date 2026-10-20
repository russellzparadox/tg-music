// Renders every screen of the app to PNG files for the UI/UX audit and the
// promo video. Not part of the normal suite: run with
//   flutter test --tags screenshots test/screenshots
// Output goes to $SCREENSHOT_DIR (default build/screenshots).
//
// The screens run on the real App widget, the real LibraryRepository (an
// in-memory SQLite database seeded with fictional songs) and the real fonts
// from the Flutter SDK. Only the player, Telegram and YouTube network calls
// are faked. Nothing here reads personal data.
@Tags(['screenshots'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/play_event.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/appearance_providers.dart';
import 'package:tg_music/state/background.dart';
import 'package:tg_music/state/cover_loader_providers.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/telegram/auth_service.dart';
import 'package:tg_music/ui/app.dart' show RootGate;
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/system_bars.dart';
import 'package:tg_music/ui/widgets/glass/effects_scope.dart';
import 'package:tg_music/ui/screens/chat_picker_screen.dart';
import 'package:tg_music/ui/screens/diagnostics_screen.dart';
import 'package:tg_music/ui/screens/equalizer_screen.dart';
import 'package:tg_music/ui/screens/group_detail_screen.dart';
import 'package:tg_music/ui/screens/history_screen.dart';
import 'package:tg_music/ui/screens/lyrics_screen.dart';
import 'package:tg_music/ui/screens/lyrics_sources_screen.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/screens/playlist_detail_screen.dart';
import 'package:tg_music/ui/screens/proxy_settings_screen.dart';
import 'package:tg_music/ui/screens/recycle_bin_screen.dart';
import 'package:tg_music/ui/screens/settings_screen.dart';
import 'package:tg_music/ui/screens/source_pages.dart';
import 'package:tg_music/ui/screens/stats_screen.dart';
import 'package:tg_music/ui/screens/storage_screen.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/screens/backup_screen.dart';
import 'package:tg_music/ui/screens/error_screen.dart';
import 'package:tg_music/ui/screens/missing_keys_screen.dart';
import 'package:tg_music/ui/screens/splash_screen.dart';
import 'package:tg_music/ui/screens/youtube/yt_detail_screens.dart';
import 'package:tg_music/ui/screens/youtube/yt_library_screen.dart';
import 'package:tg_music/ui/screens/youtube/yt_search_screen.dart';
import 'package:tg_music/ui/widgets/queue_sheet.dart';
import 'package:tg_music/ui/widgets/track_actions.dart';
import 'package:tg_music/metadata/meta_editor_screen.dart';
import 'package:tg_music/youtube/models.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';

import '../support/fake_yt_api.dart';
import '../support/telegram_fixtures.dart';
import 'fake_data.dart';

// Phone size: 412 x 915 dp at 2.625 device pixel ratio (1081 x 2402 px).
const _dpr = 2.625;
final _boundaryKey = GlobalKey();

late LibraryRepository _repo;
late SharedPreferences _prefs;
late Directory _outDir;
late FakeLibrary _lib;

// Font files from the Flutter SDK cache (present on every SDK install).
const _robotoDir =
    '/home/claude/.flutter-sdk/bin/cache/dart-sdk/bin/resources/devtools/'
    'assets/packages/devtools_app_shared/fonts/Roboto';
const _materialIcons =
    '/home/claude/.flutter-sdk/bin/cache/artifacts/material_fonts/'
    'MaterialIcons-Regular.otf';

Future<void> _loadFonts() async {
  Future<void> load(String family, Iterable<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      final bytes = File(path).readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
    }
    await loader.load();
  }

  final roboto = [
    for (final w in ['Regular', 'Medium', 'Bold', 'Light'])
      p.join(_robotoDir, 'Roboto-$w.ttf'),
  ];
  await load('Roboto', roboto);
  // Text with no family uses flutter_test's default font, Ahem (solid blocks).
  await load('Ahem', roboto);
  // Cupertino text styles (Apple style) use these family names.
  for (final family in [
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
    '.SF Pro Text',
    '.SF Pro Display',
    '.AppleSystemUIFont',
  ]) {
    await load(family, roboto);
  }
  // flutter_test draws text with 'FlutterTest' (Ahem blocks) when a style has
  // no family; the app's themes leave the family unset, so the same Roboto
  // files are registered under that name too.
  await load('MaterialIcons', [_materialIcons]);
  final cupertino = p.join(
    Platform.environment['HOME'] ?? '/root',
    '.pub-cache/hosted/pub.dev/cupertino_icons-1.0.9/assets/CupertinoIcons.ttf',
  );
  if (File(cupertino).existsSync()) {
    await load('CupertinoIcons', [cupertino]);
  }
}

class _StyleNotifier extends AppStyleNotifier {
  _StyleNotifier(this._style);
  final AppStyle _style;
  @override
  AppStyle build() => _style;
}

class _ModeNotifier extends ThemeModeNotifier {
  _ModeNotifier(this._mode);
  final ThemeMode _mode;
  @override
  ThemeMode build() => _mode;
}

class _TelegramChoice extends TelegramEnabledNotifier {
  _TelegramChoice(this._value);
  final bool? _value;
  @override
  bool? build() => _value;
}

class _YtOn extends YouTubeEnabledNotifier {
  @override
  bool build() => true;
}

class _SessionReady extends TelegramSessionNotifier {
  @override
  bool build() => true;
}

class _ShowPlayer extends Fake implements PlayerService {
  _ShowPlayer(this._snap);
  final PlayerSnapshot _snap;

  @override
  PlayerSnapshot get snapshot => _snap;

  @override
  Stream<PlayerSnapshot> get snapshots => Stream.value(_snap);

  @override
  double get volume => 1;

  @override
  double get speed => 1;

  @override
  double get pitch => 1;

  @override
  bool get skipSilence => false;

  @override
  Stream<PlayEvent> get playEvents => const Stream.empty();

  @override
  void swipePreviewUpdate(double dx) {}

  @override
  void swipePreviewCommit() {}

  @override
  void swipePreviewEnd() {}
}

/// YouTube Music with fictional shelves, search results and album pages.
class _YtFake extends FakeYtMusicApi {
  @override
  Future<YtHomeFeed> browseHome() async => fakeYtHome();

  @override
  Future<YtSearchResult> search(
    String query, {
    YtSearchFilter filter = YtSearchFilter.all,
  }) async => fakeYtSearch();

  @override
  Future<YtAlbumPage> browseAlbum(String browseId) async => fakeYtAlbumPage();

  @override
  Future<YtArtistPage> browseArtist(String browseId) async =>
      fakeYtArtistPage();

  @override
  Future<YtPlaylistPage> browsePlaylist(String playlistId) async =>
      fakeYtPlaylistPage();
}


/// The same MaterialApp as ui/app.dart (theme calls, scroll behaviour,
/// SystemBars and EffectsScope builder, RootGate home), with Roboto applied
/// to the text themes explicitly.
class _ShotApp extends ConsumerWidget {
  const _ShotApp();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pureBlack = ref.watch(blackThemeProvider);
    final style = ref.watch(appStyleProvider);
    final apple = style == AppStyle.apple;
    final oneUi = style == AppStyle.oneUi;
    final themeMode = ref.watch(themeModeProvider);
    final effects = ref.watch(effectsLevelProvider);

    ThemeData roboto(ThemeData t) => t.copyWith(
      textTheme: t.textTheme.apply(fontFamily: 'Roboto'),
      primaryTextTheme: t.primaryTextTheme.apply(fontFamily: 'Roboto'),
    );

    final light = oneUi
        ? AppTheme.buildOneUi(Brightness.light)
        : apple
        ? AppTheme.buildApple(Brightness.light)
        : AppTheme.build(AppTheme.fallbackScheme(Brightness.light));
    final dark = oneUi
        ? AppTheme.buildOneUi(Brightness.dark)
        : apple
        ? AppTheme.buildApple(Brightness.dark)
        : AppTheme.build(
            pureBlack
                ? AppTheme.toBlack(AppTheme.fallbackScheme(Brightness.dark))
                : AppTheme.fallbackScheme(Brightness.dark),
          );

    return MaterialApp(
      title: 'TG Music',
      debugShowCheckedModeBanner: false,
      theme: roboto(light),
      darkTheme: roboto(dark),
      themeMode: themeMode,
      scrollBehavior: apple ? const _ShotScrollBehavior() : null,
      builder: (context, child) => SystemBars(
        child: EffectsScope(level: effects, child: child ?? const SizedBox()),
      ),
      home: const DefaultTextStyle(
        style: TextStyle(fontFamily: 'Roboto'),
        child: RootGate(),
      ),
    );
  }
}

class _ShotScrollBehavior extends MaterialScrollBehavior {
  const _ShotScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

/// One screen to capture.
class _Shot {
  const _Shot(
    this.name, {
    this.telegram = true,
    this.auth,
    this.snapshot,
    this.yt = false,
    this.route,
    this.prep,
  });

  /// File name without the style and brightness suffix.
  final String name;

  /// Telegram choice: true on, false off, null not chosen (Welcome).
  final bool? telegram;

  /// Overrides the Telegram auth state (login screens).
  final AuthState? auth;

  /// Player state shown everywhere in the app (mini player, Now Playing).
  final PlayerSnapshot? snapshot;

  /// Shows YouTube Music shelves and search results.
  final bool yt;

  /// Pushed on top of the app's first screen.
  final Widget Function(WidgetTester tester)? route;

  /// Runs after the first screen settles (tabs, sheets, scrolling).
  final Future<void> Function(WidgetTester tester)? prep;
}

List<Override> _overrides(_Shot shot, AppStyle style, bool dark) {
  final snap = shot.snapshot ?? const PlayerSnapshot();
  return [
    sharedPreferencesProvider.overrideWithValue(_prefs),
    appStyleProvider.overrideWith(() => _StyleNotifier(style)),
    themeModeProvider.overrideWith(
      () => _ModeNotifier(dark ? ThemeMode.dark : ThemeMode.light),
    ),
    repositoryProvider.overrideWithValue(_repo),
    telegramEnabledProvider.overrideWith(
      () => _TelegramChoice(shot.telegram),
    ),
    telegramConnectionProvider.overrideWith(TelegramConnected.new),
    telegramSessionReadyProvider.overrideWith(_SessionReady.new),
    youTubeEnabledProvider.overrideWith(_YtOn.new),
    authStateProvider.overrideWith(
      (ref) => Stream.value(shot.auth ?? const AuthReady()),
    ),
    playerServiceProvider.overrideWithValue(_ShowPlayer(snap)),
    playerSnapshotProvider.overrideWith((ref) => Stream.value(snap)),
    ytApiProvider.overrideWithValue(_YtFake()),
    thumbProvider.overrideWith((ref, id) async => null),
    downloadProgressProvider.overrideWith((ref) => const Stream.empty()),
    chatsProvider.overrideWith((ref) => Stream.value(fakeChats())),
    // Background work that would reach Telegram, the network or the
    // platform. None of it draws anything.
    sessionStartProvider.overrideWith((ref) {}),
    backgroundServicesProvider.overrideWith((ref) {}),
    telegramBackgroundProvider.overrideWith((ref) {}),
    coverAutoLoaderProvider.overrideWith((ref) {}),
    lyricsPrefetchProvider.overrideWith((ref) {}),
    lyricsProvider.overrideWith((ref, request) async => fakeLyrics()),
  ];
}

Future<void> _settle(WidgetTester tester) async {
  // Database reads run on real isolates, so wait in real time too.
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundaryKey),
  );
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  File(p.join(_outDir.path, '$name.png')).writeAsBytesSync(bytes!);
}

Future<void> _run(WidgetTester tester, _Shot shot, AppStyle style, bool dark) async {
  // Fonts are registered inside each test: fonts loaded in setUpAll do not
  // reach the test body (text falls back to Ahem blocks).
  await _loadFonts();
  tester.view.physicalSize = const Size(1081, 2402);
  tester.view.devicePixelRatio = _dpr;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: _overrides(shot, style, dark),
      child: RepaintBoundary(key: _boundaryKey, child: const _ShotApp()),
    ),
  );
  await _settle(tester);
  if (Platform.environment['DIAG_FONTS'] == '1') {
    final fams = <String>{};
    void walk(InlineSpan span) {
      if (span is TextSpan) {
        fams.add('family=${span.style?.fontFamily} fallback=${span.style?.fontFamilyFallback}');
        for (final c in span.children ?? const <InlineSpan>[]) {
          walk(c);
        }
      }
    }
    for (final ro in tester.allRenderObjects.whereType<RenderParagraph>()) {
      walk(ro.text);
    }
    // ignore: avoid_print
    print('FONTDIAG ${shot.name} ${style.name} $dark\n${fams.join('\n')}');
  }
  if (shot.route != null) {
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => shot.route!(tester)));
    await _settle(tester);
  }
  if (shot.prep != null) {
    await shot.prep!(tester);
    await _settle(tester);
  }
  final suffix = dark ? 'dark' : 'light';
  await _capture(tester, '${shot.name}__${style.name}_$suffix');
}

Future<void> _tapLabel(WidgetTester tester, String label) async {
  // The bar label is the last copy of the text on the tab screens (the title
  // row shows the current tab's name).
  await tester.tap(find.text(label).last);
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _scrollTo(WidgetTester tester, String text) async {
  final finder = find.text(text).first;
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 100));
}

/// Shows [child] and opens a sheet over it once the first frame is drawn.
class SheetOver extends ConsumerStatefulWidget {
  const SheetOver({super.key, required this.open, required this.child});
  final Future<void> Function(BuildContext context, WidgetRef ref) open;
  final Widget child;

  @override
  ConsumerState<SheetOver> createState() => _SheetOverState();
}

class _SheetOverState extends ConsumerState<SheetOver> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.open(context, ref));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final _shots = <_Shot>[
  _Shot('welcome', telegram: null),
  _Shot('home'),
  _Shot('home_youtube', yt: true),
  _Shot(
    'mini_player_over_home',
    snapshot: fakeNowPlaying(playing: true),
  ),
  _Shot('songs', prep: (t) => _tapLabel(t, 'Songs')),
  _Shot('artists', prep: (t) => _tapLabel(t, 'Artists')),
  _Shot('albums', prep: (t) => _tapLabel(t, 'Albums')),
  _Shot('playlists', prep: (t) => _tapLabel(t, 'Playlists')),
  _Shot(
    'album_detail',
    route: (_) => const GroupDetailScreen(
      field: GroupField.album,
      groupKey: 'Glass Tides',
      label: 'Glass Tides',
    ),
  ),
  _Shot(
    'artist_detail',
    route: (_) => const GroupDetailScreen(
      field: GroupField.artist,
      groupKey: 'Neon Harbor',
      label: 'Neon Harbor',
    ),
  ),
  _Shot(
    'playlist_detail',
    route: (_) => const PlaylistDetailScreen(
      playlistId: 1,
      name: 'Morning Coffee',
    ),
  ),
  _Shot(
    'now_playing',
    snapshot: fakeNowPlaying(playing: true),
    route: (_) => const NowPlayingScreen(),
  ),
  _Shot(
    'now_playing_lyrics',
    snapshot: fakeNowPlaying(playing: true),
    route: (_) => LyricsScreen(track: fakeNowPlaying(playing: true).current!),
  ),
  _Shot(
    'queue_playing_next',
    snapshot: fakeNowPlaying(playing: true),
    route: (_) => SheetOver(
      open: (context, ref) => showQueueSheet(context),
      child: const HomeScreen(),
    ),
  ),
  _Shot(
    'track_actions',
    snapshot: fakeNowPlaying(playing: true),
    route: (_) => SheetOver(
      open: (context, ref) => showTrackActions(context, ref, fakeTrack(0)),
      child: const GroupDetailScreen(
        field: GroupField.artist,
        groupKey: 'Neon Harbor',
        label: 'Neon Harbor',
      ),
    ),
  ),
  _Shot('settings', route: (_) => const SettingsScreen()),
  _Shot(
    'settings_appearance',
    route: (_) => const SettingsScreen(),
    prep: (t) => _scrollTo(t, 'Appearance'),
  ),
  _Shot(
    'settings_sources',
    route: (_) => const SettingsScreen(),
    prep: (t) => _scrollTo(t, 'Sources'),
  ),
  _Shot('settings_youtube_music', route: (_) => const YouTubeSettingsScreen()),
  _Shot('settings_telegram', route: (_) => const TelegramConnectScreen()),
  _Shot('settings_device_music', route: (_) => const DeviceMusicSettingsScreen()),
  _Shot('proxy_settings', route: (_) => const ProxySettingsScreen()),
  _Shot('proxy_editor', route: (_) => const ProxyEditorScreen()),
  _Shot(
    'telegram_login_phone',
    auth: const AuthWaitPhone(),
    telegram: true,
  ),
  _Shot('chat_picker', route: (_) => const ChatPickerScreen()),
  _Shot('downloads_storage', route: (_) => const StorageScreen()),
  _Shot('stats', route: (_) => const StatsScreen()),
  _Shot('history', route: (_) => const HistoryScreen()),
  _Shot('metadata_editor', route: (_) => MetaEditorScreen(track: fakeTrack(0))),
  _Shot('youtube_search', yt: true, route: (_) => const YtSearchScreen(initialQuery: 'glass')),
  _Shot('diagnostics', route: (_) => const DiagnosticsScreen()),
  _Shot('equalizer', route: (_) => const EqualizerScreen()),
  _Shot('backup', route: (_) => const BackupScreen()),
  _Shot('lyrics_sources', route: (_) => const LyricsSourcesScreen()),
  _Shot('recycle_bin', route: (_) => const RecycleBinScreen()),
  _Shot('youtube_library', yt: true, route: (_) => const YtLibraryScreen()),
  _Shot('youtube_album', yt: true, route: (_) => const YtAlbumScreen(browseId: 'MPREb_glass', title: 'Glass Tides')),
  _Shot('youtube_artist', yt: true, route: (_) => const YtArtistScreen(browseId: 'UC_neon', name: 'Neon Harbor')),
  _Shot('youtube_playlist', yt: true, route: (_) => const YtPlaylistScreen(playlistId: 'PL_fake', title: 'Night Drive Mix')),
  _Shot('missing_keys', telegram: true, route: (_) => const MissingKeysScreen()),
  _Shot('splash', telegram: false, route: (_) => const SplashScreen(label: 'Loading your library…')),
  _Shot('error', telegram: false, route: (_) => const ErrorScreen(title: 'Could not reach Telegram', message: 'Check your connection and try again.')),
];

/// Only runs with SCREENSHOTS=1 (see README.md). A plain `flutter test`,
/// including CI, reports this one skipped test instead.
final bool _enabled = Platform.environment['SCREENSHOTS'] == '1';

void main() {
  if (!_enabled) {
    test(
      'screenshots are skipped (set SCREENSHOTS=1 to render)',
      () {},
      skip: 'set SCREENSHOTS=1 and run with --tags screenshots',
    );
    return;
  }
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    _outDir = Directory(
      Platform.environment['SCREENSHOT_DIR'] ?? 'build/screenshots',
    )..createSync(recursive: true);
    _lib = await seedLibrary(
      coversDir: Directory('build/screenshot_covers')..createSync(recursive: true),
    );
    SharedPreferences.setMockInitialValues({});
    _prefs = await SharedPreferences.getInstance();
    _repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    await _lib.populate(_repo);
    // main() shows the Telegram songs only when Telegram is switched on.
    _repo.setTelegramVisible(true);
  });

  for (final style in AppStyle.values) {
    for (final dark in [false, true]) {
      for (final shot in _shots) {
        final suffix = dark ? 'dark' : 'light';
        testWidgets('${shot.name} ${style.name} $suffix', (tester) async {
          await _run(tester, shot, style, dark);
        });
      }
    }
  }
}
