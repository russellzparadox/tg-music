import 'package:flutter/material.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';

import '../support/telegram_fixtures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/home_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/ui/screens/home_tab.dart';
import 'package:tg_music/ui/widgets/home_carousel.dart';
import 'package:tg_music/state/youtube_providers.dart';

import '../support/fake_yt_api.dart';

Track _track(int n) => Track(
  id: Track.makeId(1, n),
  chatId: 1,
  messageId: n,
  fileId: n,
  remoteUniqueId: 'ru_$n',
  title: 'A rather long song title number $n',
  artist: 'Some artist with a long name $n',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'song$n.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
);

/// Records playQueue calls.
class _RecordingPlayer extends Fake implements PlayerService {
  final calls = <(List<Track>, int)>[];

  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();

  @override
  Future<void> playQueue(List<Track> tracks, {int startIndex = 0}) async {
    calls.add((tracks, startIndex));
  }
}

final _a = [_track(1), _track(2), _track(3)];
final _b = [_track(4), _track(5)];

Future<_RecordingPlayer> _pump(
  WidgetTester tester, {
  List<Track> quick = const [],
  List<Track> recent = const [],
  List<Track> most = const [],
  List<Track> forgotten = const [],
  List<Track> added = const [],
  Size size = const Size(800, 2400),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final player = _RecordingPlayer();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        telegramEnabledProvider.overrideWith(TelegramOn.new),
        telegramConnectionProvider.overrideWith(TelegramConnected.new),
        ytApiProvider.overrideWithValue(FakeYtMusicApi()),
        playerServiceProvider.overrideWithValue(player),
        playerSnapshotProvider.overrideWith(
          (ref) => Stream.value(const PlayerSnapshot()),
        ),
        thumbProvider.overrideWith((ref, id) async => null),
        quickPicksProvider.overrideWith((ref) async => quick),
        recentlyPlayedProvider.overrideWith((ref) async => recent),
        mostPlayedProvider.overrideWith((ref) async => most),
        forgottenFavoritesProvider.overrideWith((ref) async => forgotten),
        recentlyAddedProvider.overrideWith((ref) async => added),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: HomeTab()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

void main() {
  testWidgets('empty library shows the Choose chats prompt', (tester) async {
    await _pump(tester);
    expect(find.text('No songs yet'), findsOneWidget);
    expect(find.text('Choose chats'), findsOneWidget);
    expect(find.byType(HomeCarousel), findsNothing);
  });

  testWidgets('no plays: hint and Recently added only', (tester) async {
    await _pump(tester, added: _a);
    expect(
      find.text('Play something and your picks show up here'),
      findsOneWidget,
    );
    expect(find.byType(HomeCarousel), findsOneWidget);
    expect(find.text('Recently added'), findsOneWidget);
    expect(find.text('Quick picks'), findsNothing);
  });

  testWidgets('all five sections in order with header actions', (tester) async {
    await _pump(
      tester,
      quick: _a,
      recent: _b,
      most: _a,
      forgotten: _b,
      added: _a,
    );
    const titles = [
      'Quick picks',
      'Recently played',
      'Most played',
      'Forgotten favorites',
      'Recently added',
    ];
    final ys = <double>[];
    for (final t in titles) {
      expect(find.text(t), findsOneWidget);
      ys.add(tester.getTopLeft(find.text(t)).dy);
    }
    expect(ys, [...ys]..sort());
    expect(find.widgetWithText(TextButton, 'History'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Stats'), findsOneWidget);
    expect(find.textContaining('Play something'), findsNothing);
  });

  testWidgets('tapping an item plays its section from that index', (
    tester,
  ) async {
    final player = await _pump(tester, recent: _b, added: _a);
    await tester.tap(
      find.bySemanticsLabel('Play ${_b[1].title} by ${_b[1].artist}'),
    );
    await tester.pump();
    expect(player.calls, hasLength(1));
    expect(player.calls.single.$1.map((t) => t.id), _b.map((t) => t.id));
    expect(player.calls.single.$2, 1);
  });

  testWidgets('no overflow at 360 dp and text scale 1.3', (tester) async {
    await _pump(
      tester,
      quick: _a,
      recent: _b,
      most: _a,
      forgotten: _b,
      added: _a,
      size: const Size(360, 2400),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    await _pump(tester, added: _a, size: const Size(360, 800), textScale: 1.3);
    expect(tester.takeException(), isNull);
  });
}
