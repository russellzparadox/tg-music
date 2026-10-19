import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/home_providers.dart';
import 'package:tg_music/state/network_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sort_filter_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/state/youtube_providers.dart';
import 'package:tg_music/ui/screens/home_tab.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

Track _song(String id, String title) => Track(
  id: id,
  chatId: 1,
  messageId: 2,
  fileId: 3,
  remoteUniqueId: 'remote-$id',
  title: title,
  artist: 'Artist',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: '$title.mp3',
  dateAdded: DateTime(2024),
);

class _Network extends NetworkOnlineNotifier {
  _Network(this.online);
  final bool online;

  @override
  bool build() => online;
}

class _NoPlayer extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();

  @override
  Stream<PlayerSnapshot> get snapshots => const Stream.empty();
}

class _YouTubeOff extends YouTubeEnabledNotifier {
  @override
  bool build() => false;
}

Future<SharedPreferences> _prefs(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

Future<void> _pump(
  WidgetTester tester, {
  required SharedPreferences prefs,
  required bool online,
  required List<Track> newest,
}) async {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        playerServiceProvider.overrideWithValue(_NoPlayer()),
        playerStateProvider.overrideWithValue(const PlayerSnapshot()),
        playerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
        networkOnlineProvider.overrideWith(() => _Network(online)),
        youTubeEnabledProvider.overrideWith(_YouTubeOff.new),
        quickPicksProvider.overrideWith((ref) async => const <Track>[]),
        recentlyPlayedProvider.overrideWith((ref) async => const <Track>[]),
        mostPlayedProvider.overrideWith((ref) async => const <Track>[]),
        forgottenFavoritesProvider.overrideWith((ref) async => const <Track>[]),
        recentlyAddedProvider.overrideWith((ref) async => newest),
      ],
      child: MaterialApp(
        theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
        home: const Scaffold(body: HomeTab()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

FilterChip _downloadedChip(WidgetTester tester) => tester.widget<FilterChip>(
  find.widgetWithText(FilterChip, 'Downloaded only'),
);

void main() {
  testWidgets('offline: the filter is on by itself and the Offline chip shows', (
    tester,
  ) async {
    final prefs = await _prefs({});
    await _pump(
      tester,
      prefs: prefs,
      online: false,
      newest: [_song('1', 'Kept')],
    );

    expect(find.byKey(const ValueKey('offline-chip')), findsOneWidget);
    expect(_downloadedChip(tester).selected, isTrue);

    // The chip cannot be turned off while offline, and the saved choice stays.
    await tester.tap(find.widgetWithText(FilterChip, 'Downloaded only'));
    await tester.pump();
    expect(prefs.getBool(downloadedFilterPrefKey('home')), isNull);
    expect(_downloadedChip(tester).selected, isTrue);
  });

  testWidgets('online: the saved choice is shown and can be changed', (
    tester,
  ) async {
    final prefs = await _prefs({downloadedFilterPrefKey('home'): true});
    await _pump(
      tester,
      prefs: prefs,
      online: true,
      newest: [_song('1', 'Kept')],
    );

    expect(find.byKey(const ValueKey('offline-chip')), findsNothing);
    expect(_downloadedChip(tester).selected, isTrue);

    await tester.tap(find.widgetWithText(FilterChip, 'Downloaded only'));
    await tester.pump();
    expect(prefs.getBool(downloadedFilterPrefKey('home')), isFalse);
  });

  testWidgets('offline with nothing playable: says so, no library prompt', (
    tester,
  ) async {
    final prefs = await _prefs({});
    await _pump(tester, prefs: prefs, online: false, newest: const []);

    expect(find.text('No downloaded songs'), findsOneWidget);
    expect(find.text('No songs yet'), findsNothing);
    expect(find.text('Show all songs'), findsNothing);
  });

  testWidgets('online with nothing downloaded: Show all songs turns it off', (
    tester,
  ) async {
    final prefs = await _prefs({downloadedFilterPrefKey('home'): true});
    await _pump(tester, prefs: prefs, online: true, newest: const []);

    expect(find.text('No downloaded songs'), findsOneWidget);
    await tester.tap(find.text('Show all songs'));
    await tester.pump();
    expect(prefs.getBool(downloadedFilterPrefKey('home')), isFalse);
  });
}
