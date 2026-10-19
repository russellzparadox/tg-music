import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ui/screens/proxy_settings_screen.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

/// Every style the app can show, each in light and dark. The Add proxy
/// screen must lay out its fields at full height in all of them.
final _themes = <(String, ThemeData)>[
  for (final brightness in Brightness.values) ...[
    (
      'Material ${brightness.name}',
      AppTheme.build(AppTheme.fallbackScheme(brightness)),
    ),
    ('Apple ${brightness.name}', AppTheme.buildApple(brightness)),
    ('One UI ${brightness.name}', AppTheme.buildOneUi(brightness)),
  ],
];

Future<void> _pump(WidgetTester tester, ThemeData theme) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: theme,
        home: const ProxyEditorScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _inside(String key, Finder matching) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: matching);

void main() {
  for (final (name, theme) in _themes) {
    group(name, () {
      testWidgets('text fields are at least 48 px tall', (tester) async {
        await _pump(tester, theme);

        for (final key in [
          'proxy-link',
          'proxy-server',
          'proxy-port',
          'proxy-secret',
        ]) {
          expect(
            tester.getSize(find.byKey(ValueKey(key))).height,
            greaterThanOrEqualTo(48),
            reason: '$key is squashed',
          );
        }
      });

      testWidgets('the Type dropdown is 56 px tall with its label shown', (
        tester,
      ) async {
        await _pump(tester, theme);

        final decorator = _inside(
          'proxy-kind',
          find.byType(InputDecorator),
        );
        expect(tester.getSize(decorator).height, greaterThanOrEqualTo(56));
        expect(
          tester.getSize(find.byKey(const ValueKey('proxy-kind'))).height,
          greaterThanOrEqualTo(48),
        );
      });

      testWidgets('the floating Type label does not overlap the value', (
        tester,
      ) async {
        await _pump(tester, theme);

        // The default kind is MTProto, so the label floats above the value.
        final label = tester.getRect(find.text('Type'));
        final value = tester.getRect(find.text('MTProto'));
        expect(label.overlaps(value), isFalse);
        expect(label.bottom, lessThanOrEqualTo(value.top));
      });

      testWidgets('a filled field label does not overlap its text', (
        tester,
      ) async {
        await _pump(tester, theme);

        await tester.enterText(
          find.byKey(const ValueKey('proxy-server')),
          'mt.example.com',
        );
        // Let the label finish floating before measuring it.
        await tester.pumpAndSettle();

        final label = tester.getRect(find.text('Server'));
        final editable = tester.getRect(
          _inside('proxy-server', find.byType(EditableText)),
        );
        expect(label.overlaps(editable), isFalse);
      });

      testWidgets('the typed text sits below the label, inside the field', (
        tester,
      ) async {
        await _pump(tester, theme);

        await tester.enterText(
          find.byKey(const ValueKey('proxy-port')),
          '1080',
        );
        await tester.pumpAndSettle();

        // The filled styles reserve room above the text for the floating
        // label, so the text is centred in the space below the label, not in
        // the whole field. Check that layout: label above, text clear of the
        // bottom edge.
        final field = tester.getRect(find.byKey(const ValueKey('proxy-port')));
        final label = tester.getRect(find.text('Port'));
        final editable = tester.getRect(
          _inside('proxy-port', find.byType(EditableText)),
        );
        expect(label.bottom, lessThanOrEqualTo(editable.top));
        expect(editable.bottom, lessThanOrEqualTo(field.bottom - 12));
        expect(editable.top, greaterThanOrEqualTo(field.top));
      });
    });
  }
}
