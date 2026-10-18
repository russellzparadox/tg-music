import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/player/apple_player.dart';
import 'package:tg_music/ui/widgets/sheet_dismiss.dart';

class _Bouncing extends MaterialScrollBehavior {
  const _Bouncing();
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}

enum _Content { short, longList, textField }

Widget _body(_Content c, ScrollController controller) {
  switch (c) {
    case _Content.short:
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [Text('Title'), SizedBox(height: 120)],
        ),
      );
    case _Content.longList:
      return SizedBox(
        height: 500,
        child: ListView.builder(
          controller: controller,
          itemCount: 60,
          itemBuilder: (_, i) => SizedBox(height: 56, child: Text('Row $i')),
        ),
      );
    case _Content.textField:
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [TextField(), SizedBox(height: 120)],
        ),
      );
  }
}

Future<ScrollController> _open(
  WidgetTester tester, {
  required bool apple,
  required _Content content,
}) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
      scrollBehavior: apple ? const _Bouncing() : null,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => showAppSheet<void>(
                context: context,
                isScrollControlled: true,
                showDragHandle: !apple,
                backgroundColor: apple ? Colors.transparent : null,
                builder: (_) {
                  final body = _body(content, controller);
                  return apple ? AppleGlassSheet(child: body) : body;
                },
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  for (final apple in [false, true]) {
    final style = apple ? 'apple' : 'material';

    testWidgets('$style: swipe down closes a sheet with no scrolling', (
      tester,
    ) async {
      await _open(tester, apple: apple, content: _Content.short);
      await tester.drag(find.text('Title'), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.text('Title'), findsNothing);
    });

    testWidgets('$style: a short swipe snaps the sheet back', (tester) async {
      await _open(tester, apple: apple, content: _Content.short);
      await tester.drag(find.text('Title'), const Offset(0, 40));
      await tester.pumpAndSettle();
      expect(find.text('Title'), findsOneWidget);
    });

    testWidgets('$style: swipe down on a list at the top closes', (
      tester,
    ) async {
      await _open(tester, apple: apple, content: _Content.longList);
      await tester.drag(find.text('Row 2'), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.text('Row 2'), findsNothing);
    });

    testWidgets('$style: short pull on a list at the top keeps it open', (
      tester,
    ) async {
      await _open(tester, apple: apple, content: _Content.longList);
      await tester.drag(find.text('Row 2'), const Offset(0, 40));
      await tester.pumpAndSettle();
      expect(find.text('Row 2'), findsOneWidget);
    });

    testWidgets('$style: swipe down on a scrolled list scrolls it first', (
      tester,
    ) async {
      final c = await _open(tester, apple: apple, content: _Content.longList);
      c.jumpTo(400);
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(find.byType(ListView), findsOneWidget);
      expect(c.offset, inInclusiveRange(200, 300)); // minus touch slop
      // Back at the top, the next swipe closes it.
      c.jumpTo(0);
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.byType(ListView), findsNothing);
    });

    testWidgets('$style: a sheet with a text field still closes and types', (
      tester,
    ) async {
      await _open(tester, apple: apple, content: _Content.textField);
      await tester.enterText(find.byType(TextField), 'abc');
      expect(find.text('abc'), findsOneWidget);
      await tester.drag(find.byType(TextField), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
    });
  }
}
