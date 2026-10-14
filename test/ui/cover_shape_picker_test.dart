import 'package:flutter/material.dart';
import 'dart:ui' show Tristate;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tg_music/state/cover_shape_provider.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/ui/screens/settings_screen.dart';

Future<SharedPreferences> _pump(
  WidgetTester tester,
  SharedPreferences prefs, {
  ProviderContainer? container,
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container ??
          (ProviderContainer(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          )),
      child: const MaterialApp(
        home: Scaffold(body: Center(child: CoverShapePicker())),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return prefs;
}

void main() {
  testWidgets('picker shows every shape and the saved one is selected',
      (tester) async {
    SharedPreferences.setMockInitialValues({'cover_shape': 'flower'});
    final prefs = await SharedPreferences.getInstance();
    await _pump(tester, prefs);

    for (final shape in CoverShape.values) {
      expect(find.bySemanticsLabel('Cover shape ${shape.label}'),
          findsOneWidget);
    }
    final selected = tester.getSemantics(
      find.bySemanticsLabel('Cover shape Flower'),
    );
    expect(selected.flagsCollection.isSelected, Tristate.isTrue);
  });

  testWidgets('tapping a shape saves it and it survives a restart',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    await _pump(tester, prefs, container: container);

    expect(container.read(coverShapeProvider), CoverShape.cookie);

    await tester.tap(find.bySemanticsLabel('Cover shape Circle'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));

    expect(container.read(coverShapeProvider), CoverShape.circle);
    expect(prefs.getString('cover_shape'), 'circle');

    // A fresh container reads the persisted choice.
    final restarted = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(restarted.dispose);
    expect(restarted.read(coverShapeProvider), CoverShape.circle);
  });

  test('an unknown or missing saved value falls back to cookie', () {
    expect(CoverShape.fromName(null), CoverShape.cookie);
    expect(CoverShape.fromName('hexagon'), CoverShape.cookie);
    expect(CoverShape.fromName('arch'), CoverShape.arch);
  });
}
