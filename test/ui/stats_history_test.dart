import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/plays_dao.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/stats_providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/ui/screens/history_screen.dart';
import 'package:tg_music/ui/screens/stats_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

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

/// In-memory stand-in: stats only exist for [StatsPeriod.all].
class _FakeDao implements PlaysDao {
  _FakeDao({this.entries = const []});

  List<HistoryEntry> entries;
  final periods = <StatsPeriod>[];
  final deleted = <int>[];

  @override
  LibraryRepository get repo => throw UnimplementedError();

  @override
  Future<StatsSummary> summary(StatsPeriod p) async {
    periods.add(p);
    return p == StatsPeriod.all
        ? const StatsSummary(3, 3 * 60 * 1000, 2)
        : const StatsSummary(0, 0, 0);
  }

  @override
  Future<List<TopSong>> topSongs(StatsPeriod p, {int limit = 10}) async =>
      p == StatsPeriod.all
      ? [
          TopSong(_song('1_1', 'Loud Song'), 2, 120000),
          TopSong(_song('1_2', 'Quiet Song'), 1, 60000),
        ]
      : const [];

  @override
  Future<List<TopArtist>> topArtists(StatsPeriod p, {int limit = 10}) async =>
      p == StatsPeriod.all
      ? const [TopArtist('Fake Artist', 3, 180000, null)]
      : const [];

  @override
  Future<List<TopChat>> topChats(StatsPeriod p, {int limit = 5}) async =>
      p == StatsPeriod.all ? const [TopChat(1, 'Music chat', 3, 180000)] : [];

  @override
  Future<List<HistoryEntry>> history({
    int limit = 100,
    int? beforePlayId,
  }) async => [
    for (final e in entries)
      if (beforePlayId == null || e.playId < beforePlayId) e,
  ].take(limit).toList();

  @override
  Future<void> deletePlay(int playId) async {
    deleted.add(playId);
    entries = [
      for (final e in entries)
        if (e.playId != playId) e,
    ];
  }

  @override
  Future<void> clearHistory() async => entries = [];
}

