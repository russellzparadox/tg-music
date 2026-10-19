import 'dart:async';

import 'package:flutter/material.dart' show Brightness, Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/theme/accent.dart';
import '../ui/theme/apple_style.dart';
import '../ui/theme/app_theme.dart';
import '../widget/widget_actions.dart';
import '../widget/widget_bridge.dart';
import 'appearance_providers.dart';
import 'providers.dart';
import 'ui_providers.dart';

/// Constructed and started on first read (see backgroundServicesProvider).
final widgetBridgeProvider = Provider<WidgetBridge>((ref) {
  final repo = ref.watch(repositoryProvider);
  final bridge = WidgetBridge(
    ref.watch(playerServiceProvider),
    favoriteLookup: (id) async => (await repo.trackById(id))?.favorite ?? false,
    libraryChanges: _merge(repo.changes, repo.favoriteChanges),
  );
  void appearance() {
    final style = ref.read(appStyleProvider);
    final system = ref.read(systemAccentProvider).value;
    final accents = widgetAccents(
      style: style,
      source: ref.read(effectiveAccentSourceProvider),
      systemLight: system?.light,
      systemDark: system?.dark,
    );
    bridge.setAppearance(
      style: style.name,
      theme: ref.read(themeModeProvider).name,
      accentLight: accents.light,
      accentDark: accents.dark,
    );
  }

  ref.listen(appStyleProvider, (_, _) => appearance());
  ref.listen(themeModeProvider, (_, _) => appearance());
  ref.listen(effectiveAccentSourceProvider, (_, _) => appearance());
  ref.listen(systemAccentProvider, (_, _) => appearance());
  unawaited(bridge.start());
  appearance();
  final actions = WidgetActions(
    ref.watch(playerServiceProvider),
    toggleFavorite: (t) async {
      final fresh = await repo.trackById(t.id);
      await repo.setFavorite(t.id, !(fresh?.favorite ?? t.favorite));
      ref.invalidate(trackByIdProvider(t.id));
    },
  )..start();
  ref.onDispose(() {
    actions.dispose();
    unawaited(bridge.dispose());
  });
  return bridge;
});

/// One broadcast stream of both library and like events, for the widget
/// bridge (it only re-reads one row's flag, so the extra events are cheap).
Stream<void> _merge(Stream<void> a, Stream<void> b) {
  late StreamController<void> c;
  StreamSubscription<void>? sa, sb;
  c = StreamController<void>.broadcast(
    onListen: () {
      sa = a.listen((_) => c.add(null));
      sb = b.listen((_) => c.add(null));
    },
    onCancel: () {
      sa?.cancel();
      sb?.cancel();
    },
  );
  return c.stream;
}

/// The accents the Android widget draws in, as ARGB ints (light, dark); 0 keeps
/// the widget's own colour. Material always has one: the phone's Material You
/// primary under the System accent, else the style's seed. Apple and One UI
/// draw the widget's dark look, so only the dark accent is sent, and only under
/// the System accent (the Apple red otherwise), fitted to pass AA like the app.
({int light, int dark}) widgetAccents({
  required AppStyle style,
  required AccentSource source,
  Color? systemLight,
  Color? systemDark,
}) {
  final system = source == AccentSource.system;
  if (style == AppStyle.material) {
    final light =
        (system ? systemLight : null) ??
        AppTheme.fallbackScheme(Brightness.light).primary;
    final dark =
        (system ? systemDark : null) ??
        AppTheme.fallbackScheme(Brightness.dark).primary;
    return (light: light.toARGB32(), dark: dark.toARGB32());
  }
  final dark = system && systemDark != null
      ? fitLightness(systemDark, background: AppleTokens.dark.background)
      : null;
  return (light: 0, dark: dark?.toARGB32() ?? 0);
}
