import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/search_history_dao.dart';
import 'package:tg_music/state/sort_filter_providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/recent_searches.dart';

/// In-memory history; no database needed.
class _FakeDao implements SearchHistoryDao {
  _FakeDao(this.items);
  final List<String> items;

  @override
  LibraryRepository get repo => throw UnimplementedError();

  @override
  Future<List<String>> recent({int limit = 8}) async =>
      items.take(limit).toList();

  @override
  Future<void> record(String query) async => items.insert(0, query.trim());

  @override
  Future<void> remove(String query) async =>
      items.removeWhere((q) => q.toLowerCase() == query.toLowerCase());

  @override
  Future<void> clear() async => items.clear();
}

Widget _app(_FakeDao dao, ValueChanged<String> onPick) => ProviderScope(
  overrides: [searchHistoryDaoProvider.overrideWithValue(dao)],
  child: MaterialApp(
    theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    home: Scaffold(
      body: ListView(children: [RecentSearches(onPick: onPick)]),
    ),
  ),
);

void main() {
  testWidgets('renders nothing when empty', (tester) async {
    await tester.pumpWidget(_app(_FakeDao([]), (_) {}));
    await tester.pumpAndSettle();
    expect(find.text('Recent searches'), findsNothing);
    expect(find.byType(InputChip), findsNothing);
  });

  testWidgets('chips call onPick; delete removes; Clear empties', (
    tester,
  ) async {
    final dao = _FakeDao(['queen', 'abba', 'cher']);
    final picked = <String>[];
    await tester.pumpWidget(_app(dao, picked.add));
    await tester.pumpAndSettle();
    expect(find.text('Recent searches'), findsOneWidget);
    expect(find.byType(InputChip), findsNWidgets(3));

    await tester.tap(find.text('abba'));
    expect(picked, ['abba']);

    await tester.tap(find.byTooltip('Remove queen'));
    await tester.pumpAndSettle();
    expect(dao.items, ['abba', 'cher']);
    expect(find.text('queen'), findsNothing);
    expect(find.byType(InputChip), findsNWidgets(2));

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(dao.items, isEmpty);
    expect(find.text('Recent searches'), findsNothing);
  });

  testWidgets('no overflow at 360 dp and text scale 1.3', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dao = _FakeDao([
      'a very long search query that will not fit on one narrow row at all',
      'queen',
      'daft punk',
      'the beatles',
    ]);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 720),
          textScaler: TextScaler.linear(1.3),
        ),
        child: _app(dao, (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(InputChip), findsNWidgets(4));
  });
}
