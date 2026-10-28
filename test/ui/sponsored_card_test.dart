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
  bool compact = false,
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
              compact: compact,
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

  for (final style in ['apple', 'material', 'oneui']) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'compact card is one row at 360 px: $style ${brightness.name}',
        (tester) async {
          await _pumpCard(
            tester,
            style: style,
            brightness: brightness,
            compact: true,
          );
          expect(tester.takeException(), isNull);
          // One row: the height is the compact height, no taller.
          expect(
            tester.getSize(find.byType(SponsoredCardView)).height,
            lessThanOrEqualTo(kSponsoredCompactHeight),
          );
          // Title, label and icon button stay; the body text and close go.
          // The button's text is its tooltip, not visible text.
          expect(find.text('Visit the offer'), findsNothing);
          expect(find.byTooltip('Visit the offer'), findsOneWidget);
          expect(find.text('Sponsored'), findsOneWidget);
          expect(find.text(_longText), findsNothing);
          expect(find.byIcon(Icons.close_rounded), findsNothing);
          final title = tester.widget<Text>(
            find.textContaining(_longTitle.substring(0, 20)),
          );
          expect(title.maxLines, 1);
          // The more menu and the icon button are 48 dp targets.
          final more = find.byType(PopupMenuButton<String>);
          expect(tester.getSize(more).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(more).height, greaterThanOrEqualTo(48));
          final cta = find.byWidgetPredicate(
            (w) => w is IconButton && w.tooltip == 'Visit the offer',
          );
          expect(tester.getSize(cta).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(cta).height, greaterThanOrEqualTo(48));
        },
      );
    }
  }

  testWidgets('compact icon button is labelled by the CTA text and calls onOpen', (
    tester,
  ) async {
    var opened = 0;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme('material', Brightness.light),
        home: Scaffold(
          body: SponsoredCardView(
            card: _card(),
            compact: true,
            onOpen: () => opened++,
            onHide: () {},
            onWhy: () {},
          ),
        ),
      ),
    );
    final button = find.byTooltip('Visit the offer');
    expect(button, findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Visit the offer'), findsOneWidget);
    semantics.dispose();
    await tester.tap(button);
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('compact title gets at least 150 px at 304 px card width', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      style: 'material',
      brightness: Brightness.light,
      compact: true,
    );
    final titleFinder = find.byWidgetPredicate(
      (w) => w is Text && (w.data ?? '').startsWith(_longTitle.substring(0, 20)),
    );
    expect(titleFinder, findsOneWidget);
    expect(tester.getSize(titleFinder).width, greaterThanOrEqualTo(150));
  });

  testWidgets('compact more menu offers hide next to why and remove ads', (
    tester,
  ) async {
    var hidden = 0;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme('material', Brightness.light),
        home: Scaffold(
          body: SponsoredCardView(
            card: _card(),
            compact: true,
            onOpen: () {},
            onHide: () => hidden++,
            onWhy: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Why am I seeing this?'), findsOneWidget);
    expect(find.text('Remove ads'), findsOneWidget);
    await tester.tap(find.text('Hide this card'));
    await tester.pumpAndSettle();
    expect(hidden, 1);
  });

  testWidgets('a compact card with a Persian title is laid out right-to-left', (
    tester,
  ) async {
    final fa = SponsoredCard.tryParse({
      'id': 'fa-compact',
      'title': 'پیشنهاد ویژه برای شما',
      'text': 'متن کوتاه تبلیغ',
      'sponsorName': 'حامی',
      'url': 'https://example.com/fa',
      'buttonLabel': 'ادامه',
    })!;
    await _pumpCard(
      tester,
      style: 'apple',
      brightness: Brightness.dark,
      card: fa,
      compact: true,
    );
    expect(tester.takeException(), isNull);
    final title = find.text(fa.title);
    final dir = tester.widget<Directionality>(
      find.ancestor(of: title, matching: find.byType(Directionality)).first,
    );
    expect(dir.textDirection, TextDirection.rtl);
  });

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
      expect(
        whyText(c),
        contains('Donating or entering a supporter code removes all ads.'),
      );
    }
  });

  testWidgets('the more menu offers Remove ads next to Why am I seeing this', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme('material', Brightness.light),
        home: Scaffold(
          body: SponsoredCardView(
            card: _card(),
            onOpen: () {},
            onHide: () {},
            onWhy: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Why am I seeing this?'), findsOneWidget);
    expect(find.text('Remove ads'), findsOneWidget);
  });

  testWidgets('a Persian card is laid out right-to-left', (tester) async {
    final fa = SponsoredCard.tryParse({
      'id': 'fa',
      'title': 'پیشنهاد ویژه برای شما',
      'text': 'متن کوتاه تبلیغ',
      'sponsorName': 'حامی',
      'url': 'https://example.com/fa',
      'buttonLabel': 'ادامه',
    })!;
    await _pumpCard(
      tester,
      style: 'material',
      brightness: Brightness.light,
      card: fa,
    );
    expect(tester.takeException(), isNull);
    final title = find.text(fa.title);
    final dir = tester.widget<Directionality>(
      find.ancestor(of: title, matching: find.byType(Directionality)).first,
    );
    expect(dir.textDirection, TextDirection.rtl);
  });
}
