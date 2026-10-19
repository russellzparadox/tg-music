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
import 'package:tg_music/state/appearance_providers.dart';
import 'package:tg_music/state/effects_providers.dart';
import 'package:tg_music/lyrics/lrc_parser.dart';
import 'package:tg_music/state/lyrics_providers.dart';
import 'package:tg_music/lyrics/lyrics_service.dart';
import 'package:tg_music/ui/screens/lyrics_screen.dart';
import 'package:tg_music/ui/screens/now_playing_screen.dart';
import 'package:tg_music/ui/widgets/glass/effects_scope.dart';
import 'package:tg_music/state/fade_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/telegram/cover_bulk_loader.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/ui/screens/home_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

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

Widget _host(ProviderContainer container, Widget home) =>
    UncontrolledProviderScope(
      container: container,
      child: Consumer(
        builder: (context, ref, _) => MaterialApp(
          theme: AppTheme.buildApple(Brightness.dark),
          builder: (context, child) => EffectsScope(
            level: ref.watch(effectsLevelProvider),
            child: child!,
          ),
          home: home,
        ),
      ),
    );

Future<ProviderContainer> _container({
  Map<String, Object> prefs = const {},
  List<Track> songs = const [],
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(p),
      ..._fakeLibrary(songs, player: true),
      lyricsProvider.overrideWith(
        (ref, req) async => Lyrics(
          source: 'lrclib',
          lines: parseLrc(
            '[00:01.00]first\n[00:02.00]second\n[00:04.00]third\n',
          ),
        ),
      ),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  testWidgets('Apple home shell blurs at Full and not at Off, live', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container(songs: [_song('1_1', 'First Song')]);
    await tester.pumpWidget(_host(container, const HomeScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsWidgets);

    await container.read(effectsLevelProvider.notifier).set(EffectsLevel.off);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byKey(const ValueKey('glass-tab-bar')), findsOneWidget);

    await container
        .read(effectsLevelProvider.notifier)
        .set(EffectsLevel.reduced);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('Now Playing has no BackdropFilter with effects off', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container(
      prefs: {effectsLevelPrefKey: 'off'},
      songs: [_song('1_1', 'First Song')],
    );
    await tester.pumpWidget(
      _host(
        container,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => openNowPlaying(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ImageFiltered), findsNothing);
  });

  testWidgets('Lyrics screen has no blur filters with effects off', (
    tester,
  ) async {
    _phone(tester);
    final container = await _container(
      prefs: {effectsLevelPrefKey: 'off'},
      songs: [_song('1_1', 'First Song')],
    );
    final track = _song('1_1', 'First Song');
    await tester.pumpWidget(_host(container, LyricsScreen(track: track)));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('second'), findsWidgets);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ImageFiltered), findsNothing);
  });

  test('effects level persists and unknown values fall back to Full', () async {
    final a = await _container();
    expect(a.read(effectsLevelProvider), EffectsLevel.full);
    await a.read(effectsLevelProvider.notifier).set(EffectsLevel.reduced);

    final b = await _container(prefs: {effectsLevelPrefKey: 'reduced'});
    expect(b.read(effectsLevelProvider), EffectsLevel.reduced);
    final c = await _container(prefs: {effectsLevelPrefKey: 'bogus'});
    expect(c.read(effectsLevelProvider), EffectsLevel.full);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(effectsLevelPrefKey), isNotNull);
  });
}
