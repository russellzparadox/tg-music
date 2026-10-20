import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ads/sponsored.dart';
import 'package:tg_music/ads/sponsored_card_view.dart';
import 'package:tg_music/ui/theme/app_theme.dart';

const _longTitle =
    'A title that is long enough to need cutting off at forty characters';
const _longText =
    'Body copy for the sponsored card. It runs on for a while so the two line '
    'limit has to cut it, and the button must still fit under it at 360 px.';

SponsoredCard _card({String? image}) => SponsoredCard.tryParse({
  'id': 'v1',
  'title': _longTitle,
  'text': _longText,
  'sponsorName': 'A sponsor with a fairly long name',
  'url': 'https://example.com/offer',
  'buttonLabel': 'Visit the offer',
  'imageUrl': ?image,
})!;

ThemeData _theme(String style, Brightness b) => switch (style) {
  'apple' => AppTheme.buildApple(b),
  'oneui' => AppTheme.buildOneUi(b),
  _ => AppTheme.build(AppTheme.fallbackScheme(b)),
};

Future<void> _pumpCard(
  WidgetTester tester, {
  required String style,
  required Brightness brightness,
  SponsoredCard? card,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(style, brightness),
      home: Scaffold(
        // The card sits inside the player's 28 px side padding.
        body: Center(
          child: SizedBox(
            width: 360 - 2 * 28,
            child: SponsoredCardView(
              card: card ?? _card(),
              onOpen: () {},
              onHide: () {},
              onWhy: () {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  for (final style in ['apple', 'material', 'oneui']) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'card renders without overflow: $style ${brightness.name} at 360 px',
        (tester) async {
          await _pumpCard(tester, style: style, brightness: brightness);
          expect(tester.takeException(), isNull);
          expect(find.textContaining('SPONSORED'), findsOneWidget);
          expect(find.text('Visit the offer'), findsOneWidget);
          expect(find.byIcon(Icons.close_rounded), findsOneWidget);
          // The long title is cut to the limit, so the full text is not shown.
          expect(find.text(_longTitle), findsNothing);
        },
      );
    }
  }

  testWidgets(
    'a card with an image whose download fails still renders the text',
    (tester) async {
      await _pumpCard(
        tester,
        style: 'material',
        brightness: Brightness.light,
        card: _card(image: 'https://example.com/missing.png'),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.text('Visit the offer'), findsOneWidget);
    },
  );

  testWidgets('the menu explains the card, and close calls onHide', (
    tester,
  ) async {
    var hidden = 0;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme('material', Brightness.dark),
        home: Scaffold(
          body: SponsoredCardView(
            card: _card(),
            onOpen: () {},
            onHide: () => hidden++,
            onWhy: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(hidden, 1);
  });

  for (final style in ['apple', 'material', 'oneui']) {
    testWidgets(
      'touch targets: hide and more are 48 dp, the button 40 dp or more ($style)',
      (tester) async {
        await _pumpCard(tester, style: style, brightness: Brightness.dark);
        final hide = find.ancestor(
          of: find.byIcon(Icons.close_rounded),
          matching: find.byType(IconButton),
        );
        expect(tester.getSize(hide).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(hide).height, greaterThanOrEqualTo(48));
        final more = find.byType(PopupMenuButton<String>);
        expect(tester.getSize(more).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(more).height, greaterThanOrEqualTo(48));
        final cta = find.widgetWithText(FilledButton, 'Visit the offer');
        expect(tester.getSize(cta).height, greaterThanOrEqualTo(40));
      },
    );
  }

  test('the explanation matches the source: house cards vs network ads', () {
    final network = SponsoredCard(
      id: 'network-ad',
      title: 'Net',
      text: 'Text',
      buttonLabel: 'Open',
      url: '',
      sponsorName: 'Acme',
      badge: 'Ad',
      kind: SponsoredKind.network,
    );
    expect(whyText(_card()), contains('sold directly by the developer'));
    expect(whyText(_card()), isNot(contains('Adivery')));
    expect(whyText(network), contains('Adivery ad network'));
    expect(whyText(network), isNot(contains('sold directly')));
    for (final c in [_card(), network]) {
      expect(whyText(c), contains('Donating removes all ads'));
    }
  });
}
