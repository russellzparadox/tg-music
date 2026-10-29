import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ui/settings/settings_index.dart';
import 'package:tg_music/ui/settings/settings_search.dart';

void main() {
  group('normalizeSettingsText', () {
    test('lower-cases and collapses spaces', () {
      expect(normalizeSettingsText('  Stereo   SWIPE  '), 'stereo swipe');
    });

    test('folds Arabic yeh and kaf into the Persian letters', () {
      // "اكولايزر" written with Arabic kaf and yeh.
      const arabic = 'اكولايزر';
      expect(normalizeSettingsText(arabic), 'اکولایزر');
    });

    test('turns Persian and Arabic digits into Latin digits', () {
      expect(normalizeSettingsText('۱۲۳'), '123');
      expect(normalizeSettingsText('١٢'), '12');
    });

    test('drops zero width joiners', () {
      // "پس‌زمینه" has a ZWNJ inside; the search must still match it.
      expect(normalizeSettingsText('پس‌زمینه'), 'پسزمینه');
    });
  });

  group('searchSettings', () {
    test('an empty or blank query finds nothing', () {
      expect(searchSettings(''), isEmpty);
      expect(searchSettings('   '), isEmpty);
    });

    test('a query no entry contains finds nothing', () {
      expect(searchSettings('zzqqxx'), isEmpty);
    });

    test('every word of the query must match', () {
      expect(searchSettings('equalizer zzqqxx'), isEmpty);
    });

    test('finds an entry by its title', () {
      final ids = [for (final e in searchSettings('equalizer')) e.id];
      expect(ids.first, 'equalizer');
    });

    test('finds a sub-page row by a word in its keywords', () {
      final ids = [for (final e in searchSettings('loud')) e.id];
      expect(ids, contains('equalizer.loudness'));
    });

    test('title matches rank above keyword matches', () {
      final ids = [for (final e in searchSettings('storage')) e.id];
      expect(ids.first, 'storage');
    });

    test('multi-word query ranks the exact title first', () {
      final ids = [for (final e in searchSettings('stereo swipe')) e.id];
      expect(ids.first, 'stereo_swipe');
    });

    test('is case-insensitive', () {
      final lower = [for (final e in searchSettings('theme')) e.id];
      final upper = [for (final e in searchSettings('THEME')) e.id];
      expect(upper, lower);
      expect(lower, contains('theme'));
    });

    test('matches a Persian keyword', () {
      // "اکولایزر" (Persian spelling).
      final ids = [for (final e in searchSettings('اکولایزر')) e.id];
      expect(ids, contains('equalizer'));
    });

    test('matches the Arabic spelling of a Persian keyword', () {
      const arabic = 'اكولايزر';
      final ids = [for (final e in searchSettings(arabic)) e.id];
      expect(ids, contains('equalizer'));
    });

    test('leaves out entries whose row is not on screen', () {
      final ids = [
        for (final e in searchSettings(
          'telegram',
          available: (e) => e.anchor != 'telegram_off',
        ))
          e.id,
      ];
      expect(ids, isNot(contains('telegram_off')));
      expect(ids, contains('telegram_connect'));
    });

    test('a title match outranks keyword-only matches', () {
      final hits = searchSettings('youtube');
      // "YouTube Music" starts with the word; the sub-page rows only contain it.
      expect(hits.first.id, 'youtube');
    });

    test('equal scores keep the index order', () {
      final hits = searchSettings('transitions');
      final positions = [for (final e in hits) kSettingsIndex.indexOf(e)];
      final sorted = [...positions]..sort();
      expect(positions, sorted);
    });
  });

  group('kSettingsIndex', () {
    test('ids are unique', () {
      final ids = [for (final e in kSettingsIndex) e.id];
      expect(ids.toSet().length, ids.length);
    });

    test('every entry has a title and an anchor', () {
      for (final e in kSettingsIndex) {
        expect(e.title.trim(), isNotEmpty, reason: e.id);
        expect(e.anchor.trim(), isNotEmpty, reason: e.id);
        expect(e.section.trim(), isNotEmpty, reason: e.id);
      }
    });

    test('every entry can be found by its own title', () {
      for (final e in kSettingsIndex) {
        final ids = [for (final hit in searchSettings(e.title)) hit.id];
        expect(ids, contains(e.id), reason: e.title);
      }
    });

    test('every sub-page is reachable from at least one entry', () {
      final reached = {
        for (final e in kSettingsIndex)
          if (e.page != null) e.page!,
      };
      expect(reached, containsAll(SettingsPage.values));
    });
  });

  testWidgets('SettingsSearchResults shows a message when nothing matches', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsSearchResults(
            query: 'zzqqxx',
            matches: const [],
            onOpen: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('No settings match "zzqqxx"'), findsOneWidget);
  });

  testWidgets('SettingsSearchResults reports the tapped entry', (tester) async {
    SettingsEntry? opened;
    final entry = kSettingsIndex.firstWhere((e) => e.id == 'stereo_swipe');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsSearchResults(
            query: 'stereo',
            matches: [entry],
            onOpen: (e) => opened = e,
          ),
        ),
      ),
    );
    expect(find.text('Stereo swipe effect'), findsOneWidget);
    await tester.tap(find.text('Stereo swipe effect'));
    expect(opened, same(entry));
  });
}