Widget _app(Widget home, _FakeDao dao, {double textScale = 1}) => ProviderScope(
  overrides: [
    playsDaoProvider.overrideWithValue(dao),
    libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
    currentTrackIdProvider.overrideWithValue(null),
    thumbProvider.overrideWith((ref, String id) async => null),
  ],
  child: MaterialApp(
    theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  ),
);

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  group('formatListeningTime', () {
    test('formats hours, minutes, seconds and zero', () {
      expect(formatListeningTime(0), '0 min');
      expect(formatListeningTime(-5), '0 min');
      expect(formatListeningTime(500), '0 min');
      expect(formatListeningTime(45 * 1000), '45 s');
      expect(formatListeningTime(34 * 60 * 1000 + 5000), '34 min');
      expect(formatListeningTime((12 * 60 + 34) * 60 * 1000), '12 h 34 min');
      expect(formatListeningTime(60 * 60 * 1000), '1 h 0 min');
    });
  });

  testWidgets('stats empty state and chips switch the period', (tester) async {
    _phoneSize(tester);
    final dao = _FakeDao();
    await tester.pumpWidget(_app(const StatsScreen(), dao));
    await tester.pumpAndSettle();

    expect(find.text('This month'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'This month'))
          .selected,
      isTrue,
    );
    expect(find.text('No listening yet'), findsOneWidget);
    expect(dao.periods.last, StatsPeriod.month);

    await tester.tap(find.text('This week'));
    await tester.pumpAndSettle();
    expect(dao.periods.last, StatsPeriod.week);
    expect(find.text('No listening yet'), findsOneWidget);

    await tester.tap(find.text('Show all time'));
    await tester.pumpAndSettle();
    expect(dao.periods.last, StatsPeriod.all);
    expect(find.text('No listening yet'), findsNothing);
    expect(find.text('3 min'), findsWidgets);
    expect(find.text('Time listened'), findsOneWidget);
    expect(find.text('3 plays · 2 songs'), findsOneWidget);
    expect(find.text('Top songs'), findsOneWidget);
    expect(find.text('Loud Song'), findsOneWidget);
    expect(find.text('Top artists'), findsOneWidget);
    // The chips row is a sideways scrollable too; scroll the body (the last).
    await tester.scrollUntilVisible(
      find.text('Music chat'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Top chats'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stats screen fits 360 dp at text scale 1.3', (tester) async {
    _phoneSize(tester);
    final dao = _FakeDao();
    await tester.pumpWidget(_app(const StatsScreen(), dao, textScale: 1.3));
    await tester.pumpAndSettle();
    // The period chips scroll sideways on a narrow phone.
    await tester.ensureVisible(find.text('All time'));
    await tester.tap(find.text('All time'));
    await tester.pumpAndSettle();
    expect(find.text('Loud Song'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history groups by day and swipe deletes a play', (tester) async {
    _phoneSize(tester);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 0, 5);
    final yesterday = today.subtract(const Duration(days: 1));
    final older = DateTime(2020, 3, 4, 9, 7);
    final dao = _FakeDao(
      entries: [
        HistoryEntry(4, _song('1_1', 'Song Today'), today, 40000, true),
        HistoryEntry(
          3,
          _song('1_2', 'Song Yesterday'),
          yesterday,
          40000,
          false,
        ),
        HistoryEntry(2, _song('1_3', 'Song Old A'), older, 40000, false),
        HistoryEntry(1, _song('1_4', 'Song Old B'), older, 40000, false),
      ],
    );
    await tester.pumpWidget(_app(const HistoryScreen(), dao));
    await tester.pumpAndSettle();

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Wed, Mar 4, 2020'), findsOneWidget);
    expect(find.text('09:07'), findsNWidgets(2));
    expect(find.text('00:05'), findsNWidgets(2)); // today and yesterday rows

    await tester.drag(find.text('Song Yesterday'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    // Hidden at once, but only deleted when the snackbar closes.
    expect(find.text('Song Yesterday'), findsNothing);
    expect(find.text('Yesterday'), findsNothing);
    expect(find.text('Removed from history'), findsOneWidget);
    expect(dao.deleted, isEmpty);
    expect(find.text('Song Today'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(dao.deleted, [3]);
  });

  testWidgets('Undo after a swipe puts the play back', (tester) async {
    _phoneSize(tester);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 0, 5);
    final yesterday = today.subtract(const Duration(days: 1));
    final dao = _FakeDao(
      entries: [
        HistoryEntry(4, _song('1_1', 'Song Today'), today, 40000, true),
        HistoryEntry(3, _song('1_2', 'Song Yesterday'), yesterday, 40000, false),
      ],
    );
    await tester.pumpWidget(_app(const HistoryScreen(), dao));
    await tester.pumpAndSettle();

    await tester.drag(find.text('Song Yesterday'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    expect(find.text('Song Yesterday'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(dao.deleted, isEmpty);
  });

  testWidgets('out-of-order entries still give one header per day', (
    tester,
  ) async {
    _phoneSize(tester);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 0, 5);
    final yesterday = today.subtract(const Duration(days: 1));
    final dao = _FakeDao(
      entries: [
        HistoryEntry(4, _song('1_1', 'Song Today A'), today, 40000, true),
        HistoryEntry(3, _song('1_2', 'Song Yesterday'), yesterday, 40000, false),
        HistoryEntry(2, _song('1_3', 'Song Today B'), today, 40000, false),
      ],
    );
    await tester.pumpWidget(_app(const HistoryScreen(), dao));
    await tester.pumpAndSettle();

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Song Today A'), findsOneWidget);
    expect(find.text('Song Today B'), findsOneWidget);
  });

  testWidgets('history empty state and clear history', (tester) async {
    _phoneSize(tester);
    final dao = _FakeDao(
      entries: [
        HistoryEntry(1, _song('1_1', 'Only Song'), DateTime.now(), 1, false),
      ],
    );
    await tester.pumpWidget(_app(const HistoryScreen(), dao));
    await tester.pumpAndSettle();
    expect(find.text('Only Song'), findsOneWidget);

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear history'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await tester.pumpAndSettle();

    expect(find.text('History cleared'), findsOneWidget);
    expect(find.text('No history yet'), findsOneWidget);
    expect(find.text('Songs you listen to appear here.'), findsOneWidget);
  });

  testWidgets('history loads the next page near the end', (tester) async {
    _phoneSize(tester);
    final base = DateTime(2020, 1, 1, 10);
    final dao = _FakeDao(
      entries: [
        for (var i = 150; i >= 1; i--)
          HistoryEntry(i, _song('1_$i', 'Track $i'), base, 1, false),
      ],
    );
    await tester.pumpWidget(_app(const HistoryScreen(), dao));
    await tester.pumpAndSettle();
    expect(find.text('Track 150'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Track 1'),
      600,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Track 1'), findsOneWidget);
  });
}
