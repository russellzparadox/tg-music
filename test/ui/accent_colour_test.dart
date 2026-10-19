import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/state/appearance_providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/state/widget_providers.dart';
import 'package:tg_music/ui/theme/accent.dart';
import 'package:tg_music/ui/theme/apple_style.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/theme/cover_palette.dart';
import 'package:tg_music/ui/theme/oneui_style.dart';

Future<SharedPreferences> _prefs(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

/// A stand-in for the phone's Material You scheme. Its primaries are pale on
/// purpose: a raw pale accent fails AA on white and on black, so the fit has
/// to do work.
final _fakeLight = ColorScheme.fromSeed(
  seedColor: const Color(0xFFB8E986),
  brightness: Brightness.light,
);
final _fakeDark = ColorScheme.fromSeed(
  seedColor: const Color(0xFFB8E986),
  brightness: Brightness.dark,
);

void main() {
  group('fitLightness', () {
    test('keeps a colour that already passes', () {
      const c = Color(0xFF0063D3);
      expect(fitLightness(c, background: Colors.white), c);
    });

    test('makes a pale colour pass on white and on black', () {
      final onWhite = fitLightness(
        const Color(0xFFB8E986),
        background: Colors.white,
      );
      expect(contrastRatio(onWhite, Colors.white), greaterThanOrEqualTo(4.5));

      final onBlack = fitLightness(
        const Color(0xFFB8E986),
        background: Colors.black,
      );
      expect(contrastRatio(onBlack, Colors.black), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(onBlack, Colors.white), greaterThanOrEqualTo(4.5));
    });

    test('passes for saturated hues on black (the dark One UI window)', () {
      for (var hue = 0.0; hue < 360; hue += 30) {
        final c = HSLColor.fromAHSL(1, hue, 1, 0.5).toColor();
        final fit = fitLightness(c, background: Colors.black);
        expect(
          contrastRatio(fit, Colors.black),
          greaterThanOrEqualTo(4.5),
          reason: 'hue $hue',
        );
        expect(
          contrastRatio(fit, Colors.white),
          greaterThanOrEqualTo(4.5),
          reason: 'hue $hue',
        );
      }
    });
  });

  group('Apple style with the System accent', () {
    for (final brightness in Brightness.values) {
      test('applies and passes AA in $brightness', () {
        final dyn = brightness == Brightness.dark ? _fakeDark : _fakeLight;
        final base = brightness == Brightness.dark
            ? AppleTokens.dark
            : AppleTokens.light;
        final theme = AppTheme.buildApple(brightness, accent: dyn.primary);
        final accent = theme.extension<AppleTokens>()!.accent;

        expect(accent, isNot(base.accent));
        expect(theme.colorScheme.primary, accent);
        expect(
          contrastRatio(accent, base.background),
          greaterThanOrEqualTo(4.5),
        );
        expect(contrastRatio(Colors.white, accent), greaterThanOrEqualTo(4.5));
      });
    }

    test('Style default keeps the built-in accent', () {
      expect(
        AppTheme.buildApple(Brightness.light).extension<AppleTokens>()!.accent,
        AppleTokens.light.accent,
      );
      expect(
        AppTheme.buildApple(Brightness.dark).extension<AppleTokens>()!.accent,
        AppleTokens.dark.accent,
      );
    });
  });

  group('One UI style with the System accent', () {
    for (final brightness in Brightness.values) {
      test('applies accent and fill, both passing AA in $brightness', () {
        final dyn = brightness == Brightness.dark ? _fakeDark : _fakeLight;
        final base = brightness == Brightness.dark
            ? OneUiTokens.dark
            : OneUiTokens.light;
        final theme = AppTheme.buildOneUi(brightness, accent: dyn.primary);
        final t = theme.extension<OneUiTokens>()!;

        expect(t.accent, isNot(base.accent));
        expect(t.accentFill, t.accent);
        expect(theme.colorScheme.primary, t.accent);
        expect(
          contrastRatio(t.accent, base.background),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(t.accentFill, t.onAccent),
          greaterThanOrEqualTo(4.5),
        );
      });
    }

    test('Style default keeps the built-in accents', () {
      final light = AppTheme.buildOneUi(Brightness.light)
          .extension<OneUiTokens>()!;
      final dark = AppTheme.buildOneUi(Brightness.dark)
          .extension<OneUiTokens>()!;
      expect(light.accent, OneUiTokens.light.accent);
      expect(light.accentFill, OneUiTokens.light.accentFill);
      expect(dark.accent, OneUiTokens.dark.accent);
      expect(dark.accentFill, OneUiTokens.dark.accentFill);
    });
  });

  group('Material style', () {
    test('the dynamic scheme drives the theme as is', () {
      final theme = AppTheme.build(_fakeLight);
      expect(theme.colorScheme.primary, _fakeLight.primary);
      expect(theme.colorScheme, _fakeLight);
    });

    test('the seed is the Style default', () {
      final seed = AppTheme.fallbackScheme(Brightness.light);
      expect(AppTheme.build(seed).colorScheme.primary, seed.primary);
    });
  });

  group('accent preference', () {
    test('defaults: System under Material, Style default otherwise', () async {
      final apple = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(await _prefs({})),
        ],
      );
      addTearDown(apple.dispose);
      expect(apple.read(accentSourceProvider), isNull);
      expect(apple.read(effectiveAccentSourceProvider), AccentSource.style);

      final material = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            await _prefs({appStylePrefKey: 'material'}),
          ),
        ],
      );
      addTearDown(material.dispose);
      expect(material.read(effectiveAccentSourceProvider), AccentSource.system);
    });

    test('a stored choice round-trips and overrides the default', () async {
      final prefs = await _prefs({appStylePrefKey: 'material'});
      final c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      await c.read(accentSourceProvider.notifier).set(AccentSource.style);
      c.dispose();
      expect(prefs.getString(accentSourcePrefKey), 'style');

      final again = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(again.dispose);
      expect(again.read(accentSourceProvider), AccentSource.style);
      expect(again.read(effectiveAccentSourceProvider), AccentSource.style);
    });
  });

  group('widgetAccents', () {
    test(
      'Material sends the system accent, or the seed under Style default',
      () {
        final sys = widgetAccents(
          style: AppStyle.material,
          source: AccentSource.system,
          systemLight: _fakeLight.primary,
          systemDark: _fakeDark.primary,
        );
        expect(sys.light, _fakeLight.primary.toARGB32());
        expect(sys.dark, _fakeDark.primary.toARGB32());

        final seed = widgetAccents(
          style: AppStyle.material,
          source: AccentSource.style,
          systemLight: _fakeLight.primary,
          systemDark: _fakeDark.primary,
        );
        expect(
          seed.light,
          AppTheme.fallbackScheme(Brightness.light).primary.toARGB32(),
        );
      },
    );

    test('Apple sends a fitted dark accent only under the System accent', () {
      final none = widgetAccents(
        style: AppStyle.apple,
        source: AccentSource.style,
        systemDark: _fakeDark.primary,
      );
      expect(none.dark, 0);

      final sys = widgetAccents(
        style: AppStyle.apple,
        source: AccentSource.system,
        systemDark: _fakeDark.primary,
      );
      final fitted = Color(sys.dark);
      expect(
        contrastRatio(fitted, AppleTokens.dark.background),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrastRatio(Colors.white, fitted), greaterThanOrEqualTo(4.5));
    });
  });
}
