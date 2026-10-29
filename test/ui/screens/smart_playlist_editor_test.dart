import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/data/smart_playlist.dart';
import 'package:tg_music/state/smart_playlist_providers.dart';
import 'package:tg_music/ui/screens/smart_playlist_editor.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

import '../gesture_test_support.dart';

void main() {
  group('rule kinds', () {
    test('every kind maps to a default rule of that kind', () {
      for (final kind in SmartRuleKind.values) {
        expect(
          smartRuleKindOf(smartDefaultRule(kind)),
          kind,
          reason: kind.name,
        );
      }
    });

    test('a complete rule of each kind is readable by SmartRule.fromJson', () {
      const samples = <SmartRule>[
        SmartTextRule(
          field: SmartTextField.genre,
          op: SmartTextOp.is_,
          text: 'Rock',
        ),
        SmartYearRule(min: 1990, max: 1999),
        SmartPlayCountRule(compare: SmartCompare.atMost, count: 2),
        SmartLastPlayedRule(within: false, days: 30),
        SmartAddedRule(days: 14),
        SmartLikedRule(liked: true),
        SmartSourceRule(source: SmartSource.youtube),
        SmartDurationRule(minSeconds: 60, maxSeconds: 300),
      ];
      for (final rule in samples) {
        expect(smartRuleError(rule), isNull, reason: rule.type);
        final parsed = SmartRule.fromJson(rule.toJson());
        expect(parsed, isNotNull, reason: rule.type);
        expect(parsed!.toJson(), rule.toJson(), reason: rule.type);
      }
    });

    test('a rule the editor flags is one the reader would drop', () {
      // Rules the reader drops outright.
      const dropped = <SmartRule>[
        SmartYearRule(),
        SmartPlayCountRule(compare: SmartCompare.atLeast, count: -1),
        SmartLastPlayedRule(within: true, days: 0),
        SmartAddedRule(days: 0),
        SmartDurationRule(),
      ];
      for (final rule in dropped) {
        expect(smartRuleError(rule), isNotNull, reason: rule.type);
        expect(SmartRule.fromJson(rule.toJson()), isNull, reason: rule.type);
      }
      // Ranges the reader keeps but the editor will not save.
      const reversed = <SmartRule>[
        SmartYearRule(min: 2010, max: 2000),
        SmartDurationRule(minSeconds: 200, maxSeconds: 100),
      ];
      for (final rule in reversed) {
        expect(smartRuleError(rule), isNotNull, reason: rule.type);
      }
      // A blank text rule is caught by the editor only: the reader keeps it.
      const blank = SmartTextRule(
        field: SmartTextField.album,
        op: SmartTextOp.contains,
        text: '  ',
      );
      expect(smartRuleError(blank), isNotNull);
    });

    test('open-ended year and length ranges are complete', () {
      expect(smartRuleError(const SmartYearRule(min: 2000)), isNull);
      expect(smartRuleError(const SmartYearRule(max: 2000)), isNull);
      expect(smartRuleError(const SmartDurationRule(minSeconds: 0)), isNull);
      expect(smartRuleError(const SmartDurationRule(maxSeconds: 90)), isNull);
    });
  });

  group('switching a rule kind', () {
    test('text kinds keep the operator and the typed text', () {
      const rule = SmartTextRule(
        field: SmartTextField.genre,
        op: SmartTextOp.is_,
        text: 'Rock',
      );
      final next = smartSwitchKind(rule, SmartRuleKind.artist);
      expect(
        next.toJson(),
        const SmartTextRule(
          field: SmartTextField.artist,
          op: SmartTextOp.is_,
          text: 'Rock',
        ).toJson(),
      );
    });

    test('other kinds start from their defaults', () {
      const rule = SmartTextRule(
        field: SmartTextField.genre,
        op: SmartTextOp.is_,
        text: 'Rock',
      );
      expect(
        smartSwitchKind(rule, SmartRuleKind.liked).toJson(),
        smartDefaultRule(SmartRuleKind.liked).toJson(),
      );
      expect(
        smartSwitchKind(
          const SmartAddedRule(days: 3),
          SmartRuleKind.year,
        ).toJson(),
        smartDefaultRule(SmartRuleKind.year).toJson(),
      );
    });
  });

  test('every sort order has its own label', () {
    final labels = {for (final s in SmartSort.values) smartSortLabel(s)};
    expect(labels, hasLength(SmartSort.values.length));
    expect(labels.every((l) => l.isNotEmpty), isTrue);
  });

  test('the count line reads naturally for 0, 1 and many songs', () {
    expect(smartCountLabel(0), '0 songs match');
    expect(smartCountLabel(1), '1 song matches');
    expect(smartCountLabel(12), '12 songs match');
  });

  group('editor', () {
    final tracks = [
      makeTrack('1_1', title: 'Song A'),
      makeTrack('1_2', title: 'Song B'),
      makeTrack('1_3', title: 'Song C'),
    ];

    final themes = <String, ThemeData>{
      'apple': AppTheme.buildApple(Brightness.light),
      'material': AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      'oneUi': AppTheme.buildOneUi(Brightness.light),
    };

    Future<void> pumpEditor(
      WidgetTester tester, {
      required ThemeData theme,
      SmartPlaylist? playlist,
    }) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            smartPlaylistTracksProvider.overrideWith((ref, p) async => tracks),
          ],
          child: MaterialApp(
            theme: theme,
            home: SmartPlaylistEditor(playlist: playlist),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    FilledButton saveButton(WidgetTester tester) => tester.widget<FilledButton>(
      find.ancestor(of: find.text('Save'), matching: find.byType(FilledButton)),
    );

    for (final entry in themes.entries) {
      testWidgets(
        '${entry.key}: a new playlist counts every song and needs a name',
        (tester) async {
          await pumpEditor(tester, theme: entry.value);

          expect(find.text('New smart playlist'), findsOneWidget);
          expect(find.text('3 songs match'), findsOneWidget);
          expect(saveButton(tester).onPressed, isNull);

          await tester.enterText(find.byType(TextField).first, 'Night mix');
          await tester.pump();
          expect(saveButton(tester).onPressed, isNotNull);
        },
      );

      testWidgets('${entry.key}: an incomplete rule blocks saving', (
        tester,
      ) async {
        await pumpEditor(tester, theme: entry.value);
        await tester.enterText(find.byType(TextField).first, 'Night mix');
        await tester.pump();

        await tester.tap(find.text('Add rule'));
        await tester.pumpAndSettle();

        expect(find.text('Type a value to match'), findsOneWidget);
        expect(
          find.text('Finish the rules to see the songs that match'),
          findsOneWidget,
        );
        expect(saveButton(tester).onPressed, isNull);
      });

      testWidgets('${entry.key}: editing shows the saved name and rules', (
        tester,
      ) async {
        const saved = SmartPlaylist(
          id: 7,
          name: 'Old mix',
          rules: [SmartLikedRule(liked: true)],
          sort: SmartSort.title,
          limit: 20,
        );
        await pumpEditor(tester, theme: entry.value, playlist: saved);

        expect(find.text('Edit smart playlist'), findsOneWidget);
        final name = tester.widget<TextField>(find.byType(TextField).first);
        expect(name.controller!.text, 'Old mix');
        expect(
          find.byWidgetPredicate(
            (w) => w is TextField && w.controller?.text == '20',
          ),
          findsOneWidget,
        );
        expect(find.text('Liked songs'), findsOneWidget);
        expect(saveButton(tester).onPressed, isNotNull);
      });
    }
  });
}
