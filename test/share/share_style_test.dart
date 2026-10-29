import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/share/share_style.dart';
import 'package:tg_music/ui/theme/cover_palette.dart' show contrastRatio;

const _covers = <Color>[
  Color(0xFF3A7BD5), // mid blue
  Color(0xFFFFEB3B), // bright yellow
  Color(0xFF0D0D0D), // near black
  Color(0xFFF5F5F5), // near white
  Color(0xFFC2185B), // deep pink
];

void main() {
  group('ShareStyle colours and alignment', () {
    test('every style has a label', () {
      expect(ShareStyle.values.map((s) => s.label).toSet().length, 6);
    });

    test('text keeps 4.5:1 contrast on every style background', () {
      for (final style in ShareStyle.values) {
        for (final cover in [null, ..._covers]) {
          final text = style.textColor(cover);
          final background = style.backgroundColor(cover);
          if (style == ShareStyle.classic) {
            // Classic text sits over the blurred cover, scrimmed dark.
            expect(text, Colors.white);
            continue;
          }
          expect(
            contrastRatio(text, background),
            greaterThanOrEqualTo(4.5),
            reason: '${style.label} over $cover',
          );
        }
      }
    });

    test('dim text is a different colour from the main text', () {
      for (final style in ShareStyle.values) {
        for (final cover in [null, ..._covers]) {
          expect(
            style.dimTextColor(cover),
            isNot(style.textColor(cover)),
            reason: '${style.label} over $cover',
          );
        }
      }
    });

    test('polaroid is always dark ink on a light paper background', () {
      for (final cover in [null, ..._covers]) {
        expect(ShareStyle.polaroid.textColor(cover), isNot(Colors.white));
        expect(
          ShareStyle.polaroid.backgroundColor(cover).computeLuminance(),
          greaterThan(0.8),
        );
      }
    });

    test('minimal goes light for a light cover and dark for a dark one', () {
      expect(
        ShareStyle.minimal
            .backgroundColor(const Color(0xFFF5F5F5))
            .computeLuminance(),
        greaterThan(0.5),
      );
      expect(
        ShareStyle.minimal.textColor(const Color(0xFFF5F5F5)),
        isNot(Colors.white),
      );
      expect(
        ShareStyle.minimal
            .backgroundColor(const Color(0xFF0D0D0D))
            .computeLuminance(),
        lessThan(0.2),
      );
      expect(
        ShareStyle.minimal.textColor(const Color(0xFF0D0D0D)),
        Colors.white,
      );
    });

    test('vinyl and polaroid centre their text, the rest align left', () {
      expect(ShareStyle.vinyl.lyricAlign, TextAlign.center);
      expect(ShareStyle.polaroid.lyricAlign, TextAlign.center);
      for (final style in [
        ShareStyle.classic,
        ShareStyle.minimal,
        ShareStyle.gradient,
        ShareStyle.bigLyrics,
      ]) {
        expect(style.lyricAlign, TextAlign.start, reason: style.label);
      }
    });

    test('only classic blurs the cover', () {
      expect(ShareStyle.classic.blursCover, isTrue);
      for (final style in ShareStyle.values.where(
        (s) => s != ShareStyle.classic,
      )) {
        expect(style.blursCover, isFalse, reason: style.label);
      }
    });

    test('a missing dominant colour falls back to a dark base', () {
      expect(
        ShareStyle.gradient.backgroundColor(null).computeLuminance(),
        lessThan(0.2),
      );
      expect(
        ShareStyle.vinyl.backgroundColor(null).computeLuminance(),
        lessThan(0.05),
      );
    });
  });

  group('dominantColorFromRgba', () {
    Uint8List pixels(List<List<int>> rgba) =>
        Uint8List.fromList([for (final p in rgba) ...p]);

    test('empty or fully transparent pixels give no colour', () {
      expect(dominantColorFromRgba(Uint8List(0)), isNull);
      expect(
        dominantColorFromRgba(
          pixels([
            [255, 0, 0, 0],
            [0, 255, 0, 0],
          ]),
        ),
        isNull,
      );
    });

    test('the most common colour wins', () {
      final c = dominantColorFromRgba(
        pixels([
          for (var i = 0; i < 6; i++) [200, 30, 30, 255],
          [30, 30, 200, 255],
          [30, 200, 30, 255],
        ]),
      )!;
      expect(c.r * 255, closeTo(200, 2));
      expect(c.g * 255, closeTo(30, 2));
      expect(c.b * 255, closeTo(30, 2));
    });

    test('ignores semi-transparent pixels', () {
      final c = dominantColorFromRgba(
        pixels([
          [0, 0, 255, 10],
          [0, 0, 255, 10],
          [0, 255, 0, 255],
        ]),
      )!;
      expect(c.g * 255, closeTo(255, 2));
    });
  });

  group('lastShareStyleProvider', () {
    test('starts at classic and remembers the last choice in the session', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(lastShareStyleProvider), ShareStyle.classic);
      container.read(lastShareStyleProvider.notifier).choose(ShareStyle.vinyl);
      expect(container.read(lastShareStyleProvider), ShareStyle.vinyl);
    });
  });

  testWidgets('every style paints its background at any size', (tester) async {
    for (final style in ShareStyle.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 64,
              height: 64,
              child: ShareStyleBackground(
                style: style,
                cover: null,
                dominant: const Color(0xFF3A7BD5),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: style.label);
    }
  });
}
