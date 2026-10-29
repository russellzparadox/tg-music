import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/plays_dao.dart';
import 'package:tg_music/data/recap_dao.dart';
import 'package:tg_music/state/recap_providers.dart';
import 'package:tg_music/ui/screens/recap_screen.dart';

Track _track(int n) => Track(
  id: Track.makeId(1, n),
  chatId: 1,
  messageId: n,
  fileId: n,
  remoteUniqueId: 'ru_$n',
  title: 'Song $n',
  artist: 'Artist $n',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'song$n.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
);

Recap _full() => Recap(
  period: const RecapPeriod.year(2025),
  plays: 12,
  listenedMs: 3600000,
  distinctSongs: 3,
  activeDays: 4,
  longestStreakDays: 2,
  topSongs: [TopSong(_track(1), 5, 300000)],
  topArtists: const [RecapGroup('Artist 1', 5, 300000, null)],
  topAlbums: const [],
  topGenres: const [],
  topMonth: const RecapMonth(3, 12, 3600000),
  firstPlay: HistoryEntry(1, _track(1), DateTime(2025, 1, 2, 9), 60000, true),
  newArtists: 1,
);

Recap _empty() => const Recap(
  period: RecapPeriod.last30Days(),
  plays: 0,
  listenedMs: 0,
  distinctSongs: 0,
  activeDays: 0,
  longestStreakDays: 0,
  topSongs: [],
  topArtists: [],
  topAlbums: [],
  topGenres: [],
  topMonth: null,
  firstPlay: null,
  newArtists: 0,
);

Future<void> _pump(WidgetTester tester, Recap recap) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentRecapProvider.overrideWith((ref) async => recap),
        recapYearsProvider.overrideWith((ref) async => const [2025]),
      ],
      child: const MaterialApp(home: RecapScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('empty period shows the empty state, no story', (tester) async {
    await _pump(tester, _empty());

    expect(find.text('No listening in Last 30 days'), findsOneWidget);
    expect(find.text('Share my recap'), findsNothing);
  });

  testWidgets('tapping the right side moves to the next page', (tester) async {
    await _pump(tester, _full());

    expect(find.text('minutes listened'), findsOneWidget);
    expect(find.text('Top songs'), findsNothing);

    await tester.tapAt(const Offset(350, 400));
    await tester.pumpAndSettle();

    expect(find.text('Top songs'), findsOneWidget);
  });

  testWidgets('summary page offers the share button', (tester) async {
    await _pump(tester, _full());

    // Step forward until the summary page shows its share button.
    for (
      var i = 0;
      i < 10 && find.text('Share my recap').evaluate().isEmpty;
      i++
    ) {
      await tester.tapAt(const Offset(350, 400));
      await tester.pumpAndSettle();
    }

    expect(find.text('Share my recap'), findsOneWidget);
  });
}
