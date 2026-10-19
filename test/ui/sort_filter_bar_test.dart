import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/sort_filter_bar.dart';

late SharedPreferences _prefs;

Widget _app(Widget child) => ProviderScope(
  overrides: [sharedPreferencesProvider.overrideWithValue(_prefs)],
  child: MaterialApp(
    theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    home: Scaffold(
      appBar: AppBar(
        title: const Text('Group'),
        actions: const [SortMenuButton(scope: 'group:album')],
      ),
      body: Column(children: [child]),
    ),
  ),
);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _prefs = await SharedPreferences.getInstance();
  });

  testWidgets('filter chips toggle and persist the prefs', (tester) async {
    await tester.pumpWidget(_app(const SortFilterBar(scope: 'songs')));
    expect(tester.getSize(find.byType(SortFilterBar)).height, 48);

    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(_prefs.getBool('filter_liked_songs'), isTrue);
    expect(find.byIcon(Icons.check), findsOneWidget);

    await tester.tap(find.text('Downloaded only'));
    await tester.pumpAndSettle();
    expect(_prefs.getBool('filter_downloaded_songs'), isTrue);

    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(_prefs.getBool('filter_liked_songs'), isFalse);
  });

  testWidgets('menu pick updates the label, persists, and re-tap flips', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const SortFilterBar(scope: 'songs')));
    final bar = find.byType(SortFilterBar);
    expect(
      find.descendant(of: bar, matching: find.text('Title')),
      findsOneWidget,
    );
    expect(find.byTooltip('Sort by Title, ascending'), findsNWidgets(2));

    await tester.tap(find.descendant(of: bar, matching: find.text('Title')));
    await tester.pumpAndSettle();
    expect(find.text('Sort by'), findsOneWidget);
    await tester.tap(find.text('Play count'));
    await tester.pumpAndSettle();

    // Sheet closed; label and default (descending) direction applied.
    expect(find.text('Sort by'), findsNothing);
    expect(
      find.descendant(of: bar, matching: find.text('Play count')),
      findsOneWidget,
    );
    expect(find.byTooltip('Sort by Play count, descending'), findsOneWidget);
    expect(_prefs.getString('sort_songs'), 'playCount:desc');
    // The group scope is untouched.
    expect(find.byTooltip('Sort by Title, ascending'), findsOneWidget);

    // Tapping the selected key flips the direction and keeps the sheet open.
    await tester.tap(
      find.descendant(of: bar, matching: find.text('Play count')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(RadioListTile<TrackSort>, 'Play count'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sort by'), findsOneWidget);
    expect(_prefs.getString('sort_songs'), 'playCount:asc');

    // The segmented control sets the direction too.
    await tester.tap(find.text('Descending'));
    await tester.pumpAndSettle();
    expect(_prefs.getString('sort_songs'), 'playCount:desc');
  });

  testWidgets('restores the persisted choice on start', (tester) async {
    SharedPreferences.setMockInitialValues({
      'sort_songs': 'year:desc',
      'filter_downloaded_songs': true,
    });
    _prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(_app(const SortFilterBar(scope: 'songs')));
    expect(find.byTooltip('Sort by Year, descending'), findsOneWidget);
    final chip = tester.widget<FilterChip>(
      find.widgetWithText(FilterChip, 'Downloaded only'),
    );
    expect(chip.selected, isTrue);
  });

  testWidgets('no overflow at 360 dp and text scale 1.3', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 720),
          textScaler: TextScaler.linear(1.3),
        ),
        child: _app(const SortFilterBar(scope: 'songs')),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final bar = find.byType(SortFilterBar);
    await tester.tap(find.descendant(of: bar, matching: find.text('Title')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Descending'), findsOneWidget);
  });
}
