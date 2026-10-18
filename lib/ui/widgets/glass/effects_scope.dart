import 'package:flutter/widgets.dart';

import '../../../state/appearance_providers.dart' show EffectsLevel;

/// Carries the "Effects" setting down the tree (installed by the app's
/// MaterialApp builder) so glass, backgrounds and lyrics can read it without
/// every call site passing it. Missing scope (tests, previews) means full.
class EffectsScope extends InheritedWidget {
  const EffectsScope({super.key, required this.level, required super.child});

  final EffectsLevel level;

  static EffectsLevel of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EffectsScope>()?.level ??
      EffectsLevel.full;

  @override
  bool updateShouldNotify(EffectsScope old) => old.level != level;
}

extension EffectsContext on BuildContext {
  EffectsLevel get effectsLevel => EffectsScope.of(this);

  /// Blur, saturation filters, glows: full only.
  bool get heavyEffects => effectsLevel == EffectsLevel.full;

  /// Marquee, breathing dots, droplet stretch: everything except Off.
  bool get extraMotion => effectsLevel != EffectsLevel.off;
}
